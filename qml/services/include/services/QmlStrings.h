#pragma once

// ============================================================================
// qstr — std::string to QString
// ============================================================================
// Every QML service carried its own copy of this one-liner. QString::fromStdString
// is QString::fromUtf8, which is what all the copies relied on.

#include <QString>
#include <string>

inline QString qstr(const std::string &s) { return QString::fromStdString(s); }
