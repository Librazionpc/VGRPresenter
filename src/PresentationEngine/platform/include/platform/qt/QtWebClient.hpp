#pragma once

// WEB REQUESTS THROUGH QNetworkAccessManager — one implementation for every OS.
//
// Each Send() makes its own manager and runs its own event loop on the calling thread, so calls from
// several threads share nothing. That costs a fresh connection per request, which is fine for what
// uses it (a few calls when going live, a chat poll every several seconds). TLS certificates are
// always verified. Nothing about a request is ever logged.

#include "platform/IWebClient.hpp"

namespace bps::platform {

class QtWebClient final : public IWebClient {
public:
    Result<WebResponse> Send(const WebRequest& request) override;
};

} // namespace bps::platform
