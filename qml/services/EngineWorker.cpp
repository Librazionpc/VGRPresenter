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
    static EngineWorker *s = nullptr;
    if (!s)
        s = new EngineWorker();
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
    if (!fn || shuttingDown_)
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
    shuttingDown_ = true;
    if (pool_) {
        pool_->clear();   // a job not started yet never starts
        if (!pool_->waitForDone(2000))
            qWarning("EngineWorker: pooled jobs still running after 2s — the teardown goes ahead");
    }
    if (!thread_)
        return;
    // DRAIN THE QUEUE FIRST: quit() ends the event loop, and every write still posted behind it (a reader
    // record's last save, a settings flush) would go with it. One no-op posted after them proves the queue is
    // empty — same thread, same FIFO — before the loop is told to stop. The semaphore is shared so a late
    // no-op can never touch a dead stack frame.
    {
        auto reached = std::make_shared<QSemaphore>();
        QMetaObject::invokeMethod(worker_, [reached] { reached->release(); }, Qt::QueuedConnection);
        if (!reached->tryAcquire(1, 2000))
            qWarning("EngineWorker: the queue did not drain within 2s — quitting anyway");
    }
    thread_->quit();
    if (!thread_->wait(2000)) {
        qWarning("EngineWorker: worker did not stop within 2s — leaving it detached");
        thread_->setParent(nullptr);
        worker_->setParent(nullptr);
        worker_ = nullptr;
        thread_ = nullptr;   // posts stop here (the engine is being torn down)
        return;
    }
    worker_ = nullptr;
    delete thread_;
    thread_ = nullptr;
}
} // namespace vgr