# VGRPresenter — Product update

# VGRPresenter 0.1.5

## What Is New

- **A cleaner Edit screen.** The editing panels now look like the right-click menu: the same typeface at a size that is
  easy to read, roomier rows and buttons, rounded cards and a colour for each kind of icon. **Items**, **Text**,
  **Media** and **Slide** are tabs with icons, and the **+** button opens a list you read from top to bottom, with
  **Media** opening Picture, Video and Audio.
- **Search the Bible from The Table, and The Table from Scripture.** When the preacher moves from a sermon to a verse,
  stay where you are and type. In The Table, type a passage — "mark 4 35", no colon needed — and a **Scripture** line
  appears: press Enter to open it in Scripture with the verse selected, and Enter again to put it on screen. In
  Scripture, type a sermon code ("47-1100X") or words from a title and a **The Table** line does the same the other
  way. Nothing switches by itself. A name both know, like "revelation" or "mark", keeps you in your tab and adds the
  other one at the bottom of the list: click it, or arrow down to it and press Enter. A chapter or verse that does not
  exist says so, and letters typed after the passage already in the box start a new search by themselves — no need to
  press × first.
- **Quick search is split into sections.** Under the search box: **All**, **Shows**, **Scripture**, **The Table**,
  **Media** and **Settings**, each with its number of results. All shows the best two of every kind, so one long list
  of songs can no longer push the sermons or verses out of sight; pick a section (click it, or press Tab / Shift+Tab)
  to see that kind alone, with more results than before.
- **Just start typing — no click needed.** On the main screen, with nothing else open, begin typing and the search
  starts: in Scripture or The Table your words go straight into that tab's search box (numbers go after the passage
  you are on), and on any other tab Quick search opens with them. Nothing is typed anywhere while a dialog or
  Settings is open.
- **Quick search steps in when the tab has nothing.** Type a word or a few words in the Scripture or The Table search
  that are not a reference or a sermon title, pause for a moment, and Quick search opens with your words already in
  it — keep typing there. Pressing Enter does the same at once. Anything that is a reference, a sermon code or matches
  a title stays in the tab.
- **The Table's search corrects a slip of the keys.** When no sermon title has what you typed, the word you are
  typing is put right after a short pause — "reva" becomes "reve" and the Revelation sermons appear, "faht" becomes
  "fait" — and you can keep typing. Backspace is never re-corrected; Bible book names and short or unrecognisable
  words are left alone.
- **Centre preview: mouse wheel, position bar and mode tag.** Roll the mouse wheel over the big preview to look
  through the passage without putting anything on air. In Slide mode it goes slide by slide and paragraph by
  paragraph; in Scroll mode it scrolls the text line by line. That scrolling belongs to the centre preview alone:
  nothing is staged and no monitor tile or output moves, whether or not the passage is on air. The list, the selection,
  the reference label and the small preview beside it follow the paragraph or verse you scroll to, and in Scroll mode
  that small preview shows the running passage too, not a single slide. A bar down the right edge shows where you are
  in the passage: click or drag it and the preview follows your pointer. Press ‹ ›, Play or pick something else and it
  goes back to what is on the screens. A tag in its corner says whether you are in Slide or Scroll mode; click it to
  switch.
- **Play always brings the centre preview up.** If a show or template was open in the middle, pressing Play on the
  Scripture or The Table preview closes it and shows the preview, instead of doing nothing.
- **Pause and play on the monitor wall.** The button on each output's name plate is now ⏸ / ▶: it stops sending to
  that output, and the tile stays on the wall, greyed out and marked PAUSED, until you press ▶, which starts the
  output afresh — an NDI output comes back like a newly added one. Turning an output off completely — which also takes
  its tile off the wall — is the switch in Settings · Routing.
- **Dynamic shows are listed like your shows.** Under Functions, one click on a dynamic show puts it in the centre
  preview, slides and all; a double-click also adds it to your open project. To change one, right-click it and choose
  **Edit**.
- **Problem report.** If something goes wrong during a service — the window freezes, the computer runs short of memory —
  open **Settings · General → Problem report** (or **Help → Report a problem**), write a line about what happened, and
  press **Export report**. A zip lands on your Desktop with everything needed to find the cause: how the app was doing
  through the service (memory, speed, freezes, outputs), what went wrong and when — moments the window hitched or
  froze, presses that did not move the reading text, outputs that fell behind, errors — and its logs. Your shows, songs
  and stream keys are never included. The app keeps this record quietly all the time, so the report covers the whole
  service.

## Improvements

- **Icons sit straight.** Many icons across the app were drawn a little low and to the right of the words beside
  them — the **T** of the Text tab, the alignment buttons, the menus. They are now centred, the Edit tabs' icons are
  one size, the side panel's tabs and cards share the same margins, and two icons that were broken are back:
  **Paste** in the right-click menu and the **Transform** card's.

- **The window keeps answering on a busy laptop.** With several outputs live and other programs running, the window
  used to freeze for one to three seconds at a time. Those long freezes are gone: the app's own window now gets the
  computer's attention first, outputs that have no screen of their own no longer redraw an invisible picture on every
  press, and the app checks what is on air far less often when nothing has changed. In our busiest test, the time spent
  frozen fell by more than half and no freeze reached a second.
- **Memory stays steady through a long service.** The app kept every text size it had ever drawn, so memory grew by
  hundreds of megabytes over an hour of reading. Sizes not used for a few seconds are now let go, and memory holds level.
- **Going live uses less memory.** Previews nobody can see (the windows of NDI outputs, hidden monitor tiles) no longer
  hold full-size pictures — about 120 MB less with five outputs.
- **A faster start.** The app no longer redoes work at every launch for things that have not changed: Scripture's search
  is loaded from a saved copy instead of being rebuilt verse by verse, and The Table from a ready-to-use copy of the
  sermon library, with its notes and highlights in a small file of their own. On our test computer a normal start took
  about 1.2 seconds instead of more than 3.8, opening The Table about 100 ms instead of 459, and preparing the
  Scripture search about 867 ms, around three times faster than rebuilding it. The first start after an update takes
  longer while the app prepares those copies (about 858 ms for The Table's first opening); they are also rebuilt after
  you import or remove a Bible, or if a file is damaged.
- **A clearer Edit Style window.** The templates come first, one row each for Shows, Scripture and The Table, so
  it is obvious which template each kind of content uses. Under Shows, "Different template for some show
  categories" (click it to open or fold it) lists only the categories you gave their own template; "Add a category…"
  adds one. Shows in a category with a template use it, the rest use the Shows template. The "Override" switch and the
  "Category" box are gone.
- **Double-click a style in Routing to edit it.** In Settings · Routing, double-clicking a style card (or choosing
  Edit on it) now opens that style's Edit Style window on the Styles page, instead of only switching to the page.
- **One edit icon everywhere** — the pencil from the Edit tab at the top of the window now marks every edit button
  (template cards, overlays and templates in the library, the slide menu).
- **Notes and highlights in The Table save instantly.** Each one used to rewrite the whole sermon library (over 100 MB);
  now only the small notes file is written. Your existing notes move into it by themselves on the first start.
- **Scripture lookups are lighter.** Showing a passage, searching for a reference or formatting verses no longer copies
  the whole Bible each time.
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

- **The tab search lets go when you click elsewhere.** After typing in a tab's search box, clicking the preview, a
  list, another tab or anywhere else now leaves the box: the arrow keys and Enter work on what you clicked, and typing
  again goes straight back into the search.
- **A song is no longer buried under its own song book.** Searching "only believe" with a folder called "Only Believe
  SongBook" listed every song in that folder as a full match, with the song "Only Believe" lost among them. Songs whose
  own name carries your words now come first, in Quick search and in the Shows tab. Songs listed only because of their
  folder's name follow at the end, marked **In folder** in Quick search.
- **Enter no longer sends the old selection after you typed something else.** With words typed in the Scripture or
  The Table search and nothing picked from the results, Enter used to put the previously selected verse or paragraph on
  screen. It now opens Quick search with your words instead.
- **Phrases can be typed in the Scripture search.** Typing "in the beginning" or "I am the door" used to jump to a
  book name after the first letters and swallow the rest. The letters you type now stay as a phrase; typing a
  reference like "gen 3" still completes the book name.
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
