#pragma once

#include <cstdint>
#include <string>
#include <string_view>
#include <unordered_map>
#include <vector>

namespace bps::presentation {

// ONE variable of the Functions pane, as the fill needs it: the ID the slide's
// token names, the text it holds, and whether it is switched ON.
struct VariableEntry {
    std::string id;
    std::string text;
    bool enabled = true;

    bool operator==(const VariableEntry&) const = default;
};

// The Functions pane's text variables, held process-wide while the app runs.
//
// Why a catalog and not a BookValues field: a variable is not slide data — it is
// the operator's own text, living in the app's settings (`session.functionsVariables`)
// and edited on Functions · Variables while slides that already carry
// `{variable_<id>}` are built and possibly on air. Every composition (the outputs,
// the monitor tiles, the preview) resolves through Resolve() -> VariableText(), so
// an edit shows up on the next composition with no slide rebuild and nothing to
// invalidate. SettingsService publishes the list at load and again whenever that key
// changes — the same stored array the metadata card draws its chips from, so the two
// can never disagree.
//
// Thread upkeep: published on the interface thread, read wherever composition runs.
void SetVariables(std::vector<VariableEntry> entries);

// THE LIST VARIABLES' TEXT — a second, separate layer. A LIST variable (today's History pushed
// into a named variable, Functions · Variables) keeps its entries in its own store; what a slide
// draws for it is those entries' words, one per line, DERIVED here from that store and never saved
// with the settings (so the settings' 4,096-character cap cannot cut a long list). The settings
// layer still owns the variable's name and its on/off switch; this layer only supplies the words
// for an id that layer lists. Replaces the whole map; returns true when it actually changed.
bool SetListTexts(std::unordered_map<std::string, std::string> texts);

// The text `id` currently draws: "" when the variable is switched OFF (that is what
// the switch means) and "" for an id nobody has any more. `found` reports whether a
// variable of that id exists at all, which is what lets the fill treat a deleted
// variable's token as an empty answer instead of leaving braces standing on air.
std::string VariableText(std::string_view id, bool* found = nullptr);

// How many times the catalog has actually CHANGED — re-publishing the same list is
// not a change. A built scene's text is fixed ({variable_<id>} is resolved while the
// scene is BUILT), so a scene's identity carries this: an edit must be a different
// scene, or the outputs keep drawing the words they were built with.
std::uint64_t VariableRevision();

} // namespace bps::presentation
