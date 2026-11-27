#pragma once

#include "services/ListEntries.h"   // the entry rules (listvar::entry / merge / pruneSource / lineFor)

#include <QHash>
#include <QObject>
#include <QString>
#include <QStringList>
#include <QVariantList>
#include <QVariantMap>
#include <QtQml/qqmlregistration.h>

class QQmlEngine;
class QJSEngine;

// LIST VARIABLES — the second layer between a reading tab's History and a dynamic show.
//
//   SOURCE (read-only)            VARIABLE (this store)                SHOW (a slide's {variable_<id>})
//   ReaderRecord: The Table's  -> entries pushed from it, each with  -> the entries switched ON, one per
//   and Scripture's History       its own on/off switch                  line, "<citation> [1, 2, 3-10]"
//
// A list variable is an ordinary row on Functions · Variables (FunctionsVariables owns its name, id and
// on/off switch, marked kind "list"); what it HOLDS lives here, under the same id, in its own file
// (`list_variables.json` under UserDataDir). Nothing is copied from the sources but a label: the sermon
// text stays in the library, and a pushed entry keeps its key so it can be found again.
//
// What a slide draws for the variable is DERIVED from the entries (textFor) and published to the engine's
// variable catalog as its list layer (bps::presentation::SetListTexts) — it is never written into the
// settings, so a long list cannot meet the settings' 4,096-character cap, and the engine's one lookup
// (`{variable_<id>}`) serves text variables and list variables alike.
//
// An ENTRY: { eid, source, key, bookId, chapter, label, parts, usedAt, on }
//   eid    = "<source>:<key>" — the entry's identity, so pushing the same sermon twice updates it.
//   source = "table" | "scripture"; key = the source record's own key ("Y1947:2", "JHN:3").
//   label  = the citation line as the source rail wrote it; parts = the paragraphs read ("1, 2, 3-10").
//   on     = the per-entry switch: an entry that is off stays in the list but is not drawn.
class ListVariableService : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON

    // Bumped on every change, so QML bindings that read a list re-read it.
    Q_PROPERTY(int revision READ revision NOTIFY changed)

public:
    static ListVariableService &instance();
    static ListVariableService *create(QQmlEngine *engine, QJSEngine *jsEngine);

    int revision() const { return revision_; }

    // Start reading the file (idempotent). Called at boot, so the outputs have the lists' words from the
    // first composition and not only after the Functions page has been opened.
    void warm();

    Q_INVOKABLE QVariantList entries(const QString &listId);
    Q_INVOKABLE int entryCount(const QString &listId);
    // What a slide draws for the variable: the entries that are ON, one per line.
    Q_INVOKABLE QString textFor(const QString &listId);

    // Add (or refresh) entries — answers how many were new or changed. An entry already in the list keeps
    // its on/off switch and takes the source's newer label / parts / usedAt.
    Q_INVOKABLE int push(const QString &listId, const QVariantList &entries);

    Q_INVOKABLE bool setEntryOn(const QString &listId, const QString &eid, bool on);
    Q_INVOKABLE bool setAllOn(const QString &listId, bool on);
    Q_INVOKABLE bool removeEntry(const QString &listId, const QString &eid);
    Q_INVOKABLE void clear(const QString &listId);
    // The variable itself was deleted: forget what it held.
    Q_INVOKABLE void removeList(const QString &listId);
    // REPLACE / a new service: take out ONE tab's entries (`source`) that are not in `keepEids` — the ones
    // inside the current window. Another tab's entries are never touched. Answers how many went.
    Q_INVOKABLE int pruneSource(const QString &listId, const QString &source, const QStringList &keepEids);

    // One entry's line as a slide draws it: "<label> [<parts>]" ("<label>" when no paragraphs are named).
    Q_INVOKABLE static QString lineFor(const QVariantMap &entry);

signals:
    void changed();

private:
    explicit ListVariableService(QObject *parent = nullptr);

    void load();
    void adopt(const QByteArray &body);
    void save();
    void touched();           // a change: revision, signal, write, publish
    void schedulePublish();
    void publishNow();

    bool requested_ = false;
    bool loaded_ = false;
    bool savePending_ = false;
    bool publishQueued_ = false;
    int revision_ = 0;
    QStringList order_;                       // list ids, in first-seen order (stable file)
    QHash<QString, QVariantList> lists_;      // listId -> entries
};

