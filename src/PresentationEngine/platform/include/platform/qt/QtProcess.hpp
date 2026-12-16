#pragma once

// CHILD PROCESSES THROUGH QProcess — one implementation for every OS (Qt 6.12 migration; it replaced
// WindowsProcess (CreateProcess) and PosixProcess (fork/exec)).
//
// THE THREADING RULE. A QProcess is a QObject: it may only be used on the thread it lives on, and its
// wait functions work without an event loop only there. The engine asks for processes from any of its
// threads, so every QProcess lives on ONE worker thread owned by this object (a bps::QtThread, never a
// std::thread — see QtThread.hpp) and every call is a job run there; the caller waits for its answer.
// A Wait() therefore holds the worker for as long as it waits: calls are served one at a time.
//
// Children are QProcess-owned: they are killed when this object is destroyed (the platform goes away
// at application exit), where the Win32 adapter used to leave them running.

#include "platform/IProcess.hpp"

#include <memory>
#include <string>
#include <vector>

namespace bps::platform {

class QtProcess final : public IProcess {
public:
    QtProcess();
    ~QtProcess() override;

    Result<int> Start(std::string_view command, std::vector<std::string> args = {}) override;
    Result<void> Wait(int pid, int timeoutMs = -1) override;
    Result<int> ExitCode(int pid) const override;
    Result<void> Kill(int pid) override;
    Result<void> Terminate(int pid) override;
    Result<bool> IsRunning(int pid) const override;
    int CurrentProcessId() const override;
    Result<int> Restart(int pid, std::string_view command,
                        std::vector<std::string> args = {}) override;
    Result<std::string> Environment(std::string_view variable) const override;
    Result<void> SetEnvironment(std::string_view variable, std::string_view value) override;

    struct Worker;

private:
    std::unique_ptr<Worker> worker_;
};

} // namespace bps::platform
