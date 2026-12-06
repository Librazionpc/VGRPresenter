#include "services/CapacityService.h"

#include "models/OutputListModel.h"
#include "models/PresetListModel.h"
#include "services/EngineWorker.h"

#include "modules/adaptive/AdaptiveRuntime.hpp"
#include "modules/adaptive/OutputCapacity.hpp"

#include <QJSEngine>
#include <QRegularExpression>

#include <cmath>
#include <vector>

namespace bad = bps::adaptive;

namespace {

// "1920 × 1080", "720p" or "4K"; anything else counts as 1080p.
void sizeOf(const QString &text, bad::OutputDemand &d)
{
    static const QRegularExpression pair(QStringLiteral("(\\d{3,5})\\s*[x×X]\\s*(\\d{3,5})"));
    if (const auto m = pair.match(text); m.hasMatch()) {
        d.width = m.captured(1).toInt();
        d.height = m.captured(2).toInt();
    } else if (text.contains(QLatin1String("720"))) {
        d.width = 1280;
        d.height = 720;
    } else if (text.contains(QLatin1String("4K"), Qt::CaseInsensitive)) {
        d.width = 3840;
        d.height = 2160;
    }
}

double rateOf(const QString &text)
{
    bool ok = false;
    const double fps = text.split(QLatin1Char(' ')).first().toDouble(&ok);
    return ok && fps > 0 ? fps : 30.0;
}

// What one output asks of the computer; false = nothing worth counting (the speakers, an unknown kind).
bool demandOf(const QString &kind, const QString &resolution, const QString &refresh, const QString &presetId,
              bad::OutputDemand &d)
{
    const QString k = kind.toUpper();
    if (k == QLatin1String("HDMI") || k == QLatin1String("SDI")) {
        d.work = bad::OutputWork::Screen;
    } else if (k == QLatin1String("NDI")) {
        d.work = bad::OutputWork::NetworkVideo;
    } else if (k == QLatin1String("REC") || k == QLatin1String("STREAM")) {
        d.work = k == QLatin1String("REC") ? bad::OutputWork::Recording : bad::OutputWork::Stream;
        // A recording or stream takes its size from its preset, not from the row.
        const QVariantMap preset = PresetListModel::lookup(presetId);
        const QVariantMap config = preset.value(QStringLiteral("config")).toMap();
        d.soundOnly = preset.value(QStringLiteral("kind")).toString() == QLatin1String("audio")
            || config.value(QStringLiteral("feed")).toString() == QLatin1String("audio");
        sizeOf(config.value(QStringLiteral("resolution")).toString(), d);
        d.fps = rateOf(config.value(QStringLiteral("frameRate")).toString());
        return true;
    } else {
        return false;
    }
    sizeOf(resolution, d);
    d.fps = rateOf(refresh);
    return true;
}

} // namespace

CapacityService::CapacityService(QObject *parent)
    : QObject(parent)
{
    vgr::EngineWorker::instance().runPooledOffThread([this] {
        const bad::HardwareInfo hw = bad::AdaptiveRuntime::Instance().Hardware();
        vgr::EngineWorker::onInterfaceThread(this, [this, hw] {
            hardware_ = hw;
            ++revision_;
            emit revisionChanged();
        });
    });
}

CapacityService &CapacityService::instance()
{
    static CapacityService inst;
    return inst;
}

CapacityService *CapacityService::create(QQmlEngine *engine, QJSEngine *jsEngine)
{
    Q_UNUSED(engine)
    Q_UNUSED(jsEngine)
    QJSEngine::setObjectOwnership(&instance(), QJSEngine::CppOwnership);
    return &instance();
}

QVariantMap CapacityService::assess(const QString &kind, const QString &resolution, const QString &refresh,
                                    const QString &presetId, int editingRow) const
{
    QVariantMap out{ { QStringLiteral("level"), QStringLiteral("fine") }, { QStringLiteral("message"), QString() } };
    bad::OutputDemand added;
    if (!demandOf(kind, resolution, refresh, presetId, added))
        return out;

    std::vector<bad::OutputDemand> all;
    if (auto *outputs = OutputListModel::instance()) {
        for (int r = 0; r < outputs->rowCount(); ++r) {
            const QModelIndex i = outputs->index(r);
            if (r == editingRow || !outputs->data(i, OutputListModel::EnabledRole).toBool())
                continue;
            bad::OutputDemand d;
            if (demandOf(outputs->data(i, OutputListModel::KindRole).toString(),
                         outputs->data(i, OutputListModel::ResRole).toString(),
                         outputs->data(i, OutputListModel::RefreshRole).toString(),
                         outputs->data(i, OutputListModel::PresetIdRole).toString(), d))
                all.push_back(d);
        }
    }
    all.push_back(added);

    const bad::CapacityEstimate e = bad::EstimateCapacity(hardware_, all);
    if (!e.known || e.level == bad::CapacityLevel::Fine)
        return out;

    const int percent = int(std::lround(e.Load() * 100.0));
    const QString what = e.MemoryIsTheLimit()
        ? tr("memory (%1 GB installed)").arg(std::lround(double(hardware_.totalRamBytes) / (1024.0 * 1024 * 1024)))
        : tr("processor (%1 cores)").arg(hardware_.coreCount);
    QString message = e.level == bad::CapacityLevel::Over
        ? tr("This is more than this computer is likely to manage. With everything running at once it would need "
             "about %1% of the %2 it can spare, so pictures may stutter and a recording or stream may drop during "
             "a service. Lower the resolution, switch another output off, or use sound only.").arg(percent).arg(what)
        : tr("This computer will be working hard with this output: about %1% of the %2 it can spare with "
             "everything running at once. Try a full run before a service.").arg(percent).arg(what);
    if (!e.videoOnGraphicsCard
        && (added.work == bad::OutputWork::Recording || added.work == bad::OutputWork::Stream) && !added.soundOnly)
        message += QLatin1Char(' ') + tr("Video is made by the processor on this computer.");
    message += QLatin1Char(' ') + tr("(This is an estimate.)");

    out[QStringLiteral("level")] = e.level == bad::CapacityLevel::Over ? QStringLiteral("over") : QStringLiteral("heavy");
    out[QStringLiteral("message")] = message;
    return out;
}
