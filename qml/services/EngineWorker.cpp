#include "services/EngineWorker.h"

#include <QDebug>
#include <QSemaphore>
#include <QThread>
#include <QThreadPool>

#include <algorithm>
#include <memory>

namespace vgr {
EngineWorker &EngineWorker::instance()
{
    // Made in the initialiser, which C++ runs once even when two threads arrive together. Never deleted.
    static EngineWorker *s = new EngineWorker();
    return *s;
}

EngineWorker::EngineWorker(QObject *parent) : QObject(parent)
{
    pool_ = new QThreadPool(this);
    // A few at once is plenty (they mostly queue on one engine lock); idle threads go after 30 s.
    pool_->setMaxThreadCount(std::clamp(QThread::idealThreadCount() - 1, 2, 4));
    pool_->setExpiryTimeout(30000);
}

void EngineWorker::runPooledOffThread(std::function<void()> fn)
{
    if (!fn || shuttingDown_)
        return;   // nothing new after shutdown(): the engines are going away
    pool_->start(std::move(fn));
}

EngineWorker::~EngineWorker()
{
    shutdown();
}

void EngineWorker::runOffThread(std::function<void()> fn)
{
    if (!fn)
        return;
    // Held for the start AND the post (neither waits): two first callers make one thread, and shutdown() cannot
    // take worker_ away between the check and the post.
    std::lock_guard<std::mutex> lock(threadMutex_);
    if (shuttingDown_)
        return;   // nothing runs after shutdown(): the engines are going away
    if (!thread_) {
        // One worker for the whole layer, started on the first hand-off.
        thread_ = new QThread;
        thread_->setObjectName(QStringLiteral("engine-work"));
        worker_ = new QObject();   // context only; lives on thread_
        worker_->moveToThread(thread_);
        connect(thread_, &QThread::finished, worker_, &QObject::deleteLater);
        thread_->start();
    }
    QMetaObject::invokeMethod(worker_, [fn = std::move(fn)] { fn(); }, Qt::QueuedConnection);
}

void EngineWorker::runOffThreadCancellable(const bps::JobTicketPtr &ticket, std::function<void()> fn)
{
    if (!ticket || !fn)
        return;   // no ticket = no way to take it back: the caller wanted runOffThread
    if (ticket->Cancelled())
        return;   // already abandoned while it was being posted
    runOffThread([ticket, fn = std::move(fn)]() {
        if (!ticket->Begin())
            return;
        fn();
    });
}

void EngineWorker::shutdown()
{
    QThread *thread = nullptr;
    QObject *worker = nullptr;
    {
        // After this no hand-off is accepted, so every one that was is ahead of the drain below. The waits
        // themselves run without the lock: a job still running may call runOffThread.
        std::lock_guard<std::mutex> lock(threadMutex_);
        shuttingDown_ = true;
        thread = std::exchange(thread_, nullptr);
        worker = std::exchange(worker_, nullptr);
    }
    if (pool_) {
        pool_->clear();   // a job not started yet never starts
        if (!pool_->waitForDone(2000))
            qWarning("EngineWorker: pooled jobs still running after 2s — the teardown goes ahead");
    }
    if (!thread)
        return;
    // DRAIN THE QUEUE FIRST: quit() ends the event loop, and every write still posted behind it (a reader
    // record's last save, a settings flush) would go with it. One no-op posted after them proves the queue is
    // empty — same thread, same FIFO — before the loop is told to stop. The semaphore is shared so a late
    // no-op can never touch a dead stack frame.
    {
        auto reached = std::make_shared<QSemaphore>();
        QMetaObject::invokeMethod(worker, [reached] { reached->release(); }, Qt::QueuedConnection);
        if (!reached->tryAcquire(1, 2000))
            qWarning("EngineWorker: the queue did not drain within 2s — quitting anyway");
    }
    thread->quit();
    if (!thread->wait(2000)) {
        qWarning("EngineWorker: worker did not stop within 2s — leaving it detached");
        return;
    }
    delete thread;
}
} // namespace vgr