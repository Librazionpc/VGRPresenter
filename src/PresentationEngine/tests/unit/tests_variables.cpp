#include "TestHarness.hpp"
#include "modules/presentation/BookFill.hpp"
#include "modules/presentation/SceneBuilder.hpp"
#include "modules/presentation/VariableText.hpp"
#include "modules/rendering/RenderEngine.hpp"
#include "modules/rendering/RenderObject.hpp"

#include <string>

namespace p = bps::presentation;
namespace r = bps::rendering;

// ---------------------------------------------------------------------------
// A {variable_<id>} token draws the Functions variable, and nothing when off
// ---------------------------------------------------------------------------
// The metadata card offers one chip per variable; dropping it puts the token on a
// slide. That token used to be a dead placeholder (the fill knew no such name).
// These checks pin the contract the fill now answers: the variable's text, read
// LIVE, empty while switched off, and empty (not literal braces) for an id that no
// longer exists.
void TestVariablesDrawOnAir() {
    p::BookValues v;
    p::SetVariables({ { "v1", "Faith Is The Substance", true },
                      { "v2", "hidden", false } });

    CHECK(p::FillTokens("{variable_v1}", v) == "Faith Is The Substance");
    CHECK(p::FillTokens("Speaker: {variable_v1}", v) == "Speaker: Faith Is The Substance");

    // Switched OFF draws nothing: the switch's whole point. The chip stays on the
    // slide (its token is the item's text), the text does not.
    CHECK(p::FillTokens("{variable_v2}", v).empty());
    CHECK(p::FillTokens("A {variable_v2} B", v) == "A  B");

    // A variable deleted since the slide was written answers EMPTY — never braces
    // left standing on air.
    CHECK(p::FillTokens("A{variable_gone}B", v) == "AB");

    // Recognition: the scene builder only fills a block it knows carries tokens.
    CHECK(p::HasTokens("{variable_v1}"));
    CHECK(p::HasTokens("name: {variable_v1}"));

    // Read LIVE — the same slide, after the variable is edited, draws the new text
    // (that is what makes a rename/edit visible without rebuilding the slide).
    p::SetVariables({ { "v1", "Faith", true } });
    CHECK(p::FillTokens("{variable_v1}", v) == "Faith");

    p::SetVariables({});
}

// ---------------------------------------------------------------------------
// A LIST variable draws its derived words, honours the switch, and moves the revision
// ---------------------------------------------------------------------------
void TestVariablesListTexts() {
    p::BookValues v;
    p::SetVariables({ { "L1", "", true }, { "L2", "", false } });
    const std::uint64_t before = p::VariableRevision();

    CHECK(p::SetListTexts({ { "L1", "47-1100X [1, 3-5]\n53-0217 [2]" }, { "L2", "hidden" } }));
    CHECK(p::VariableRevision() > before);
    CHECK(p::FillTokens("{variable_L1}", v) == "47-1100X [1, 3-5]\n53-0217 [2]");
    CHECK(p::FillTokens("{variable_L2}", v).empty());   // the settings layer's switch still rules

    // The same texts again are not a change (the outputs must not repaint for nothing).
    const std::uint64_t same = p::VariableRevision();
    CHECK(!p::SetListTexts({ { "L1", "47-1100X [1, 3-5]\n53-0217 [2]" }, { "L2", "hidden" } }));
    CHECK(p::VariableRevision() == same);

    // A list with no words yet draws nothing, and an id the settings layer lacks stays unknown.
    CHECK(p::SetListTexts({}));
    CHECK(p::FillTokens("{variable_L1}", v).empty());
    bool found = true;
    CHECK(p::VariableText("ghost", &found).empty() && !found);

    p::SetVariables({});
}

// ---------------------------------------------------------------------------
// The slide ALREADY ON AIR draws the edited variable, without being re-picked
// ---------------------------------------------------------------------------
// A scene's text is fixed when the scene is BUILT, and the built scene is cached by
// id — so an edit used to leave the outputs drawing the words they were built with,
// for ever. Two things have to hold, and both were missing:
//   1. a slide's OWN blocks resolve {variable_<id>} (only template blocks did), and
//   2. a changed catalog is a different scene (the id carries its revision), so the
//      rebuild the live loop asks for actually produces a new picture.
void TestVariablesRepaintOnEdit() {
    p::Presentation pres;
    pres.id = "pres-varrepaint";
    p::Slide slide;
    slide.id = "slide-1";
    slide.title = "Variables";
    p::ContentBlock block;
    block.id = "b0";
    block.kind = "text";
    block.text = "Speaker: {variable_v1}";
    block.x = 100;
    block.y = 800;
    block.width = 1200;
    block.height = 140;
    slide.blocks.push_back(block);
    pres.slides.push_back(slide);

    p::SceneBuilder builder;
    r::RenderEngine& engine = r::RenderEngine::Instance();
    const p::OutputStyleSpec style;

    const auto sceneText = [&engine](const std::string& sceneId) {
        std::string all;
        for (const r::RenderObject* obj : engine.CollectObjects(sceneId))
            if (const auto* text = dynamic_cast<const r::TextObject*>(obj))
                all += text->Text();
        return all;
    };

    p::SetVariables({ { "v1", "AAA", true } });
    auto first = builder.BuildSlideScene(pres, slide, style, engine);
    CHECK(first.ok());
    if (!first.ok())
        return;
    CHECK(sceneText(first.value()).find("Speaker: AAA") != std::string::npos);

    // The edit: the same slide, the same call the live loop makes, new words.
    p::SetVariables({ { "v1", "BBB", true } });
    auto second = builder.BuildSlideScene(pres, slide, style, engine);
    CHECK(second.ok());
    if (!second.ok())
        return;
    CHECK(second.value() != first.value());   // a rebuild, not the cached scene
    CHECK(sceneText(second.value()).find("Speaker: BBB") != std::string::npos);
    CHECK(sceneText(second.value()).find("AAA") == std::string::npos);

    // Re-publishing the same list is NOT an edit: the scene stays the one it is.
    p::SetVariables({ { "v1", "BBB", true } });
    auto third = builder.BuildSlideScene(pres, slide, style, engine);
    CHECK(third.ok() && third.value() == second.value());

    // Switched off draws nothing — on a slide's own block too.
    p::SetVariables({ { "v1", "BBB", false } });
    auto off = builder.BuildSlideScene(pres, slide, style, engine);
    CHECK(off.ok());
    if (off.ok())
        CHECK(sceneText(off.value()).find("BBB") == std::string::npos);

    p::SetVariables({});
}