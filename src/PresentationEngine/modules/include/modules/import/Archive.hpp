#pragma once

// Reading what import files are wrapped in: zip archives (Quelea song packs, PowerPoint and Word files are zips of XML), and text in
// whatever encoding the program that wrote it used.

#include "core/common/Common.hpp"

#include <string>
#include <string_view>
#include <vector>

namespace bps::import {

struct ArchiveEntry {
    std::string name;   // the path inside the archive: "ppt/slides/slide1.xml"
    std::string data;   // the file's bytes, decompressed
};

// True when the bytes begin like a zip file.
bool LooksLikeZip(std::string_view bytes);

// Every file in a zip archive (folders are left out). Stored and deflated entries are read; a file bigger than `maxEntryBytes`
// once decompressed is refused (a zip bomb must not eat the machine).
Result<std::vector<ArchiveEntry>> ReadZip(std::string_view bytes, size_t maxEntryBytes = 64u * 1024u * 1024u);

// A zip archive holding these files (deflated where zlib is built in and it helps, else stored). For the problem report the
// operator sends from the field; no zip64, so the whole archive must stay under 4 GB.
// `dosDateTime` stamps every entry (MS-DOS date in the high 16 bits, time in the low 16); 0 = 1980-01-01 00:00.
Result<std::string> WriteZip(const std::vector<ArchiveEntry>& entries, uint32_t dosDateTime = 0);

// The text as UTF-8: a UTF-8 or UTF-16 byte order mark is honoured, valid UTF-8 is kept, anything else is read as Windows-1252
// (what the Windows song programs write).
std::string ToUtf8(std::string_view bytes);

// Decodes base64 (whitespace and padding are tolerated; anything else that is not base64 is skipped).
std::string Base64Decode(std::string_view text);

} // namespace bps::import
