// The YouTube engine against a pretend YouTube: no network, no real account.

#include "TestDecls.hpp"
#include "TestHarness.hpp"

#include "modules/youtube/YouTubeSession.hpp"
#include "platform/common/Socket.hpp"

#include <map>

namespace {

class FakeSecrets final : public platform::ISecretStore {
public:
    std::map<std::string, std::string> kept;
    bool Available() const noexcept override { return true; }
    Result<void> Store(const std::string& key, const std::string& value) override { kept[key] = value; return Ok(); }
    Result<std::string> Load(const std::string& key) const override {
        const auto it = kept.find(key);
        if (it == kept.end()) return Error::Make(Err::NotFound, "FakeSecrets", "absent");
        return it->second;
    }
    Result<void> Remove(const std::string& key) override { kept.erase(key); return Ok(); }
};

class FakeWeb final : public platform::IWebClient {
public:
    std::vector<platform::WebRequest> sent;
    std::function<platform::WebResponse(const platform::WebRequest&)> answer;
    bool offline = false;
    Result<platform::WebResponse> Send(const platform::WebRequest& request) override {
        sent.push_back(request);
        if (offline) return Error::Make(Err::IoError, "FakeWeb", "offline");
        return answer(request);
    }
    int Count(const std::string& part) const {
        int n = 0;
        for (const auto& r : sent)
            if (r.url.find(part) != std::string::npos) ++n;
        return n;
    }
};

platform::WebResponse Reply(int status, std::string body) {
    platform::WebResponse r;
    r.status = status;
    r.body = std::move(body);
    return r;
}

bool Contains(const std::string& text, const std::string& part) { return text.find(part) != std::string::npos; }

std::string Param(const std::string& url, const std::string& name) {
    const size_t at = url.find(name + "=");
    if (at == std::string::npos) return {};
    const size_t from = at + name.size() + 1;
    return url.substr(from, url.find('&', from) - from);
}

constexpr const char* kClientFile =
    R"({"installed":{"client_id":"id-1.apps.googleusercontent.com","client_secret":"shh","redirect_uris":["http://localhost"]}})";

// Plays the operator's browser: comes back to the app's loopback address the way Google would.
void Browse(const std::string& url, const std::string& query) {
    const std::string redirect = Param(url, "redirect_uri");      // http%3A%2F%2F127.0.0.1%3A<port>%2F
    const size_t colon = redirect.rfind("%3A");
    const uint16_t port = static_cast<uint16_t>(std::stoi(redirect.substr(colon + 3)));
    platform::SocketFactory sockets;
    auto connected = sockets.Connect("127.0.0.1", port);
    if (!connected.ok()) return;
    (void)connected.value()->Send("GET /?" + query + " HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n");
}

} // namespace

void TestYouTube() {
    using namespace bps::youtube;

    // the pieces
    CHECK(PkceChallenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk") == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM");
    CHECK(Base64Url("ab", 2) == "YWI");
    CHECK(PercentEncode("a b&c=d/é") == "a%20b%26c%3Dd%2F%C3%A9");
    CHECK(FormatUtc(0) == "1970-01-01T00:00:00Z");
    CHECK(FormatUtc(1797757200) == "2026-12-20T09:00:00Z");
    CHECK(ParseUtc("2026-12-20T09:00:00Z") == 1797757200);
    CHECK(ParseUtc("2026-12-20T10:00:00.000+01:00") == 1797757200);
    CHECK(ParseUtc("tomorrow") == 0);

    FakeWeb web;
    FakeSecrets secrets;
    long long now = 1797000000;
    YouTubeSession youtube(web, secrets, {}, [&] { return now; });

    // nothing is set up yet
    CHECK(!youtube.HasCredentials() && !youtube.SignedIn());
    CHECK(!youtube.MyChannel().ok() && web.sent.empty());
    CHECK(!youtube.UseAppClient("not json").ok());
    CHECK(!youtube.UseAppClient(R"({"web":{"client_id":"x","client_secret":"y"}})").ok() && !youtube.HasCredentials());
    CHECK(youtube.UseAppClient(kClientFile).ok() && youtube.HasCredentials());
    CHECK(secrets.kept.empty());                                  // the app's own client is not the user's secret

    // signing in: the browser is opened, Google answers on this computer
    int tokens = 0;
    web.answer = [&](const platform::WebRequest&) {
        ++tokens;
        return Reply(200, R"({"access_token":"access-)" + std::to_string(tokens)
                              + R"(","expires_in":3600,"refresh_token":"refresh-1"})");
    };
    platform::SocketFactory sockets;
    std::atomic<bool> cancel{false};
    std::string opened;
    std::thread browser;
    const auto signedIn = youtube.SignIn(sockets, [&](const std::string& url) {
        opened = url;
        browser = std::thread([url] {
            Browse(url, "state=wrong&code=nope");                          // somebody else's: ignored
            Browse(url, "state=" + Param(url, "state") + "&code=the%2Fcode");
        });
    }, cancel, 20000);
    if (browser.joinable()) browser.join();
    CHECK(signedIn.ok() && youtube.SignedIn());
    CHECK(secrets.kept["youtube.refreshToken"] == "refresh-1");
    CHECK(Contains(opened, "https://accounts.google.com/") && Contains(opened, "code_challenge_method=S256"));
    CHECK(Contains(opened, "access_type=offline") && !Contains(opened, "shh"));
    CHECK(web.sent.size() == 1 && Contains(web.sent[0].body, "code=the%2Fcode")
          && Contains(web.sent[0].body, "code_verifier=") && Contains(web.sent[0].body, "client_secret=shh"));

    // refused in the browser / cancelled
    std::thread refuser;
    const auto refused = youtube.SignIn(sockets, [&](const std::string& url) {
        refuser = std::thread([url] { Browse(url, "error=access_denied&state=" + Param(url, "state")); });
    }, cancel, 20000);
    if (refuser.joinable()) refuser.join();
    CHECK(!refused.ok() && Contains(refused.error().message, "not allowed"));
    cancel = true;
    CHECK(!youtube.SignIn(sockets, [](const std::string&) {}, cancel, 20000).ok());

    // the channel; an access token that ran out early is renewed once
    web.sent.clear();
    bool expired = true;
    web.answer = [&](const platform::WebRequest& r) {
        if (Contains(r.url, "/token"))
            return Reply(200, R"({"access_token":"access-new","expires_in":3600})");
        if (expired) { expired = false; return Reply(401, R"({"error":{"message":"expired"}})"); }
        return Reply(200, R"({"items":[{"id":"UC1","snippet":{"title":"Our Church"}}]})");
    };
    const auto channel = youtube.MyChannel();
    CHECK(channel.ok() && channel.value().title == "Our Church");
    CHECK(web.Count("/channels") == 2 && web.Count("/token") == 1);
    CHECK(web.sent.back().headers[0].second == "Bearer access-new");

    // scheduling
    web.sent.clear();
    web.answer = [](const platform::WebRequest&) {
        return Reply(200, R"({"id":"b1","snippet":{"title":"Sunday","scheduledStartTime":"2026-12-20T09:00:00Z",)"
                          R"("liveChatId":"c1"},"status":{"privacyStatus":"public","lifeCycleStatus":"created"}})");
    };
    BroadcastSpec spec;
    CHECK(!youtube.Create(spec).ok() && web.sent.empty());       // no title
    spec.title = "Sunday";
    spec.startEpoch = now - 3600;
    CHECK(!youtube.Create(spec).ok() && web.sent.empty());       // in the past
    spec.startEpoch = 1797757200;
    spec.privacy = Privacy::Public;
    const auto made = youtube.Create(spec);
    CHECK(made.ok() && made.value().id == "b1" && made.value().chatId == "c1" && made.value().startEpoch == 1797757200);
    CHECK(web.sent.size() == 1 && Contains(web.sent[0].body, "\"privacyStatus\":\"public\"")
          && Contains(web.sent[0].body, "\"scheduledStartTime\":\"2026-12-20T09:00:00Z\"")
          && Contains(web.sent[0].body, "\"enableAutoStart\":true")
          && Contains(web.sent[0].body, "\"selfDeclaredMadeForKids\":false"));

    // the list: live now first, then scheduled, soonest first
    web.answer = [](const platform::WebRequest& r) {
        if (Contains(r.url, "broadcastStatus=active"))
            return Reply(200, R"({"items":[{"id":"live","snippet":{"scheduledStartTime":"2026-12-25T09:00:00Z"}}]})");
        return Reply(200, R"({"items":[{"id":"later","snippet":{"scheduledStartTime":"2026-12-27T09:00:00Z"}},)"
                          R"({"id":"soon","snippet":{"scheduledStartTime":"2026-12-20T09:00:00Z"}}]})");
    };
    const auto list = youtube.Upcoming();
    CHECK(list.ok() && list.value().size() == 3 && list.value()[0].id == "live" && list.value()[1].id == "soon");

    // where to stream: a reusable stream is made once, then found again
    web.sent.clear();
    bool exists = false;
    const std::string stream = R"({"id":"s1","snippet":{"title":"VGR Presenter"},"contentDetails":{"isReusable":true},)"
        R"("cdn":{"ingestionType":"rtmp","ingestionInfo":{"ingestionAddress":"rtmp://a/live2",)"
        R"("rtmpsIngestionAddress":"rtmps://a/live2","streamName":"KEY-1"}}})";
    web.answer = [&](const platform::WebRequest& r) {
        if (Contains(r.url, "/bind")) return Reply(200, "{}");
        if (r.method == "POST") { exists = true; return Reply(200, stream); }
        return Reply(200, exists ? "{\"items\":[" + stream + "]}" : std::string(R"({"items":[]})"));
    };
    auto ingest = youtube.Prepare("b1");
    CHECK(ingest.ok() && ingest.value().serverUrl == "rtmps://a/live2" && ingest.value().streamKey == "KEY-1");
    ingest = youtube.Prepare("b1");
    CHECK(ingest.ok() && web.Count("/liveStreams?part=id,snippet,cdn,contentDetails") == 3);   // list, make; list
    CHECK(web.Count("/bind?part=id,contentDetails&id=b1&streamId=s1") == 2);
    CHECK(youtube.Prepare("b1", "s1").ok() && web.Count("/bind") == 2);      // joined already: not again

    // viewers and chat
    web.answer = [](const platform::WebRequest& r) {
        if (Contains(r.url, "/videos"))
            return Reply(200, R"({"items":[{"liveStreamingDetails":{"concurrentViewers":"42"}}]})");
        if (r.method == "POST") return Reply(200, "{}");
        return Reply(200, R"({"nextPageToken":"p2","pollingIntervalMillis":1000,"items":[{"id":"m1",)"
                          R"("snippet":{"displayMessage":"Amen","publishedAt":"2026-12-20T09:05:00Z"},)"
                          R"("authorDetails":{"displayName":"Ada","isChatModerator":true}}]})");
    };
    CHECK(youtube.Viewers("b1").value() == 42);
    const auto chat = youtube.Chat("c1", "");
    CHECK(chat.ok() && chat.value().pollMs == 10000 && chat.value().nextPageToken == "p2");
    CHECK(chat.ok() && chat.value().messages.size() == 1 && chat.value().messages[0].text == "Amen"
          && chat.value().messages[0].author == "Ada" && chat.value().messages[0].moderator);
    CHECK(!youtube.Say("c1", "  ").ok());
    CHECK(youtube.Say("c1", "Welcome \"all\"").ok() && Contains(web.sent.back().body, "Welcome \\\"all\\\""));

    web.answer = [](const platform::WebRequest& r) {
        return Reply(200, Contains(r.url, "id=b1") ? R"({"items":[{"id":"b1","status":{"lifeCycleStatus":"live"}}]})"
                                                    : R"({"items":[]})");
    };
    CHECK(youtube.Find("b1").value().lifeCycle == "live" && !youtube.Find("gone").ok());

    // errors are said in the operator's words
    web.answer = [](const platform::WebRequest&) {
        return Reply(403, R"({"error":{"message":"x","errors":[{"reason":"liveStreamingNotEnabled"}]}})");
    };
    CHECK(Contains(youtube.Upcoming().error().message, "YouTube Studio"));
    web.answer = [](const platform::WebRequest&) {
        return Reply(403, R"({"error":{"message":"x","errors":[{"reason":"redundantTransition"}]}})");
    };
    CHECK(youtube.End("b1").ok());
    web.offline = true;
    CHECK(Contains(youtube.MyChannel().error().message, "internet"));
    web.offline = false;

    // a broadcast's own picture: the file as it is, to the upload address
    web.sent.clear();
    web.answer = [](const platform::WebRequest&) { return Reply(200, "{}"); };
    const std::string picture("\xFF\xD8\0jpeg", 7);       // binary, a zero byte and all
    CHECK(youtube.SetThumbnail("b1", "image/jpeg", picture).ok() && web.sent.size() == 1);
    CHECK(web.sent[0].method == "POST" && web.sent[0].body == picture
          && Contains(web.sent[0].url, "/upload/youtube/v3/thumbnails/set?uploadType=media&videoId=b1"));
    bool typed = false;
    for (const auto& [name, value] : web.sent[0].headers)
        typed = typed || (name == "Content-Type" && value == "image/jpeg");
    CHECK(typed);
    CHECK(!youtube.SetThumbnail("b1", "image/gif", picture).ok()
          && !youtube.SetThumbnail("b1", "image/png", std::string(kThumbnailMaxBytes + 1, 'x')).ok()
          && !youtube.SetThumbnail("b1", "image/png", "").ok() && web.sent.size() == 1);   // none of them sent
    web.answer = [](const platform::WebRequest&) {
        return Reply(403, R"({"error":{"message":"x","errors":[{"reason":"forbidden"}]}})");
    };
    CHECK(Contains(youtube.SetThumbnail("b1", "image/jpeg", picture).error().message, "youtube.com/verify"));
    web.answer = [](const platform::WebRequest&) {
        return Reply(200, R"({"items":[{"id":"b1","snippet":{"thumbnails":{"medium":{"url":"https://i.ytimg.com/a.jpg"}}}}]})");
    };
    CHECK(youtube.Find("b1").value().thumbnail == "https://i.ytimg.com/a.jpg");

    // a withdrawn permission signs the app out
    now += 7200;
    web.answer = [](const platform::WebRequest&) { return Reply(400, R"({"error":"invalid_grant"})"); };
    CHECK(Contains(youtube.MyChannel().error().message, "Sign in again") && !youtube.SignedIn());

    secrets.kept["youtube.refreshToken"] = "refresh-2";
    web.answer = [](const platform::WebRequest&) { return Reply(200, "{}"); };
    web.sent.clear();
    CHECK(youtube.SignOut().ok() && !youtube.SignedIn() && youtube.HasCredentials());
    CHECK(web.Count("/revoke") == 1);
}
