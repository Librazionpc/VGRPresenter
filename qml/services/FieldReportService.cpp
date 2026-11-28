#include "services/FieldReportService.h"

#include "models/OutputListModel.h"
#include "modules/import/Archive.hpp"
#include "platform/PlatformAccessor.hpp"
#include "services/DataRoot.h"
#include "services/EngineWorker.h"
#include "services/LiveOutputService.h"
#include "services/SettingsService.h"

#include <QDateTime>
#include <QDesktopServices>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJSEngine>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QQmlEngine>
#include <QRegularExpression>
#include <QStandardPaths>
#include <QTextStream>
#include <QUrl>

#include <algorithm>
#include <cmath>
#include <map>
#include <string>
#include <vector>

namespace {
constexpr int kLagTickMs = 250;
constexpr int kSampleMs = 30000;
constexpr size_t kHistoryRows = 2 * 3600 * 1000 / kSampleMs;   // two hours
constexpr qint64 kHealthRotateBytes = 4 * 1024 * 1024;
constexpr size_t kFindingsKept = 200;

// The rules' thresholds. Chosen against what a healthy run measures (see AGENTS.md, the soak section): live with four
// outputs sits near 1.5 GB and stays there; going live is a ~500 MB step that is NOT a leak, so a jump in the same
// interval as "live on" is recorded as the go-live cost instead of a warning.
constexpr int kClimbWindowRows = 30 * 60 * 1000 / kSampleMs;   // half an hour
constexpr double kClimbMb = 200.0;
constexpr double kJumpMb = 250.0;
constexpr int kThreadClimb = 40;
constexpr int kHandleClimb = 1500;
constexpr int kFreezeMs = 2000;

QString logsDir()
{
    return QDir::current().absoluteFilePath(QStringLiteral("logs"));   // beside engine.log (Logger's FileSink)
}

QString mb(double v) { return QString::number(v, 'f', 0) + QStringLiteral(" MB"); }

QString stamp(qint64 epochMs)
{
    return QDateTime::fromMSecsSinceEpoch(epochMs).toString(QStringLiteral("yyyy-MM-dd HH:mm:ss"));
}

QByteArray readFileCapped(const QString &path, qint64 cap)
{
    QFile f(path);
    if (!f.open(QIODevice::ReadOnly))
        return {};
    if (f.size() > cap)
        f.seek(f.size() - cap);   // the end is what matters: the newest lines
    return f.readAll();
}

// "engine.log" lines look like: 11:25:02.837 [WARN][Core][Thread-13][RenderEngine] text
// A message's SHAPE (digits and quoted names folded) groups the thousand "lag 1234 ms" lines into one row.
QString messageShape(const QString &line)
{
    static const QRegularExpression head(QStringLiteral("^\\S+ \\[(WARN|ERROR|FATAL)\\](\\[[^\\]]*\\])*\\s*"));
    static const QRegularExpression digits(QStringLiteral("\\d+(\\.\\d+)?"));
    static const QRegularExpression quoted(QStringLiteral("'[^']*'"));
    static const QRegularExpression hex(QStringLiteral("0x[0-9a-fA-F]+"));
    const auto m = head.match(line);
    QString body = m.hasMatch() ? line.mid(m.capturedEnd()) : line;
    body.replace(hex, QStringLiteral("0x…"));
    body.replace(quoted, QStringLiteral("'…'"));
    body.replace(digits, QStringLiteral("#"));
    return (m.hasMatch() ? m.captured(1) + QStringLiteral(" ") : QString()) + body.left(160);
}
} // namespace

FieldReportService &FieldReportService::instance()
{
    static FieldReportService s;
    return s;
}

FieldReportService *FieldReportService::create(QQmlEngine *engine, QJSEngine *jsEngine)
{
    Q_UNUSED(engine)
    Q_UNUSED(jsEngine)
    QJSEngine::setObjectOwnership(&instance(), QJSEngine::CppOwnership);
    return &instance();
}

FieldReportService::FieldReportService(QObject *parent) : QObject(parent)
{
    lagTimer_.setInterval(kLagTickMs);
    lagTimer_.setTimerType(Qt::PreciseTimer);
    connect(&lagTimer_, &QTimer::timeout, this, &FieldReportService::onLagTick);
    sampleTimer_.setInterval(kSampleMs);
    connect(&sampleTimer_, &QTimer::timeout, this, &FieldReportService::onSampleTick);
}

void FieldReportService::start()
{
    if (started_)
        return;
    started_ = true;
    uptime_.start();
    lagClock_.start();
    lagTimer_.start();
    sampleTimer_.start();
    connect(&LiveOutputService::instance(), &LiveOutputService::liveChanged, this, [this] {
        const bool live = LiveOutputService::instance().live();
        if (live != lastLive_)
            pendingEvents_.append(live ? QStringLiteral("live on") : QStringLiteral("live off"));
        lastLive_ = live;
    });
    // The file is prepared on the worker: a rename and a header are disk work.
    const QString path = healthPath();
    vgr::EngineWorker::instance().runOffThread([path] {
        QDir().mkpath(QFileInfo(path).absolutePath());
        QFileInfo info(path);
        if (info.exists() && info.size() > kHealthRotateBytes) {
            QFile::remove(path + QStringLiteral(".0"));
            QFile::rename(path, path + QStringLiteral(".0"));
        }
        QFile f(path);
        const bool fresh = !f.exists() || f.size() == 0;
        if (f.open(QIODevice::Append | QIODevice::Text)) {
            QTextStream out(&f);
            if (fresh)
                out << csvHeader() << '\n';
            out << "# session start " << QDateTime::currentDateTime().toString(Qt::ISODate) << '\n';
        }
    });
    markEvent(QStringLiteral("app start"));

    // Self-test: VGR_FIELDREPORT_EXPORT_AT=<seconds> exports a report that long after start (the soak uses it to prove
    // the export works on a live, loaded app).
    if (qEnvironmentVariableIsSet("VGR_SELFTEST") && qEnvironmentVariableIsSet("VGR_FIELDREPORT_EXPORT_AT")) {
        const int secs = qEnvironmentVariableIntValue("VGR_FIELDREPORT_EXPORT_AT");
        QTimer::singleShot(std::max(1, secs) * 1000, this, [this] {
            connect(this, &FieldReportService::exportFinished, this,
                    [](bool ok, const QString &path, const QString &message) {
                        qInfo("[SELFTEST-FIELDREPORT] ok=%d path=%s message=%s", ok ? 1 : 0, qUtf8Printable(path),
                              qUtf8Printable(message));
                    }, Qt::SingleShotConnection);
            exportReport(QStringLiteral("self-test export"));
        });
    }
}

QString FieldReportService::healthPath() const
{
    return logsDir() + QStringLiteral("/health.csv");
}

void FieldReportService::markEvent(const QString &what)
{
    if (!what.trimmed().isEmpty())
        pendingEvents_.append(what.simplified().replace(QLatin1Char(','), QLatin1Char(';')));
}

void FieldReportService::onLagTick()
{
    // How late this tick came is how long the interface thread was busy with something else.
    const qint64 elapsed = lagClock_.restart();
    const int late = static_cast<int>(std::max<qint64>(0, elapsed - kLagTickMs));
    lagMaxMs_ = std::max(lagMaxMs_, late);
    if (late >= 1000)
        ++freezes_;
}

void FieldReportService::onSampleTick()
{
    Row row;
    row.epochMs = QDateTime::currentMSecsSinceEpoch();
    row.uptimeS = uptime_.elapsed() / 1000.0;
    row.lagMaxMs = lagMaxMs_;
    row.freezes = freezes_;
    lagMaxMs_ = 0;
    freezes_ = 0;
    row.live = LiveOutputService::instance().live();
    if (const auto *outputs = OutputListModel::instance()) {
        for (int i = 0; i < outputs->rowCount(); ++i) {
            const QVariantMap o = outputs->getOutput(i);
            if (!o.value(QStringLiteral("isEnabled")).toBool())
                continue;
            ++row.outputs;
            if (o.value(QStringLiteral("kind")).toString() == QLatin1String("NDI"))
                ++row.ndiOutputs;
        }
    }
    row.events = pendingEvents_.join(QLatin1Char(';'));
    pendingEvents_.clear();
    // The counters themselves are read on the worker (Sample() walks the network table and the thread list).
    vgr::EngineWorker::instance().runOffThread([this, row]() mutable {
        if (bps::platform::PlatformAccessor::Installed()) {
            auto &platform = bps::platform::PlatformAccessor::Get();
            const bps::platform::ProcessUsage p = platform.SampleProcess();
            row.privateMb = p.privateBytes / 1048576.0;
            row.workingSetMb = p.workingSetBytes / 1048576.0;
            row.peakPrivateMb = p.peakPrivateBytes / 1048576.0;
            row.handles = p.handleCount;
            row.cpuS = p.cpuSeconds;
            const bps::platform::Snapshot s = platform.Sample();
            row.threads = s.threadCount;
            row.availRamMb = s.availableRamBytes / 1048576.0;
            row.totalRamMb = s.totalRamBytes / 1048576.0;
            row.diskFreeGb = s.diskTotalBytes > 0 ? s.diskFreeBytes / 1073741824.0 : -1.0;
            row.sysTotal = s.cpuTotalJiffies;
            row.sysIdle = s.cpuIdleJiffies;
        }
        vgr::EngineWorker::onInterfaceThread(this, [this, row]() mutable { takeRow(std::move(row)); });
    });
}

void FieldReportService::takeRow(Row row)
{
    if (lastCpuS_ >= 0.0 && row.epochMs > lastCpuAtMs_)
        row.cpuPct = 100.0 * (row.cpuS - lastCpuS_) / ((row.epochMs - lastCpuAtMs_) / 1000.0);
    lastCpuS_ = row.cpuS;
    lastCpuAtMs_ = row.epochMs;
    if (lastSysTotal_ > 0 && row.sysTotal > lastSysTotal_) {
        const double total = static_cast<double>(row.sysTotal - lastSysTotal_);
        const double idle = static_cast<double>(row.sysIdle - lastSysIdle_);
        row.systemCpuPct = std::clamp(100.0 * (1.0 - idle / total), 0.0, 100.0);
    }
    lastSysTotal_ = row.sysTotal;
    lastSysIdle_ = row.sysIdle;

    checkRules(row);
    history_.push_back(row);
    while (history_.size() > kHistoryRows)
        history_.pop_front();

    const QString line = csvLine(row);
    const QString path = healthPath();
    vgr::EngineWorker::instance().runOffThread([path, line] {
        QFile f(path);
        if (f.open(QIODevice::Append | QIODevice::Text)) {
            QTextStream out(&f);
            out << line << '\n';
        }
    });
}

void FieldReportService::addFinding(const QString &kind, const QString &text)
{
    const qint64 now = QDateTime::currentMSecsSinceEpoch();
    findings_.push_back({now, kind, text});
    while (findings_.size() > kFindingsKept)
        findings_.pop_front();
    // A warning, so the shipped app's log keeps it; never a toast (raw warnings are not shown to the operator).
    qWarning("Health: %s", qUtf8Printable(text));
    emit findingsChanged();
}

void FieldReportService::checkRules(const Row &row)
{
    const qint64 now = row.epochMs;
    const auto due = [this, now](const QString &kind, qint64 everyMs) {
        const auto it = lastFindingMs_.constFind(kind);
        if (it != lastFindingMs_.constEnd() && now - it.value() < everyMs)
            return false;
        lastFindingMs_.insert(kind, now);
        return true;
    };
    const Row *prev = history_.empty() ? nullptr : &history_.back();

    // ---- a step: explained by going live, or not ----
    if (prev && row.privateMb - prev->privateMb > kJumpMb) {
        const double step = row.privateMb - prev->privateMb;
        if (row.events.contains(QStringLiteral("live on"))) {
            findings_.push_back({now, QStringLiteral("golive"),
                                 QStringLiteral("going live took %1 (now %2, %3 output(s), %4 NDI)")
                                     .arg(mb(step), mb(row.privateMb)).arg(row.outputs).arg(row.ndiOutputs)});
            emit findingsChanged();
        } else if (due(QStringLiteral("memory-jump"), 60 * 1000)) {
            addFinding(QStringLiteral("memory-jump"),
                       QStringLiteral("memory jumped by %1 in 30 s (now %2)%3")
                           .arg(mb(step), mb(row.privateMb),
                                row.events.isEmpty() ? QString() : QStringLiteral(" — around: ") + row.events));
        }
    }

    // ---- a climb: the last half hour, live all along, ending at its highest ----
    if (history_.size() >= static_cast<size_t>(kClimbWindowRows)) {
        const auto first = history_.end() - kClimbWindowRows;
        bool liveThroughout = row.live;
        double startMb = first->privateMb;
        double maxMb = row.privateMb;
        uint64_t minThreads = row.threads;
        uint32_t minHandles = row.handles;
        for (auto it = first; it != history_.end(); ++it) {
            liveThroughout = liveThroughout && it->live && !it->events.contains(QStringLiteral("live on"));
            maxMb = std::max(maxMb, it->privateMb);
            minThreads = std::min(minThreads, it->threads);
            minHandles = std::min(minHandles, it->handles);
        }
        const double growth = row.privateMb - startMb;
        if (liveThroughout && growth > kClimbMb && row.privateMb >= maxMb - 30.0
            && due(QStringLiteral("memory-climb"), 30 * 60 * 1000))
            addFinding(QStringLiteral("memory-climb"),
                       QStringLiteral("memory has grown by %1 over the last 30 minutes while live (now %2) — "
                                      "something is being kept that should be let go")
                           .arg(mb(growth), mb(row.privateMb)));
        if (row.threads > minThreads + kThreadClimb && due(QStringLiteral("threads-climb"), 30 * 60 * 1000))
            addFinding(QStringLiteral("threads-climb"),
                       QStringLiteral("threads rose from %1 to %2 in 30 minutes").arg(minThreads).arg(row.threads));
        if (row.handles > minHandles + kHandleClimb && due(QStringLiteral("handles-climb"), 30 * 60 * 1000))
            addFinding(QStringLiteral("handles-climb"),
                       QStringLiteral("handles rose from %1 to %2 in 30 minutes").arg(minHandles).arg(row.handles));
    }

    if (row.lagMaxMs >= kFreezeMs && due(QStringLiteral("freeze"), 2 * 60 * 1000))
        addFinding(QStringLiteral("freeze"),
                   QStringLiteral("the interface stopped responding for about %1 s%2")
                       .arg(row.lagMaxMs / 1000.0, 0, 'f', 1)
                       .arg(row.live ? QStringLiteral(" while live") : QString()));
    if (row.totalRamMb > 0 && (row.availRamMb < 700.0 || row.availRamMb < row.totalRamMb * 0.08)
        && due(QStringLiteral("low-ram"), 15 * 60 * 1000))
        addFinding(QStringLiteral("low-ram"),
                   QStringLiteral("the computer is low on memory: %1 free of %2 (this app uses %3)")
                       .arg(mb(row.availRamMb), mb(row.totalRamMb), mb(row.privateMb)));
    if (row.diskFreeGb >= 0.0 && row.diskFreeGb < 2.0 && due(QStringLiteral("low-disk"), 60 * 60 * 1000))
        addFinding(QStringLiteral("low-disk"),
                   QStringLiteral("the system drive has only %1 GB free").arg(row.diskFreeGb, 0, 'f', 1));
}

QVariantList FieldReportService::findings() const
{
    QVariantList out;
    for (const Finding &f : findings_)
        out.append(QVariantMap{{QStringLiteral("time"), stamp(f.epochMs)},
                               {QStringLiteral("kind"), f.kind},
                               {QStringLiteral("text"), f.text}});
    return out;
}

QString FieldReportService::csvHeader()
{
    return QStringLiteral("time,uptime_s,private_mb,workingset_mb,peak_private_mb,handles,threads,cpu_pct,system_cpu_pct,"
                          "avail_ram_mb,total_ram_mb,disk_free_gb,live,outputs,ndi_outputs,lag_max_ms,freezes,events");
}

QString FieldReportService::csvLine(const Row &r)
{
    return QStringList{
        stamp(r.epochMs),
        QString::number(r.uptimeS, 'f', 0),
        QString::number(r.privateMb, 'f', 1),
        QString::number(r.workingSetMb, 'f', 1),
        QString::number(r.peakPrivateMb, 'f', 1),
        QString::number(r.handles),
        QString::number(r.threads),
        QString::number(r.cpuPct, 'f', 1),
        QString::number(r.systemCpuPct, 'f', 1),
        QString::number(r.availRamMb, 'f', 0),
        QString::number(r.totalRamMb, 'f', 0),
        QString::number(r.diskFreeGb, 'f', 1),
        r.live ? QStringLiteral("1") : QStringLiteral("0"),
        QString::number(r.outputs),
        QString::number(r.ndiOutputs),
        QString::number(r.lagMaxMs),
        QString::number(r.freezes),
        r.events,
    }.join(QLatin1Char(','));
}

// ---------------------------------------------------------------------------
// The export
// ---------------------------------------------------------------------------
void FieldReportService::exportReport(const QString &note)
{
    if (exporting_)
        return;
    exporting_ = true;
    emit exportingChanged();

    // What only the interface thread knows, copied for the worker.
    struct Facts {
        QString note, version;
        double uptimeS = 0;
        bool live = false;
        std::vector<Row> history;
        std::vector<Finding> findings;
    };
    Facts facts;
    facts.note = note.trimmed();
    facts.version = SettingsService::instance().appVersion();
    facts.uptimeS = uptime_.isValid() ? uptime_.elapsed() / 1000.0 : 0.0;
    facts.live = LiveOutputService::instance().live();
    facts.history.assign(history_.begin(), history_.end());
    facts.findings.assign(findings_.begin(), findings_.end());

    vgr::EngineWorker::instance().runPooledOffThread([this, facts = std::move(facts)] {
        std::vector<bps::import::ArchiveEntry> files;
        const auto add = [&files](const QString &name, const QByteArray &data) {
            if (!data.isEmpty())
                files.push_back({name.toStdString(), data.toStdString()});
        };
        const QDir logs(logsDir());
        // The record and the log (newest backups first, capped: a report must stay small enough to send).
        add(QStringLiteral("health.csv"), readFileCapped(logs.filePath(QStringLiteral("health.csv")), 8 << 20));
        add(QStringLiteral("health.csv.0"), readFileCapped(logs.filePath(QStringLiteral("health.csv.0")), 8 << 20));
        QStringList engineLogs = logs.entryList({QStringLiteral("engine.log*")}, QDir::Files, QDir::Time);
        qint64 logBudget = 64ll << 20;
        QStringList engineLogText;   // for the summary's scan
        for (const QString &name : engineLogs) {
            if (logBudget <= 0)
                break;
            const QByteArray data = readFileCapped(logs.filePath(name), std::min<qint64>(logBudget, 24ll << 20));
            logBudget -= data.size();
            add(QStringLiteral("logs/") + name, data);
            engineLogText.append(QString::fromUtf8(data));
        }
        // Crash and hang records: every text record, and the newest two dumps when they are a sendable size.
        const QDir crashes(dataroot::appDataRoot() + QStringLiteral("/crashes"));
        for (const QString &name : crashes.entryList({QStringLiteral("*.log")}, QDir::Files, QDir::Time))
            add(QStringLiteral("crashes/") + name, readFileCapped(crashes.filePath(name), 4 << 20));
        int dumps = 0;
        for (const QFileInfo &dump : crashes.entryInfoList({QStringLiteral("*.dmp")}, QDir::Files, QDir::Time)) {
            if (dumps >= 2)
                break;
            if (dump.size() > (64ll << 20))
                continue;
            add(QStringLiteral("crashes/") + dump.fileName(), readFileCapped(dump.filePath(), 64ll << 20));
            ++dumps;
        }
        // The outputs as configured (names, kinds, sizes, rates) — NOT the presets: a stream preset holds its key.
        {
            QFile kernel(dataroot::appDataRoot() + QStringLiteral("/enginedata/kernel.json"));
            if (kernel.open(QIODevice::ReadOnly)) {
                const QJsonObject root = QJsonDocument::fromJson(kernel.readAll()).object();
                const QJsonValue roster =
                    root.value(QStringLiteral("collections")).toObject().value(QStringLiteral("outputs"))
                        .toObject().value(QStringLiteral("roster"));
                if (roster.isArray())
                    add(QStringLiteral("outputs.json"), QJsonDocument(roster.toArray()).toJson(QJsonDocument::Indented));
            }
        }

        // ---- summary.md: what a reader needs first ----
        QString md;
        QTextStream s(&md);
        const QDateTime now = QDateTime::currentDateTime();
        s << "# VGRPresenter problem report\n\n";
        s << "- Exported: " << now.toString(QStringLiteral("yyyy-MM-dd HH:mm:ss")) << "\n";
        s << "- App version: " << facts.version << "\n";
        s << "- Running for: " << QString::number(facts.uptimeS / 60.0, 'f', 0) << " min"
          << (facts.live ? " (live at the time of export)" : "") << "\n";
        if (bps::platform::PlatformAccessor::Installed()) {
            auto &platform = bps::platform::PlatformAccessor::Get();
            const bps::platform::SystemInfo info = platform.Info();
            s << "- Computer: " << QString::fromStdString(info.osName) << ' ' << QString::fromStdString(info.osVersion)
              << " (build " << QString::fromStdString(info.buildNumber) << ", " << QString::fromStdString(info.arch)
              << "), " << info.coreCount << " logical CPUs, " << mb(info.totalRamBytes / 1048576.0) << " RAM, "
              << platform.Threading().AvailableCpus() << " CPUs usable by the app\n";
        }
        s << "\n## What the operator said\n\n" << (facts.note.isEmpty() ? QStringLiteral("(nothing)") : facts.note) << "\n";

        s << "\n## What the app noticed this session\n\n";
        if (facts.findings.empty())
            s << "Nothing: no memory climb or jump, no freeze over " << kFreezeMs / 1000 << " s, enough memory and disk.\n";
        for (const Finding &f : facts.findings)
            s << "- " << stamp(f.epochMs) << " **" << f.kind << "** " << f.text << "\n";

        if (!facts.history.empty()) {
            const Row &last = facts.history.back();
            double peak = 0, peakLag = 0;
            uint64_t peakThreads = 0;
            uint32_t peakHandles = 0;
            int freezes = 0;
            for (const Row &r : facts.history) {
                peak = std::max(peak, r.privateMb);
                peakLag = std::max<double>(peakLag, r.lagMaxMs);
                peakThreads = std::max(peakThreads, r.threads);
                peakHandles = std::max(peakHandles, r.handles);
                freezes += r.freezes;
            }
            s << "\n## Numbers (the last " << QString::number(facts.history.size() * kSampleMs / 60000.0, 'f', 0)
              << " min, from health.csv)\n\n";
            s << "| | now | worst |\n|---|---|---|\n";
            s << "| memory (private) | " << mb(last.privateMb) << " | " << mb(peak) << " |\n";
            s << "| threads | " << last.threads << " | " << peakThreads << " |\n";
            s << "| handles | " << last.handles << " | " << peakHandles << " |\n";
            s << "| interface late by | " << last.lagMaxMs << " ms | " << peakLag << " ms (" << freezes
              << " tick(s) over 1 s) |\n";
            s << "| free memory on the computer | " << mb(last.availRamMb) << " of " << mb(last.totalRamMb) << " | |\n";
        }

        // Earlier sessions' findings are in the log too (this session's list starts empty at every launch).
        QStringList healthLines;
        std::map<QString, int> shapes;
        int stalls = 0, hangs = 0, shortRate = 0;
        for (const QString &text : engineLogText) {
            for (const QStringView line : QStringView(text).split(QLatin1Char('\n'))) {
                if (line.contains(u"Health: "))
                    healthLines.append(line.toString());
                if (line.contains(u"GuiStall:"))
                    ++stalls;
                if (line.contains(u"HangWatchdog"))
                    ++hangs;
                if (line.contains(u"short of"))
                    ++shortRate;
                if (line.contains(u"[WARN]") || line.contains(u"[ERROR]") || line.contains(u"[FATAL]"))
                    ++shapes[messageShape(line.toString())];
            }
        }
        s << "\n## From the engine log\n\n";
        s << "- interface stall samples (GuiStall): " << stalls << ", hang watchdog lines: " << hangs
          << ", NDI outputs short of their rate: " << shortRate << "\n";
        if (!healthLines.isEmpty()) {
            s << "\n### Health findings in the log (all sessions it covers)\n\n";
            for (const QString &l : healthLines.mid(std::max<qsizetype>(0, healthLines.size() - 40)))
                s << "    " << l.trimmed() << "\n";
        }
        std::vector<std::pair<int, QString>> top;
        for (const auto &[shape, n] : shapes)
            top.emplace_back(n, shape);
        std::sort(top.begin(), top.end(), [](const auto &a, const auto &b) { return a.first > b.first; });
        if (!top.empty()) {
            s << "\n### Most frequent warnings and errors\n\n| count | message (numbers folded to #) |\n|---|---|\n";
            for (size_t i = 0; i < top.size() && i < 25; ++i)
                s << "| " << top[i].first << " | " << QString(top[i].second).replace(QLatin1Char('|'), QLatin1Char('/'))
                  << " |\n";
        }
        s << "\n## Files\n\nhealth.csv (one row every 30 s: memory, threads, CPU, live, how late the interface ran), "
             "logs/ (engine log), crashes/ (crash and hang records), outputs.json (the outputs as configured).\n";
        s.flush();
        files.insert(files.begin(), {"summary.md", md.toStdString()});

        // ---- write it where the operator will find it ----
        QString folder = QStandardPaths::writableLocation(QStandardPaths::DesktopLocation);
        if (folder.isEmpty() || !QDir(folder).exists())
            folder = QStandardPaths::writableLocation(QStandardPaths::DocumentsLocation);
        if (folder.isEmpty() || !QDir(folder).exists())
            folder = logsDir();
        const QString path = QDir(folder).filePath(
            QStringLiteral("VGR-problem-report-%1.zip").arg(now.toString(QStringLiteral("yyyyMMdd-HHmm"))));
        bool ok = false;
        QString message;
        const QDate d = now.date();
        const QTime t = now.time();
        const uint32_t dosDateTime =
            (static_cast<uint32_t>(((std::max(1980, d.year()) - 1980) << 9) | (d.month() << 5) | d.day()) << 16)
            | static_cast<uint32_t>((t.hour() << 11) | (t.minute() << 5) | (t.second() / 2));
        const auto zip = bps::import::WriteZip(files, dosDateTime);
        if (!zip.ok()) {
            message = QString::fromStdString(zip.error().message);
        } else {
            QFile out(path);
            if (out.open(QIODevice::WriteOnly)) {
                const std::string &bytes = zip.value();
                ok = out.write(bytes.data(), static_cast<qint64>(bytes.size())) == static_cast<qint64>(bytes.size());
                out.close();
                message = ok ? QStringLiteral("Saved %1 (%2 MB)").arg(QFileInfo(path).fileName())
                                   .arg(bytes.size() / 1048576.0, 0, 'f', 1)
                             : out.errorString();
            } else {
                message = out.errorString();
            }
        }
        qInfo("FieldReport: export %s — %s", ok ? "saved" : "failed", qUtf8Printable(ok ? path : message));
        vgr::EngineWorker::onInterfaceThread(this, [this, ok, path, message] {
            exporting_ = false;
            if (ok)
                lastExportPath_ = path;
            emit exportingChanged();
            emit exportFinished(ok, ok ? path : QString(), message);
        });
    });
}

void FieldReportService::showLastExport()
{
    if (lastExportPath_.isEmpty())
        return;
    QDesktopServices::openUrl(QUrl::fromLocalFile(QFileInfo(lastExportPath_).absolutePath()));
}
