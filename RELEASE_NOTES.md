# VGRPresenter — Product update

# VGRPresenter 0.1.5

## What Is New

- **Dynamic shows are listed like your shows.** Under Functions, one click on a dynamic show puts it in the centre
  preview, slides and all; a double-click opens it to edit.
- **Play always brings the centre preview up.** If a show or template was open in the middle, pressing Play on the
  Scripture or The Table preview closes it and shows the preview, instead of doing nothing.
- **Centre preview: mouse wheel, position bar and mode tag.** Roll the mouse wheel over the big preview to look
  through the passage without putting anything on air. In Slide mode it goes slide by slide and paragraph by
  paragraph; in Scroll mode it scrolls the text line by line. That scrolling belongs to the centre preview alone:
  nothing is staged and no monitor tile or output moves, whether or not the passage is on air. The list, the selection,
  the reference label and the small preview beside it follow the paragraph or verse you scroll to, and in Scroll mode
  that small preview shows the running passage too, not a single slide. A bar down the right edge shows where you are
  in the passage: click or drag it and the preview follows your pointer. Press ‹ ›, Play or pick something else and it
  goes back to what is on the screens. A tag in its corner says whether you are in Slide or Scroll mode; click it to
  switch.
- **The Table's search corrects a slip of the keys.** When no sermon title has what you typed, the word you are
  typing is put right as you go — "reva" becomes "reve" and the Revelation sermons appear, "faht" becomes "fait" —
  and you can keep typing. Backspace is never re-corrected, and short or unrecognisable words are left alone.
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
- **Notices speak plainly.** Pop-up messages are only ones written for you, like "Saved" or "NDI is not sending".
  Technical messages meant for developers go quietly to the log file instead of the screen.
- **Functions opens where you left it** — Variables, Dynamic shows or any other section — even after a restart.

## Fixes

- **Newly connected devices appear while the app is open.** Plug in a camera, audio device or display and it becomes
  available in the device lists without restarting VGRPresenter.
- **A new install always has your shows, Bibles and The Table.** The installer offered "Install for all users", and on a
  computer that asks for an administrator account that put the shows, Bibles and sermon library into the
  administrator's folders — so the app opened with an empty library. The installer now always installs for you.
- **"Change group…" on the Edit screen names the slide.** Picking a group now also gives the slide its numbered title —
  "Verse", or "Verse 2" for the second verse in the show — with your own group names too, and the slide list shows it at
  once. Before, only the group changed, the list kept the old title, and a later edit could put the old group back.
- **Each tab keeps its own Slide or Scroll mode.** After a show slide (shows are always slides), coming back to
  Scripture or The Table — or picking something there — goes out in that tab's own mode again, not the show's.
- **The template you see is the template you edit.** In Scripture and The Table the centre preview follows the
  output style's template when the style names one, so the template row, its edit button and the preview agree.
  Choosing another template in that row (Use template) changes the centre preview only — the outputs keep drawing
  with their style's template — and the × beside it goes back to following the style.
- **Every output follows a template change straight away.** When a style gives a show category its own Shows
  template, changing that template (or editing its design) now updates outputs like a Lower Third NDI at once, on
  air too. Before, they kept showing the old look while the monitor tiles had already changed.
- **Pause and play on the monitor wall.** The button on each output's name plate is now ⏸ / ▶: it stops sending to
  that output, and the tile stays on the wall, greyed out and marked PAUSED, until you press ▶. Turning an output
  off completely — which also takes its tile off the wall — is the switch in Settings · Routing.
- **Double-click a style in Routing to edit it.** In Settings · Routing, double-clicking a style card (or choosing
  Edit on it) now opens that style's Edit Style window on the Styles page, instead of only switching to the page.
- **A clearer Edit Style window.** The templates come first, one row each for Shows, Scripture and The Table, so
  it is obvious which template each kind of content uses. Under Shows, "Different template for some show
  categories" (click it to open or fold it) lists only the categories you gave their own template; "Add a category…"
  adds one. Shows in a category with a template use it, the rest use the Shows template. The "Override" switch and the "Category" box are gone.
- **One edit icon everywhere** — the pencil from the Edit tab at the top of the window now marks every edit button
  (template cards, overlays and templates in the library, the slide menu).
- **Changing "Max words per slide" takes effect at once, on air too.** In Scripture and The Table the paragraph or
  verse on air is re-sent with the new split straight away — no more switching "Divide" off and on to see it.
- **Switching an output off and on again keeps everything as it was.** Turning off the main output used to leave no
  main output at all: NDI took the main screen's scroll look and scrolled too fast, even after it was switched back on.
  Now the other output stands in while it is off, and it takes over again when switched back on.
- **The reading stays where it is** when an output is switched off or on in Scroll mode, instead of jumping back to
  the start of the passage.
- **Clearing and going live again straight away is safe.** Done quickly enough, the outputs could end up drawing
  every picture twice, which made a slower computer stall.
- **The Scripture and Table lists no longer jump to the end.** After scrolling through a passage, taking a dynamic
  show's slide (or anything else that brought the selected verse back into view) could throw the list to the end of
  the chapter. It now goes to the verse. A verse row scrolled out of sight also no longer shows its pop-up over the
  big preview.
- **A paragraph's number starts its line in Scroll.** When the screen's page happened to end exactly where a paragraph
  ended, the next paragraph's number ("4 Well, …") ran on at the end of the previous line instead of starting the
  next one at the left.
- **Max lines no longer adds an empty slide** when a list ends with a new line.
- **Quitting while a search is still running** no longer risks a crash on the way out.
- **Screens follow a reloaded list of outputs or devices** — the monitor wall and the Settings pages used to keep the
  old one until something else changed.
- **A numbered list spread over several slides keeps counting.** With Max lines set, the second slide carries on at
  4. (or wherever the first one stopped) instead of starting again at 1.

## Windows downloads

- **VGRPresenter-Setup-0.1.5.exe** (recommended installer).
- **VGRPresenter-win64.zip** (portable version; unzip it and open the app). It starts empty — no shows, Bibles or
  sermon library come with it; use the installer for those.

Requires Windows 10 or newer.
