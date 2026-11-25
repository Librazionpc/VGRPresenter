# VGRPresenter — Product update

# VGRPresenter 0.1.4

## What Is New

- **Centre preview.** Hover the preview in Scripture or The Table and press Play: the passage opens big in the middle
  of the window, filling it. Press Close to put the start page back. Each tab remembers whether you left it open, and a
  fresh start still shows the start page until you pick something.

## Improvements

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

- **VGRPresenter-Setup-0.1.3.exe** (recommended installer).
- **VGRPresenter-win64.zip** (portable version; unzip it and open the app).

Requires Windows 10 or newer.
