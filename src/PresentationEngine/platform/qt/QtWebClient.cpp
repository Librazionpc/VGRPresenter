#include "platform/qt/QtWebClient.hpp"

#include <QByteArray>
#include <QCoreApplication>
#include <QEventLoop>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QString>
#include <QTimer>
#include <QUrl>

#include <memory>

namespace bps::platform {
namespace {

constexpr const char* kModule = "platform.web";

// The messages here never quote the request: the address and headers carry tokens (which is also why
// QNetworkReply::errorString(), which quotes the address, is not used).
Error WebError(ErrorCode code, const char* message, int native = 0) {
    Error e = Error::Make(code, kModule, message);
    e.nativeError = native;
    return e;
}

bool HasLineBreak(const std::string& s) {
    return s.find_first_of("\r\n") != std::string::npos || s.find('\0') != std::string::npos;
}

QByteArray Bytes(const std::string& s) {
    return QByteArray(s.data(), static_cast<qsizetype>(s.size()));
}

std::string Str(const QByteArray& b) {
    return std::string(b.constData(), static_cast<size_t>(b.size()));
}

} // namespace

Result<WebResponse> QtWebClient::Send(const WebRequest& request) {
    const std::string& method = request.method;
    if (method != "GET" && method != "POST" && method != "PUT" && method != "DELETE")
        return WebError(Err::InvalidArgument, "unknown request method");

    const QUrl url(QString::fromStdString(request.url), QUrl::StrictMode);
    const bool secure = url.scheme() == QLatin1String("https");
    const bool thisComputer =
        url.scheme() == QLatin1String("http") && url.host() == QLatin1String("127.0.0.1");
    if (!url.isValid() || url.host().isEmpty() || !url.userInfo().isEmpty() || !(secure || thisComputer))
        return WebError(Err::InvalidArgument, "only https addresses (and http://127.0.0.1) are allowed");

    if (!QCoreApplication::instance())
        return WebError(Err::InvalidState, "no application object to run the request on");

    QNetworkRequest net(url);
    net.setAttribute(QNetworkRequest::RedirectPolicyAttribute, QNetworkRequest::ManualRedirectPolicy);
    bool hasContentType = false;
    for (const auto& [name, value] : request.headers) {
        if (name.empty() || HasLineBreak(name) || HasLineBreak(value))
            return WebError(Err::InvalidArgument, "a request header is not valid");
        const QByteArray header = Bytes(name);
        if (header.compare("content-type", Qt::CaseInsensitive) == 0)
            hasContentType = true;
        net.setRawHeader(header, Bytes(value));
    }
    // Qt warns about a POST / PUT that names no content type; the body of those is a form or nothing.
    if (!hasContentType && (method == "POST" || method == "PUT"))
        net.setRawHeader("Content-Type", "application/x-www-form-urlencoded");

    QNetworkAccessManager manager;
    const QByteArray body = Bytes(request.body);
    std::unique_ptr<QNetworkReply> reply;
    // post() / put() send "Content-Length: 0" for an empty body, which Google's POST-with-nothing
    // calls require; sendCustomRequest() does not.
    if (method == "POST")
        reply.reset(manager.post(net, body));
    else if (method == "PUT")
        reply.reset(manager.put(net, body));
    else if (body.isEmpty())
        reply.reset(method == "GET" ? manager.get(net) : manager.deleteResource(net));
    else
        reply.reset(manager.sendCustomRequest(net, Bytes(method), body));
    if (!reply)
        return WebError(Err::IoError, "the request could not be started");

    bool timedOut = false;
    QEventLoop loop;
    QTimer deadline;
    deadline.setSingleShot(true);
    QObject::connect(&deadline, &QTimer::timeout, &loop, [&] {
        timedOut = true;
        reply->abort();
        loop.quit();
    });
    QObject::connect(reply.get(), &QNetworkReply::finished, &loop, &QEventLoop::quit);
    deadline.start(request.timeoutMs > 0 ? request.timeoutMs : 15000);
    if (!reply->isFinished())
        loop.exec(QEventLoop::ExcludeUserInputEvents);
    deadline.stop();

    if (timedOut)
        return WebError(Err::Timeout, "the web service did not answer in time");

    const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
    const QNetworkReply::NetworkError failure = reply->error();
    // Qt numbers transport and proxy failures below 201 and what the server said from 201 up (a 400 or
    // 500 included). A connection that drops half way has a status AND a low number: not an answer.
    const bool answered =
        status > 0 && (failure == QNetworkReply::NoError || failure >= QNetworkReply::ContentAccessDenied);
    if (!answered)
        return WebError(Err::IoError, "no answer from the web service", static_cast<int>(failure));

    WebResponse response;
    response.status = status;
    for (const auto& [name, value] : reply->rawHeaderPairs())
        response.headers.emplace_back(Str(name.toLower()), Str(value));
    response.body = Str(reply->readAll());
    return response;
}

} // namespace bps::platform
