#pragma once

#include "modules/adaptive/Hardware.hpp"

#include <QObject>
#include <QString>
#include <QVariantMap>
#include <QtQml/qqmlregistration.h>

class QQmlEngine;
class QJSEngine;

// Tells the operator, while an output is being added or changed, whether this computer can carry it
// together with the outputs already switched on (modules/adaptive/OutputCapacity). It only advises.
class CapacityService : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON

    // Moves when the computer has been measured; bind it next to assess().
    Q_PROPERTY(int revision READ revision NOTIFY revisionChanged)

public:
    static CapacityService &instance();
    static CapacityService *create(QQmlEngine *engine, QJSEngine *jsEngine);

    int revision() const { return revision_; }

    // `kind`, `resolution`, `refresh` and `presetId` describe the output being added; `editingRow` is the
    // roster row it replaces (-1 = a new one). Answers { level: "fine" | "heavy" | "over", message }.
    Q_INVOKABLE QVariantMap assess(const QString &kind, const QString &resolution, const QString &refresh,
                                   const QString &presetId, int editingRow) const;

signals:
    void revisionChanged();

private:
    explicit CapacityService(QObject *parent = nullptr);

    bps::adaptive::HardwareInfo hardware_;
    int revision_ = 0;
};
