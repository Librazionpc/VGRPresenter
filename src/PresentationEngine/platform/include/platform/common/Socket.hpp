#pragma once

// ONE TCP SOCKET IMPLEMENTATION FOR EVERY OS (it replaced WindowsSocket and PosixSocket, the same BSD-socket
// code written twice). Winsock is the BSD socket API with a few different spellings — SOCKET instead of an
// int, closesocket(), WSAPoll(), WSAGetLastError() and a WSAStartup() before the first call — and Socket.cpp
// keeps those few differences in one small block.
//
// WHY NOT QTcpSocket. These sockets are used from engine threads that run no Qt event loop (blocking calls
// with timeouts); QTcpSocket is only reliable on a thread with one.

#include "platform/ISocket.hpp"

#ifdef _WIN32
#include <winsock2.h>   // first, before any <windows.h> a translation unit including this pulls in later
#endif

#include <cstdint>

namespace bps::platform {

class BsdSocket final : public ISocket {
public:
    using Handle = std::intptr_t;   // a SOCKET on Windows, a file descriptor elsewhere; -1 = none
    explicit BsdSocket(Handle h) : h_(h) {}
    ~BsdSocket() override { Close(); }

    Result<size_t> Send(std::string_view data) override;
    Result<size_t> Receive(void* buf, size_t maxBytes) override;
    Result<size_t> ReceiveTimeout(void* buf, size_t maxBytes, int timeoutMs) override;
    void Close() override;
    bool IsOpen() const noexcept override { return h_ != -1; }

private:
    Handle h_ = -1;
};

class BsdListener final : public ISocketListener {
public:
    explicit BsdListener(BsdSocket::Handle h) : h_(h) {}
    ~BsdListener() override { Close(); }

    Result<std::unique_ptr<ISocket>> Accept(int timeoutMs) override;
    void Close() override;
    bool IsOpen() const noexcept override { return h_ != -1; }
    uint16_t Port() const noexcept override;

private:
    BsdSocket::Handle h_ = -1;
};

class SocketFactory final : public ISocketFactory {
public:
    SocketFactory();    // Windows: takes a Winsock reference (WSAStartup)
    ~SocketFactory() override;   // ... and gives it back (WSACleanup with the last one)

    Result<std::unique_ptr<ISocket>> Connect(std::string host, uint16_t port) override;
    Result<std::unique_ptr<ISocketListener>> Listen(uint16_t port) override;
};

} // namespace bps::platform
