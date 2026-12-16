#include "services/ImportService.h"
#include "services/DataRoot.h"

#include "modules/import/ImportEngine.hpp"
#include "modules/presentation/PresentationDocument.hpp"
#include "services/DesignLibraryService.h"
#include "platform/PlatformAccessor.hpp"
#include "platform/sensors/SensorsPolicy.hpp"
#include "services/EngineBridge.h"
#include "services/EngineWorker.h"
#include "services/EventBus.h"
#include "services/MediaLibraryService.h"
#include "services/SearchService.h"
#include "services/ShowConverter.h"
#include "services/ShowService.h"
#include "services/SlideBuilder.h"
#include "services/QmlStrings.h"

#include <QClipboard>
#include <QDateTime>
#include <QMimeData>
#include <QDir>
#include <QFile>
#include <QGuiApplication>
#include <QImage>
#include <QJsonDocument>
#include <QJsonObject>
#include <QStandardPaths>
#include <QFileInfo>
#include <QThread>
#include <QJSEngine>
#include <QMetaObject>
#include <QQmlEngine>
#include <QThreadPool>
#include <QUrl>

namespace bi = bps::import;

namespace {

constexpr const char *kSongTemplate = "tpl-default";
const SlideBuilder::Profile kSongProfile{ "song", "song.template", kSongTemplate };

// A path from the file dialog: a file:// url or a plain path.
QString localPath(const QString &file)
{
    const QUrl url(file);
    return url.isLocalFile() ? url.toLocalFile() : file;
}

// A folder name for the imported media: the source folder, made safe for a path.
QString safeFolderName(QString name)
{
    static const QString invalid = QStringLiteral("/\\:*?\"<>|");
    for (QChar &c : name)
        if (invalid.contains(c) || c.unicode() < 0x20)
            c = QLatin1Char('-');
    while (!name.isEmpty() && (name.back() == QLatin1Char(' ') || name.back() == QLatin1Char('.')))
        name.chop(1);
    return name;
}

void pointImportedMediaAtCopy(bi::ImportedShow &show, const QString &source, const QString &target)
{
    const QByteArray sourceBytes = source.toUtf8();
    const QString targetPath = QDir::toNativeSeparators(target);
    for (bi::ImportedSection &section : show.sections) {
        for (bi::ImportedSlide &slide : section.slides) {
            for (bps::presentation::ContentBlock &block : slide.blocks) {
                QJsonDocument doc = QJsonDocument::fromJson(QByteArray::fromStdString(block.metaJson));
                if (!doc.isObject()) continue;
                QJsonObject meta = doc.object();
                if (meta.value(QStringLiteral("src")).toString().toUtf8() != sourceBytes)
                    continue;
                meta.insert(QStringLiteral("src"), targetPath);
                block.metaJson = QJsonDocument(meta).toJson(QJsonDocument::Compact).toStdString();
            }
        }
    }
}

QVariantMap failure(const QString &why)
{
    return { { QStringLiteral("ok"), false }, { QStringLiteral("error"), why }, { QStringLiteral("shows"), 0 }, { QStringLiteral("bibles"), 0 },
             { QStringLiteral("files"), 0 }, { QStringLiteral("warnings"), QStringList() }, { QStringLiteral("firstShow"), QString() } };
}

// ---- NEVER THE LIBRARY ROOT ------------------------------------------------------------------------
// An import files its shows into a CATEGORY: the folder the batch was picked from, else the folder the show
// itself came from, else a category named after the format. It used to fall through to "" — the library root —
// and a show written there is indistinguishable from one the user made without a category: that is what filled
// "Unlabeled" with hundreds of songs that already lived in a category (a root problem, not a duplicate one).
QString importCategory(const QString &batchFolder, const QString &showFolder, const QString &formatName)
{
    const QString candidates[] = { batchFolder, showFolder, safeFolderName(formatName),
                                   QStringLiteral("Imported") };
    for (const QString &candidate : candidates) {
        const QString name = candidate.trimmed();
        if (!name.isEmpty() && name != QLatin1String(".") && name != QLatin1String(".."))
            return name;
    }
    return QStringLiteral("Imported");
}

QString saveImportedShow(const bi::ImportedShow &imported, bool applyTemplate, const QString &libraryFolder, QString *why, bool *skippedSame = nullptr)
{
    bi::ShowBuildOptions options;
    if (applyTemplate) {
        const QVariantMap design = TemplateLibraryService::instance().design(SlideBuilder::templateId(kSongProfile));
        for (const QVariant &b : design.value(QStringLiteral("blocks")).toList())
            options.templateBlocks.push_back(ShowConverter::blockFromVariant(b.toMap()));
        if (const QString bg = design.value(QStringLiteral("background")).toString(); !bg.isEmpty())
            options.background = bg.toStdString();
    }

    bps::presentation::Presentation show = bi::ShowFromImported(imported, options);
    // A category, never the root — the callers resolve it, this is the last guard (see importCategory).
    const QString folder = !libraryFolder.isEmpty() ? libraryFolder : QStringLiteral("Imported");
    // THE SAME SONG AGAIN IS NOT A NEW SHOW. Importing a file twice (or a folder that overlaps an earlier import)
    // used to write "Name (2).vgr", "Name (3).vgr"... — 1,400+ songs listed several times in a real library. A show
    // already in this folder with the same name and the same words is the one to keep; the copy is not written.
    if (const QString same = ShowService::instance().findSameLibraryShow(folder, show); !same.isEmpty()) {
        if (skippedSame) *skippedSame = true;
        return same;
    }
    // A different song that happens to share a name is "Name (2)", "Name (3)"... in the list as well as on disk.
    show.name = ShowService::instance().numberedLibraryShowName(folder, qstr(show.name)).toStdString();
    const QString path = ShowService::instance().newLibraryShowPath(folder, qstr(show.name));
    if (path.isEmpty()) {
        if (why) *why = QObject::tr("the shows library is not ready");
        return {};
    }
    bps::presentation::PresentationDocument doc;
    doc.New(show.name);
    doc.Replace(std::move(show));
    if (auto saved = doc.Save(path.toStdString()); !saved.ok()) {
        if (why) *why = qstr(saved.error().message);
        return {};
    }
    return path;
}

// Saves what the engine imported and builds the answer + the toast.
QVariantMap finish(const bi::ImportResult &result, const QString &formatName, bool applyTemplate, const QString &libraryFolder = QString())
{
    QStringList warnings;
    for (const std::string &w : result.warnings)
        warnings.append(qstr(w));

    int saved = 0;
    int skipped = 0;   // shows already in the library with the same words: kept as they are, not copied again
    QString firstPath;
    for (const bi::ImportedShow &show : result.shows) {
        QString why;
        bool same = false;
        const QString path = saveImportedShow(show, applyTemplate,
                                              importCategory(libraryFolder, qstr(show.category), formatName),
                                              &why, &same);
        if (path.isEmpty()) {
            warnings.append(QObject::tr("%1: %2").arg(qstr(show.name), why));
            continue;
        }
        if (firstPath.isEmpty())
            firstPath = path;
        if (same) {
            ++skipped;
            continue;
        }
        ++saved;
        emit ImportService::instance().showSaved(saved);   // Qt 6: signals are public; the sweep reports progress as it goes
    }
    const int bibles = static_cast<int>(result.bibles.size());
    if (saved > 0)
        ShowService::instance().refreshLibrary();
    if (bibles > 0)
        SearchService::instance().refreshBibles();

    QString summary;
    if (saved > 0 && bibles > 0) summary = QObject::tr("Imported %n show(s) and %1 Bible(s).", "", saved).arg(bibles);
    else if (saved > 0) summary = QObject::tr("Imported %n show(s) from %1.", "", saved).arg(formatName);
    else if (bibles > 0) summary = QObject::tr("Installed %n Bible(s).", "", bibles);
    else if (skipped > 0) summary = QObject::tr("Nothing new: every show from %1 is already in your library.").arg(formatName);
    else summary = QObject::tr("Nothing could be imported from %1.").arg(formatName);
    if (skipped > 0 && (saved > 0 || bibles > 0))
        summary += QLatin1Char(' ') + QObject::tr("%n show(s) already in your library were not added again.", "", skipped);
    if (!warnings.isEmpty())
        summary += QLatin1Char(' ') + QObject::tr("%n file(s) had a problem: %1", "", static_cast<int>(warnings.size())).arg(warnings.first());
    EngineBridge::write((saved > 0 || bibles > 0 || skipped > 0) && warnings.isEmpty() ? QStringLiteral("info") : QStringLiteral("warning"), QStringLiteral("Import"),
                        summary + (warnings.isEmpty() ? QString() : QStringLiteral(" [") + warnings.join(QStringLiteral("; ")) + QLatin1Char(']')));
    EventBus::instance().notify(summary, (saved > 0 || bibles > 0 || skipped > 0) ? (warnings.isEmpty() ? QStringLiteral("success") : QStringLiteral("warning")) : QStringLiteral("error"),
                                QObject::tr("Import"), QStringLiteral("import.done"));

    return { { QStringLiteral("ok"), saved > 0 || bibles > 0 || skipped > 0 }, { QStringLiteral("error"), QString() }, { QStringLiteral("shows"), saved },
             { QStringLiteral("bibles"), bibles }, { QStringLiteral("files"), static_cast<int>(result.files) },
             { QStringLiteral("warnings"), warnings }, { QStringLiteral("firstShow"), firstPath } };
}

QString saveClipboardImage(const bps::platform::ClipboardImage &image, QString *folder)
{
    const QString base = dataroot::appDataRoot();
    if (base.isEmpty())
        return {};
    const QString dir = base + QStringLiteral("/media/clipboard");
    if (!QDir().mkpath(dir))
        return {};
    // One file per pickup, named for when it was taken — pasting three
    // screenshots in a row must not overwrite the first two.
    const QString stamp = QDateTime::currentDateTime().toString(QStringLiteral("yyyyMMdd-HHmmss-zzz"));
    const QString path = dir + QStringLiteral("/screenshot-") + stamp + QStringLiteral(".png");
    // The PAL hands back tightly packed RGBA8, which QImage wraps IN PLACE (no
    // conversion, no copy) — the buffer outlives the save below.
    const QImage picture(image.rgba.data(), image.width, image.height,
                         image.width * 4, QImage::Format_RGBA8888);
    if (picture.isNull() || !picture.save(path, "PNG"))
        return {};
    if (folder)
        *folder = dir;
    return path;
}
} // namespace

ImportService &ImportService::instance()
{
    static ImportService s;
    return s;
}

ImportService *ImportService::create(QQmlEngine *engine, QJSEngine *jsEngine)
{
    Q_UNUSED(engine)
    Q_UNUSED(jsEngine)
    QJSEngine::setObjectOwnership(&instance(), QJSEngine::CppOwnership);
    return &instance();
}

ImportService::ImportService(QObject *parent) : QObject(parent) {}

void ImportService::setProgress(qreal fraction, const QString &status)
{
    m_progress = fraction;
    m_status = status;
    emit progressChanged();
}

QVariantList ImportService::formats() const
{
    QVariantList out;
    for (const bi::ImportFormat &f : bi::ImportFormats()) {
        QStringList extensions;
        QStringList patterns;
        for (const std::string &e : f.extensions) {
            extensions.append(qstr(e));
            patterns.append(QStringLiteral("*.") + qstr(e));
        }
        // A format with no extension (OpenSong's files have none) opens any file.
        const QString filter = patterns.isEmpty() ? QStringLiteral("All files (*)") : QStringLiteral("%1 (%2)").arg(qstr(f.name), patterns.join(QLatin1Char(' ')));
        out.append(QVariantMap{
            { QStringLiteral("id"), qstr(f.id) }, { QStringLiteral("name"), qstr(f.name) }, { QStringLiteral("description"), qstr(f.description) },
            { QStringLiteral("extensions"), extensions }, { QStringLiteral("kind"), QString::fromLatin1(bi::ToString(f.kind)) },
            { QStringLiteral("available"), f.available }, { QStringLiteral("section"), qstr(f.section) }, { QStringLiteral("primary"), f.primary },
            { QStringLiteral("tutorial"), qstr(f.tutorial) }, { QStringLiteral("icon"), qstr(f.icon) }, { QStringLiteral("filter"), filter },
        });
    }
    return out;
}

QVariantMap ImportService::importFiles(const QString &formatId, const QStringList &files)
{
    if (m_busy)
        return failure(tr("An import is already running."));
    if (!EngineBridge::instance().booted())
        return failure(tr("The engine is not running yet."));
    const bi::ImportFormat *format = bi::FindImportFormat(formatId.toStdString());
    if (!format)
        return failure(tr("There is no import format '%1'.").arg(formatId));

    // File reading stays on the caller's thread (fast, local); the parse +
    // save sweep below moves to a worker so the window keeps breathing.
    std::vector<bi::ImportFile> input;
    QStringList unreadable;
    for (const QString &raw : files) {
        const QString path = localPath(raw);
        QFile file(path);
        if (!file.open(QIODevice::ReadOnly)) {
            unreadable.append(QFileInfo(path).fileName());
            continue;
        }
        bi::ImportFile f;
        const QFileInfo info(path);
        f.name = info.completeBaseName().toStdString();
        f.extension = info.suffix().toLower().toStdString();
        f.path = path.toStdString();
        const QByteArray bytes = file.readAll();
        f.content.assign(bytes.constData(), static_cast<size_t>(bytes.size()));
        input.push_back(std::move(f));
    }
    if (input.empty())
        return failure(tr("None of the files could be opened."));

    const bool isFreeShow = formatId == QLatin1String("freeshow") || formatId == QLatin1String("freeshow_project");
    QString libraryFolder;
    if (isFreeShow) {
        libraryFolder = QFileInfo(localPath(files.first())).dir().dirName();
        if (libraryFolder.isEmpty() || libraryFolder == ".")
            libraryFolder = QStringLiteral("FreeShow");
    }

    m_busy = true;
    emit busyChanged();
    setProgress(0.0, tr("Reading %n file(s)…", "", static_cast<int>(input.size())));

    const QString formatName = qstr(format->name);
    QThreadPool::globalInstance()->start([this, formatId, formatName, libraryFolder, isFreeShow,
                                          input = std::move(input), unreadable = std::move(unreadable), total = files.size()]() mutable {
        EngineBridge::write(QStringLiteral("info"), QStringLiteral("Import"),
                            QStringLiteral("Reading %1 file(s) as %2").arg(input.size()).arg(formatName));
        auto result = bi::ImportFiles(formatId.toStdString(), input);
        if (!result.ok()) {
            const QString why = qstr(result.error().message);
            QMetaObject::invokeMethod(this, [this, why]() mutable {
                m_busy = false;
                emit busyChanged();
                setProgress(0.0, QString());
                EventBus::instance().notify(why, QStringLiteral("error"), tr("Import"), QStringLiteral("import.failed"));
                emit finished(failure(why));
            }, Qt::QueuedConnection);
            return;
        }
        for (const QString &name : unreadable)
            result.value().warnings.push_back(name.toStdString() + ": could not be opened");
        result.value().files = total;

        const int showCount = static_cast<int>(result.value().shows.size());
        int saved = 0;     // attempts while the loop runs (the progress bar), then what was really added
        int written = 0;
        int skipped = 0;
        QStringList warnings;
        for (const std::string &w : result.value().warnings)
            warnings.append(qstr(w));
        QString firstPath;
        if (isFreeShow && showCount > 0)
            ShowService::instance().clearLibraryCategoryNoPublish(libraryFolder);

        // ---- the artwork the documents reference ----------------------------
        const QString mediaRoot = dataroot::appDataRoot() + QStringLiteral("/media/imported");
        QStringList mediaFolders;
        int mediaCopied = 0;
        for (bi::ImportedShow &show : result.value().shows) {
            if (show.mediaRefs.empty()) continue;
            QString folder = safeFolderName(!libraryFolder.isEmpty() ? libraryFolder : qstr(show.sourceFolder));
            if (folder.isEmpty()) folder = safeFolderName(formatName);
            const QString dir = mediaRoot + QLatin1Char('/') + folder;
            if (!QDir().mkpath(dir)) continue;
            for (const std::string &ref : show.mediaRefs) {
                const QString source = qstr(ref);
                const QString target = dir + QLatin1Char('/') + QFileInfo(source).fileName();
                if (!QFileInfo::exists(target)) {
                    if (!QFile::copy(source, target)) continue;
                    ++mediaCopied;
                }
                pointImportedMediaAtCopy(show, source, target);
                if (!mediaFolders.contains(dir)) mediaFolders.append(dir);
            }
        }
        for (const bi::ImportedShow &show : result.value().shows) {
            QString why;
            const QString folder = importCategory(libraryFolder, qstr(show.sourceFolder), formatName);
            bool same = false;
            const QString path = saveImportedShow(show, /*applyTemplate=*/false, folder, &why, &same);
            ++saved;   // progress counts attempts, so the bar always reaches the end
            QMetaObject::invokeMethod(this, [this, saved, showCount]() {
                if (showCount > 0)
                    setProgress(static_cast<qreal>(saved) / showCount, tr("Importing %1 of %2").arg(saved).arg(showCount));
            }, Qt::QueuedConnection);
            if (path.isEmpty()) {
                warnings.append(QObject::tr("%1: %2").arg(qstr(show.name), why));
                continue;
            }
            if (firstPath.isEmpty())
                firstPath = path;
            if (same) {
                ++skipped;   // already in the library with the same words: not written again
                continue;
            }
            ++written;
        }
        saved = written;   // from here on `saved` is what was really added
        const int bibles = static_cast<int>(result.value().bibles.size());

        QMetaObject::invokeMethod(this, [this, warnings = std::move(warnings), firstPath, saved, skipped, bibles,
                                         files = total, formatName, libraryFolder,
                                         mediaFolders = std::move(mediaFolders), mediaCopied]() mutable {
            // GUI thread: republish the library once and tell the user.
            if (saved > 0)
                ShowService::instance().refreshLibrary();
            if (bibles > 0)
                SearchService::instance().refreshBibles();   // the new Bible lands in the published list (see the sync path above)
            // The artwork's folders join the media library (a folder already in it
            // answers false; the rescan picks the new files up either way).
            for (const QString &dir : mediaFolders) {
                MediaLibraryService::instance().addFolderPath(dir);
                MediaLibraryService::instance().rescan(dir);
            }

            QString summary;
            if (saved > 0 && bibles > 0) summary = QObject::tr("Imported %n show(s) and %1 Bible(s).", "", saved).arg(bibles);
            else if (saved > 0) summary = QObject::tr("Imported %n show(s) from %1.", "", saved).arg(formatName);
            else if (bibles > 0) summary = QObject::tr("Installed %n Bible(s).", "", bibles);
            else if (skipped > 0) summary = QObject::tr("Nothing new: every show from %1 is already in your library.").arg(formatName);
            else summary = QObject::tr("Nothing could be imported from %1.").arg(formatName);
            if (skipped > 0 && (saved > 0 || bibles > 0))
                summary += QLatin1Char(' ') + QObject::tr("%n show(s) already in your library were not added again.", "", skipped);
            if (mediaCopied > 0)
                summary += QLatin1Char(' ') + QObject::tr("Brought in %n media file(s).", "", mediaCopied);
            if (!warnings.isEmpty())
                summary += QLatin1Char(' ') + QObject::tr("%n file(s) had a problem: %1", "", static_cast<int>(warnings.size())).arg(warnings.first());
            EngineBridge::write((saved > 0 || bibles > 0 || skipped > 0) && warnings.isEmpty() ? QStringLiteral("info") : QStringLiteral("warning"), QStringLiteral("Import"),
                                summary + (warnings.isEmpty() ? QString() : QStringLiteral(" [") + warnings.join(QStringLiteral("; ")) + QLatin1Char(']')));
            EventBus::instance().notify(summary, (saved > 0 || bibles > 0 || skipped > 0) ? (warnings.isEmpty() ? QStringLiteral("success") : QStringLiteral("warning")) : QStringLiteral("error"),
                                        QObject::tr("Import"), QStringLiteral("import.done"));

            QVariantMap answer = { { QStringLiteral("ok"), saved > 0 || bibles > 0 || skipped > 0 },{ QStringLiteral("error"), QString() }, { QStringLiteral("shows"), saved },
                                   { QStringLiteral("bibles"), bibles }, { QStringLiteral("files"), files },
                                   { QStringLiteral("media"), mediaCopied },
                                   { QStringLiteral("warnings"), warnings }, { QStringLiteral("firstShow"), firstPath } };
            m_busy = false;
            emit busyChanged();
            setProgress(1.0, QString());
            emit imported(answer.value(QStringLiteral("shows")).toInt(), answer.value(QStringLiteral("bibles")).toInt());
            emit finished(answer);
        }, Qt::QueuedConnection);
    });
    return { { QStringLiteral("ok"), true }, { QStringLiteral("started"), true } };
}

QVariantMap ImportService::importText(const QString &text, const QString &name, const QString &category)
{
    if (!EngineBridge::instance().booted())
        return failure(tr("The engine is not running yet."));
    bi::ImportResult result;
    result.files = 1;
    bi::ImportedShow show = bi::ShowFromClipboardText(text.toStdString());
    if (show.sections.empty())
        return failure(tr("There is no text to import."));
    if (!name.trimmed().isEmpty())
        show.name = name.trimmed().toStdString();
    if (!category.trimmed().isEmpty())
        show.category = category.trimmed().toStdString();
    result.shows.push_back(std::move(show));
    // Fresh-typed/pasted content (Quick Lyrics, "Paste from clipboard") — the
    // configured song template gives it a real layout, nothing to preserve.
    QVariantMap answer = finish(result, tr("the clipboard"), /*applyTemplate=*/true, QStringLiteral("Imported"));
    emit imported(answer.value(QStringLiteral("shows")).toInt(), 0);
    return answer;
}

struct ImportService::ClipboardPick {
    enum class Kind { Text, Image, ImagesOff, NoImageSupport, Empty } kind = Kind::Empty;
    QString text;         // Kind::Text
    QString imagePath;    // Kind::Image: the saved screenshot
    QString imageFolder;  // ... and the folder it landed in
};

void ImportService::importClipboard()
{
    vgr::EngineWorker::instance().runPooledOffThread([this] {
        ClipboardPick pick;
        if (bps::platform::PlatformAccessor::Installed()) {
            auto &clipboard = bps::platform::PlatformAccessor::Get().Clipboard();
            // Text first: after copying a verse the clipboard holds words, and
            // words are what this dialog's text import is for.
            if (auto text = clipboard.ReadText(); text.ok() && !text.value().empty()) {
                pick.kind = ClipboardPick::Kind::Text;
                pick.text = qstr(text.value());
            } else if (!bps::platform::SensorsPolicy::Instance().ClipboardImages()) {
                // Settings > Privacy & Sensors: with clipboard images off the image is not read at all.
                pick.kind = ClipboardPick::Kind::ImagesOff;
            } else {
                auto image = clipboard.ReadImage();
                if (image.ok() && !image.value().empty()) {
                    pick.kind = ClipboardPick::Kind::Image;
                    QString folder;
                    pick.imagePath = saveClipboardImage(image.value(), &folder);
                    pick.imageFolder = folder;
                } else if (image.error().code == bps::Err::Unsupported) {
                    pick.kind = ClipboardPick::Kind::NoImageSupport;
                }
            }
        } else {
            // No platform layer (headless): Qt's own clipboard, best effort.
            QClipboard *clipboard = QGuiApplication::clipboard();
            const QString text = clipboard == nullptr ? QString() : clipboard->text();
            if (!text.trimmed().isEmpty()) {
                pick.kind = ClipboardPick::Kind::Text;
                pick.text = text;
            } else {
                const QMimeData *data = clipboard == nullptr ? nullptr : clipboard->mimeData();
                pick.kind = (data != nullptr && data->hasImage())
                                ? ClipboardPick::Kind::NoImageSupport
                                : ClipboardPick::Kind::Empty;
            }
        }
        QMetaObject::invokeMethod(this, [this, pick] { applyClipboardRead(pick); },
                                  Qt::QueuedConnection);
    });
}

void ImportService::applyClipboardRead(const ClipboardPick &pick)
{
    switch (pick.kind) {
    case ClipboardPick::Kind::Text:
        emit clipboardImported(importText(pick.text));
        return;
    case ClipboardPick::Kind::Image: {
        if (pick.imagePath.isEmpty()) {
            emit clipboardImported(failure(tr("The screenshot on the clipboard could not be saved.")));
            return;
        }
        // Already-added folders answer false; the rescan is what picks the new
        // file up either way.
        MediaLibraryService::instance().addFolderPath(pick.imageFolder);
        MediaLibraryService::instance().rescan(pick.imageFolder);
        const QString summary = tr("Screenshot added to your media library.");
        EngineBridge::write(QStringLiteral("info"), QStringLiteral("Import"),
                            summary + QLatin1Char(' ') + pick.imagePath);
        EventBus::instance().notify(summary, QStringLiteral("success"), tr("Import"),
                                    QStringLiteral("import.done"));
        emit imported(0, 0);
        QVariantMap answer;
        answer.insert(QStringLiteral("ok"), true);
        answer.insert(QStringLiteral("error"), QString());
        answer.insert(QStringLiteral("shows"), 0);
        answer.insert(QStringLiteral("bibles"), 0);
        answer.insert(QStringLiteral("files"), 1);
        answer.insert(QStringLiteral("warnings"), QStringList());
        answer.insert(QStringLiteral("firstShow"), QString());
        emit clipboardImported(answer);
        return;
    }
    case ClipboardPick::Kind::ImagesOff:
        emit clipboardImported(failure(tr("The clipboard holds no text. Reading images from the clipboard is "
                                          "switched off in Settings › Privacy & Sensors.")));
        return;
    case ClipboardPick::Kind::NoImageSupport:
        emit clipboardImported(failure(tr("The clipboard holds no text, and this platform cannot "
                                          "read clipboard images.")));
        return;
    case ClipboardPick::Kind::Empty:
    default:
        emit clipboardImported(failure(tr("There is nothing on the clipboard to import.")));
        return;
    }
}