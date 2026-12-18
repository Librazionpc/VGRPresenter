#pragma once

#include "core/threading/JobTicket.hpp"

#include <QMetaObject>
#include <QObject>

#include <atomic>
#include <functional>
#include <mutex>
#include <utility>

class QThread;
class QThreadPool;

namespace vgr {
class EngineWorker : public QObject
{
    Q_OBJECT
public:
    // The single worker for the whole QML-facing layer (see ORDER MATTERS).
    static EngineWorker &instance();

    // Run `fn` on the worker thread. Never on the caller's thread; never
    // inline. `fn` must capture by value.
    void runOffThread(std::function<void()> fn);

    void runOffThreadCancellable(const bps::JobTicketPtr &ticket, std::function<void()> fn);

    // Short jobs that may run SIDE BY SIDE — a search, a chapter read, a pick's slides, a small write. They used to
    // start a brand-new thread per call (one per keystroke while typing) that nothing waited for at quit, so a scan
    // still running could read an engine shutdown() had already let go. A small pool of reused threads instead,
    // drained by shutdown() before the engines are torn down. `fn` must capture by value.
    void runPooledOffThread(std::function<void()> fn);

    template <typename F>
    static void onInterfaceThread(QObject *host, F &&fn)
    {
        QMetaObject::invokeMethod(host, std::forward<F>(fn), Qt::QueuedConnection);
    }

    // Bounded stop, called from main.cpp's aboutToQuit BEFORE the engines are
    // torn down (a queued engine call must not land in a dead engine).
    void shutdown();

private:
    explicit EngineWorker(QObject *parent = nullptr);
    ~EngineWorker() override;

    std::mutex threadMutex_;         // thread_ and worker_: runOffThread is called from any thread
    QThread *thread_ = nullptr;      // created lazily on the first runOffThread
    QThreadPool *pool_ = nullptr;   // runPooledOffThread's threads (made in the constructor)
    QObject *worker_ = nullptr;      // lives on thread_
    std::atomic<bool> shuttingDown_{false};   // set by shutdown(): no new hand-offs
};
} // namespace vgr