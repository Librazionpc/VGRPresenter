#include "platform/common/Socket.hpp"
#include "platform/OsTag.hpp"

#include <algorithm>
#include <cerrno>
#include <cstring>
#include <mutex>
#include <system_error>

#ifdef _WIN32
#include <ws2tcpip.h>
#else
#include <arpa/inet.h>
#include <netinet/in.h>
#include <poll.h>
#include <sys/socket.h>
#include <unistd.h>
#endif

namespace bps::platform {

// ---------------------------------------------------------------------------
// The few places Winsock and BSD sockets are spelled differently
// ---------------------------------------------------------------------------
namespace {

#ifdef _WIN32
using Native = SOCKET;
using AddrLen = int;
using PollFd = WSAPOLLFD;
constexpr short kReadable = POLLRDNORM;
constexpr int kSendFlags = 0;
int LastError() { return ::WSAGetLastError(); }
bool Interrupted(int e) { return e == WSAEINTR; }
bool TryAgain(int e) { return e == WSAEINTR || e == WSAEWOULDBLOCK; }
int Poll(PollFd* fd, int timeoutMs) { return ::WSAPoll(fd, 1, timeoutMs); }
void CloseNative(Native s) { (void)::closesocket(s); }
std::string ErrorText(int e) { return std::system_category().message(e); }
#else
using Native = int;
using AddrLen = socklen_t;
using PollFd = pollfd;
constexpr short kReadable = POLLIN;
#if defined(__APPLE__)
constexpr int kSendFlags = 0;   // no MSG_NOSIGNAL on macOS: SO_NOSIGPIPE is set on each socket instead
#else
constexpr int kSendFlags = MSG_NOSIGNAL;
#endif
int LastError() { return errno; }
bool Interrupted(int e) { return e == EINTR; }
bool TryAgain(int e) { return e == EINTR || e == EAGAIN || e == EWOULDBLOCK; }
int Poll(PollFd* fd, int timeoutMs) { return ::poll(fd, 1, timeoutMs); }
void CloseNative(Native s) { (void)::close(s); }
std::string ErrorText(int e) { return std::strerror(e); }
#endif

constexpr BsdSocket::Handle kNone = -1;
Native ToNative(BsdSocket::Handle h) { return static_cast<Native>(h); }
BsdSocket::Handle ToHandle(Native s) { return static_cast<BsdSocket::Handle>(s); }
bool Valid(Native s) {
#ifdef _WIN32
    return s != INVALID_SOCKET;
#else
    return s >= 0;
#endif
}

void NoSigPipe([[maybe_unused]] Native s) {
#if defined(__APPLE__)
    int one = 1;
    (void)::setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one);
#endif
}

Error SocketError(std::string_view module, std::string_view op, int e) {
    Error err = Error::Make(Err::IoError, module, std::string(op) + " failed: " + ErrorText(e));
    err.nativeError = e;
    err.stack = CaptureStack();   // debug builds only
    return err;
}

// Waits until `s` is readable: >0 ready, 0 timed out, <0 error (errno / WSAGetLastError set). A hang-up or a
// socket error also counts as ready: the recv / accept that follows reports it (0 bytes, or its own error)
// instead of a poll error carrying a stale error code.
int WaitReadable(Native s, int timeoutMs) {
    PollFd pfd{};
    pfd.fd = s;
    pfd.events = kReadable;
    for (;;) {
        const int pr = Poll(&pfd, timeoutMs);
        if (pr > 0)
            return 1;
        if (pr == 0 || !Interrupted(LastError()))
            return pr;
    }
}

#ifdef _WIN32
// Winsock is reference counted per process: the first factory starts it, the last one stops it.
std::mutex& WsaMutex() {
    static std::mutex m;
    return m;
}
int& WsaRefs() {
    static int refs = 0;
    return refs;
}
#endif

// Larger sends and receives are split: Winsock takes an int length.
constexpr size_t kMaxChunk = size_t(1) << 20;

} // namespace

// ---------------------------------------------------------------------------
// BsdSocket
// ---------------------------------------------------------------------------
Result<size_t> BsdSocket::Send(std::string_view data) {
    if (h_ == kNone)
        return Error::Make(Err::InvalidState, "Socket", "socket closed");
    size_t sent = 0;
    while (sent < data.size()) {
        const size_t chunk = std::min(data.size() - sent, kMaxChunk);
        const auto n = ::send(ToNative(h_), data.data() + sent, static_cast<int>(chunk), kSendFlags);
        if (n < 0) {
            const int e = LastError();
            if (Interrupted(e)) continue;
            return SocketError("Socket", "send", e);
        }
        sent += static_cast<size_t>(n);
    }
    return sent;
}

Result<size_t> BsdSocket::Receive(void* buf, size_t maxBytes) {
    if (h_ == kNone)
        return Error::Make(Err::InvalidState, "Socket", "socket closed");
    const size_t want = std::min(maxBytes, kMaxChunk);
    for (;;) {
        const auto n = ::recv(ToNative(h_), static_cast<char*>(buf), static_cast<int>(want), 0);
        if (n >= 0) return static_cast<size_t>(n);
        const int e = LastError();
        if (Interrupted(e)) continue;
        return SocketError("Socket", "recv", e);
    }
}

Result<size_t> BsdSocket::ReceiveTimeout(void* buf, size_t maxBytes, int timeoutMs) {
    if (h_ == kNone)
        return Error::Make(Err::InvalidState, "Socket", "socket closed");
    const int ready = WaitReadable(ToNative(h_), timeoutMs);
    if (ready > 0) return Receive(buf, maxBytes);
    if (ready == 0) return Error::Make(Err::Timeout, "Socket", "receive timed out");
    return SocketError("Socket", "poll", LastError());
}

void BsdSocket::Close() {
    if (h_ != kNone) {
        CloseNative(ToNative(h_));
        h_ = kNone;
    }
}

// ---------------------------------------------------------------------------
// BsdListener
// ---------------------------------------------------------------------------
Result<std::unique_ptr<ISocket>> BsdListener::Accept(int timeoutMs) {
    if (h_ == kNone)
        return Error::Make(Err::InvalidState, "SocketListener", "listener closed");
    for (;;) {
        const int ready = WaitReadable(ToNative(h_), timeoutMs);
        if (ready == 0) return Error::Make(Err::Timeout, "SocketListener", "accept timed out");
        if (ready < 0) return SocketError("SocketListener", "poll", LastError());
        const Native c = ::accept(ToNative(h_), nullptr, nullptr);
        if (Valid(c)) {
            NoSigPipe(c);
            return std::unique_ptr<ISocket>(new BsdSocket(ToHandle(c)));
        }
        const int e = LastError();
        if (TryAgain(e)) continue;
        return SocketError("SocketListener", "accept", e);
    }
}

void BsdListener::Close() {
    if (h_ != kNone) {
        CloseNative(ToNative(h_));
        h_ = kNone;
    }
}

uint16_t BsdListener::Port() const noexcept {
    if (h_ == kNone) return 0;
    sockaddr_in actual{};
    AddrLen len = sizeof actual;
    if (::getsockname(ToNative(h_), reinterpret_cast<sockaddr*>(&actual), &len) != 0) return 0;
    return ntohs(actual.sin_port);
}

// ---------------------------------------------------------------------------
// SocketFactory
// ---------------------------------------------------------------------------
SocketFactory::SocketFactory() {
#ifdef _WIN32
    std::lock_guard<std::mutex> lock(WsaMutex());
    if (WsaRefs()++ == 0) {
        WSADATA wsa{};
        (void)::WSAStartup(MAKEWORD(2, 2), &wsa);
    }
#endif
}

SocketFactory::~SocketFactory() {
#ifdef _WIN32
    std::lock_guard<std::mutex> lock(WsaMutex());
    if (WsaRefs() > 0 && --WsaRefs() == 0)
        (void)::WSACleanup();
#endif
}

Result<std::unique_ptr<ISocket>> SocketFactory::Connect(std::string host, uint16_t port) {
    const Native s = ::socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    if (!Valid(s))
        return SocketError("SocketFactory", "socket", LastError());
    sockaddr_in addr{};
    addr.sin_family = AF_INET;
    addr.sin_port = htons(port);
    if (::inet_pton(AF_INET, host.c_str(), &addr.sin_addr) != 1) {
        CloseNative(s);
        return Error::Make(Err::InvalidArgument, "SocketFactory", "invalid host: " + host);
    }
    if (::connect(s, reinterpret_cast<const sockaddr*>(&addr), sizeof addr) != 0) {
        const int e = LastError();
        CloseNative(s);
        return SocketError("SocketFactory", "connect", e);
    }
    NoSigPipe(s);
    return std::unique_ptr<ISocket>(new BsdSocket(ToHandle(s)));
}

Result<std::unique_ptr<ISocketListener>> SocketFactory::Listen(uint16_t port) {
    const Native s = ::socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    if (!Valid(s))
        return SocketError("SocketFactory", "socket", LastError());
    int one = 1;
    (void)::setsockopt(s, SOL_SOCKET, SO_REUSEADDR, reinterpret_cast<const char*>(&one), sizeof one);
    sockaddr_in addr{};
    addr.sin_family = AF_INET;
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    addr.sin_port = htons(port);
    if (::bind(s, reinterpret_cast<const sockaddr*>(&addr), sizeof addr) != 0) {
        const int e = LastError();
        CloseNative(s);
        return SocketError("SocketFactory", "bind", e);
    }
    if (::listen(s, 16) != 0) {
        const int e = LastError();
        CloseNative(s);
        return SocketError("SocketFactory", "listen", e);
    }
    return std::unique_ptr<ISocketListener>(new BsdListener(ToHandle(s)));
}

} // namespace bps::platform
