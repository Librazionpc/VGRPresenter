.pragma library

// Search counts only the words: apostrophes and the comma in "144,000" never decide a match, a rank or a highlight.
// (The engine's own copy of this rule is textmatch::FoldLower in TextMatching.hpp.)

// Text or a query without them: "don’t" -> "dont", "144,000" -> "144000".
function plain(text) {
    return String(text ?? "")
        .replace(/([A-Za-z0-9])['\u2018\u2019](?=[A-Za-z])/g, "$1")
        .replace(/(\d),(?=\d{3}(?!\d))/g, "$1")
}

// The words of a query, lower-cased.
function words(query) {
    return plain(query).toLowerCase().match(/[a-z0-9]+/g) || []
}

// Does `re` match the text as printed ("God" in "God's") or as searched ("Gods" in "God's")?
function test(re, text) {
    return re.test(text) || re.test(plain(text))
}

// A regex fragment that finds `word` in printed text, whatever marks are printed inside it.
function pattern(word) {
    return String(word).split("").map((c) => c.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")).join("['\u2018\u2019,]?")
}
