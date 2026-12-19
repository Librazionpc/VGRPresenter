#include "TestHarness.hpp"

#include "core/threading/QtThread.hpp"
#include "platform/PlatformServices.hpp"
#include "platform/qt/QtWebClient.hpp"

#include <cstdlib>
#include <string>
#include <vector>

namespace {

// Answers one connection per entry of `answers`, keeping what each client sent. An empty answer says
// nothing and waits for the client to give up.
void ServeAnswers(bps::platform::ISocketListener& listener, const std::vector<std::string>& answers,
                  std::vector<std::string>& requests) {
    for (const std::string& answer : answers) {
        auto accepted = listener.Accept(5000);
        if (!accepted.ok())
            return;
        auto& socket = *accepted.value();
        std::string got;
        char buffer[2048];
        for (;;) {
            const size_t end = got.find("\r\n\r\n");
            if (end != std::string::npos) {
                const size_t at = got.find("Content-Length: ");
                const size_t body = at < end ? static_cast<size_t>(std::atoi(got.c_str() + at + 16)) : 0;
                if (got.size() >= end + 4 + body)
                    break;
            }
            const auto n = socket.ReceiveTimeout(buffer, sizeof buffer, 5000);
            if (!n.ok() || n.value() == 0)
                break;
            got.append(buffer, n.value());
        }
        requests.push_back(got);
        if (answer.empty())
            (void)socket.ReceiveTimeout(buffer, sizeof buffer, 5000);
        else
            (void)socket.Send(answer);
        socket.Close();
    }
}

std::string Answer(const std::string& status, const std::string& headers, const std::string& body) {
    return "HTTP/1.1 " + status + "\r\n" + headers + "Content-Length: " + std::to_string(body.size()) +
           "\r\nConnection: close\r\n\r\n" + body;
}

} // namespace

void TestWebClient() {
    using namespace bps;
    platform::QtWebClient client;

    // Refused before anything is sent.
    const auto refused = [&client](const std::string& url) {
        platform::WebRequest request;
        request.url = url;
        const auto result = client.Send(request);
        return !result.ok() && result.error().code == Err::InvalidArgument;
    };
    CHECK(refused("http://example.org/"));
    CHECK(refused("http://localhost/"));
    CHECK(refused("file:///C:/a.txt"));
    CHECK(refused("https://user:pass@example.org/"));
    CHECK(refused("not an address"));

    auto listening = platform::PlatformAccessor::Get().Sockets().Listen(0);
    CHECK(listening.ok());
    if (!listening.ok())
        return;
    auto& listener = *listening.value();
    const std::string base = "http://127.0.0.1:" + std::to_string(listener.Port());

    const std::vector<std::string> answers = {
        Answer("200 OK", "X-Seen: yes\r\n", "hello"),
        Answer("404 Not Found", "", "nothing here"),
        Answer("302 Found", "Location: http://127.0.0.1:1/elsewhere\r\n", ""),
        std::string(),
    };
    std::vector<std::string> requests;
    QtThread server([&] { ServeAnswers(listener, answers, requests); });

    platform::WebRequest post;
    post.method = "POST";
    post.url = base + "/one";
    post.headers = {{"Authorization", "Bearer test"}};
    const auto first = client.Send(post);
    CHECK(first.ok() && first.value().status == 200 && first.value().body == "hello");
    bool seen = false;
    if (first.ok())
        for (const auto& [name, value] : first.value().headers)
            seen = seen || (name == "x-seen" && value == "yes");
    CHECK(seen);

    platform::WebRequest get;
    get.url = base + "/two";
    const auto missing = client.Send(get);
    CHECK(missing.ok() && missing.value().status == 404 && missing.value().body == "nothing here");

    get.url = base + "/three";
    const auto moved = client.Send(get);
    CHECK(moved.ok() && moved.value().status == 302);

    get.url = base + "/four";
    get.timeoutMs = 500;
    const auto silent = client.Send(get);
    CHECK(!silent.ok() && silent.error().code == Err::Timeout);

    server.join();
    CHECK(requests.size() == 4);
    if (!requests.empty()) {
        // A POST with nothing in it still says so.
        CHECK(requests[0].rfind("POST /one ", 0) == 0);
        CHECK(requests[0].find("Content-Length: 0\r\n") != std::string::npos);
        CHECK(requests[0].find("Authorization: Bearer test\r\n") != std::string::npos);
    }
}
