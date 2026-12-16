#pragma once

// WHAT A DISPLAY IS CALLED — one rule for the whole app (the HDMI output roster, the engine's display list,
// display capture). Read only on the interface thread (QScreen lives there).
//
// Windows names an external display after its MODEL (QScreen::name()), so two identical projectors are both
// "DELL P2422H": told apart by name alone they were ONE display — one output took it from the other, or both
// windows opened on the first and the second got nothing. So the key carries the display's serial number,
// and where displays of one name have no serial of their own, its place on the desktop. A display with a
// name of its own and no serial keeps the plain name. (Moved here from OutputListModel in the Qt 6.12
// migration, so the engine's IMonitor list uses the very same keys as the output windows.)

#include <QString>

class QScreen;

namespace bps::platform::qtscreens {

// The display's own name (its model on Windows, the connector on Linux). Never empty: a compositor that
// reports no output name falls back to the model, so two screens can never share the empty key.
QString ModelName(const QScreen* screen);
// The connector a display name means, in ONE form for every source of the name. The kernel's /sys entry is
// "card0-HDMI-A-1", its DRM connector "HDMI-A-1", and X11 and Wayland call the same one "HDMI-1" (a few
// compositors keep the "A"): all four answer "HDMI-1" here. A name that is not a connector (a Windows model
// name, "DELL P2422H") comes back unchanged, so this is safe to compare for any display label.
QString ConnectorName(const QString& name);
// Its serial number, "" when it reports none.
QString Serial(const QScreen* screen);
// Its top-left on the virtual desktop, "x,y".
QString Place(const QScreen* screen);
// The roster key: "name", "name|sn:<serial>" or "name|at:<x,y>" (see above).
QString Key(const QScreen* screen);
// The connected display a key means — also a key saved by name alone — or null when it is not connected.
QScreen* Find(const QString& key);
// What the display-capture roster calls it: the name, with its place " (x,y)" when another display has the
// same name (EngineBridge builds the same label from the engine's display list).
QString DisplayLabel(const QScreen* screen);

// MIGRATION ONLY. Rosters saved before the Qt display list name a display by its Windows device name
// ("\\.\DISPLAY1"). This finds the connected display with that name — null off Windows, for any other
// text, or when that display is not plugged in — so a saved row can be rewritten to DisplayLabel() once.
QScreen* FindByWindowsDeviceName(const QString& deviceName);

} // namespace bps::platform::qtscreens
