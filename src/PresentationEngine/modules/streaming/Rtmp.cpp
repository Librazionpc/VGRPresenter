#include "modules/streaming/Rtmp.hpp"

#include <algorithm>
#include <cctype>
#include <charconv>
#include <cstring>
#include <random>

namespace bps::streaming {
namespace {

constexpr uint32_t kOurChunkSize = 4096;
constexpr uint32_t kMaxMessage = 8u * 1024 * 1024;
constexpr size_t kHandshakeSize = 1536;

// Message types.
constexpr uint8_t kSetChunkSize = 1, kAbort = 2, kAcknowledge = 3, kUserControl = 4, kWindowSize = 5,
                  kPeerBandwidth = 6, kAudio = 8, kVideo = 9, kData = 18, kCommandAmf3 = 17, kCommand = 20;
// Chunk streams we send on.
constexpr uint32_t kControlStream = 2, kCommandStream = 3, kAudioStream = 4, kVideoStream = 6, kPublishStream = 8;

void Put(Bytes& out, uint64_t value, int bytes) {
    for (int shift = (bytes - 1) * 8; shift >= 0; shift -= 8)
        out.push_back(static_cast<uint8_t>(value >> shift));
}
uint32_t Get(const uint8_t* p, int bytes) {
    uint32_t v = 0;
    for (int i = 0; i < bytes; ++i) v = (v << 8) | p[i];
    return v;
}

// --- AMF0 -----------------------------------------------------------------------------------------

void Key(Bytes& out, std::string_view key) {
    Put(out, key.size(), 2);
    out.insert(out.end(), key.begin(), key.end());
}
void Number(Bytes& out, double v) {
    out.push_back(0x00);
    uint64_t bits = 0;
    std::memcpy(&bits, &v, sizeof bits);
    Put(out, bits, 8);
}
void Boolean(Bytes& out, bool v) { out.push_back(0x01); out.push_back(v ? 1 : 0); }
void String(Bytes& out, std::string_view v) {
    out.push_back(0x02);
    Key(out, v.substr(0, 0xFFFF));
}
void Null(Bytes& out) { out.push_back(0x05); }
void ObjectEnd(Bytes& out) { Put(out, 0, 2); out.push_back(0x09); }

struct Value {
    bool isNumber = false;
    double number = 0.0;
    std::string text;
    std::map<std::string, std::string> fields;     // the string fields of an object (what a status carries)
};

bool ReadValue(const uint8_t*& p, const uint8_t* end, Value& out, int depth);

bool ReadFields(const uint8_t*& p, const uint8_t* end, Value& out, int depth) {
    while (end - p >= 3) {
        const uint32_t length = Get(p, 2);
        if (length == 0 && p[2] == 0x09) { p += 3; return true; }
        p += 2;
        if (static_cast<size_t>(end - p) < length) return false;
        std::string name(reinterpret_cast<const char*>(p), length);
        p += length;
        Value v;
        if (!ReadValue(p, end, v, depth + 1)) return false;
        if (!v.text.empty()) out.fields[name] = v.text;
    }
    return false;
}

bool ReadValue(const uint8_t*& p, const uint8_t* end, Value& out, int depth) {
    if (p >= end || depth > 8) return false;
    const uint8_t type = *p++;
    const auto left = [&] { return static_cast<size_t>(end - p); };
    switch (type) {
    case 0x00: {
        if (left() < 8) return false;
        const uint64_t bits = static_cast<uint64_t>(Get(p, 4)) << 32 | Get(p + 4, 4);
        std::memcpy(&out.number, &bits, sizeof bits);
        out.isNumber = true;
        p += 8;
        return true;
    }
    case 0x01: if (left() < 1) return false; ++p; return true;
    case 0x02:
    case 0x0C: {
        const int width = type == 0x02 ? 2 : 4;
        if (left() < static_cast<size_t>(width)) return false;
        const uint32_t length = Get(p, width);
        p += width;
        if (left() < length) return false;
        out.text.assign(reinterpret_cast<const char*>(p), length);
        p += length;
        return true;
    }
    case 0x03: return ReadFields(p, end, out, depth);
    case 0x08: if (left() < 4) return false; p += 4; return ReadFields(p, end, out, depth);
    case 0x0A: {
        if (left() < 4) return false;
        uint32_t count = Get(p, 4);
        p += 4;
        while (count-- > 0) {
            Value v;
            if (!ReadValue(p, end, v, depth + 1)) return false;
        }
        return true;
    }
    case 0x0B: if (left() < 10) return false; p += 10; return true;
    case 0x05:
    case 0x06: return true;
    default: return false;
    }
}

std::string Lower(std::string_view s) {
    std::string out(s);
    for (char& c : out) c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
    return out;
}

} // namespace

bool ParseRtmpUrl(std::string_view url, RtmpAddress& out) {
    while (!url.empty() && std::isspace(static_cast<unsigned char>(url.front()))) url.remove_prefix(1);
    while (!url.empty() && std::isspace(static_cast<unsigned char>(url.back()))) url.remove_suffix(1);
    const std::string head = Lower(url.substr(0, 8));
    RtmpAddress a;
    if (head.starts_with("rtmps://")) { a.secure = true; a.port = 443; url.remove_prefix(8); }
    else if (head.starts_with("rtmp://")) { url.remove_prefix(7); }
    else return false;
    const size_t slash = url.find('/');
    const std::string_view authority = url.substr(0, slash);
    std::string_view path = slash == std::string_view::npos ? std::string_view() : url.substr(slash + 1);
    while (!path.empty() && path.back() == '/') path.remove_suffix(1);
    while (!path.empty() && path.front() == '/') path.remove_prefix(1);
    if (authority.empty() || authority.find_first_of(" @") != std::string_view::npos) return false;

    std::string_view host = authority;
    std::string_view port;
    if (authority.front() == '[') {                                   // [IPv6]:port
        const size_t close = authority.find(']');
        if (close == std::string_view::npos) return false;
        host = authority.substr(1, close - 1);
        if (close + 1 < authority.size()) {
            if (authority[close + 1] != ':') return false;
            port = authority.substr(close + 2);
        }
    } else if (const size_t colon = authority.rfind(':'); colon != std::string_view::npos) {
        host = authority.substr(0, colon);
        port = authority.substr(colon + 1);
    }
    if (host.empty()) return false;
    if (!port.empty()) {
        unsigned value = 0;
        const auto r = std::from_chars(port.data(), port.data() + port.size(), value);
        if (r.ec != std::errc() || r.ptr != port.data() + port.size() || value == 0 || value > 65535) return false;
        a.port = static_cast<uint16_t>(value);
    }
    a.host = std::string(host);
    a.app = std::string(path);
    a.tcUrl = std::string(a.secure ? "rtmps://" : "rtmp://") + std::string(authority) + "/" + a.app;
    out = std::move(a);
    return true;
}

RtmpPublisher::RtmpPublisher(RtmpAddress address, std::string streamKey)
    : address_(std::move(address)), key_(std::move(streamKey)) {}

void RtmpPublisher::Start() {
    std::mt19937 random{std::random_device{}()};
    out_.push_back(0x03);                       // C0: the protocol version
    Put(out_, 0, 4);                            // C1: time, zero, then noise
    Put(out_, 0, 4);
    for (size_t i = 8; i < kHandshakeSize; ++i)
        out_.push_back(static_cast<uint8_t>(random()));
}

Bytes RtmpPublisher::TakeOutput() {
    Bytes out;
    out.swap(out_);
    return out;
}

void RtmpPublisher::Receive(const uint8_t* data, size_t size) {
    if (state_ == State::Failed) return;
    received_ += size;
    in_.insert(in_.end(), data, data + size);
    if (handshakeStep_ == 0) {
        if (in_.size() < 1 + kHandshakeSize) return;
        if (in_[0] != 0x03) { Fail("the other end is not an RTMP server", false); return; }
        out_.insert(out_.end(), in_.begin() + 1, in_.begin() + 1 + kHandshakeSize);      // C2: S1 back
        in_.erase(in_.begin(), in_.begin() + 1 + kHandshakeSize);
        handshakeStep_ = 1;
    }
    if (handshakeStep_ == 1) {
        if (in_.size() < kHandshakeSize) return;
        in_.erase(in_.begin(), in_.begin() + kHandshakeSize);                            // S2
        handshakeStep_ = 2;
        SendConnect();
    }
    size_t at = 0;
    while (state_ != State::Failed && ReadChunk(at)) {}
    if (state_ == State::Failed) { in_.clear(); return; }
    in_.erase(in_.begin(), in_.begin() + static_cast<std::ptrdiff_t>(at));
    if (received_ - acknowledged_ >= window_) {
        acknowledged_ = received_;
        Bytes body;
        Put(body, received_ & 0xFFFFFFFFu, 4);
        SendMessage(kControlStream, kAcknowledge, 0, 0, body);
    }
}

bool RtmpPublisher::ReadChunk(size_t& at) {
    const uint8_t* const base = in_.data();
    size_t p = at;
    const auto have = [&](size_t n) { return in_.size() - p >= n; };
    if (!have(1)) return false;
    const int format = base[p] >> 6;
    uint32_t id = base[p] & 0x3F;
    ++p;
    if (id == 0) { if (!have(1)) return false; id = 64u + base[p]; p += 1; }
    else if (id == 1) { if (!have(2)) return false; id = 64u + base[p] + 256u * base[p + 1]; p += 2; }

    const Incoming& before = incoming_[id];
    uint32_t length = before.length, streamId = before.streamId;
    uint8_t type = before.type;
    bool extended = before.extended;
    static constexpr size_t kHeader[4] = {11, 7, 3, 0};
    if (!have(kHeader[format])) return false;
    if (format <= 2) extended = Get(base + p, 3) == 0xFFFFFF;
    if (format <= 1) { length = Get(base + p + 3, 3); type = base[p + 6]; }
    if (format == 0)
        streamId = static_cast<uint32_t>(base[p + 7]) | static_cast<uint32_t>(base[p + 8]) << 8
                   | static_cast<uint32_t>(base[p + 9]) << 16 | static_cast<uint32_t>(base[p + 10]) << 24;
    p += kHeader[format];
    if (extended) { if (!have(4)) return false; p += 4; }
    if (length > kMaxMessage) { Fail("the server sent a message too large to be real", false); return false; }

    const size_t held = format == 3 ? before.body.size() : 0;
    const size_t take = std::min<size_t>(receiveChunkSize_, length > held ? length - held : 0);
    if (!have(take)) return false;

    Incoming& message = incoming_[id];
    if (format != 3) message.body.clear();
    message.length = length;
    message.type = type;
    message.streamId = streamId;
    message.extended = extended;
    message.body.insert(message.body.end(), base + p, base + p + take);
    at = p + take;
    if (message.body.size() >= message.length) {
        const Bytes body = std::move(message.body);
        message.body.clear();
        OnMessage(type, body);
    }
    return true;
}

void RtmpPublisher::OnMessage(uint8_t type, const Bytes& body) {
    switch (type) {
    case kSetChunkSize:
        if (body.size() >= 4)
            receiveChunkSize_ = std::clamp<uint32_t>(Get(body.data(), 4) & 0x7FFFFFFF, 1, kMaxMessage);
        break;
    case kAbort:
        if (body.size() >= 4) incoming_[Get(body.data(), 4)].body.clear();
        break;
    case kUserControl:
        if (body.size() >= 6 && Get(body.data(), 2) == 6) {                // ping: answer it
            Bytes pong{0x00, 0x07, body[2], body[3], body[4], body[5]};
            SendMessage(kControlStream, kUserControl, 0, 0, pong);
        }
        break;
    case kWindowSize:
        if (body.size() >= 4 && Get(body.data(), 4) > 0) window_ = Get(body.data(), 4);
        break;
    case kPeerBandwidth: {
        Bytes size;
        Put(size, 2'500'000, 4);
        SendMessage(kControlStream, kWindowSize, 0, 0, size);
        break;
    }
    case kCommand:
        OnCommand(body.data(), body.size());
        break;
    case kCommandAmf3:
        if (!body.empty()) OnCommand(body.data() + 1, body.size() - 1);
        break;
    default:
        break;
    }
}

void RtmpPublisher::OnCommand(const uint8_t* data, size_t size) {
    const uint8_t* p = data;
    const uint8_t* const end = data + size;
    Value name, transaction;
    if (!ReadValue(p, end, name, 0) || !ReadValue(p, end, transaction, 0)) return;
    Value first, second;
    const bool hasFirst = ReadValue(p, end, first, 0);
    const bool hasSecond = hasFirst && ReadValue(p, end, second, 0);
    const auto field = [](const Value& v, const char* key) {
        const auto it = v.fields.find(key);
        return it == v.fields.end() ? std::string() : it->second;
    };
    const int id = static_cast<int>(transaction.number);
    const Value& info = hasSecond ? second : first;
    const std::string said = field(info, "code") + (field(info, "description").empty()
                                                        ? std::string() : ": " + field(info, "description"));

    if (name.text == "_result" && id == 1) {                  // connected to the app
        Bytes release, fc, create;
        String(release, "releaseStream"); Number(release, 2); Null(release); String(release, key_);
        String(fc, "FCPublish"); Number(fc, 3); Null(fc); String(fc, key_);
        String(create, "createStream"); Number(create, 4); Null(create);
        SendMessage(kCommandStream, kCommand, 0, 0, release);
        SendMessage(kCommandStream, kCommand, 0, 0, fc);
        SendMessage(kCommandStream, kCommand, 0, 0, create);
    } else if (name.text == "_result" && id == 4) {           // a stream of our own: publish on it
        mediaStreamId_ = hasSecond && second.isNumber ? static_cast<uint32_t>(second.number) : 1;
        Bytes publish;
        String(publish, "publish"); Number(publish, 5); Null(publish); String(publish, key_); String(publish, "live");
        SendMessage(kPublishStream, kCommand, mediaStreamId_, 0, publish);
    } else if (name.text == "_error" && (id == 1 || id == 4 || id == 5)) {
        Fail("the server refused: " + said, true);
    } else if (name.text == "onStatus") {
        const std::string code = field(info, "code");
        if (code == "NetStream.Publish.Start") {
            if (state_ == State::Connecting) state_ = State::Publishing;
        } else if (field(info, "level") == "error" || code == "NetStream.Publish.BadName"
                   || code == "NetStream.Unpublish.Success") {
            Fail("the server ended the publish: " + said, true);
        }
    }
}

void RtmpPublisher::SendConnect() {
    state_ = State::Connecting;
    Bytes size;
    Put(size, kOurChunkSize, 4);
    SendMessage(kControlStream, kSetChunkSize, 0, 0, size);
    sendChunkSize_ = kOurChunkSize;
    Bytes connect;
    String(connect, "connect");
    Number(connect, 1);
    connect.push_back(0x03);
    Key(connect, "app"); String(connect, address_.app);
    Key(connect, "type"); String(connect, "nonprivate");
    Key(connect, "flashVer"); String(connect, "FMLE/3.0 (compatible; VGRPresenter)");
    Key(connect, "tcUrl"); String(connect, address_.tcUrl);
    ObjectEnd(connect);
    SendMessage(kCommandStream, kCommand, 0, 0, connect);
}

void RtmpPublisher::SendMessage(uint32_t chunkStream, uint8_t type, uint32_t streamId, uint32_t timestamp,
                                const Bytes& body) {
    const bool extended = timestamp >= 0xFFFFFF;
    out_.push_back(static_cast<uint8_t>(chunkStream & 0x3F));            // full header
    Put(out_, extended ? 0xFFFFFF : timestamp, 3);
    Put(out_, body.size(), 3);
    out_.push_back(type);
    for (int shift = 0; shift < 32; shift += 8)                          // the one little-endian field
        out_.push_back(static_cast<uint8_t>(streamId >> shift));
    if (extended) Put(out_, timestamp, 4);
    for (size_t at = 0; at < body.size();) {
        if (at > 0) {
            out_.push_back(static_cast<uint8_t>(0xC0 | (chunkStream & 0x3F)));
            if (extended) Put(out_, timestamp, 4);
        }
        const size_t n = std::min<size_t>(sendChunkSize_, body.size() - at);
        out_.insert(out_.end(), body.begin() + static_cast<std::ptrdiff_t>(at),
                    body.begin() + static_cast<std::ptrdiff_t>(at + n));
        at += n;
    }
}

void RtmpPublisher::SendMetadata(const StreamMetadata& m) {
    if (state_ != State::Publishing) return;
    Bytes data;
    String(data, "@setDataFrame");
    String(data, "onMetaData");
    data.push_back(0x08);
    Put(data, m.video ? 11 : 6, 4);
    if (m.video) {
        Key(data, "width"); Number(data, m.width);
        Key(data, "height"); Number(data, m.height);
        Key(data, "framerate"); Number(data, m.fps);
        Key(data, "videocodecid"); Number(data, 7);
        Key(data, "videodatarate"); Number(data, m.videoBitrateKbps);
    }
    Key(data, "audiocodecid"); Number(data, 10);
    Key(data, "audiodatarate"); Number(data, m.audioBitrateKbps);
    Key(data, "audiosamplerate"); Number(data, 48000);
    Key(data, "audiosamplesize"); Number(data, 16);
    Key(data, "stereo"); Boolean(data, true);
    Key(data, "encoder"); String(data, "VGRPresenter");
    ObjectEnd(data);
    SendMessage(kPublishStream, kData, mediaStreamId_, 0, data);
}

void RtmpPublisher::SendVideo(uint32_t timestampMs, const Bytes& tag) {
    if (state_ == State::Publishing && !tag.empty())
        SendMessage(kVideoStream, kVideo, mediaStreamId_, timestampMs, tag);
}

void RtmpPublisher::SendAudio(uint32_t timestampMs, const Bytes& tag) {
    if (state_ == State::Publishing && !tag.empty())
        SendMessage(kAudioStream, kAudio, mediaStreamId_, timestampMs, tag);
}

void RtmpPublisher::Close() {
    if (state_ != State::Publishing) return;
    Bytes unpublish, remove;
    String(unpublish, "FCUnpublish"); Number(unpublish, 6); Null(unpublish); String(unpublish, key_);
    String(remove, "deleteStream"); Number(remove, 7); Null(remove); Number(remove, mediaStreamId_);
    SendMessage(kCommandStream, kCommand, 0, 0, unpublish);
    SendMessage(kCommandStream, kCommand, 0, 0, remove);
}

void RtmpPublisher::Fail(std::string why, bool refused) {
    if (state_ == State::Failed) return;
    state_ = State::Failed;
    refused_ = refused;
    error_ = Redacted(std::move(why));
}

// A server may quote the stream name back ("publishing <key> failed"): it must not reach a log that way either.
std::string RtmpPublisher::Redacted(std::string text) const {
    const std::string_view bare = std::string_view(key_).substr(0, key_.find('?'));
    for (const std::string_view secret : {std::string_view(key_), bare}) {
        if (secret.size() < 3) continue;
        for (size_t at = text.find(secret); at != std::string::npos; at = text.find(secret, at))
            text.replace(at, secret.size(), "***");
    }
    return text;
}

} // namespace bps::streaming
