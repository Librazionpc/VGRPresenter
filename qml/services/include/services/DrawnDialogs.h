#pragma once

#include "platform/IDialogs.hpp"

#include <QPointer>
#include <QVariantMap>

class QQmlEngine;

namespace vgr {

// QT'S OWN DRAWN DIALOGS (Qt Quick Dialogs, non-native) behind the PAL's IDialogs — the fallback
// bps::platform::QtDialogs uses when the system has no native file / folder / message dialog. The same on
// every OS, nothing to install; it replaced the zenity / kdialog route Linux had.
//
// It needs the QML engine, so it lives in the UI layer: main.cpp installs it (Install) as
// QtDialogs' fallback. Each call shows qml/components/DrawnDialogHost.qml in a window of its own and
// waits in a local event loop (the app keeps painting, as with a native modal dialog). GUI thread only —
// QtDialogs already calls it there.
class DrawnDialogs final : public bps::platform::IDialogs {
public:
    // Makes the one instance for the run and hands it to QtDialogs::SetDrawnFallback. main.cpp calls it once
    // the QML engine exists; the instance outlives the engine (it holds it by QPointer and answers
    // Unsupported once the engine is gone).
    static void Install(QQmlEngine* engine);

    explicit DrawnDialogs(QQmlEngine* engine);

    bps::Result<std::optional<std::string>> OpenFileDialog(std::string_view title,
                                                           const std::vector<std::string>& filters) override;
    bps::Result<std::optional<std::string>> SaveFileDialog(std::string_view title,
                                                           std::string_view defaultName) override;
    bps::Result<std::optional<std::string>> SelectFolderDialog(std::string_view title) override;
    bps::Result<void> MessageDialog(std::string_view title, std::string_view message) override;
    bps::Result<bool> QuestionDialog(std::string_view title, std::string_view message) override;

private:
    struct Answer {
        bool accepted = false;
        QString path;   // a local file path (already converted from the dialog's URL)
    };
    bps::Result<Answer> Run(const QVariantMap& properties);

    QPointer<QQmlEngine> engine_;
};

} // namespace vgr
