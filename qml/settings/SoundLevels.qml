pragma Singleton
import QtQuick
import VGRPresenterUI

// ONE SOUND RULE FOR EVERY METER — the bus cards, the output tiles and Audio & Video all ask here, and the
// answer is the engine's own arithmetic (AudioMixer::SumSource), so a meter shows what the mix plays:
//
//   each source channel  × its channel knob   (uiChannelGain0/1)
//   → L / R by its channel matrix              (the Routing… dialog; ChannelMatrixFor's bits and defaults)
//   × its fader in dB                          (Db.faderGain — the same −60..0 dB curve the engine uses)
//   muted → nothing
//
// A source is a row of AudioInputListModel (a microphone…) or VideoSourceListModel (a media file, an NDI feed);
// both go through `levels()`. A bus is the loudest of its routed sources on each side, then its own fader, mute
// and L/R switches — the same for an audio bus and a video bus, because the engine mixes both the same way.
//
// Snapshots are EngineBridge.inputLevels rows (label, channelCount, peaks). A caller's binding re-reads when that
// list changes; pass `meterList` explicitly to keep the dependency visible (see Deps.on).
QtObject {
    // The matrix a source has when it was never set: a mono source in both ears, a stereo one straight through.
    function defaultMatrix(channels) { return channels === 1 ? 0x3 : 0x9 }

    // The meter snapshot for a label ("" or unknown → null).
    function snapshot(meterList, label) {
        const want = String(label === undefined ? "" : label).trim()
        if (want === "" || !meterList)
            return null
        for (let i = 0; i < meterList.length; ++i) {
            const s = meterList[i]
            if (s && String(s.label || "").trim() === want)
                return s
        }
        return null
    }

    // [L, R] for one source. `gain(c)` is its channel knob for source channel c; `matrix` its Routing… bits
    // (-1 / undefined = default); `level` 0..100 on the fader curve (or `linear` 0..1 for a straight percentage).
    function levels(snap, level, muted, gain, matrix, linear) {
        if (!snap || !snap.peaks || snap.peaks.length < 1 || muted)
            return [0, 0]
        const channels = Math.min(Number(snap.channelCount) || snap.peaks.length, snap.peaks.length)
        const m = (matrix === undefined || matrix < 0) ? defaultMatrix(channels)
                : (channels === 1 ? (matrix & 0x3) : matrix)
        const fader = linear !== undefined ? Math.max(0, Math.min(1, linear)) : Db.faderGain(level)
        if (fader <= 0)
            return [0, 0]
        const ch = []
        for (let c = 0; c < Math.min(channels, 2); ++c) {
            const g = gain ? Math.max(0, Math.min(1, Number(gain(c)))) : 1
            ch.push(Math.max(0, Math.min(1, Number(snap.peaks[c]) || 0)) * g)
        }
        const c1 = ch[0] || 0
        const c2 = channels > 1 ? (ch[1] || 0) : 0
        const left = Math.max((m & 0x1) ? c1 : 0, (m & 0x4) ? c2 : 0)
        const right = Math.max((m & 0x2) ? c1 : 0, (m & 0x8) ? c2 : 0)
        return [Math.min(1, left * fader), Math.min(1, right * fader)]
    }

    // A microphone / audio input row.
    function audioInputLevels(meterList, row) {
        const d = AudioInputListModel.getInput(row)
        if (!d)
            return [0, 0]
        return levels(snapshot(meterList, d.sublabel), Number(d.level || 0), d.muted === true,
                      (c) => AudioInputListModel.channelGain(row, c), AudioInputListModel.channelMatrix(row))
    }

    // A video source row (a media file, an NDI feed — a camera or screen has no sound: no snapshot, silence).
    function videoSourceLevels(meterList, row) {
        const v = VideoSourceListModel.getSource(row)
        if (!v || (v.kind !== "media" && v.kind !== "ndi"))
            return [0, 0]
        return levels(snapshot(meterList, v.sublabel), Number(v.level || 0), v.muted === true,
                      (c) => VideoSourceListModel.channelGain(row, c), VideoSourceListModel.channelMatrix(row))
    }

    // Fold a source's [L, R] into a running bus mix (the loudest on each side, as a meter shows a sum).
    function fold(mix, lr) {
        return [Math.max(mix[0], lr[0]), Math.max(mix[1], lr[1])]
    }

    // A source's OWN channels, as it sends them (no knob, no fader, no matrix) — what a dialog's channel rows
    // show, since the form applies its fader and knobs itself. One entry per channel the source sends.
    function rawChannels(meterList, label) {
        const s = snapshot(meterList, label)
        if (!s || !s.peaks || s.peaks.length < 1)
            return []
        const channels = Math.min(Number(s.channelCount) || s.peaks.length, s.peaks.length)
        const out = []
        for (let c = 0; c < channels; ++c)
            out.push(Math.max(0, Math.min(1, Number(s.peaks[c]) || 0)))
        return out
    }

    // [L, R] arriving AT a bus — every routed source (microphones, media files, NDI feeds) — before the bus's
    // own fader, mute and L/R switches.
    function sourceMix(meterList, busIndex) {
        if (busIndex < 0)
            return [0, 0]
        const b = BusListModel.getBus(busIndex)
        if (!b)
            return [0, 0]
        let mix = [0, 0]
        for (const r of (b.routedAudioInputs || []))
            mix = fold(mix, onBus(busIndex, r, false, audioInputLevels(meterList, r)))
        for (const r of (b.routedVideoSources || []))
            mix = fold(mix, onBus(busIndex, r, true, videoSourceLevels(meterList, r)))
        return mix
    }

    // A source as it arrives on ONE bus: its own level and sides there (the Edit bus card). One side switched off
    // puts the whole source on the other, as the mixer does.
    function onBus(busIndex, row, video, lr) {
        const send = BusListModel.sourceSend(busIndex, row, video)
        if (!send || send.gain === undefined)
            return lr
        const gain = Number(send.gain)
        if (send.left && send.right)
            return [Math.min(1, lr[0] * gain), Math.min(1, lr[1] * gain)]
        const both = Math.min(1, Math.max(lr[0], lr[1]) * gain)
        return [send.left ? both : 0, send.right ? both : 0]
    }

    // [L, R] for a bus: what arrives (sourceMix), then the bus's own fader, mute and L/R switches.
    function busLevels(meterList, busIndex) {
        if (busIndex < 0)
            return [0, 0]
        const b = BusListModel.getBus(busIndex)
        if (!b || b.muted === true)
            return [0, 0]
        const mix = sourceMix(meterList, busIndex)
        const fader = Db.faderGain(Number(b.level || 0))
        return [mix[0] * fader * BusListModel.channelGain(busIndex, 0),
                mix[1] * fader * BusListModel.channelGain(busIndex, 1)]
    }
}
