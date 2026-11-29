# VGRPresenter — Product update

# VGRPresenter 0.1.4

## What Is New

- **History.** The Table and Scripture each keep a History of what you used: every sermon or chapter, with the
  paragraphs or verses that actually went on air. Pick a day, or narrow it to a time (for example 10:00 to now), and
  the list shows just that service. Switch off anything you don't want to keep. Press **Service started now** at the
  top of the window when a service begins, and both tabs count from that moment.
- **Variables.** Send your History to a variable in one click, or switch on **Auto** and it fills itself as you go
  through the service, adding only what is new or changed. The variable you chose is remembered, even after you
  rename it. Put a variable on a slide and it always shows its latest words.
- **Turn your History into a slide show.** **Make show** builds a show from what you read, one slide for each
  paragraph or verse. Every slide keeps the look of the tab it came from — The Table's or Scripture's template —
  on the Show page, the monitors and the outputs alike. The show is named after what is in it (for example
  "Genesis 1 — Fri 27 Nov 2026"), kept in a fixed **Converted history** category under Unlabeled, and pressing
  Make show again updates that same show instead of making a new copy — your own edits stay.
- **Dynamic shows.** Under Functions, design a show freely on the Edit canvas and it goes on air exactly as you placed
  it, with live variables and clocks. They are listed like your shows — one click shows a dynamic show in the centre
  preview, slides and all; a double-click opens it to edit.
- **Max lines and Max words on any text.** Right-click a text or a variable on the Edit canvas and give it a limit.
  When its words go over, the slide plays as several slides: that text shows its next lines on each, and everything
  else on the slide stays exactly where it is. A list variable that grows during the service simply spreads over more
  slides.
- **Centre preview.** Hover the preview in Scripture or The Table and press Play: the passage opens big in the middle
  of the window, filling it. Press Close to put the start page back. Each tab remembers whether you left it open, and a
  fresh start still shows the start page until you pick something.
- **Problem report.** If something goes wrong during a service — the window freezes, the computer runs short of memory —
  open **Settings · General → Problem report** (or **Help → Report a problem**), write a line about what happened, and
  press **Export report**. A zip lands on your Desktop with everything needed to find the cause: how the app was doing
  through the service (memory, speed, freezes, outputs), what went wrong and when — moments the window hitched or
  froze, presses that did not move the reading text, outputs that fell behind, errors — and its logs. Your shows, songs
  and stream keys are never included. The app keeps this record quietly all the time, so the report covers the whole
  service.

## Improvements

- **The window keeps answering on a busy laptop.** With several outputs live and other programs running, the window
  used to freeze for one to three seconds at a time. Those long freezes are gone: the app's own window now gets the
  computer's attention first, outputs that have no screen of their own no longer redraw an invisible picture on every
  press, and the app checks what is on air far less often when nothing has changed. In our busiest test, the time spent
  frozen fell by more than half and no freeze reached a second.
- **Memory stays steady through a long service.** The app kept every text size it had ever drawn, so memory grew by
  hundreds of megabytes over an hour of reading. Sizes not used for a few seconds are now let go, and memory holds level.
- **Going live uses less memory.** Previews nobody can see (the windows of NDI outputs, hidden monitor tiles) no longer
  hold full-size pictures — about 120 MB less with five outputs.
- **A faster start.** The app no longer redoes work at every launch for things that have not changed. Scripture's search
  is ready from a saved copy instead of being rebuilt verse by verse each time, and The Table opens about four times
  faster: its notes and highlights now have a small file of their own, so the app no longer reads the whole sermon
  library just to find them. Both are rebuilt only after you import or remove a Bible, after an update, or if a file is
  damaged.
- **Notes and highlights in The Table save instantly.** Each one used to rewrite the whole sermon library (over 100 MB);
  now only the small notes file is written. Your existing notes move into it by themselves on the first start.
- **Scripture lookups are lighter.** Showing a passage, searching for a reference or formatting verses no longer copies
  the whole Bible each time.
- **Going on air from Scripture and The Table is quicker.** The slide appears first; the record of what you read
  is kept a moment later, so it never slows the press.
- **The Table opens much faster after its first visit.** It now remembers a ready-to-use copy of the sermon library,
  so opening it takes about 100 ms instead of 459 ms. The first opening after this update takes about 858 ms while
  the app prepares that copy; later openings use it directly.
- **The app starts faster.** It can reuse its saved search information instead of preparing it all over again each
  time. On the same computer, preparing the Scripture search took about 867 ms, around three times faster than
  rebuilding it. A normal app start took about 1.2 seconds instead of more than 3.8 seconds. The first start after an
  update may take longer while the app prepares its saved information.
- **NDI outputs ask much less of the computer.** Several NDI outputs on a modest laptop no longer keep it busy
  between pictures, so the window stays smooth while they send.
- **On a smaller computer the window comes first.** On a two- or four-core laptop the outputs no longer take priority
  over the app's own window, and the monitor previews, Routing and hover effects do far less work while you are live.
- **Big shows open faster on the Show page**, and searching or opening chapters starts less work behind the scenes.
- **The app is a little lighter to start.** Built-in testing tools are no longer loaded on a normal start.
- **Select many things at once.** Drag a box over empty space, or Ctrl/Shift-click, to pick several shows, overlays,
  templates, dynamic shows or variables — and in Settings, styles, routing, audio and video, recording presets and
  backups. Then move, duplicate or delete them together.
- **No more "Unsaved changes" questions during a service.** With autosave on, opening another show simply saves the
  one you were on. A new show is saved by itself as soon as it has something on it, and an empty one is never saved.
- **Rename a show from the Edit screen.** Double-click its name at the top. The file is renamed too, and if that name
  is already taken a number is added rather than replacing anything.
- **The Edit screen names the real template** the show uses, instead of always saying "Worship".
- **Deleting a category asks what to do with its shows:** keep them (they move to Unlabeled) or delete them too.
- **The Shows list on the left scrolls as one,** All, Unlabeled and Converted history included.
- **Outputs are set up in one place: Settings · Routing.** The separate Outputs page is gone.
- **Switching an output off really turns it off.** It leaves the monitor wall on the main screen and stops working
  until you switch it back on, when it returns showing what is on air. It no longer just sits there dimmed.
- **The on/off button on each output in Routing lights up when you point at it,** so it is clear you can click it.
- **Long song slides can be split by Max words per slide.** Turn on **Divide long lines** in the Shows slide options:
  a slide over the limit plays as numbered parts ("Chorus 1/2"), split between its lines and spread evenly, so a last
  line is never left alone. Your show is not changed — change the number and it re-splits at once.
- **Shows always play as slides.** Scroll is for Scripture and The Table; on the Shows tab the wall stays in Slide mode,
  and the Scroll choice you made on another tab is kept for that tab.
- **Favourite and Frequently used are full lists, with a day filter,** like History: just their content, and a day
  picker to narrow them. A favourite is filed under the day you starred it. A click opens the sermon or chapter.
- **Clicking a paragraph in History opens it** in the sermon or chapter; only its switch turns it on or off.
- **Every autosave says so** with a short notice naming the show.
- **Notices speak plainly.** Pop-up messages are only ones written for you, like "Saved" or "NDI is not sending".
  Technical messages meant for developers go quietly to the log file instead of the screen.
- **Functions opens where you left it** — Variables, Dynamic shows or any other section — even after a restart.
- **Overlays and Media are worked one at a time.** Selecting several there is switched off, and a short notice says so
  instead of leaving a selection nothing can act on.
- **Only one copy of the app runs.** Opening it again just brings the open one to the front.
- **The start-up screen no longer stays in front of everything.** Click another app and VGRPresenter keeps loading in
  the background, and it opens on the desktop you started it from.
- **Timed shows can play from the selected preview slide.** Picking a timed slide in Show Center starts its NEXT TIMER in the monitor preview without requiring Go Live, and playback continues from the picked slide when it is taken live.
- **Functions variables are easier to reach.** The New variable button floats over the list like New show and New overlay, while the list can scroll underneath it.
- **Searching The Table is fast now.** The sermon library no longer re-creates a lowercase copy of every
  sermon (~100 MB) on each keystroke: the copy is prepared once, while the library loads, and every search
  reads it. On a 1,218-sermon library a two-letter search that took about 6.5 s answers in roughly 0.4 s.
- **Opening The Table stays a single pass.** The copy is written while the library is already being read, so
  there is no second scan of the file and no extra work per search.
- **You can call off a search.** A running search in the reference pane shows a × at the top right; pressing it
  stops the search and puts the cursor back in the search box. Your place in the results list no longer jumps
  to the top when the results refresh.
- **The Table's A, S, X and M buttons and its Close are part of the search.** They sit with the search and the
  results, so what you searched stays fully usable without leaving it.
- **Each tab's reading step is its own, on air too.** A pick now tells the engine which tab it came from, so
  Scripture's step length, speed and motion apply to Scripture and The Table's to The Table instead of both
  falling back to one shared setting.

## Fixes

- **Newly connected devices appear while the app is open.** Plug in a camera, audio device or display and it becomes
  available in the device lists without restarting VGRPresenter.
- **A new install always has your shows, Bibles and The Table.** The installer offered "Install for all users", and on a
  computer that asks for an administrator account that put the shows, Bibles and sermon library into the
  administrator's folders — so the app opened with an empty library. The installer now always installs for you.
- **"Change group…" on the Edit screen names the slide.** Picking a group now also gives the slide its numbered title —
  "Verse", or "Verse 2" for the second verse in the show — with your own group names too, and the slide list shows it at
  once. Before, only the group changed, the list kept the old title, and a later edit could put the old group back.
- **Text set to fit its box now fits on the outputs too.** On NDI and the output screens a long slide could run out of
  the top and bottom of its box while the monitors showed it fitting; the outputs now size it exactly as the
  monitors do.
- **Clearing and going live again straight away is safe.** Done quickly enough, the outputs could end up drawing
  every picture twice, which made a slower computer stall.
- **Max lines no longer adds an empty slide** when a list ends with a new line.
- **Quitting while a search is still running** no longer risks a crash on the way out.
- **Screens follow a reloaded list of outputs or devices** — the monitor wall and the Settings pages used to keep the
  old one until something else changed.
- **A numbered list spread over several slides keeps counting.** With Max lines set, the second slide carries on at
  4. (or wherever the first one stopped) instead of starting again at 1.
- **History shows what was read straight away** in Scripture and The Table — the verses or paragraphs line no longer
  waits until you leave History and come back.
- **The on/off button on an output in Routing works with one click,** and two quick clicks on it no longer open the
  output's settings.
- **The HDMI screen never shows an old picture after Go Live.** Pressing Go Live clears what the screen was holding
  and shows the new picture, and a screen you closed without going off air comes back.
- **Dragging a box to select cards works in Settings · Routing.** Clicking a wire still shows what it connects.
- **Dynamic shows show their content.** Their pictures in Functions were blank, and on air a style's template could
  take their place — they now show exactly what you placed.
- **The day picker in History counts what you will actually see** for that day and time.
- **The show name in the Edit screen no longer runs under the Slide / Text edit buttons.**
- **Screens that did not refresh now do:** the warning when an output's picture stalls, the monitor wall when outputs
  are added or removed, Settings · Routing, and the group and action lists after you change them.
- **A single click in the Shows list stays in the centre preview.** It opens the show in Show Center without staging its first slide to the monitor preview or sending it on air.
- **One press of ‹ › in Scroll mode is one line.** A press that arrives while the passage's line table is still being
  measured (a fresh pick, or the text window being re-cut near the end of a passage) was answered "owed" and held, but
  only a finished glide used to play those held presses back — and a press that does not move never starts one, so the
  text sat still until more presses were made. The held press now retries on its own within a frame or two, and every
  press it could not take is logged (`LineStep … OWED` / `refused`) so a walk that will not move names its own cause.
- **Search copy and query can never disagree.** The lowercasing of the saved sermon text and the lowercasing of
  what you type are now one shared routine, so they can't drift apart and silently miss a match.
- **Tighter result rows in the reference pane** — each match's reference and snippet share one compact row, so
  more matches fit in the list without scrolling.
- **Each reference-pane tab keeps its own settings.** Scripture and The Table already kept separate numbers, split
  and templates; the column widths were still one shared set, so widening a column in one tab moved the other tab's
  columns. Every tab remembers its own now, and the widths you already have are carried over.
- **Word splitting in The Table is explicit.** A passage's searchable words are separated by a plain zero byte
  rather than a character literal an escape can change, so a rebuild cannot quietly split sermons into different
  words than the ones that were indexed.

## Windows downloads

- **VGRPresenter-Setup-0.1.4.exe** (recommended installer).
- **VGRPresenter-win64.zip** (portable version; unzip it and open the app). It starts empty — no shows, Bibles or
  sermon library come with it; use the installer for those.

Requires Windows 10 or newer.
