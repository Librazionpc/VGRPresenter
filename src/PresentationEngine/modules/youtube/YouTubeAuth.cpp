// Signing in: Google's flow for an app installed on a computer (OAuth 2.0 with PKCE, answered on 127.0.0.1).
// The refresh token lives in the secure store; the access token only in memory.

#include "modules/youtube/YouTubeSession.hpp"

#include "core/common/Sha256.hpp"
#include "core/config/Json.hpp"
#include "core/logging/Logger.hpp"

#include <chrono>
#include <ctime>
#include <random>

namespace bps::youtube {
namespace {

constexpr const char* kRefreshKey = "youtube.refreshToken";
constexpr const char* kScope = "https://www.googleapis.com/auth/youtube";

Error Fail(ErrorCode code, std::string_view message) { return Error::Make(code, "YouTube", message); }

std::string RandomText(size_t bytes) {
    std::random_device device;
    std::string raw(bytes, '\0');
    for (char& c : raw) c = static_cast<char>(device() & 0xff);
    return Base64Url(raw.data(), raw.size());
}

std::string Decode(std::string_view text) {
    auto hex = [](char c) {
        if (c >= '0' && c <= '9') return c - '0';
        if (c >= 'a' && c <= 'f') return c - 'a' + 10;
        if (c >= 'A' && c <= 'F') return c - 'A' + 10;
        return -1;
    };
    std::string out;
    for (size_t i = 0; i < text.size(); ++i) {
        if (text[i] == '+') out += ' ';
        else if (text[i] == '%' && i + 2 < text.size() && hex(text[i + 1]) >= 0 && hex(text[i + 2]) >= 0) {
            out += static_cast<char>(hex(text[i + 1]) * 16 + hex(text[i + 2]));
            i += 2;
        } else out += text[i];
    }
    return out;
}

std::string QueryValue(std::string_view query, std::string_view name) {
    while (!query.empty()) {
        const size_t amp = query.find('&');
        const std::string_view pair = query.substr(0, amp);
        const size_t eq = pair.find('=');
        if (eq != std::string_view::npos && pair.substr(0, eq) == name)
            return Decode(pair.substr(eq + 1));
        if (amp == std::string_view::npos) break;
        query.remove_prefix(amp + 1);
    }
    return {};
}

void Answer(platform::ISocket& socket, const char* status, const std::string& text) {
    const std::string page = "<!doctype html><meta charset=\"utf-8\"><title>VGR Presenter</title>"
                             "<body style=\"font-family:sans-serif;margin:4em\"><h2>" + text + "</h2>";
    (void)socket.Send("HTTP/1.1 " + std::string(status) + "\r\nContent-Type: text/html; charset=utf-8\r\n"
                      "Connection: close\r\nContent-Length: " + std::to_string(page.size()) + "\r\n\r\n" + page);
    socket.Close();
}

} // namespace

std::string Base64Url(const void* data, size_t size) {
    static constexpr char table[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
    const auto* p = static_cast<const unsigned char*>(data);
    std::string out;
    uint32_t bits = 0;
    int have = 0;
    for (size_t i = 0; i < size; ++i) {
        bits = (bits << 8) | p[i];
        have += 8;
        while (have >= 6) {
            out += table[(bits >> (have - 6)) & 63];
            have -= 6;
        }
    }
    if (have > 0) out += table[(bits << (6 - have)) & 63];
    return out;
}

std::string PkceChallenge(std::string_view verifier) {
    const auto digest = Sha256(verifier);
    return Base64Url(digest.data(), digest.size());
}

std::string PercentEncode(std::string_view text) {
    static constexpr char hex[] = "0123456789ABCDEF";
    std::string out;
    for (const unsigned char c : text) {
        if ((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9')
            || c == '-' || c == '_' || c == '.' || c == '~') {
            out += static_cast<char>(c);
        } else {
            out += '%';
            out += hex[c >> 4];
            out += hex[c & 15];
        }
    }
    return out;
}

YouTubeSession::YouTubeSession(platform::IWebClient& web, platform::ISecretStore& secrets, Endpoints endpoints,
                               std::function<long long()> clock)
    : web_(web), secrets_(secrets), endpoints_(std::move(endpoints)), clock_(std::move(clock)) {
    if (!clock_)
        clock_ = [] { return static_cast<long long>(std::time(nullptr)); };
}

bool YouTubeSession::HasCredentials() const { return !clientId_.empty(); }

bool YouTubeSession::SignedIn() const {
    return secrets_.Load(kRefreshKey).ok();
}

Result<void> YouTubeSession::UseAppClient(std::string_view clientFileJson) {
    const auto parsed = json::Parse(clientFileJson);
    const json::Value* id = parsed.ok() ? parsed.value().Find("installed.client_id") : nullptr;
    const json::Value* secret = parsed.ok() ? parsed.value().Find("installed.client_secret") : nullptr;
    if (!id || !secret || id->asString().empty() || secret->asString().empty())
        return Fail(Err::InvalidArgument, "This is not the Google file of a \"Desktop app\" client.");
    clientId_ = std::string(id->asString());
    clientSecret_ = std::string(secret->asString());
    return Ok();
}

Result<void> YouTubeSession::ReadCredentials(std::string& id, std::string& secret) const {
    if (clientId_.empty())
        return Fail(Err::InvalidState, "Signing in with YouTube is not part of this copy of the app.");
    id = clientId_;
    secret = clientSecret_;
    return Ok();
}

void YouTubeSession::ForgetAccessToken() {
    std::lock_guard<std::mutex> lock(mutex_);
    accessToken_.clear();
    expiresAt_ = 0;
}

Result<void> YouTubeSession::TakeTokens(const std::string& form) {
    platform::WebRequest request;
    request.method = "POST";
    request.url = endpoints_.token;
    request.headers = {{"Content-Type", "application/x-www-form-urlencoded"}};
    request.body = form;
    const auto response = web_.Send(request);
    if (!response.ok())
        return Fail(response.error().code, "Could not reach Google. Check the internet connection.");
    const auto parsed = json::Parse(response.value().body);
    const json::Value* token = parsed.ok() ? parsed.value().Find("access_token") : nullptr;
    if (response.value().status != 200 || !token || token->asString().empty()) {
        const json::Value* why = parsed.ok() ? parsed.value().Find("error") : nullptr;
        const std::string reason(why ? why->asString() : std::string_view());
        Logger::Instance().Warning("sign-in refused: " + std::to_string(response.value().status) + " " + reason,
                                   "YouTube");
        if (reason == "invalid_grant") {      // the permission was withdrawn or has run out
            (void)secrets_.Remove(kRefreshKey);
            ForgetAccessToken();
            return Fail(Err::InvalidState, "Your YouTube sign-in has ended. Sign in again.");
        }
        if (reason == "invalid_client")
            return Fail(Err::InvalidState, "Google does not accept this app's sign-in. Update the app.");
        return Fail(Err::IoError, "Google did not accept the sign-in. Try again.");
    }
    const json::Value* refresh = parsed.value().Find("refresh_token");
    if (refresh && !refresh->asString().empty()
        && !secrets_.Store(kRefreshKey, std::string(refresh->asString())).ok())
        return Fail(Err::IoError, "The sign-in could not be saved.");
    const json::Value* lasts = parsed.value().Find("expires_in");
    const long long expires = clock_() + (lasts ? lasts->asInt(3600) : 3600);
    std::lock_guard<std::mutex> lock(mutex_);
    accessToken_ = std::string(token->asString());
    expiresAt_ = expires;
    return Ok();
}

Result<std::string> YouTubeSession::AccessToken() {
    const long long now = clock_();
    {
        std::lock_guard<std::mutex> lock(mutex_);
        if (!accessToken_.empty() && now < expiresAt_ - 60)
            return accessToken_;
    }
    const auto refresh = secrets_.Load(kRefreshKey);
    if (!refresh.ok())
        return Fail(Err::InvalidState, "Sign in to YouTube first.");
    std::string id, secret;
    if (const auto have = ReadCredentials(id, secret); !have.ok())
        return have.error();
    const auto taken = TakeTokens("grant_type=refresh_token&client_id=" + PercentEncode(id) + "&client_secret="
                                  + PercentEncode(secret) + "&refresh_token=" + PercentEncode(refresh.value()));
    if (!taken.ok())
        return taken.error();
    std::lock_guard<std::mutex> lock(mutex_);
    return accessToken_;
}

Result<void> YouTubeSession::SignIn(platform::ISocketFactory& sockets,
                                    const std::function<void(const std::string& url)>& openBrowser,
                                    const std::atomic<bool>& cancel, int timeoutMs) {
    std::string id, secret;
    if (const auto have = ReadCredentials(id, secret); !have.ok())
        return have.error();
    auto listening = sockets.Listen(0);
    if (!listening.ok())
        return Fail(Err::IoError, "The app could not wait for Google on this computer.");
    auto& listener = *listening.value();

    const std::string state = RandomText(16);
    const std::string verifier = RandomText(48);
    const std::string redirect = "http://127.0.0.1:" + std::to_string(listener.Port()) + "/";
    openBrowser(endpoints_.auth + "?response_type=code&access_type=offline&prompt=consent&client_id="
                + PercentEncode(id) + "&redirect_uri=" + PercentEncode(redirect) + "&scope=" + PercentEncode(kScope)
                + "&state=" + PercentEncode(state) + "&code_challenge=" + PkceChallenge(verifier)
                + "&code_challenge_method=S256");

    const auto until = std::chrono::steady_clock::now() + std::chrono::milliseconds(timeoutMs);
    while (std::chrono::steady_clock::now() < until) {
        if (cancel.load())
            return Fail(Err::InvalidState, "Sign-in cancelled.");
        auto accepted = listener.Accept(200);
        if (!accepted.ok())
            continue;
        auto& socket = *accepted.value();
        std::string received;
        char buffer[2048];
        while (received.find("\r\n") == std::string::npos && received.size() < 8192) {
            const auto got = socket.ReceiveTimeout(buffer, sizeof buffer, 2000);
            if (!got.ok() || got.value() == 0) break;
            received.append(buffer, got.value());
        }
        // "GET /?state=...&code=... HTTP/1.1" — anything else (a browser's spare connection, a favicon) is ignored.
        const size_t start = received.find("GET /?");
        const size_t end = received.find(' ', start == 0 ? 4 : std::string::npos);
        if (start != 0 || end == std::string::npos) {
            Answer(socket, "404 Not Found", "Nothing here.");
            continue;
        }
        const std::string_view query = std::string_view(received).substr(6, end - 6);
        if (QueryValue(query, "state") != state) {
            Answer(socket, "400 Bad Request", "This is not the sign-in the app is waiting for.");
            continue;
        }
        const std::string code = QueryValue(query, "code");
        if (code.empty()) {
            Answer(socket, "200 OK", "Sign-in was not allowed. You can close this tab.");
            return Fail(Err::InvalidState, "Sign-in was not allowed in the browser.");
        }
        const auto taken = TakeTokens("grant_type=authorization_code&code=" + PercentEncode(code)
                                      + "&client_id=" + PercentEncode(id) + "&client_secret=" + PercentEncode(secret)
                                      + "&redirect_uri=" + PercentEncode(redirect)
                                      + "&code_verifier=" + PercentEncode(verifier));
        Answer(socket, "200 OK", taken.ok() ? "Signed in. You can close this tab and go back to VGR Presenter."
                                            : "Sign-in did not finish. Go back to VGR Presenter.");
        if (!taken.ok())
            return taken.error();
        if (!SignedIn())
            return Fail(Err::IoError, "Google did not give a lasting sign-in. Try again.");
        return Ok();
    }
    return Fail(Err::Timeout, "Sign-in took too long. Try again.");
}

Result<void> YouTubeSession::SignOut() {
    const auto refresh = secrets_.Load(kRefreshKey);
    if (refresh.ok()) {      // tell Google as well (best effort: the sign-in is forgotten here either way)
        platform::WebRequest request;
        request.method = "POST";
        request.url = endpoints_.revoke;
        request.headers = {{"Content-Type", "application/x-www-form-urlencoded"}};
        request.body = "token=" + PercentEncode(refresh.value());
        (void)web_.Send(request);
    }
    ForgetAccessToken();
    if (!secrets_.Remove(kRefreshKey).ok())
        return Fail(Err::IoError, "The sign-in could not be removed.");
    return Ok();
}

} // namespace bps::youtube
