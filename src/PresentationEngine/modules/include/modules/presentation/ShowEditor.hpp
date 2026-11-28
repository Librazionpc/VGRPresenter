#pragma once

#include "core/common/Common.hpp"
#include "modules/presentation/PresentationTypes.hpp"

#include <optional>
#include <string>
#include <string_view>
#include <vector>

namespace bps::presentation {
class ShowEditor {
public:
    // ---- Categories ---------------------------------------------------------
    // Requires a non-empty name and, when templateId is set, an existing
    // template. An empty id is generated; a given id must be unused.
    static Result<std::string> AddCategory(Presentation& show, Category category);
    // Slides in the category become uncategorised (their content is untouched);
    // overlays scoped to the category are removed with it.
    static Result<void> RemoveCategory(Presentation& show, std::string_view id);

    // ---- Templates ----------------------------------------------------------
    static Result<std::string> AddTemplate(Presentation& show, SlideTemplate tmpl);
    // A template still assigned to categories is refused (InvalidState, naming
    // them) unless `force`: then those categories lose their template.
    static Result<void> RemoveTemplate(Presentation& show, std::string_view id, bool force = false);

    // ---- Overlays -----------------------------------------------------------
    // Category/Slide scopes require an existing target.
    static Result<std::string> AddOverlay(Presentation& show, Overlay overlay);

    // ---- Slides -------------------------------------------------------------
    // Inserts at `index` (clamped; std::nullopt = append). Its categoryId, if set,
    // must exist.
    static Result<std::string> AddSlide(Presentation& show, Slide slide,
                                        std::optional<size_t> index = std::nullopt);
    // Replaces a slide's content, keeping its id and position.
    static Result<void> UpdateSlide(Presentation& show, std::string_view id, Slide slide);
    // Overlays scoped to the slide are removed with it.
    static Result<void> RemoveSlide(Presentation& show, std::string_view id);
    static Result<std::string> DuplicateSlide(Presentation& show, std::string_view id);

    // ---- Auto-advance (FreeShow's "next timer") ------------------------------
    // How long a slide stays up before the show moves on by itself, in seconds (0 clears it; at most an hour). `ids` names the
    // slides; empty = every slide that is not hidden. An unknown id changes nothing.
    static Result<void> SetNextTimer(Presentation& show, double seconds, const std::vector<std::string>& ids = {});

    // ---- What FreeShow's slide menu does to slides -------------------------------------------------------------------------------
    // Each takes the ids of the slides it acts on; an empty list, or an id that is not in the show, is refused and nothing changes.

    // Disable / enable: a hidden slide stays in the show but is skipped when it is played.
    static Result<void> SetSlidesHidden(Presentation& show, const std::vector<std::string>& ids, bool hidden);

    // Change group: verse, chorus, pre_chorus, bridge, intro, outro, tag, break ("" = none). The slide's tag is the group and its title
    // becomes "Verse 2" - numbered by its place among the slides of that group.
    static Result<void> SetSlidesGroup(Presentation& show, const std::vector<std::string>& ids, std::string_view group);

    // Format: the words of the slides (and of their text boxes), line by line.
    enum class TextFormat : int { Uppercase = 0, Lowercase, Capitalize, Trim };
    static Result<void> FormatSlidesText(Presentation& show, const std::vector<std::string>& ids, TextFormat format);

    // Find and replace in the words of the slides; returns how many were replaced.
    static Result<size_t> ReplaceInSlides(Presentation& show, const std::vector<std::string>& ids, std::string_view find,
                                          std::string_view replacement, bool caseSensitive);

    // Cut in half: a slide with two or more lines becomes two, the second half a new slide right after it. Returns the new slides' ids.
    static Result<std::vector<std::string>> SplitSlidesInHalf(Presentation& show, const std::vector<std::string>& ids);

    // Merge: the words of the later slides join the first (by their place in the show) and those slides go.
    static Result<void> MergeSlides(Presentation& show, const std::vector<std::string>& ids);

    // Transition: how the slide comes in, and for how long (0 to 10 seconds).
    static Result<void> SetSlidesTransition(Presentation& show, const std::vector<std::string>& ids, TransitionKind kind, double milliseconds);

    // Specific outputs: the outputs the slide is for (empty = all of them). Kept with the slide.
    static Result<void> SetSlidesOutputs(Presentation& show, const std::vector<std::string>& ids, const std::vector<std::string>& outputIds);

    // ---- Content blocks on a slide (what a canvas edits) ----------------------
    // Block ids are unique within their slide; an empty id is generated ("item-N").
    static Result<std::string> AddBlock(Presentation& show, std::string_view slideId, ContentBlock block,
                                        std::optional<size_t> index = std::nullopt);
    static Result<void> RemoveBlock(Presentation& show, std::string_view slideId, std::string_view blockId);
    // A copy offset by (dx, dy), placed directly above the original; returns its id.
    static Result<std::string> DuplicateBlock(Presentation& show, std::string_view slideId,
                                              std::string_view blockId, double dx = 20, double dy = 20);
};
} // namespace bps::presentation