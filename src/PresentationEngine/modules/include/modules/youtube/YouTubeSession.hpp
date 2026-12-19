#pragma once

// YOUTUBE: the operator's channel, as the app uses it — sign in, create and schedule broadcasts, get the address and
// key to stream to, end, count viewers, read and write the live chat. The screens only show what this answers; every
// error message is already written for the operator.
//
// Every call that talks to YouTube BLOCKS: never on the interface thread. Safe to call from several threads.
// Secrets (tokens, the app's client file, stream keys) are kept in the secure store or in memory and are never logged.

#include "platform/ISecretStore.hpp"
#include "platform/ISocket.hpp"
#include "platform/IWebClient.hpp"

#include <atomic>
#include <functional>
#include <mutex>
#include <string>
#include <string_view>
#include <vector>

namespace bps::json { class Value; }

namespace bps::youtube {

// (changed by tests only)
struct Endpoints {
    std::string auth = "https://accounts.google.com/o/oauth2/v2/auth";
    std::string token = "https://oauth2.googleapis.com/token";
    std::string revoke = "https://oauth2.googleapis.com/revoke";
    std::string api = "https://www.googleapis.com/youtube/v3";
    std::string upload = "https://www.googleapis.com/upload/youtube/v3";
};

enum class Privacy { Public, Unlisted, Private };

struct Channel {
    std::string id, title;
};

struct BroadcastSpec {
    std::string title, description;
    Privacy privacy = Privacy::Unlisted;
    long long startEpoch = 0;      // seconds since 1970 UTC; 0 = now
    bool madeForKids = false;      // YouTube requires an answer
};

struct Broadcast {
    std::string id, title, description;
    std::string privacy;           // "public" | "unlisted" | "private"
    std::string lifeCycle;         // "created" | "ready" | "testing" | "live" | "complete" | ...
    std::string streamId, chatId;
    long long startEpoch = 0;
    std::string thumbnail;         // the address of its picture; "" = none
};

// YouTube's limit for a broadcast's own picture (JPEG or PNG).
inline constexpr size_t kThumbnailMaxBytes = 2 * 1024 * 1024;

struct Ingest {
    std::string streamId;
    std::string serverUrl;
    std::string streamKey;         // SECRET: never log, never save
};

struct ChatMessage {
    std::string id, author, text;
    long long epoch = 0;
    bool owner = false, moderator = false;
};

struct ChatPage {
    std::vector<ChatMessage> messages;
    std::string nextPageToken;
    int pollMs = 10000;            // do not ask again sooner than this
};

class YouTubeSession {
public:
    YouTubeSession(platform::IWebClient& web, platform::ISecretStore& secrets, Endpoints endpoints = {},
                   std::function<long long()> clock = {});

    // ---- set up and sign in ----
    // The APP's own Google client (the downloaded "Desktop app" file, built in by whoever ships the app). Users add
    // nothing: they only sign in. Call once, before the session is used from other threads.
    Result<void> UseAppClient(std::string_view clientFileJson);
    bool HasCredentials() const;
    bool SignedIn() const;
    // Opens the browser for the operator to allow the app, and waits for Google to come back to this computer.
    Result<void> SignIn(platform::ISocketFactory& sockets,
                        const std::function<void(const std::string& url)>& openBrowser,
                        const std::atomic<bool>& cancel, int timeoutMs = 300000);
    Result<void> SignOut();

    // ---- the channel ----
    Result<Channel> MyChannel();
    Result<std::vector<Broadcast>> Upcoming();                    // live now first, then scheduled by time
    Result<Broadcast> Create(const BroadcastSpec& spec);
    Result<Broadcast> Find(const std::string& broadcastId);       // as it is now (is it live yet?)
    Result<void> Delete(const std::string& broadcastId);
    // Its own picture, shown before anyone presses play. `contentType` is "image/jpeg" or "image/png". YouTube
    // only takes one from a channel that has been verified.
    Result<void> SetThumbnail(const std::string& broadcastId, const std::string& contentType,
                              const std::string& picture);
    // Where to send the pictures for this broadcast (one reusable stream, made once, bound here). YouTube goes live
    // by itself when they arrive.
    Result<Ingest> Prepare(const std::string& broadcastId, const std::string& boundStreamId = {});
    Result<void> End(const std::string& broadcastId);
    Result<long long> Viewers(const std::string& broadcastId);    // -1 = YouTube does not say
    Result<ChatPage> Chat(const std::string& chatId, const std::string& pageToken);
    Result<void> Say(const std::string& chatId, const std::string& text);

private:
    // `fileType` set: the body is a file of that type, sent to the upload address.
    Result<json::Value> Api(const std::string& method, const std::string& pathAndQuery, const std::string& body,
                            const std::string& fileType = {});
    Result<std::string> AccessToken();
    Result<void> TakeTokens(const std::string& form);             // token endpoint: exchange or refresh
    Result<void> ReadCredentials(std::string& id, std::string& secret) const;
    void ForgetAccessToken();

    platform::IWebClient& web_;
    platform::ISecretStore& secrets_;
    const Endpoints endpoints_;
    std::string clientId_, clientSecret_;
    std::function<long long()> clock_;

    mutable std::mutex mutex_;     // guards the two below, never held across a call out
    std::string accessToken_;
    long long expiresAt_ = 0;
};

// Exposed for tests and for the screens' dates.
std::string PercentEncode(std::string_view text);
std::string Base64Url(const void* data, size_t size);
std::string PkceChallenge(std::string_view verifier);
std::string FormatUtc(long long epoch);                           // "2026-12-20T09:00:00Z"
long long ParseUtc(std::string_view rfc3339);                     // 0 when it is not a time

} // namespace bps::youtube
