#pragma once

#include <QString>
#include <QVariantMap>

#include "modules/presentation/PresentationTypes.hpp"

namespace services::preview {
bps::presentation::OutputStyleSpec outputStyleForPreview(const QString &styleId,
                                                         const QString &slideTag = QString());

// Map the engine's slide composition to the QML preview shape.
QVariantMap slideToVariantMap(const bps::presentation::Slide *slide,
                              const bps::presentation::OutputStyleSpec &style);

// Same, against the engine's active output style.
QVariantMap slideToVariantMap(const bps::presentation::Slide *slide);

// The slide with NO style applied: the copy each surface composes again with its own style. It keeps the
// slide's own blocks only - a slide with none stays without, so a style's template fills it from its words.
QVariantMap slideToRawVariantMap(const bps::presentation::Slide *slide);

void setSlideReadingFlow(QVariantMap &slide, bool enabled, const QString &flowText, qreal flowChar);
} // namespace services::preview