#pragma once

#include <QHash>
#include <QObject>
#include <QString>
#include <QVariantList>
#include <QtQml/qqmlregistration.h>

#include <atomic>
#include <functional>
#include <memory>
#include <string>

namespace bps {
class QtThread;
}
namespace bps::youtube {
class YouTubeSession;
struct Broadcast;
}

class QQmlEngine;
class QJSEngine;
class QTimer;

// The YouTube page's answers. Everything that talks to YouTube is the engine's (modules/youtube) and runs off the
// interface thread; going live hands YouTube's address to the app's own stream sender (StreamingService). The stream
// key is passed straight through: never saved, never logged, never given to QML.
class YouTubeService : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON

    Q_PROPERTY(bool ready READ ready NOTIFY stateChanged)
    Q_PROPERTY(bool available READ available NOTIFY stateChanged)
    Q_PROPERTY(bool configured READ configured NOTIFY stateChanged)
    Q_PROPERTY(bool signedIn READ signedIn NOTIFY stateChanged)
    Q_PROPERTY(bool signingIn READ signingIn NOTIFY stateChanged)
    Q_PROPERTY(bool busy READ busy NOTIFY stateChanged)
    Q_PROPERTY(QString channelName READ channelName NOTIFY stateChanged)
    Q_PROPERTY(QString problem READ problem NOTIFY stateChanged)
    Q_PROPERTY(QVariantList broadcasts READ broadcasts NOTIFY broadcastsChanged)
    Q_PROPERTY(QVariantList streamOutputs READ streamOutputs NOTIFY outputsChanged)
    Q_PROPERTY(QString liveState READ liveState NOTIFY liveChanged)
    Q_PROPERTY(QString liveId READ liveId NOTIFY liveChanged)
    Q_PROPERTY(QString liveTitle READ liveTitle NOTIFY liveChanged)
    Q_PROPERTY(QString statusText READ statusText NOTIFY liveChanged)
    Q_PROPERTY(int viewers READ viewers NOTIFY liveChanged)
    Q_PROPERTY(bool picturesStopped READ picturesStopped NOTIFY liveChanged)
    Q_PROPERTY(QVariantList chat READ chat NOTIFY chatChanged)
    Q_PROPERTY(bool chatOpen READ chatOpen NOTIFY liveChanged)

public:
    static YouTubeService &instance();
    static YouTubeService *create(QQmlEngine *engine, QJSEngine *jsEngine);
    ~YouTubeService() override;

    bool ready() const { return ready_; }
    bool available() const { return available_; }
    bool configured() const { return configured_; }
    bool signedIn() const { return signedIn_; }
    bool signingIn() const { return signingIn_; }
    bool busy() const { return busy_ > 0; }
    QString channelName() const { return channelName_; }
    QString problem() const { return problem_; }
    QVariantList broadcasts() const { return broadcasts_; }
    QVariantList streamOutputs() const;
    QString liveState() const { return liveState_; }
    QString liveId() const { return liveId_; }
    QString liveTitle() const { return liveTitle_; }
    QString statusText() const;
    int viewers() const { return viewers_; }
    bool picturesStopped() const { return sendingStopped_; }
    QVariantList chat() const { return chat_; }
    bool chatOpen() const { return !chatId_.empty(); }   // false: nothing can be written

    Q_INVOKABLE void refresh();
    Q_INVOKABLE void signIn();         // gui-ok: everything it calls runs on its own thread (signInThread_)
    Q_INVOKABLE void cancelSignIn();
    Q_INVOKABLE void signOut();
    Q_INVOKABLE void dismissProblem();
    Q_INVOKABLE void create(const QString &title, const QString &description, const QString &privacy,
                            const QString &startText, bool madeForKids, const QString &picture = QString());
    // A broadcast's own picture. pickPicture asks for a file and answers its address ("" = none chosen).
    Q_INVOKABLE QString pickPicture() const;   // gui-ok: a modal native picker parks the interface thread on PURPOSE — the user is looking at it
    Q_INVOKABLE void setPicture(const QString &broadcastId, const QString &picture);
    Q_INVOKABLE void remove(const QString &broadcastId);
    Q_INVOKABLE void goLive(const QString &broadcastId, const QString &outputId);
    Q_INVOKABLE void endBroadcast();
    Q_INVOKABLE void say(const QString &text);
    // The panel is on screen (or not): chat and viewers are only asked for while somebody is looking — every ask
    // costs part of the day's allowance, which all users of the app share.
    Q_INVOKABLE void watch(bool on);

    // Before the engine is torn down: stops waiting for a sign-in.
    void shutdown();

signals:
    void stateChanged();
    void broadcastsChanged();
    void outputsChanged();
    void liveChanged();
    void chatChanged();
    void created(const QString &broadcastId);

private:
    explicit YouTubeService(QObject *parent = nullptr);

    // Runs `job` off the interface thread; what it returns runs back on it.
    void runOffThread(std::function<std::function<void()>()> job);
    void fail(const std::string &message);
    void load();
    void forgetAccount();
    void takeList(const std::vector<bps::youtube::Broadcast> &list);
    void resetLive();
    void checkLive();
    void pollChat();
    bool sendingNow() const;

    std::shared_ptr<bps::youtube::YouTubeSession> session_;
    std::unique_ptr<bps::QtThread> signInThread_;
    std::atomic<bool> cancelSignIn_{false};
    QTimer *liveTimer_ = nullptr;
    QTimer *chatTimer_ = nullptr;

    bool ready_ = false;
    bool available_ = false;
    bool configured_ = false;
    bool signedIn_ = false;
    bool signingIn_ = false;
    bool sendingStopped_ = false;
    bool watching_ = false;
    int busy_ = 0;
    int ticks_ = 0;
    int viewers_ = -1;
    quint64 liveSerial_ = 0;       // a late answer about an ended broadcast is dropped
    QString channelName_;
    QString problem_;
    QString liveState_;
    QString liveId_;
    QString liveTitle_;
    QString liveOutput_;
    std::string chatId_;
    std::string chatPage_;
    QVariantList broadcasts_;
    QHash<QString, int> pictureRevs_;   // bumped when we change one, so the old copy is not shown from a cache
    QVariantList chat_;
};
