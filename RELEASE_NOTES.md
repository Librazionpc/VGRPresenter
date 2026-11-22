# VGRPresenter — Product update

# VGRPresenter 0.1.4

## Improvements

- **Searching The Table is fast now.** The sermon library no longer re-creates a lowercase copy of every
  sermon (~100 MB) on each keystroke: the copy is prepared once, while the library loads, and every search
  reads it. On a 1,218-sermon library a two-letter search that took about 6.5 s answers in roughly 0.4 s.
- **Opening The Table stays a single pass.** The copy is written while the library is already being read, so
  there is no second scan of the file and no extra work per search.
- **You can call off a search.** A running search in the reference pane shows a × at the top right; pressing it
  stops the search and puts the cursor back in the search box. Your place in the results list no longer jumps
  to the top when the results refresh.

## Fixes

- **Search copy and query can never disagree.** The lowercasing of the saved sermon text and the lowercasing of
  what you type are now one shared routine, so they can't drift apart and silently miss a match.
- **Tighter result rows in the reference pane** — each match's reference and snippet share one compact row, so
  more matches fit in the list without scrolling.

## Windows downloads

- **VGRPresenter-Setup-0.1.3.exe** (recommended installer).
- **VGRPresenter-win64.zip** (portable version; unzip it and open the app).

Requires Windows 10 or newer.
