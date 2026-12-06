# VGRPresenter — Product update

# VGRPresenter 0.1.6

This release makes recording work, adds streaming, puts the everyday controls for each output on a right-click, gives
the speakers their own settings screen, makes the sound effects work, and looks after cameras, microphones and speakers:
what happens to memory while the app watches them, and what happens when one of them drops out in the middle of a
service.

## Improvements

- **A stream output now streams.** Right-click its tile to start or stop. It sends that output's own picture, in its own
  style, and its sound to the server and stream key in its streaming preset (RTMP or secure RTMPS). If the connection
  drops it keeps trying to get back, and tells you.
- **The light on a stream tile blinks red only while data is really being sent.** Otherwise it turns amber and the tile
  says Connecting, Stalled, Dropped or Failed.
- **Stream sound only, if you like.** A streaming preset can send picture and sound, or sound only.
- **You are warned before you ask too much of your computer.** When you add or change an output, the app counts it with
  the outputs already switched on. If it is likely more than this computer can manage, you are told, and it is saved as
  a draft: switched off, so it takes nothing from the computer until you switch it on. It is an estimate, so try a full
  run before a service.
- **The setup advice about video is more accurate.** It now checks what the app can really use to make video on this
  computer, instead of assuming that any graphics card can do it. On Windows the processor does that work.
- **Right-click a monitor tile for its controls.** Pause or play the output, edit or change its style, open its settings
  or Routing. An NDI output can be restarted from there, and a record output can start, pause, resume and stop a
  recording and open the folder.
- **A recording tile's light blinks while it records.** It blinks red for as long as the recording runs and turns amber
  while the recording is paused. Recording and streaming tiles no longer pulse just because the app is live.
- **The speakers have their own settings.** Edit Speakers lets you choose the device the sound plays out of, and set its
  volume, delay, channels and effects.
- **The sound effects are easier to use.** Each one has a tidy tile with its own switch, and the equalizer has a slider
  for each pitch range.
- **Recordings live in the app's own folder, and you can move them.** Video goes into `recordings\video` and sound into
  `recordings\audio`. Settings · Recording shows both and lets you choose a different folder for each. A preset can still
  name its own folder, and a new preset starts with the folder you last used. Updating the app leaves your recordings
  where they are.
- **You are told where a recording was saved.** Stopping a recording shows the file name and its folder.
- **A clean centre preview for media.** A picture, video or feed now takes the whole middle of the screen, with no title
  row or button bar around it. Point at it for one large play button; while a video plays it becomes pause. Wide
  pictures and videos are shown whole, and upright ones fill the space. Your outputs are not changed, and a Fit you
  choose for a file is kept here too.
- **Play and pause on the Media tab.** Point at a video or sound file to play it on air, or to pause it while it plays.
- **One timeline for sound and video.** The bar under your output buttons (play and pause, move through the file, time,
  sound on or off) now appears for videos as well as sound files. Take media off air with the Clear buttons there.
- **Clicking a bus shows it in the centre preview.** Its file, camera, screen or NDI feed appears there, and a sound bus
  shows its name and inputs.
- **The Media tab keeps up with your folders.** Files you add, change or remove show up by themselves after about
  ten seconds, and a new Refresh button reads the folders again at once.
- **The Media tab's list matches the Shows tab,** with All, Buses and your folders in one tidy side list.
- **Looking for cameras no longer costs memory.** Every time the app looked over the cameras, a little memory was left
  behind and never given back, so it added up over a long service. On our test computer sixty looks left about 37 MB
  behind; now they leave nothing.
- **Watching for new devices is much lighter.** The check for a camera or audio device being plugged in or pulled out,
  which runs every few seconds, now does about a tenth of the work.
- **A camera that fails says why.** When a camera is unplugged or taken by another program, or a shared screen or
  window has no picture, the app now reports it instead of leaving a frozen or blank picture without a word.

## Fixes

- **Outputs can be wired to the Speakers.** In Settings · Routing, drag from any output (screen, NDI, recording or
  stream) to the Speakers card to hear what that output carries — its audio, and the played media file — on the
  speakers; right-click the wire (or the card) to take it off. Screens with no sound device of their own are wired by
  default; recordings, streams and NDI are not. With no media output wired, the speakers stay silent for media.
- **No more crash when the computer wakes from sleep.** Left open while the computer slept, the app tried on waking to
  catch up on every routine check it had missed, thousands at once, and could crash.
- **No more crash just after the app starts.** A moment after opening, part of the app could crash in the background,
  and Windows then froze the computer for several seconds while it wrote a report. The same kind of crash could also
  happen when the app stopped drawing with the graphics card, and that is fixed too.
- **A fresh install with no Bible stays quiet.** Without any Bible installed the app kept looking for one over and over,
  using the processor for nothing and filling its log.
- **Recording works, and the files open.** Starting a recording from the app failed, and a recording could be left as an
  empty file that no player would open, with the Stop button stuck.
- **No more false "NDI can't keep up" warnings.** While a slide stays unchanged, an NDI output sends it 15 times a
  second to spare the processor. The app took that for falling behind: it warned you and filled the problem report with
  it. Now it only warns when frames are really being missed.
- **Stopping a recording no longer freezes the computer.** A moment after a recording stopped, part of the app could
  crash in the background, and Windows froze the computer while it wrote a report.
- **Recording presets no longer offer choices that did nothing.** The graphics-card encoder buttons could not be used,
  so they are gone and the app picks the encoder itself. Where an MKV file can't hold H.264 video on your computer, the
  preset now says so.
- **A recording shows what is on air.** A video or picture played behind a slide was missing from the recorded picture.
- **Your template is drawn as you designed it over cameras and video.** A box filling the whole screen was moved behind
  the camera or video on its own. Now your design is final: a solid box covers the picture and a see-through one lets it
  show. If a camera or video is now hidden behind your words, open the template, select the box, and under Item
  Background choose Change and lower the colour's opacity.
- **Borders show on NDI, recordings and streams.** A border you gave a text box or shape in a template appeared on the
  screen outputs only. It is now drawn in the same colour, width and rounding everywhere.
- **Shapes look the same on NDI, recordings and streams.** Lines, circles, triangles, arrows, stars and hexagons came out
  there as plain filled boxes.
- **Clocks and timers show on NDI, recordings and streams.** A clock or timer you put in a template was missing there.
- **Clocks and timers keep running on screens.** On screen outputs and monitor tiles they could stay at the time they
  were first drawn.
- **The centre preview scrolls what is on air.** In Scroll mode, when the passage in the centre preview is the one on
  air, the mouse wheel and the position bar move it on the tiles and outputs too, like the ‹ › buttons. A passage that
  is not on air still scrolls by itself, and nothing else moves.
- **A lower third's sermon label follows the paragraph.** While a sermon scrolled, a label made of the sermon code and
  paragraph number (such as "47-1100X 3") stayed on the paragraph you picked. It now shows the paragraph you are on.
- **Enter and a click put a passage on air the same way.** Picking a verse or paragraph with Enter or Play could leave the
  outputs at a different place from a click or double-click. They now take the same route.
- **A narrow output keeps up with the main one while scrolling.** In Scroll mode a Lower Third could rest up to a whole
  line behind Main Output. It now rests on the line nearest the text.
- **Scrolling text fills the whole text box.** A scrolling page used to leave up to a line of empty space under its last
  line. The space is now shared between the lines, so the first line sits on the top edge of the template's text box and
  the last on the bottom one, on the monitors, the centre preview and every output. A template can turn this off with
  "Scroll fills the box" under Lines on a text item, to keep its line spacing exactly.
- **No more cut-off letters on NDI, recordings and streams.** A full line of scrolling text could run a few pixels past
  the edge, so its last letters were clipped ("except it" shown as "except i"). Lines now end inside the box.
- **An NDI output keeps sending after you switch it off and on while live.** It sent one frame and then nothing, and
  only Stop on air brought it back.
- **An item's Opacity setting is kept.** The value you set on a template item was lost when it was saved and never
  reached the screens.
- **The screen shows your words after Go Live.** With a template that has a single text box, an HDMI screen could show a
  slide's heading in place of its words.
- **Videos and audio files you play are heard in recordings,** and in streams and NDI, on every output that has media
  switched on in Routing. They are heard there even when your speakers are muted.
- **A source that can't be shown says so.** Clicking a bus source whose file has been moved or deleted, or a screen or
  window that isn't open, did nothing. The app now tells you what is wrong.
- **A folder no longer looks empty after viewing Buses.** Going from Buses to a media folder showed "nothing found" until
  you pressed All and came back.
- **Upright videos have a proper preview picture.** The still shown for some of them came out as slanted stripes.
- **A paused record tile no longer records the wrong picture.** Starting a recording on it recorded the main screen; the
  app now asks you to press play on the tile first.
- **A microphone you add is heard.** Its sound now comes out of the speakers when they are not muted, and is included in
  recordings.
- **The sound effects now change the sound.** The equalizer did nothing, and the input delay was never applied.
- **The volume number matches what you hear.** On an input, a camera or a bus, the number beside the slider and the sound
  meters showed a much smaller cut than the one applied. They now agree, and the bottom of the slider is silent.
- **A new microphone starts clean.** Extra gain, equalizer, compressor and reverb are no longer switched on for you.
  Microphones you added before keep their settings.
- **Videos and audio files follow the speakers' effects.** They used the speakers' device and volume only. When you give
  the speakers effects, delay or a balance between sides, what you play on air now gets them too.
- **You are warned about a likely whistle.** If a computer's own microphone is playing through its own speakers, the app
  tells you, so you can mute one or use headphones.
- **Your effect choices are remembered.** They were lost every time the app restarted.
- **The sound stays whole when it goes to two places.** The same source used twice could sound broken up.
- **The limiter holds its ceiling,** the noise gate and compressor act more smoothly, and the delay effect is now called
  Echo, which is what it does.
- **Your stream key stays private.** It is no longer copied into the routing setup, and is not written to the log or to
  problem reports.
- **A new recording never replaces an old one.** Each file is named with its date and time.
- **Pausing a recording leaves the pause out of the file.**
- **Quitting while recording keeps the recording.** The file is finished properly before the app closes.
- **A large disk with room to spare no longer refuses to record,** and the low-space notice no longer quotes a wrong
  percentage.
- **The first microphone in the list switches off when you are done with it.** Its sound meter could be closed on
  screen while the app went on listening to it.
- **A microphone or speaker that drops out is picked up again.** The app now keeps trying to reopen it, so it returns
  when the device does, without restarting VGRPresenter.
- **A camera that comes back is reopened.** When a camera in use shows up again in the device list, its picture is
  started again by itself, including when it is the input you have taken on air.
- **Plugging devices in or out no longer mixes them up.** Microphones and speakers keep their identity when the list
  changes, so the meter or input you chose does not jump to its neighbour.
- **Sound goes to the speaker you chose.** The output device is now found by its name, not by its place in a list that
  Windows can order differently.
- **Audio interfaces with many inputs are safe.** A device with more than sixteen channels could crash the app.
- **Switching cameras and sound off and on is safer.** We closed several moments where turning a camera off, removing a
  video preview, or starting and stopping sound quickly could crash the app.
- **A missing camera no longer makes memory creep up** while the app keeps asking for its picture.
- **An NDI source is only received once.** Opening the same source from two places at the same moment could start a
  second, unnecessary receiver.

## Windows downloads

- **VGRPresenter-Setup-0.1.6.exe** (recommended installer).
- **VGRPresenter-win64.zip** (portable version; unzip it and open the app). It starts empty — no shows, Bibles or
  sermon library come with it; use the installer for those.

Requires Windows 10 or newer.
