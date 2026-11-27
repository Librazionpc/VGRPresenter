#!/usr/bin/env node
// History's time window — tests for qml/components/HistoryWindow.js, the arithmetic behind the History
// header (Today = the current service, the From/To window, the quick buttons, a new service starting).
//
//   node tools/tests/history_window_test.mjs        (or: ctest -R history_window)
//
// The library is QML's (`.pragma library`); that one line is not JavaScript node knows, so it is dropped
// and the rest is run as-is — the functions tested here are the very ones the pane calls.

import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { join } from "node:path";

const root = join(fileURLToPath(new URL(".", import.meta.url)), "..", "..");
const source = readFileSync(join(root, "qml", "components", "HistoryWindow.js"), "utf8")
    .replace(/^\s*\.pragma\s+library\s*$/m, "");
const W = new Function(source + `
    return { dayStartOf, dayEndOf, serviceStart, range, inRange, clockText, partsLabel, quickFrom, isNewService,
             withQuickWindow, windowText };`)();

let checks = 0;
const failures = [];
function check(name, actual, expected) {
    ++checks;
    const a = JSON.stringify(actual), e = JSON.stringify(expected);
    if (a !== e)
        failures.push(`${name}\n    expected ${e}\n    got      ${a}`);
}
// A local wall-clock moment (the app works in the machine's local time, and so does this test).
const at = (y, mo, d, h = 0, mi = 0) => new Date(y, mo - 1, d, h, mi).getTime();

// ---- Today = the current service, which began at the most recent From ------------------------------
// From 10:00: at 11:30 the service is this morning's; at 09:00 it is still yesterday's.
check("service start: after From today -> today", W.serviceStart(at(2026, 11, 29, 11, 30), 600), at(2026, 11, 29, 10, 0));
check("service start: before From today -> yesterday", W.serviceStart(at(2026, 11, 29, 9, 0), 600), at(2026, 11, 28, 10, 0));
check("service start: exactly at From -> today", W.serviceStart(at(2026, 11, 29, 10, 0), 600), at(2026, 11, 29, 10, 0));

// A 22:00 service runs past midnight: at 01:00 it is still Sunday's service (no reset at midnight).
const sun22 = at(2026, 11, 29, 22, 0);
check("late service: 01:00 is still Sunday 22:00", W.serviceStart(at(2026, 11, 30, 1, 0), 1320), sun22);
check("late service: window runs on to the next 22:00", W.range("today", 1320, -1, at(2026, 11, 30, 1, 0)),
      { from: sun22, to: at(2026, 11, 30, 22, 0) });
check("late service: a sermon at 23:40 Sunday is in it", W.inRange(at(2026, 11, 29, 23, 40), W.range("today", 1320, -1, at(2026, 11, 30, 1, 0))), true);
check("late service: a sermon at 21:00 Sunday is not", W.inRange(at(2026, 11, 29, 21, 0), W.range("today", 1320, -1, at(2026, 11, 30, 1, 0))), false);

// A fixed To earlier than From crosses midnight: 22:00 - 01:00.
check("To before From crosses midnight", W.range("today", 1320, 60, at(2026, 11, 29, 23, 0)),
      { from: sun22, to: at(2026, 11, 30, 1, 0) });
// A fixed To after From stays in the day: 10:00 - 12:00.
check("10:00 - 12:00", W.range("today", 600, 720, at(2026, 11, 29, 11, 0)),
      { from: at(2026, 11, 29, 10, 0), to: at(2026, 11, 29, 12, 0) });

// ---- a NEW service starts the variable fresh; midnight inside a service does not --------------------
check("new service: Sunday 22:00 -> Monday 01:00 is the same", W.isNewService(sun22, at(2026, 11, 30, 1, 0), 1320), false);
check("new service: Sunday 22:00 -> Monday 22:30 is new", W.isNewService(sun22, at(2026, 11, 30, 22, 30), 1320), true);
// Set up in Sunday's 10:00 service, opened on Wednesday at 09:00: the latest service is Tuesday's 10:00,
// a later one than Sunday's, so the variable starts fresh.
const sun10 = at(2026, 11, 29, 10, 0);
check("opened Wednesday 09:00: a later service than Sunday's", W.isNewService(sun10, at(2026, 12, 2, 9, 0), 600), true);
check("opened Sunday 12:00: Sunday's own service", W.isNewService(sun10, at(2026, 11, 29, 12, 0), 600), false);
check("nothing remembered yet is never 'new'", W.isNewService(0, at(2026, 11, 29, 12, 0), 600), false);

// ---- one calendar day, and All dates ------------------------------------------------------------------
const day = at(2026, 11, 29);
check("calendar day, whole", W.range(String(day), 0, -1, at(2026, 12, 5)), { from: day, to: at(2026, 11, 30) });
check("calendar day, 09:00 - now", W.range(String(day), 540, -1, at(2026, 12, 5)), { from: at(2026, 11, 29, 9, 0), to: at(2026, 11, 30) });
check("calendar day, end before start is empty", W.range(String(day), 600, 540, at(2026, 12, 5)),
      { from: at(2026, 11, 29, 10, 0), to: at(2026, 11, 29, 10, 0) });
check("all dates: no window", W.range("all", 600, 720, at(2026, 12, 5)), { from: 0, to: 0 });
check("all dates: everything is in", W.inRange(at(2020, 1, 1), W.range("all", 0, -1, 0)), true);
check("window: From is in", W.inRange(at(2026, 11, 29, 10, 0), { from: at(2026, 11, 29, 10, 0), to: at(2026, 11, 29, 12, 0) }), true);
check("window: To is out", W.inRange(at(2026, 11, 29, 12, 0), { from: at(2026, 11, 29, 10, 0), to: at(2026, 11, 29, 12, 0) }), false);

// ---- quick buttons -----------------------------------------------------------------------------------
check("Started now at 10:07 -> From 10:07", W.quickFrom("now", 607), 607);
check("Last 2 h at 14:00 -> From 12:00", W.quickFrom("2h", 840), 720);
check("Last 2 h at 01:00 -> From 23:00 (over midnight)", W.quickFrom("2h", 60), 1380);
check("All day -> From 00:00", W.quickFrom("day", 840), 0);
// Started now at 10:00 = "10:00 - Now": a sermon at 10:30 is in, one at 09:59 is not.
const startedNow = W.range("today", W.quickFrom("now", 600), -1, at(2026, 11, 29, 10, 0));
check("Started now: 10:30 is in", W.inRange(at(2026, 11, 29, 10, 30), startedNow), true);
check("Started now: 09:59 is out", W.inRange(at(2026, 11, 29, 9, 59), startedNow), false);

// ---- the top bar's quick buttons: they move The Table's window and keep everything else --------------
const saved = JSON.stringify({ auto: true, target: "var5", day: "1764374400000", lastStart: 5, from: 0, to: 720, override: true });
const moved = JSON.parse(W.withQuickWindow(saved, "now", 600));
check("top bar Started now: today, 10:00 - Now", [moved.day, moved.from, moved.to], ["today", 600, -1]);
check("top bar keeps Auto and the variable", [moved.auto, moved.target], [true, "var5"]);
check("top bar hands Scripture back to The Table's time", moved.override, false);
check("top bar on a first run (nothing saved)", JSON.parse(W.withQuickWindow("", "now", 840)), { day: "today", from: 840, to: -1, override: false });
check("top bar over an unreadable setting", JSON.parse(W.withQuickWindow("{oops", "now", 840)), { day: "today", from: 840, to: -1, override: false });
check("top bar label: 10:00 - Now", W.windowText(W.withQuickWindow("", "now", 600)), "10:00 – Now");
check("top bar label: fixed To", W.windowText(saved), "00:00 – 12:00");
check("top bar label: all dates", W.windowText(JSON.stringify({ day: "all" })), "All dates");
check("top bar label: nothing saved", W.windowText(""), "00:00 – Now");

// ---- words ------------------------------------------------------------------------------------------
check("clock 09:30", W.clockText(570), "09:30");
check("clock 00:00", W.clockText(0), "00:00");
check("clock 23:30", W.clockText(1410), "23:30");
check("parts: runs", W.partsLabel([1, 2, 3, 4, 5, 9]), "1-5, 9");
check("parts: unsorted, repeated", W.partsLabel([9, 2, 1, 2]), "1-2, 9");
check("parts: none", W.partsLabel([]), "");
check("parts: day bounds", [W.dayStartOf(at(2026, 11, 29, 15, 0)), W.dayEndOf(day)], [day, at(2026, 11, 30)]);

if (failures.length > 0) {
    console.error(`HISTORY_WINDOW: FAIL ${failures.length} of ${checks} check(s)\n  ` + failures.join("\n  "));
    process.exit(1);
}
console.log(`HISTORY_WINDOW: PASS ${checks} check(s)`);
