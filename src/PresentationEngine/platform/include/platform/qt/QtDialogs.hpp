#pragma once

#include "platform/IDialogs.hpp"

namespace bps::platform {

// File pickers and message boxes through Qt's platform theme — the same native dialogs Qt Quick's own
// FileDialog uses (the XDG desktop portal / GTK / KDE dialog on Linux, NSOpenPanel on macOS), reached
// WITHOUT Qt Widgets or any helper program.
//
// WHY. On Linux every picker used to shell out to `zenity` (or `kdialog`): a machine without one had no
// way to choose a file, and the app imports everything — media, shows, Bibles, styles — through those
// pickers. The theme's dialog helper needs nothing installed.
//
// WHEN THE SYSTEM HAS NO NATIVE DIALOG (a Linux desktop with no portal, GTK or KDE theme — rare, but a
// bare window manager is one): Qt's OWN drawn dialogs, from Qt Quick Dialogs, the same on every OS. They
// need the QML engine, which the UI layer owns, so the UI layer installs them here at start-up
// (SetDrawnFallback; qml/services/DrawnDialogs.cpp). Before that, or in a program with no QML engine (the
// unit tests), there is no fallback and the call reports Unsupported. The zenity / kdialog route Linux
// used to keep is gone: this replaces it on every OS, with nothing to install.
//
// Calls from any thread: the dialog is shown on the GUI thread (the caller waits).
class QtDialogs final : public IDialogs {
public:
    // Qt's drawn dialogs, used when the platform theme has no native one. `drawn` must outlive every
    // dialog call (main.cpp keeps it for the whole run); nullptr removes it. Called on the GUI thread.
    static void SetDrawnFallback(IDialogs* drawn);

    // True when the platform theme has native dialogs, or the drawn fallback is installed.
    bool Supported() const;

    Result<std::optional<std::string>> OpenFileDialog(std::string_view title,
                                                      const std::vector<std::string>& filters) override;
    Result<std::optional<std::string>> SaveFileDialog(std::string_view title,
                                                      std::string_view defaultName) override;
    Result<std::optional<std::string>> SelectFolderDialog(std::string_view title) override;
    Result<void> MessageDialog(std::string_view title, std::string_view message) override;
    Result<bool> QuestionDialog(std::string_view title, std::string_view message) override;
};

} // namespace bps::platform
