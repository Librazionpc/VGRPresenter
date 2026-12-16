#include "services/DrawnDialogs.h"

#include "platform/qt/QtDialogs.hpp"

#include <QDir>
#include <QEventLoop>
#include <QMetaMethod>
#include <QQmlComponent>
#include <QQmlEngine>
#include <QStandardPaths>
#include <QStringList>
#include <QUrl>
#include <QVariantList>

#include <memory>

namespace vgr {

namespace {

QString Q(std::string_view s) { return QString::fromUtf8(s.data(), static_cast<qsizetype>(s.size())); }

// "Images (*.png;*.jpg)" (the PAL's spelling) -> "Images (*.png *.jpg)" (Qt's), as QtDialogs does.
QStringList NameFilters(const std::vector<std::string>& filters) {
    QStringList out;
    for (const std::string& f : filters) {
        QString s = QString::fromStdString(f);
        const int open = s.indexOf(QLatin1Char('('));
        const int close = s.lastIndexOf(QLatin1Char(')'));
        if (open >= 0 && close > open) {
            QString patterns = s.mid(open + 1, close - open - 1);
            patterns.replace(QLatin1Char(';'), QLatin1Char(' ')).replace(QLatin1Char(','), QLatin1Char(' '));
            s = s.left(open) + QLatin1Char('(') + patterns.simplified() + QLatin1Char(')');
        }
        out << s;
    }
    return out;
}

QUrl StartFolder() {
    QString dir = QStandardPaths::writableLocation(QStandardPaths::DocumentsLocation);
    if (dir.isEmpty()) dir = QDir::homePath();
    return QUrl::fromLocalFile(dir);
}

bps::Error NotShown(const QString& why) {
    return bps::Error::Make(bps::Err::Unsupported, "Dialogs", "Qt's drawn dialog could not be shown: " + why.toStdString());
}

} // namespace

DrawnDialogs::DrawnDialogs(QQmlEngine* engine) : engine_(engine) {}

void DrawnDialogs::Install(QQmlEngine* engine) {
    static DrawnDialogs instance(engine);   // lives to the end of the process, past the engine
    bps::platform::QtDialogs::SetDrawnFallback(&instance);
}

bps::Result<DrawnDialogs::Answer> DrawnDialogs::Run(const QVariantMap& properties) {
    if (!engine_) return NotShown(QStringLiteral("the interface is gone"));
    QQmlComponent component(engine_, QStringLiteral("VGRPresenterUI"), QStringLiteral("DrawnDialogHost"));
    if (!component.isReady()) return NotShown(component.errorString());
    std::unique_ptr<QObject> host(component.createWithInitialProperties(properties));
    if (!host) return NotShown(component.errorString());

    const QMetaObject* meta = host->metaObject();
    const QMetaMethod finished = meta->method(meta->indexOfSignal("finished()"));
    const QMetaMethod quit = QEventLoop::staticMetaObject.method(QEventLoop::staticMetaObject.indexOfSlot("quit()"));
    QEventLoop loop;
    QObject::connect(host.get(), finished, &loop, quit);
    QMetaObject::invokeMethod(host.get(), "start");
    if (!host->property("done").toBool())
        loop.exec();

    Answer answer;
    answer.accepted = host->property("accepted").toBool();
    const QString picked = host->property("path").toString();
    answer.path = picked.isEmpty() ? QString() : QUrl(picked).toLocalFile();
    return answer;
}

bps::Result<std::optional<std::string>> DrawnDialogs::OpenFileDialog(std::string_view title,
                                                                     const std::vector<std::string>& filters) {
    auto r = Run({{QStringLiteral("kind"), QStringLiteral("open")},
                  {QStringLiteral("heading"), Q(title)},
                  {QStringLiteral("nameFilters"), NameFilters(filters)},
                  {QStringLiteral("startFolder"), StartFolder()}});
    if (!r.ok()) return r.error();
    if (!r.value().accepted || r.value().path.isEmpty()) return std::optional<std::string>{};
    return std::optional<std::string>{r.value().path.toStdString()};
}

bps::Result<std::optional<std::string>> DrawnDialogs::SaveFileDialog(std::string_view title,
                                                                     std::string_view defaultName) {
    const QUrl folder = StartFolder();
    QVariantMap props{{QStringLiteral("kind"), QStringLiteral("save")},
                      {QStringLiteral("heading"), Q(title)},
                      {QStringLiteral("startFolder"), folder}};
    if (!defaultName.empty())
        props.insert(QStringLiteral("suggestedFile"),
                     QUrl::fromLocalFile(QDir(folder.toLocalFile()).filePath(Q(defaultName))));
    auto r = Run(props);
    if (!r.ok()) return r.error();
    if (!r.value().accepted || r.value().path.isEmpty()) return std::optional<std::string>{};
    return std::optional<std::string>{r.value().path.toStdString()};
}

bps::Result<std::optional<std::string>> DrawnDialogs::SelectFolderDialog(std::string_view title) {
    auto r = Run({{QStringLiteral("kind"), QStringLiteral("folder")},
                  {QStringLiteral("heading"), Q(title)},
                  {QStringLiteral("startFolder"), StartFolder()}});
    if (!r.ok()) return r.error();
    if (!r.value().accepted || r.value().path.isEmpty()) return std::optional<std::string>{};
    return std::optional<std::string>{r.value().path.toStdString()};
}

bps::Result<void> DrawnDialogs::MessageDialog(std::string_view title, std::string_view message) {
    auto r = Run({{QStringLiteral("kind"), QStringLiteral("message")},
                  {QStringLiteral("heading"), Q(title)},
                  {QStringLiteral("text"), Q(message)}});
    if (!r.ok()) return r.error();
    return bps::Ok();
}

bps::Result<bool> DrawnDialogs::QuestionDialog(std::string_view title, std::string_view message) {
    auto r = Run({{QStringLiteral("kind"), QStringLiteral("question")},
                  {QStringLiteral("heading"), Q(title)},
                  {QStringLiteral("text"), Q(message)}});
    if (!r.ok()) return r.error();
    return r.value().accepted;
}

} // namespace vgr
