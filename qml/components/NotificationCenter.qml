pragma Singleton
import QtQuick
import VGRPresenterUI

Item {
    id: root

    // In the order they will be shown (see placed()). NotificationOverlay displays only items[0], so a
    // queued notice's reading timer does not start until it reaches the front.
    property var items: []
    readonly property var current: items.length > 0 ? items[0] : null

    property int _nextId: 1
    readonly property int defaultDurationMs: 5000
    readonly property int errorDurationMs: 8000
    // A notice that OFFERS something is asking for a decision, not just reporting
    // one, so its card stands longer than a plain one (hovering holds it anyway).
    readonly property int actionDurationMs: 15000

    property var actions: ({})
    function registerAction(id, run) {
        if (!id || typeof run !== "function")
            return
        root.actions[id] = run
    }
    function hasAction(id) {
        return !!id && typeof root.actions[id] === "function"
    }
    function runAction(id) {
        if (root.hasAction(id))
            root.actions[id]()
    }
    function unregisterAction(id) {
        if (id && root.actions[id] !== undefined)
            delete root.actions[id]
    }

    // Topics that narrate the engine to a developer. Shown in a developer build, logged and hidden in deployment mode.
    readonly property var technicalTopics: [
        "engine.log", "engine.kernel.state_changed", "engine.system.health_changed", "engine.resource.pressure_high",
        "render.error", "render.gpu_out_of_memory", "recording.dropped_frames", "content.validation_failed",
        "production.bus_changed", "production.restored", "engine.boot"
    ]
    function isTechnical(topic, payload) {
        const t = String(topic || "")
        if (t.indexOf("log.") === 0 || root.technicalTopics.indexOf(t) >= 0)
            return true
        if (payload && (payload.level === "debug" || payload.level === "trace"))
            return true
        // A title of the form "Engine · <module>" is the engine log relay's own; no operator-facing notice uses it.
        return !!(payload && String(payload.title || "").indexOf("Engine · ") === 0)
    }
    function groupKeyOf(level, title, message) {
        return (level || "info") + "\u001f" + (title || "") + "\u001f" + message
    }

    // WHO GOES FIRST. One card shows at a time, so a plain "Going live…" must not hold up the notice that tells the
    // operator what to press: errors, then helpers (a notice with a button), then warnings, then plain news. Within
    // a rank the oldest is first, except helpers: the newest answers what the operator just did.
    function rankOf(level, action) {
        if (level === "error") return 3
        if (action) return 2
        return level === "warning" ? 1 : 0
    }
    function placed(list, entry) {
        const rank = root.rankOf(entry.level, entry.action)
        let i = 0
        while (i < list.length) {
            const other = root.rankOf(list[i].level, list[i].action)
            if (other < rank || (other === rank && rank === 2))
                break
            ++i
        }
        return list.slice(0, i).concat([entry], list.slice(i))
    }

    function push(level, title, message, topic, crux, action) {
        const key = root.groupKeyOf(level, title, message)
        let seen = root.items.find((e) => e.groupKey === key)
        // A helper that is raised again is shown again, at once and for its full time: it answers a new click.
        if (seen && action) {
            root.items = root.items.filter((e) => e !== seen)
            seen = null
        }
        if (seen) {
            root.items = root.items.map((e) => e === seen
                ? Object.assign({}, e, {
                      groupCount: (e.groupCount || 1) + 1,
                      topic: topic || e.topic,
                      crux: crux || e.crux,
                      action: action || e.action,
                  })
                : e)
            return seen.id
        }
        const entry = {
            id: root._nextId++,
            groupKey: key,
            groupCount: 1,
            nonce: 1,
            level: level || "info",
            title: title || "",
            message: message,
            crux: crux || [],
            // What the notice offers, if anything (see NotificationToast.action);
            // also not part of the identity, for the same reason.
            action: action || null,
            topic: topic || "",
            ts: Date.now(),
        }
        root.items = root.placed(root.items, entry)
        return entry.id
    }

    function dismiss(id) {
        root.items = root.items.filter((e) => e.id !== id)
    }

    function clear() {
        root.items = []
    }

    Connections {
        target: EventBus
        function onEventPosted(topic, payload) {
            if (!payload || !payload.message)
                return
            // A technical notice is for the log file, never for the screen — in a debug build too. That is a raw
            // engine / Qt / QML warning relayed from the log, and the engine's own housekeeping events (kernel state,
            // health and pressure readings, render / GPU internals, dropped frames, validation detail, bus changes).
            // Notices written for the operator — saved, imported, recording failed or recovered, an output not sending,
            // a missing device, a crash recovery — carry other topics and still show. VGR_TECH_TOASTS=1 shows them all.
            if (!EngineBridge.technicalToasts && root.isTechnical(topic, payload))
                return
            // Settings > General > Notifications (and Lock In Mode): switched off, only errors still interrupt.
            const settings = SettingsService.values
            if ((settings["notifications.show"] === false || settings["appearance.lockInMode"] === true) && payload.level !== "error")
                return
            root.push(payload.level, payload.title, payload.message, topic, payload.crux,
                      payload.action)
        }
    }
}