# VGRPresenter — Product update

# VGRPresenter 0.1.6

This release adds streaming, makes recording work, and gives your speakers their own settings. Everyday controls for
each output are now one right-click away. The app is also steadier when a camera, microphone or speaker is unplugged
in the middle of a service.

## What's New

- **YouTube, from inside the app.** A YouTube streaming preset (Settings · Recording & Streaming) signs you in to your channel, makes and schedules broadcasts,
  goes live from a Stream output without copying a stream key, shows the viewer count and live chat, and lets you give each
  broadcast its own thumbnail (YouTube asks for a verified channel for that). Your
  YouTube channel needs live streaming turned on once, in YouTube Studio.
- **Add a video or sound from a link.** In Settings · A&V, a new **Link** choice takes a direct web address: a video or
  sound file, a live stream, internet radio or a network camera. The app checks whether it is video or sound only and
  puts it in the right place. A web page, such as a video site's watch page, is not a link to the video itself.
- **Point the reader to their place.** With a Bible passage or a sermon from The Table in the centre preview,
  double-click a word to highlight it. That switches **Pointer** on, and pressing and dragging then highlights a whole
  stretch, in both Slide and Scroll mode. Just moving the mouse marks nothing. A highlight is kept: it shows on the
  screens wherever those words appear, also after the app is restarted, and double-clicking it takes it off. The
  highlight hugs the letters, and you can choose its colour beside the button while Pointer is on, or under
  Settings · General → Pointer color.

- **Highlights.** In Scripture and The Table, drag across some words on the centre preview (with **Pointer** on) and a
  **Highlight** button appears beside it. Press it to keep that verse or paragraph under **Highlights** in the list on
  the left; click it there to open it again, or press ✕ to remove it. The list on the left is also cleaner.

- **Speaker Ref and Search History.** The list called History is now **Speaker Ref**. Under it, **Search History** keeps
  what you searched for in that tab: pick a day and a time, click a search to run it again, or press ✕ to remove it.

- **Normal and Advanced monitors.** **Normal** shows one screen at a time: pick which from the list under it.
  **Advanced** shows every output at once, as before. To switch, right-click a screen and pick **Show all screens** or
  **Show only this screen**; the choice is remembered.

- **Fewer buttons under the monitors.** Just **Clear all** and the **Scroll mode / Slide mode** switch; the arrow,
  play, lock and Show all buttons are gone. The Edit screen is unchanged.

- **Auto scroll.** In Scroll mode, press **Auto scroll** at the top of the centre preview and the passage moves on by
  itself, on the screens when it is on air and on the preview only before that. Set the speed with **Auto scroll every
  (sec)** in the options on the right. It stops at the end, when you press the button again, or when you scroll back.

- **You are told when a screen is not showing.** While you are live, an HDMI output whose screen is unplugged, whose
  window was closed, minimised or covered by another window, or which has stopped updating now says so on its preview
  tile and in a short message telling you what to do; clicking the warning brings a closed, minimised or covered
  window back without going off air. The app cannot see the projector itself, so one that is switched off or on the
  wrong input may not be noticed.

- **Mix each source on its own.** Editing the speakers or a sound bus now lists every source going into it, plus
  **Overall** for the whole mix. Give each source its own volume, delay and effects, and send it to the left side, the
  right side or both. These apply only there. The card also shows the source's own channels; a change to those changes
  the source everywhere.
- **Sound over HDMI.** If a screen or projector can play sound, route a source to that output and it is heard there.
- **Camera or microphone blocked by Windows?** If you pick one that Windows has switched off, the app says so and
  opens the right Windows setting.

- **The speakers have their own settings.** Choose where the sound comes out, and set its volume, delay, channels and
  effects.
- **Add as many speakers as you like.** In Settings · Routing, press **+** above Outputs and choose **Speaker**. Pick any
  sound device on the computer, set its volume, delay and effects, then drag a sound bus to it. Each speaker plays on its
  own device, so one bus can play on several at once (a hall, an overflow room, headphones for the booth).
- **A cleaner Add-output list.** The **+** above Outputs now opens a tidy card that groups the choices into screens and
  video, sound, and record and stream. **Recording** and **Streaming** are one choice each and open a small window where
  you pick the preset, so the card stays the same size however many presets you make.
- **Nothing can be used twice by mistake.** A sound device that is already playing, or a recording or streaming preset
  another output already has, is shown with who has it and cannot be picked. Only one recording runs at a time, two
  outputs cannot stream to the same channel at once, and a duplicated output starts without a sound device or preset.
- **The sound effects are easier to use, and they work.** Each effect has its own tile with a switch, and the equalizer
  has a slider for each pitch range.
- **Hear any output on the speakers.** In Settings · Routing, drag from an output (a screen, NDI, a recording or a
  stream) to the Speakers card to hear what it carries, including a video or sound file you play. Right-click the line
  to take it off. Screens are connected by default; recordings, streams and NDI are not. If no output with media is
  connected, the speakers stay silent for media.

## Improvements

- **Show a live camera or screen on an output in one press.** If what you put on air isn't connected to an output yet,
  that output's monitor tile says so and has a **Show it here** button. Press it and the picture appears there, without
  going to Settings · Routing.
- **You are told when a bus won't appear on any output.** Click a bus, or press GO LIVE, and if none of your outputs
  would show its picture a message says so and what to press.
- **The messages that need you come first.** A message with a button, or a problem, no longer waits behind an ordinary
  one such as "Going live…".
- **Media · Buses shows only the buses you choose.** Press **Add Bus** to put a bus in the list, and right-click it and
  choose **Remove from this list** to take it out again. Removing it from the list does not delete it.
- **A bus is only deleted in Audio & Video.** In Settings · Routing and on the Media tab you can take a bus off the page,
  but not delete it by mistake. Deleting several cards at once in Routing leaves the buses alone.
- **Choose which outputs show dynamic shows.** In Settings · Routing each output can now show or leave out dynamic
  shows (the **D** button on its card), so a feed such as a lower third can stay clear of them.
- **Sound meters say Mono or Stereo,** on microphones and video sources, and every bus and video source card now has a meter.
- **Settings has a simpler top bar.** While Settings is open only the menu row shows, so the buttons for the main screen
  are out of the way.
- **NDI comes back after a network drop.** You are told when the network drops, and the NDI outputs start again by
  themselves when it returns.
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
- **Recordings live in the app's own folder, and you can move them.** Video goes into `recordings\video` and sound into
  `recordings\audio`. Settings · Recording & Streaming shows both and lets you choose a different folder for each. A preset can still
  name its own folder, and a new preset starts with the folder you last used. Updating the app leaves your recordings
  where they are.
- **A tidier Recording & Streaming page.** The two save folders sit side by side, and each preset is a card that
  shows its format at a glance and whether Routing uses it. A **⋮** button on each card offers Edit, Duplicate and Delete.
  The **Add preset** window matches: pick Recording, Audio or Streaming from three cards, then fill in the grouped fields.
- **Tidier pop-up windows throughout.** Adding and editing outputs, sources, buses and styles, choosing templates and
  colours, New show, Import and the other pop-ups now share that look: a short line saying what the window is for, and
  related settings grouped together. A pop-up now always opens in front of the one before it, and notices stay readable
  on top.
- **Adding a style in Routing.** The **+** on the Styles column opens **Select style**: see every style, pick one for the
  board, or make a new one there. The pencil on a style takes you straight to editing it.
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

- **Exact search finds the whole sentence.** In Scripture, The Table and the search for everything, Exact could miss a
  sentence that was there and show paragraphs with only its last few words, most often when the sentence had a word like
  *don't* in it, a quotation mark, a dash or "…". It now finds the sentence, and when it does, that is all it shows.
- **You don't need to type apostrophes or commas.** *dont* finds *don't*, *gods word* finds *God's word*, and *144000*
  finds *144,000*.
- **Words close together come first.** Searching *came from the west* shows the verse or paragraph that says it first,
  then ones with the words close together, then ones where they are far apart.
- **A bus keeps its live picture when you put it on air.** Its card on the Media tab went black the moment it went on
  air. It now keeps showing the camera, screen or NDI feed, with a purple ring while the picture is starting.
- **A bus's status light says the same thing everywhere.** The light for one bus could be green on one page and a
  different colour on another. Every page, including Add Bus, now shows the same one.
- **Connecting an NDI source to a bus no longer crashes the app.** Right after adding an NDI source in Audio & Video
  and connecting it to a bus, the app could freeze for several seconds and then close.
- **No more crash when you press Next as a new song goes on air.** Pressing Next or Previous, or jumping to a verse, at
  the same moment the outputs switched to what you had just picked could close the app.
- **No more crash after sermons are indexed.** After importing sermons, the app could crash in the background as it
  finished preparing them for search.
- **The L and R sound lights move when sound is coming in.** In Settings · Routing they stayed still, with the lines
  not moving, and on the Media tab a bus's L and R only moved after you clicked its card. They now show the same level
  everywhere.
- **Fast scrolling gets to the end.** In Scroll mode, holding an arrow key or spinning the wheel could stop a few lines
  short of the last verse or paragraph, or leave its label behind.
- **The two search boxes in Scripture and The Table.** The words search now remembers what you typed, even after closing the app, and typing in the
  search at the top shows that box's results straight away.
- **What you are showing stays when you change tabs.** Opening The Table or Scripture could wipe a dynamic show off the
  outputs and take it out of the centre preview. It now stays in both until you click something in another tab.
- **A dynamic show is still there when you come back.** After switching tabs while one was on air, the centre preview
  showed the show's code instead of its picture.
- **Each tab offers only its own templates.** Scripture, The Table, shows and buses list just the templates made for
  them, including in a style's settings. A template of the wrong kind that was picked before is no longer used.
- **Two HDMI outputs stay on their own screens.** One screen could be left without a picture: two identical
  monitors or projectors were treated as one, an output set to a larger resolution than its screen spilled over onto
  the next one, and a window that Windows moved after a cable or power blip stayed where it landed. An output also
  keeps its screen now when the app is started with that screen switched off.
- **Scripture History shows a new chapter straight away.** A chapter you had never used or starred before was saved but
  did not appear in History, Favourite or Frequently used until the app was restarted. And when your history is all
  outside the chosen time, the list now says so instead of saying nothing was ever opened.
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
- **Esc closes a show on the centre page.** With rows selected in a list, the first Esc only cleared the selection and
  the show stayed open over the Table's and Scripture's centre preview. One Esc now clears the selection and closes the
  show, so the preview behind it shows.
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
