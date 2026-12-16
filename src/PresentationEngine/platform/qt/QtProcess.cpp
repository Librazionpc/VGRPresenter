#include "platform/qt/QtProcess.hpp"

#include "core/threading/QtThread.hpp"

#include <QByteArray>
#include <QCoreApplication>
#include <QProcess>
#include <QString>
#include <QStringList>

#include <condition_variable>
#include <deque>
#include <functional>
#include <future>
#include <map>
#include <mutex>

namespace bps::platform {

// The one thread every QProcess lives on, with a plain job queue (no Qt event loop: QProcess's
// waitFor* functions drive the process themselves on the thread that owns it).
struct QtProcess::Worker {
    std::mutex mutex;
    std::condition_variable wake;
    std::deque<std::function<void()>> jobs;   // guarded by mutex
    bool stopping = false;                    // guarded by mutex
    std::map<int, std::unique_ptr<QProcess>> children;   // pid -> child; touched only on the worker thread
    QtThread thread;   // declared last: it starts once everything above exists

    Worker() : thread([this] { Run(); }) {}

    ~Worker() {
        {
            std::lock_guard<std::mutex> lock(mutex);
            stopping = true;
        }
        wake.notify_all();
        thread.join();
    }

    void Run() {
        for (;;) {
            std::function<void()> job;
            {
                std::unique_lock<std::mutex> lock(mutex);
                wake.wait(lock, [this] { return stopping || !jobs.empty(); });
                if (jobs.empty())
                    break;   // stopping, and nothing left to answer
                job = std::move(jobs.front());
                jobs.pop_front();
            }
            job();
        }
        children.clear();   // QObjects die on the thread they live on (a running child is killed)
    }

    // Runs `fn` on the worker and returns its answer. The caller waits, so the task can live on its stack.
    template <class R>
    R Call(std::function<R()> fn) {
        std::packaged_task<R()> task(std::move(fn));
        std::future<R> answer = task.get_future();
        {
            std::lock_guard<std::mutex> lock(mutex);
            jobs.emplace_back([&task] { task(); });
        }
        wake.notify_one();
        return answer.get();
    }

    QProcess* Find(int pid) {
        const auto it = children.find(pid);
        return it == children.end() ? nullptr : it->second.get();
    }
};

namespace {
Error UnknownPid(int pid) {
    return Error::Make(Err::NotFound, "Process", "pid " + std::to_string(pid) + " is not a child of this engine");
}
} // namespace

QtProcess::QtProcess() : worker_(std::make_unique<Worker>()) {}

QtProcess::~QtProcess() = default;

Result<int> QtProcess::Start(std::string_view command, std::vector<std::string> args) {
    const QString program = QString::fromUtf8(command.data(), static_cast<qsizetype>(command.size()));
    QStringList arguments;
    for (const std::string& a : args)
        arguments << QString::fromStdString(a);   // QProcess quotes each argument itself
    Worker* w = worker_.get();
    return w->Call<Result<int>>([w, &program, &arguments]() -> Result<int> {
        auto child = std::make_unique<QProcess>();
        // Nobody reads a child's output: send it nowhere instead of buffering it in this process.
        child->setStandardInputFile(QProcess::nullDevice());
        child->setStandardOutputFile(QProcess::nullDevice());
        child->setStandardErrorFile(QProcess::nullDevice());
        child->start(program, arguments);
        if (!child->waitForStarted(10000))
            return Error::Make(Err::IoError, "Process",
                               "starting '" + program.toStdString() + "' failed: " + child->errorString().toStdString());
        const int pid = static_cast<int>(child->processId());
        w->children[pid] = std::move(child);
        return pid;
    });
}

Result<void> QtProcess::Wait(int pid, int timeoutMs) {
    Worker* w = worker_.get();
    return w->Call<Result<void>>([w, pid, timeoutMs]() -> Result<void> {
        QProcess* child = w->Find(pid);
        if (!child)
            return UnknownPid(pid);
        if (child->state() == QProcess::NotRunning)
            return Ok();
        // waitForFinished is also false for a child that had ALREADY finished: the state says which.
        if (!child->waitForFinished(timeoutMs < 0 ? -1 : timeoutMs) && child->state() != QProcess::NotRunning)
            return Error::Make(Err::Timeout, "Process", "wait for pid " + std::to_string(pid) + " timed out");
        return Ok();
    });
}

Result<int> QtProcess::ExitCode(int pid) const {
    Worker* w = worker_.get();
    return w->Call<Result<int>>([w, pid]() -> Result<int> {
        QProcess* child = w->Find(pid);
        if (!child)
            return UnknownPid(pid);
        if (child->state() != QProcess::NotRunning)
            (void)child->waitForFinished(0);   // reap a child that ended since the last look
        if (child->state() != QProcess::NotRunning)
            return -1;
        return child->exitCode();
    });
}

Result<void> QtProcess::Kill(int pid) {
    Worker* w = worker_.get();
    return w->Call<Result<void>>([w, pid]() -> Result<void> {
        QProcess* child = w->Find(pid);
        if (!child)
            return UnknownPid(pid);
        child->kill();   // TerminateProcess / SIGKILL
        return Ok();
    });
}

Result<void> QtProcess::Terminate(int pid) {
    Worker* w = worker_.get();
    return w->Call<Result<void>>([w, pid]() -> Result<void> {
        QProcess* child = w->Find(pid);
        if (!child)
            return UnknownPid(pid);
        child->terminate();   // WM_CLOSE to its windows / SIGTERM (a console program on Windows ignores it: see Restart)
        return Ok();
    });
}

Result<bool> QtProcess::IsRunning(int pid) const {
    Worker* w = worker_.get();
    return w->Call<Result<bool>>([w, pid]() -> Result<bool> {
        QProcess* child = w->Find(pid);
        if (!child)
            return false;
        if (child->state() != QProcess::NotRunning)
            (void)child->waitForFinished(0);
        return child->state() != QProcess::NotRunning;
    });
}

int QtProcess::CurrentProcessId() const {
    return static_cast<int>(QCoreApplication::applicationPid());
}

Result<int> QtProcess::Restart(int pid, std::string_view command, std::vector<std::string> args) {
    const auto alive = IsRunning(pid);
    if (alive.ok() && alive.value()) {
        // Ask first; what does not stop within 5 s (a console program on Windows never sees the polite
        // request) is killed, so the old child is always gone before the new one starts.
        (void)Terminate(pid);
        if (!Wait(pid, 5000).ok()) {
            (void)Kill(pid);
            (void)Wait(pid, 5000);
        }
    }
    return Start(command, std::move(args));
}

Result<std::string> QtProcess::Environment(std::string_view variable) const {
    const QByteArray name(variable.data(), static_cast<qsizetype>(variable.size()));
    if (!qEnvironmentVariableIsSet(name.constData()))
        return Error::Make(Err::NotFound, "Process", "environment variable not set: " + std::string(variable));
    return qEnvironmentVariable(name.constData()).toStdString();
}

Result<void> QtProcess::SetEnvironment(std::string_view variable, std::string_view value) {
    const QByteArray name(variable.data(), static_cast<qsizetype>(variable.size()));
    const QByteArray text(value.data(), static_cast<qsizetype>(value.size()));
    if (!qputenv(name.constData(), text))
        return Error::Make(Err::IoError, "Process", "setting environment variable '" + std::string(variable) + "' failed");
    return Ok();
}

} // namespace bps::platform
