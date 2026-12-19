#pragma once

#include "core/common/Common.hpp"

#include <string>
#include <utility>
#include <vector>

namespace bps::platform {

// One HTTP request, for the engine's talks with web services (YouTube). The address, the headers and
// the body can carry sign-in tokens: nobody may log them.
struct WebRequest {
    std::string method = "GET";                                   // GET, POST, PUT, DELETE
    std::string url;
    std::vector<std::pair<std::string, std::string>> headers;
    std::string body;
    int timeoutMs = 15000;                                        // the whole exchange, not each read
};

struct WebResponse {
    int status = 0;
    std::vector<std::pair<std::string, std::string>> headers;   // names in lower case
    std::string body;
};

class IWebClient {
public:
    virtual ~IWebClient() = default;

    // Blocks (never call on the interface thread). Safe from several threads at once; each must be a
    // thread Qt owns (a QThread / bps::QtThread, see core/threading/QtThread.hpp).
    //
    // A 4xx / 5xx answer is a SUCCESSFUL Result carrying that status and body. So is a 3xx: redirects
    // are never followed, the caller reads Location itself. Err::Timeout / Err::IoError only when
    // there was no complete answer; Err::InvalidArgument for a request that was never sent (not
    // https, except http://127.0.0.1; an unknown method; a header with a line break).
    virtual Result<WebResponse> Send(const WebRequest& request) = 0;
};

} // namespace bps::platform
