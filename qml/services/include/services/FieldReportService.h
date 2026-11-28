#pragma once

// FieldReportService — the app's own flight recorder, and the "problem report" an operator sends back from the field.
//
// WHY: the machines that show problems (a church laptop running for hours on a busy CPU) are not the machines the app is
// developed on, and the shipped app logs warnings only. So it records, always and cheaply, what a developer would have
// sampled by hand:
//   * every 30 s one row in logs/health.csv — this process's memory (private, working set, peak), handles, threads, CPU,
//     the machine's free memory and CPU, whether it was live and with how many outputs, how late the interface thread ran
//     (the worst 250 ms tick since the last row) and what happened in between (went live, off air);
//   * the patterns that mean trouble, as one plain "Health:" warning in engine.log when they happen: memory climbing while
//     live, a sudden jump, threads or handles piling up, the interface freezing, the machine low on memory or disk.
// Settings · General → "Export problem report" zips health.csv, engine.log, the crash records and a summary.md (what
// went wrong, worst numbers, the most frequent warnings, the outputs roster, the operator's own note) onto the Desktop.
//
// Costs: a 250 ms timer on the interface thread (a subtraction), and every 30 s a handful of counters read on the engine
// worker. The export itself runs on the worker too.

#include <QElapsedTimer>
#include <QHash>
#include <QObject>
#include <QString>
#include <QStringList>
#include <QTimer>
#include <QVariantList>
#include <QtQml/qqmlregistration.h>

#include <cstdint>
#include <deque>

class QQmlEngine;
class QJSEngine;

class FieldReportService : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON

    Q_PROPERTY(bool exporting READ exporting NOTIFY exportingChanged)
    Q_PROPERTY(QString lastExportPath READ lastExportPath NOTIFY exportFinished)
    // The "Health:" findings of this session, newest last ({ time, kind, text }) — what the export summary leads with.
    Q_PROPERTY(QVariantList findings READ findings NOTIFY findingsChanged)

public:
    static FieldReportService &instance();
    static FieldReportService *create(QQmlEngine *engine, QJSEngine *jsEngine);

    // Starts the recorder (idempotent). main() calls it once the engine is up.
    void start();

    bool exporting() const { return exporting_; }
    QString lastExportPath() const { return lastExportPath_; }
    QVariantList findings() const;

    // Writes VGR-problem-report-<date>-<time>.zip to the Desktop (off the interface thread); `note` is the operator's own
    // words about what went wrong. Answers with exportFinished.
    Q_INVOKABLE void exportReport(const QString &note);
    // Opens the folder holding the last export in the file manager.
    Q_INVOKABLE void showLastExport();
    // A moment worth having in the record ("went live", "picked John 3"): goes into the next health row.
    Q_INVOKABLE void markEvent(const QString &what);

    struct Row {
        qint64 epochMs = 0;
        double uptimeS = 0;
        double privateMb = 0, workingSetMb = 0, peakPrivateMb = 0;
        uint32_t handles = 0;
        uint64_t threads = 0;
        double cpuS = 0;            // this process, cumulative
        double cpuPct = -1;         // this process over the last interval, % of ONE core
        double systemCpuPct = -1;   // the whole machine
        double availRamMb = 0, totalRamMb = 0;
        double diskFreeGb = -1;
        bool live = false;
        int outputs = 0, ndiOutputs = 0;
        int lagMaxMs = 0;           // worst lateness of the 250 ms interface tick since the last row
        int freezes = 0;            // ticks that came more than a second late
        QString events;
        uint64_t sysTotal = 0, sysIdle = 0;   // raw machine CPU counters (systemCpuPct is their delta)
    };

signals:
    void exportingChanged();
    void exportFinished(bool ok, const QString &path, const QString &message);
    void findingsChanged();

private:
    explicit FieldReportService(QObject *parent = nullptr);

    void onLagTick();
    void onSampleTick();
    void takeRow(Row row);                      // interface thread: history, rules, then the write
    void checkRules(const Row &row);
    void addFinding(const QString &kind, const QString &text);
    static QString csvHeader();
    static QString csvLine(const Row &row);
    QString healthPath() const;

    bool started_ = false;
    QTimer lagTimer_;
    QTimer sampleTimer_;
    QElapsedTimer lagClock_;
    QElapsedTimer uptime_;
    int lagMaxMs_ = 0;
    int freezes_ = 0;
    QStringList pendingEvents_;
    bool lastLive_ = false;

    std::deque<Row> history_;                   // the last two hours (interface thread)
    double lastCpuS_ = -1;
    qint64 lastCpuAtMs_ = 0;
    uint64_t lastSysTotal_ = 0, lastSysIdle_ = 0;
    struct Finding { qint64 epochMs; QString kind; QString text; };
    std::deque<Finding> findings_;
    QHash<QString, qint64> lastFindingMs_;      // kind -> when it was last raised (rate limit)

    bool exporting_ = false;
    QString lastExportPath_;
};
