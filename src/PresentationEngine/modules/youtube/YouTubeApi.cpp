// The YouTube Data API v3 calls the app makes (live broadcasts, streams, viewers, chat).

#include "modules/youtube/YouTubeSession.hpp"

#include "core/config/Json.hpp"
#include "core/logging/Logger.hpp"

#include <algorithm>
#include <cstdio>

namespace bps::youtube {
namespace {

Error Fail(ErrorCode code, std::string_view message) { return Error::Make(code, "YouTube", message); }

std::string Text(const json::Value& v, std::string_view path) {
    const json::Value* at = v.Find(path);
    return at ? std::string(at->asString()) : std::string();
}

bool Flag(const json::Value& v, std::string_view path) {
    const json::Value* at = v.Find(path);
    return at && at->asBool();
}

const json::Value::Array* Items(const json::Value& v) {
    const json::Value* at = v.Find("items");
    return at ? at->asArray() : nullptr;
}

// Google's reason codes, in the operator's words.
std::string Explain(const std::string& reason, const std::string& message, int status) {
    if (reason == "liveStreamingNotEnabled" || reason == "livePermissionBlocked")
        return "This YouTube channel cannot go live yet. Turn on live streaming in YouTube Studio; the first time can "
               "take 24 hours.";
    if (reason == "quotaExceeded" || reason == "userRequestsExceedRateLimit" || reason == "rateLimitExceeded")
        return "YouTube's daily limit for this app has been reached. Try again later.";
    if (reason == "insufficientPermissions")
        return "The app was not given permission for this. Sign out and sign in again.";
    if (reason == "accessNotConfigured" || reason == "SERVICE_DISABLED")
        return "The YouTube Data API is not turned on for your Google project.";
    if (reason == "liveChatEnded" || reason == "liveChatDisabled" || reason == "liveChatNotFound")
        return "The live chat is closed.";
    if (reason == "invalidScheduledStartTime" || reason == "scheduledStartTimeRequired")
        return "YouTube does not accept that start time. Pick a time in the future.";
    if (reason == "uploadRateLimitExceeded")
        return "YouTube says too many pictures were changed recently. Try again later.";
    if (reason == "invalidImage")
        return "YouTube could not read that picture. Try another one.";
    if (status >= 500)
        return "YouTube is having trouble. Try again in a moment.";
    return message.empty() ? "YouTube refused the request." : "YouTube: " + message;
}

const char* PrivacyText(Privacy p) {
    return p == Privacy::Public ? "public" : p == Privacy::Private ? "private" : "unlisted";
}

Broadcast ReadBroadcast(const json::Value& item) {
    Broadcast b;
    b.id = Text(item, "id");
    b.title = Text(item, "snippet.title");
    b.description = Text(item, "snippet.description");
    b.chatId = Text(item, "snippet.liveChatId");
    b.startEpoch = ParseUtc(Text(item, "snippet.scheduledStartTime"));
    b.privacy = Text(item, "status.privacyStatus");
    b.lifeCycle = Text(item, "status.lifeCycleStatus");
    b.streamId = Text(item, "contentDetails.boundStreamId");
    b.thumbnail = Text(item, "snippet.thumbnails.medium.url");
    if (b.thumbnail.empty())
        b.thumbnail = Text(item, "snippet.thumbnails.default.url");
    if (b.thumbnail.rfind("https://", 0) != 0)
        b.thumbnail.clear();
    return b;
}

constexpr const char* kStreamTitle = "VGR Presenter";

} // namespace

// Days since 1970 and back (proleptic Gregorian), so dates need no platform calls.
std::string FormatUtc(long long epoch) {
    long long days = epoch / 86400, rest = epoch % 86400;
    if (rest < 0) { rest += 86400; --days; }
    const long long z = days + 719468;
    const long long era = (z >= 0 ? z : z - 146096) / 146097;
    const long long doe = z - era * 146097;
    const long long yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    const long long doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    const long long mp = (5 * doy + 2) / 153;
    const long long day = doy - (153 * mp + 2) / 5 + 1;
    const long long month = mp < 10 ? mp + 3 : mp - 9;
    const long long year = yoe + era * 400 + (month <= 2 ? 1 : 0);
    char out[40];
    std::snprintf(out, sizeof out, "%04lld-%02lld-%02lldT%02lld:%02lld:%02lldZ", year, month, day, rest / 3600,
                  rest / 60 % 60, rest % 60);
    return out;
}

long long ParseUtc(std::string_view text) {
    const std::string s(text);
    int y = 0, mo = 0, d = 0, h = 0, mi = 0, sec = 0, used = 0;
    if (std::sscanf(s.c_str(), "%d-%d-%dT%d:%d:%d%n", &y, &mo, &d, &h, &mi, &sec, &used) != 6
        || mo < 1 || mo > 12 || d < 1 || d > 31)
        return 0;
    const long long yy = y - (mo <= 2 ? 1 : 0);
    const long long era = (yy >= 0 ? yy : yy - 399) / 400;
    const long long yoe = yy - era * 400;
    const long long doy = (153 * (mo > 2 ? mo - 3 : mo + 9) + 2) / 5 + d - 1;
    const long long doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    long long epoch = (era * 146097 + doe - 719468) * 86400 + h * 3600 + mi * 60 + sec;
    size_t at = static_cast<size_t>(used);
    if (at < s.size() && s[at] == '.')      // a fraction of a second
        for (++at; at < s.size() && s[at] >= '0' && s[at] <= '9'; ++at) {}
    int oh = 0, om = 0;
    if (at < s.size() && (s[at] == '+' || s[at] == '-') && std::sscanf(s.c_str() + at + 1, "%d:%d", &oh, &om) == 2)
        epoch -= (s[at] == '+' ? 1 : -1) * (oh * 3600 + om * 60);
    return epoch;
}

Result<json::Value> YouTubeSession::Api(const std::string& method, const std::string& pathAndQuery,
                                        const std::string& body, const std::string& fileType) {
    for (int attempt = 0;; ++attempt) {
        const auto token = AccessToken();
        if (!token.ok())
            return token.error();
        platform::WebRequest request;
        request.method = method;
        request.url = (fileType.empty() ? endpoints_.api : endpoints_.upload) + pathAndQuery;
        request.headers = {{"Authorization", "Bearer " + token.value()}, {"Accept", "application/json"}};
        if (!body.empty())
            request.headers.push_back({"Content-Type", fileType.empty() ? "application/json" : fileType});
        request.body = body;
        if (!fileType.empty())
            request.timeoutMs = 60000;      // a picture on a slow line
        const auto response = web_.Send(request);
        if (!response.ok())
            return Fail(response.error().code, "Could not reach YouTube. Check the internet connection.");
        const int status = response.value().status;
        if (status == 401 && attempt == 0) {      // the access token ran out early: get another, once
            ForgetAccessToken();
            continue;
        }
        const auto parsed = json::Parse(response.value().body);
        if (status >= 200 && status < 300)
            return parsed.ok() ? parsed.value() : json::Value();
        std::string reason, message;
        if (parsed.ok()) {
            message = Text(parsed.value(), "error.message");
            const json::Value* errors = parsed.value().Find("error.errors");
            if (errors && errors->asArray() && !errors->asArray()->empty())
                reason = Text(errors->asArray()->front(), "reason");
        }
        Logger::Instance().Warning(method + " " + pathAndQuery.substr(0, pathAndQuery.find('?')) + " refused: "
                                   + std::to_string(status) + " " + reason, "YouTube");
        if (status == 401)
            return Fail(Err::InvalidState, "Your YouTube sign-in has ended. Sign in again.");
        if (reason == "redundantTransition")      // already where it was asked to go
            return json::Value();
        if (!fileType.empty() && status == 403 && reason == "forbidden")
            return Fail(Err::IoError, "This channel cannot use its own pictures yet. Verify it at youtube.com/verify, "
                                      "then try again.");
        return Fail(Err::IoError, Explain(reason, message, status));
    }
}

Result<Channel> YouTubeSession::MyChannel() {
    const auto answer = Api("GET", "/channels?part=snippet&mine=true", "");
    if (!answer.ok())
        return answer.error();
    const auto* items = Items(answer.value());
    if (!items || items->empty())
        return Fail(Err::NotFound, "This Google account has no YouTube channel.");
    return Channel{Text(items->front(), "id"), Text(items->front(), "snippet.title")};
}

Result<std::vector<Broadcast>> YouTubeSession::Upcoming() {
    std::vector<Broadcast> all;
    for (const char* status : {"active", "upcoming"}) {
        const auto answer = Api("GET", std::string("/liveBroadcasts?part=id,snippet,status,contentDetails"
                                                   "&broadcastType=all&maxResults=25&broadcastStatus=") + status, "");
        if (!answer.ok())
            return answer.error();
        const size_t first = all.size();
        if (const auto* items = Items(answer.value()))
            for (const auto& item : *items)
                all.push_back(ReadBroadcast(item));
        std::stable_sort(all.begin() + static_cast<long long>(first), all.end(),
                         [](const Broadcast& a, const Broadcast& b) { return a.startEpoch < b.startEpoch; });
    }
    return all;
}

Result<Broadcast> YouTubeSession::Create(const BroadcastSpec& spec) {
    if (spec.title.find_first_not_of(" \t\r\n") == std::string::npos)
        return Fail(Err::InvalidArgument, "Give the broadcast a title.");
    const long long now = clock_();
    if (spec.startEpoch != 0 && spec.startEpoch < now - 60)
        return Fail(Err::InvalidArgument, "Pick a start time in the future.");

    json::Value::Object snippet, status, monitor, details, body;
    snippet["title"] = json::Value::String(spec.title);
    snippet["description"] = json::Value::String(spec.description);
    snippet["scheduledStartTime"] = json::Value::String(FormatUtc(spec.startEpoch != 0 ? spec.startEpoch : now));
    status["privacyStatus"] = json::Value::String(PrivacyText(spec.privacy));
    status["selfDeclaredMadeForKids"] = json::Value::Bool(spec.madeForKids);
    // YouTube starts and stops the broadcast as the pictures start and stop: no separate "test, then go" step.
    monitor["enableMonitorStream"] = json::Value::Bool(false);
    details["monitorStream"] = json::Value(std::move(monitor));
    details["enableAutoStart"] = json::Value::Bool(true);
    details["enableAutoStop"] = json::Value::Bool(false);      // a dropped connection must not end the service
    body["snippet"] = json::Value(std::move(snippet));
    body["status"] = json::Value(std::move(status));
    body["contentDetails"] = json::Value(std::move(details));

    const auto answer = Api("POST", "/liveBroadcasts?part=id,snippet,status,contentDetails",
                            json::Value(std::move(body)).ToString());
    if (!answer.ok())
        return answer.error();
    Broadcast made = ReadBroadcast(answer.value());
    if (made.id.empty())
        return Fail(Err::ParseError, "YouTube did not confirm the broadcast.");
    return made;
}

Result<Broadcast> YouTubeSession::Find(const std::string& broadcastId) {
    const auto answer = Api("GET", "/liveBroadcasts?part=id,snippet,status,contentDetails&id="
                                   + PercentEncode(broadcastId), "");
    if (!answer.ok())
        return answer.error();
    const auto* items = Items(answer.value());
    if (!items || items->empty())
        return Fail(Err::NotFound, "That broadcast is no longer on YouTube.");
    return ReadBroadcast(items->front());
}

Result<void> YouTubeSession::Delete(const std::string& broadcastId) {
    const auto answer = Api("DELETE", "/liveBroadcasts?id=" + PercentEncode(broadcastId), "");
    if (!answer.ok())
        return answer.error();
    return Ok();
}

Result<void> YouTubeSession::SetThumbnail(const std::string& broadcastId, const std::string& contentType,
                                          const std::string& picture) {
    if (contentType != "image/jpeg" && contentType != "image/png")
        return Fail(Err::InvalidArgument, "The picture has to be a JPG or a PNG.");
    if (picture.empty() || picture.size() > kThumbnailMaxBytes)
        return Fail(Err::InvalidArgument, "The picture has to be smaller than 2 MB.");
    const auto answer = Api("POST", "/thumbnails/set?uploadType=media&videoId=" + PercentEncode(broadcastId), picture,
                            contentType);
    if (!answer.ok())
        return answer.error();
    return Ok();
}

Result<Ingest> YouTubeSession::Prepare(const std::string& broadcastId, const std::string& boundStreamId) {
    const auto listed = Api("GET", "/liveStreams?part=id,snippet,cdn,contentDetails&mine=true&maxResults=50", "");
    if (!listed.ok())
        return listed.error();
    json::Value stream;
    if (const auto* items = Items(listed.value()))
        for (const auto& item : *items)
            if (Text(item, "snippet.title") == kStreamTitle && Text(item, "cdn.ingestionType") == "rtmp"
                && Flag(item, "contentDetails.isReusable")) {
                stream = item;
                break;
            }
    if (stream.isNull()) {
        json::Value::Object snippet, cdn, details, body;
        snippet["title"] = json::Value::String(kStreamTitle);
        cdn["ingestionType"] = json::Value::String("rtmp");
        cdn["resolution"] = json::Value::String("variable");
        cdn["frameRate"] = json::Value::String("variable");
        details["isReusable"] = json::Value::Bool(true);
        body["snippet"] = json::Value(std::move(snippet));
        body["cdn"] = json::Value(std::move(cdn));
        body["contentDetails"] = json::Value(std::move(details));
        const auto made = Api("POST", "/liveStreams?part=id,snippet,cdn,contentDetails",
                              json::Value(std::move(body)).ToString());
        if (!made.ok())
            return made.error();
        stream = made.value();
    }

    Ingest ingest;
    ingest.streamId = Text(stream, "id");
    ingest.serverUrl = Text(stream, "cdn.ingestionInfo.rtmpsIngestionAddress");
    if (ingest.serverUrl.empty())
        ingest.serverUrl = Text(stream, "cdn.ingestionInfo.ingestionAddress");
    ingest.streamKey = Text(stream, "cdn.ingestionInfo.streamName");
    if (ingest.streamId.empty() || ingest.serverUrl.empty() || ingest.streamKey.empty())
        return Fail(Err::ParseError, "YouTube did not say where to send the stream.");

    if (ingest.streamId == boundStreamId)      // already joined (sending again to a broadcast that is on air)
        return ingest;
    const auto bound = Api("POST", "/liveBroadcasts/bind?part=id,contentDetails&id=" + PercentEncode(broadcastId)
                                   + "&streamId=" + PercentEncode(ingest.streamId), "");
    if (!bound.ok())
        return bound.error();
    return ingest;
}

Result<void> YouTubeSession::End(const std::string& broadcastId) {
    const auto answer = Api("POST", "/liveBroadcasts/transition?part=status&broadcastStatus=complete&id="
                                    + PercentEncode(broadcastId), "");
    if (!answer.ok())
        return answer.error();
    return Ok();
}

Result<long long> YouTubeSession::Viewers(const std::string& broadcastId) {
    const auto answer = Api("GET", "/videos?part=liveStreamingDetails&id=" + PercentEncode(broadcastId), "");
    if (!answer.ok())
        return answer.error();
    const auto* items = Items(answer.value());
    if (!items || items->empty())
        return -1LL;
    const std::string count = Text(items->front(), "liveStreamingDetails.concurrentViewers");   // sent as text
    if (count.empty() || count.find_first_not_of("0123456789") != std::string::npos || count.size() > 12)
        return -1LL;
    return std::stoll(count);
}

Result<ChatPage> YouTubeSession::Chat(const std::string& chatId, const std::string& pageToken) {
    std::string query = "/liveChat/messages?part=id,snippet,authorDetails&maxResults=200&liveChatId="
                        + PercentEncode(chatId);
    if (!pageToken.empty())
        query += "&pageToken=" + PercentEncode(pageToken);
    const auto answer = Api("GET", query, "");
    if (!answer.ok())
        return answer.error();
    ChatPage page;
    page.nextPageToken = Text(answer.value(), "nextPageToken");
    // Never more often than every 10 s: each ask costs part of the day's allowance.
    const json::Value* wait = answer.value().Find("pollingIntervalMillis");
    page.pollMs = static_cast<int>(std::clamp<long long>(wait ? wait->asInt(10000) : 10000, 10000, 60000));
    if (const auto* items = Items(answer.value()))
        for (const auto& item : *items) {
            ChatMessage m;
            m.id = Text(item, "id");
            m.text = Text(item, "snippet.displayMessage");
            m.epoch = ParseUtc(Text(item, "snippet.publishedAt"));
            m.author = Text(item, "authorDetails.displayName");
            m.owner = Flag(item, "authorDetails.isChatOwner");
            m.moderator = Flag(item, "authorDetails.isChatModerator");
            if (!m.text.empty())
                page.messages.push_back(std::move(m));
        }
    return page;
}

Result<void> YouTubeSession::Say(const std::string& chatId, const std::string& text) {
    if (text.find_first_not_of(" \t\r\n") == std::string::npos)
        return Fail(Err::InvalidArgument, "Type a message first.");
    json::Value::Object message, snippet, body;
    message["messageText"] = json::Value::String(text);
    snippet["liveChatId"] = json::Value::String(chatId);
    snippet["type"] = json::Value::String("textMessageEvent");
    snippet["textMessageDetails"] = json::Value(std::move(message));
    body["snippet"] = json::Value(std::move(snippet));
    const auto answer = Api("POST", "/liveChat/messages?part=snippet", json::Value(std::move(body)).ToString());
    if (!answer.ok())
        return answer.error();
    return Ok();
}

} // namespace bps::youtube
