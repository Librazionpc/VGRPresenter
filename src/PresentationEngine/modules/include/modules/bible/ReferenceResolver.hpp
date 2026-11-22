#pragma once

#include "core/common/Common.hpp"
#include "modules/bible/BibleTypes.hpp"

#include <string>
#include <string_view>
#include <vector>

namespace bps::bible {
class ReferenceResolver {
public:
    // `divider` joins a chapter to its verse numbers (the Scripture setting);
    // defaults to ":" so callers that do not care keep the canonical shape.
    static Result<PassageRef> Resolve(std::string_view text,
                                      const std::vector<BibleBook>& books,
                                      const std::string& divider = ":");

    static Result<std::vector<PassageRef>> ResolveAll(
        std::string_view text, const std::vector<BibleBook>& books,
        const std::string& divider = ":");

    // Lowercases, trims, and collapses whitespace.
    static std::string Normalize(std::string_view text);

    // Canonical abbreviation table for all 66 books, used as a fallback when a
    // Bible's book table omits an alias ("Jn", "1Co", "Ps", ...).
    static const char* CanonicalAbbreviation(std::string_view bookId);

private:
    // Parses a normalized reference body after the book name was consumed.
    static Result<PassageRef> ParseBody(const std::string& normalized,
                                        const std::string& raw,
                                        const BibleBook& book,
                                        const std::string& divider = ":");
};
} // namespace bps::bible