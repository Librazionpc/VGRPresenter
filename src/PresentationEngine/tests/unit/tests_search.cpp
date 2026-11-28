#include "TestHarness.hpp"

#include "modules/search/IndexStorage.hpp"
#include "modules/search/TextMatching.hpp"

#include <algorithm>
#include <string>
#include <utility>
#include <vector>

// The index stores a posting as (term -> document id view -> numbers): the id lives ONCE, in the document
// table, and a document is taken out of only the terms it posted to. Updating, removing and restoring
// must leave no posting behind and none dangling.
void TestIndexStoragePostings() {
    namespace sx = bps::search;
    sx::IndexStorage index;
    CHECK(index.Initialize().ok());
    sx::SearchDocument a;
    a.id = "C:/Shows/Quiet Time/25-0308.vgr";            // a long id: not a small-string
    a.title = "Alpha";
    a.content = "alpha beta beta";
    sx::SearchDocument b;
    b.id = "C:/Shows/Quiet Time/25-0309.vgr";
    b.title = "Beta";
    b.content = "beta gamma";
    CHECK(index.Upsert(a) > 0);
    CHECK(index.Upsert(b) > 0);
    CHECK(index.DocumentCount() == 2);
    CHECK(index.DfOf("beta") == 2);
    CHECK(index.LookupDocIds("alpha").size() == 1 && index.LookupDocIds("alpha")[0] == a.id);
    {
        const auto tf = index.LookupTf("beta");
        size_t forA = 0;
        for (const auto& t : tf) if (t.docId == a.id) forA = t.tf;
        CHECK(forA == 2);                                // "beta" twice in A's content
    }

    // Re-index A with different words: the old terms lose A, the new ones gain it, B is untouched.
    sx::SearchDocument a2 = a;
    a2.content = "delta";
    a2.title = "Delta";
    CHECK(index.Upsert(a2) > 0);
    CHECK(index.DocumentCount() == 2);
    CHECK(index.DfOf("alpha") == 0);
    CHECK(index.DfOf("delta") == 1);
    CHECK(index.DfOf("beta") == 1);                      // only B now
    CHECK(index.LookupDocIds("beta")[0] == b.id);

    // Remove B: nothing of it is left, and a lookup of its terms is empty.
    CHECK(index.Remove(b.id).ok());
    CHECK(index.DocumentCount() == 1);
    CHECK(index.DfOf("beta") == 0 && index.DfOf("gamma") == 0);
    CHECK(!index.Remove(b.id).ok());                     // gone: refused, not a crash

    // A snapshot restores to the same postings.
    const std::string snapshot = index.Snapshot();
    sx::IndexStorage again;
    CHECK(again.Initialize().ok());
    CHECK(again.Restore(snapshot).ok());
    CHECK(again.DocumentCount() == 1);
    CHECK(again.DfOf("delta") == 1);
    CHECK(again.LookupDocIds("delta")[0] == a.id);

    // Shutdown lets everything go without touching a freed id (the release runs on its own thread).
    CHECK(index.Shutdown().ok());
    CHECK(again.Shutdown().ok());
}

// THE SAVED INDEX (ExportType / ImportType — what the Bible loads at startup instead of re-indexing): a type's part of
// the index, saved and loaded back with no tokenizing, must answer EXACTLY as the freshly indexed one does; another
// type's postings stay out; damaged bytes and a document already indexed are refused with nothing changed.
void TestIndexStorageSavedType() {
    namespace sx = bps::search;
    const auto verse = [](std::string id, std::string text, std::string bible) {
        sx::SearchDocument d;
        d.id = std::move(id);
        d.type = "bible";
        d.title = "John 3:16";
        d.content = std::move(text);
        d.author = bible;
        d.language = "en";
        d.source = std::move(bible);
        d.metadata["k"] = "v";
        d.tags = {"t1"};
        return d;
    };
    sx::IndexStorage fresh;
    CHECK(fresh.Initialize().ok());
    sx::SearchDocument song;
    song.id = "song:1";
    song.type = "song";
    song.content = "grace grace amazing";
    CHECK(fresh.Upsert(song) > 0);                                   // another type, sharing a word
    CHECK(fresh.Upsert(verse("bible:KJV:JHN:3:16", "For God so loved the world, that he gave", "KJV")) > 0);
    CHECK(fresh.Upsert(verse("bible:KJV:JHN:3:17", "For God sent not his Son into the world", "KJV")) > 0);
    CHECK(fresh.Upsert(verse("bible:KJV:EPH:2:8", "For by grace are ye saved through faith; grace", "KJV")) > 0);

    const std::vector<uint8_t> saved = fresh.ExportType("bible");
    CHECK(!saved.empty());
    const std::string_view bytes(reinterpret_cast<const char*>(saved.data()), saved.size());

    sx::IndexStorage loaded;
    CHECK(loaded.Initialize().ok());
    CHECK(loaded.Upsert(song) > 0);                                  // the song is indexed the normal way first
    auto imported = loaded.ImportType(bytes);
    CHECK(imported.ok() && imported.value() == 3);
    CHECK(loaded.DocumentCount() == fresh.DocumentCount());
    CHECK(loaded.TotalPostings() == fresh.TotalPostings());
    for (const char* term : {"god", "world", "grace", "faith", "loved", "saved", "amazing", "for", "john"}) {
        CHECK(loaded.DfOf(term) == fresh.DfOf(term));
        auto a = fresh.LookupTf(term);
        auto b = loaded.LookupTf(term);
        const auto byId = [](const sx::IndexStorage::TermTf& x, const sx::IndexStorage::TermTf& y) { return x.docId < y.docId; };
        std::sort(a.begin(), a.end(), byId);
        std::sort(b.begin(), b.end(), byId);
        CHECK(a.size() == b.size());
        for (size_t i = 0; i < a.size() && i < b.size(); ++i) CHECK(a[i].docId == b[i].docId && a[i].tf == b[i].tf);
    }
    const auto doc = loaded.GetDocument("bible:KJV:EPH:2:8");
    CHECK(doc.ok() && doc.value().content == "For by grace are ye saved through faith; grace" && doc.value().type == "bible"
          && doc.value().source == "KJV" && doc.value().metadata.count("k") == 1 && doc.value().tags.size() == 1);
    CHECK(loaded.Corpus().totalTokens == fresh.Corpus().totalTokens);   // BM25's length normalisation

    // Another type's postings are not in the saved copy: a loaded index with no song has no "amazing" at all.
    sx::IndexStorage onlyBible;
    CHECK(onlyBible.Initialize().ok());
    CHECK(onlyBible.ImportType(bytes).ok());
    CHECK(onlyBible.DocumentCount() == 3 && onlyBible.DfOf("amazing") == 0 && onlyBible.DfOf("grace") == 1);

    // Refused, nothing changed: the same documents again; damaged bytes; nothing at all.
    CHECK(!loaded.ImportType(bytes).ok());
    CHECK(loaded.DocumentCount() == 4);
    std::string damaged(bytes);
    damaged.resize(damaged.size() / 2);
    sx::IndexStorage empty;
    CHECK(empty.Initialize().ok());
    CHECK(!empty.ImportType(damaged).ok() && empty.DocumentCount() == 0);
    CHECK(!empty.ImportType("").ok() && empty.DocumentCount() == 0);
    CHECK(fresh.Shutdown().ok() && loaded.Shutdown().ok() && onlyBible.Shutdown().ok() && empty.Shutdown().ok());
}

void TestSearchIndexing() {
    auto& eng = s::SearchEngine::Instance();
    CHECK(eng.Initialize().ok());
    CHECK(eng.Start().ok());
    s::SearchDocument song;
    song.id = "song-1";
    song.type = "song";
    song.title = "Amazing Grace";
    song.content = "Amazing grace how sweet the sound that saved a wretch like me";
    song.tags = {"hymn", "grace"};
    song.author = "John Newton";
    song.modifiedMs = 1000;
    auto terms = eng.IndexDocument(song);
    CHECK(terms.ok() && terms.value() > 0);
    CHECK(eng.DocumentCount() == 1);
    // Incremental re-index of the same doc replaces (no duplicate).
    s::SearchDocument song2 = song;
    song2.content = "Amazing grace how sweet the sound";
    CHECK(eng.IndexDocument(song2).ok());
    CHECK(eng.DocumentCount() == 1);
    // Search correctness.
    auto results = eng.Search("grace");
    CHECK(results.ok() && !results.value().empty());
    CHECK(results.value()[0].documentId == "song-1");
    auto miss = eng.Search("nonexistent-term-xyz");
    CHECK(miss.ok() && miss.value().empty());
    // Metadata filters.
    s::SearchFilter filter;
    filter.type = "song";
    auto byType = eng.Search("grace", filter);
    CHECK(byType.ok() && byType.value().size() == 1);
    filter.type = "image";
    auto wrongType = eng.Search("grace", filter);
    CHECK(wrongType.ok() && wrongType.value().empty());
    // Suggestions.
    auto sugg = eng.Suggest("ama");
    CHECK(!sugg.empty());
    // Session.
    auto sid = eng.BeginSession();
    CHECK(sid.ok());
    s::SearchEngine::SessionState st;
    st.query = "grace";
    CHECK(eng.UpdateSession(sid.value(), st).ok());
    auto back = eng.GetSession(sid.value());
    CHECK(back.ok() && back.value().query == "grace");
    // Snapshot round-trip.
    auto snap = eng.ExportIndex();
    CHECK(snap.ok() && !snap.value().empty());
    CHECK(eng.Reset().ok());   // clear cache/history
    auto restored = eng.ImportIndex(snap.value());
    CHECK(restored.ok() && restored.value() > 0);
    CHECK(eng.DocumentCount() == 1);
    // Cache hit tracking.
    auto hitsBefore = eng.CacheHits();
    (void)eng.Search("grace");
    (void)eng.Search("grace");
    CHECK(eng.CacheHits() >= hitsBefore + 1);
    CHECK(eng.ValidateIndex().ok());
    CHECK(eng.Stop().ok());
    CHECK(eng.Shutdown().ok());
}
void TestSearchRanking() {
    auto& eng = s::SearchEngine::Instance();
    CHECK(eng.Initialize().ok());
    s::SearchDocument title;
    title.id = "t";
    title.type = "song";
    title.title = "Grace";          // title match ranks higher
    title.content = "something else";
    title.modifiedMs = 1000;
    s::SearchDocument body;
    body.id = "b";
    body.type = "song";
    body.title = "Other";
    body.content = "grace in the body text only";
    body.modifiedMs = 1000;
    CHECK(eng.IndexDocument(title).ok());
    CHECK(eng.IndexDocument(body).ok());
    auto results = eng.Search("grace");
    CHECK(results.ok() && results.value().size() == 2);
    CHECK(results.value()[0].documentId == "t");   // title-ranked first
    CHECK(eng.Shutdown().ok());
}

void TestSearchFuzzyResolution() {
    using bps::search::textmatch::ContainsWord;
    using bps::search::textmatch::ContainsPhrase;
    using bps::search::textmatch::EditDistanceBounded;
    using bps::search::textmatch::ResolveWordInList;
    using bps::search::textmatch::TokenizeWords;

    // Tokenizer: punctuation-insensitive words, lower-cased.
    const auto toks = TokenizeWords("Then, friends!");
    CHECK((toks == std::vector<std::string>{"then", "friends"}));

    // Whole-word containment.
    CHECK(ContainsWord("we went", "we"));
    CHECK(!ContainsWord("we went", "e w"));
    CHECK(!ContainsWord("sweet", "we"));

    // Phrase: user order, any punctuation between, LAST word may end mid-word
    // (the "friend"->"friends" case the user called out).
    CHECK(ContainsPhrase("then, friends, this is", {"then", "friends"}));
    CHECK(ContainsPhrase("then, friends, this is", {"then", "friend"}));
    CHECK(!ContainsPhrase("then, friends, this is", {"friends", "then"}));   // order kept
    CHECK(!ContainsPhrase("then, friends, this is", {"hen", "friends"}));    // mid-word start

    // Bounded edit distance (beyond budget returns maxDist+1).
    CHECK(EditDistanceBounded("thn", "then", 2) == 1);        // insert 'e'
    CHECK(EditDistanceBounded("frend", "friend", 2) == 1);
    CHECK(EditDistanceBounded("frind", "friend", 1) == 1);    // insert 'e': the dropped-letter shape
    CHECK(EditDistanceBounded("frind", "friend", 0) == 1);    // over budget

    const std::vector<std::string> vocab{"then", "friends", "friend", "the", "find", "ghost"};
    const auto asTyped = ResolveWordInList("friends", vocab);   // (braces protect the comma)
    CHECK((asTyped.weight == 1.0 && asTyped.word.empty()));
    const auto completed = ResolveWordInList("frien", vocab);   // incomplete word
    CHECK((completed.word == "friend" || completed.word == "friends"));
    // "friendz" is 1 edit from BOTH friend and friends (equal distance, equal
    // list frequency): the tie goes to the first in the list — deterministic.
    CHECK(ResolveWordInList("friendz", vocab).word == "friends");
    CHECK(ResolveWordInList("thn", vocab).word == "then");          // insertion > substitution
    CHECK(ResolveWordInList("frind", vocab).word == "friend");
    CHECK(ResolveWordInList("zzz", vocab).word.empty());

    using bps::search::textmatch::IsAdjacentTransposition;
    CHECK(IsAdjacentTransposition("recieve", "receive"));
    CHECK(IsAdjacentTransposition("thier", "their"));
    CHECK(!IsAdjacentTransposition("recieve", "relieve"));   // one substitution, not a swap
    CHECK(!IsAdjacentTransposition("receive", "receive"));
    const std::vector<std::string> swapVocab{"receive", "relieve", "relieved"};
    CHECK(ResolveWordInList("recieve", swapVocab).word == "receive");
    CHECK(ResolveWordInList("thier", {"their", "thief", "there"}).word == "their");

    // End to end through the engine: a typo query finds the doc, exact spelling
    // still wins the ranking, and "holyspirit" splits into holy+spirit.
    auto& eng = s::SearchEngine::Instance();
    CHECK(eng.Initialize().ok());
    s::SearchDocument d;
    d.id = "fz";
    d.type = "song";
    d.title = "Pentecost";
    d.content = "the baptism of the holy spirit fell on them";
    d.modifiedMs = 1000;
    CHECK(eng.IndexDocument(d).ok());
    auto fuzzy = eng.Search("holly spirirt");
    CHECK(fuzzy.ok() && !fuzzy.value().empty());
    CHECK(fuzzy.value()[0].documentId == "fz");
    auto exact = eng.Search("holy spirit");
    CHECK(exact.ok() && exact.value()[0].documentId == "fz");
    auto split = eng.Search("holyspirit");
    CHECK(split.ok() && !split.value().empty());
    CHECK(split.value()[0].documentId == "fz");
    auto resolutions = eng.ResolveTermsWithSplits({"holyspirit"});
    CHECK(resolutions.ok() && resolutions.value().size() == 1);
    CHECK(resolutions.value()[0].term == "holy spirit");
    CHECK(eng.Shutdown().ok());
}

// ===========================================================================
// Phase 10 — Media Engine (docs/specs/21)
// ===========================================================================

// ===========================================================================
// THE TYPING TAIL — the rule every live search box shares
// ===========================================================================
namespace {
void IndexTypingTailCorpus(s::SearchEngine& eng) {
    const std::pair<const char*, const char*> docs[] = {
        // THE answer: every typed word, and the likeliest reading of "rec".
        {"tail-0", "and compelling and compulsory that you receive the holy ghost now"},
        // More "receive" documents (corpus frequency = confidence) ...
        {"tail-1", "receive the spirit after they believed and were baptized"},
        {"tail-2", "receive the promise of the father and be filled with it"},
        {"tail-3", "blessed are they which do hunger for they shall receive"},
        // ... and two other readings of the same prefix, less used.
        {"tail-4", "they received the spirit after they believed and were baptized"},
        {"tail-5", "compelling that you record every word for the people"},
    };
    for (const auto& [id, text] : docs) {
        s::SearchDocument d;
        d.id = id;
        d.type = "table";
        d.title = std::string("Sermon ") + id;
        d.content = text;
        d.modifiedMs = 1000;
        CHECK(eng.IndexDocument(d).ok());
    }
}

bool TailListHas(const std::vector<std::string>& list, const std::string& word) {
    return std::find(list.begin(), list.end(), word) != list.end();
}
} // namespace

// The resolution keeps a half-typed word (and hands back its ladder); a word
// that is not a prefix of anything in the vocabulary is still corrected.
void TestTypingTailResolution() {
    auto& eng = s::SearchEngine::Instance();
    CHECK(eng.Initialize().ok());
    CHECK(eng.Start().ok());
    IndexTypingTailCorpus(eng);

    auto tail = eng.ResolveTermsWithSplits({"compelling", "rec"}, /*typingTail=*/true);
    CHECK(tail.ok() && tail.value().size() == 2);
    CHECK(tail.value()[0].term == "compelling");
    CHECK(tail.value()[1].term == "rec");                 // the prefix, not a guess
    CHECK(tail.value()[1].candidates.size() > 1);          // several readings offered
    CHECK(!TailListHas(tail.value()[1].candidates, "rec"));   // never the typed word itself
    // The ladder handed back is the shared one — no hidden second order.
    CHECK(tail.value()[1].candidates == eng.PrefixCandidates("rec"));

    // A hint answer (typingTail = false) still completes, so the search boxes can
    // say "rec -> receive" when the user asks what it thinks they meant.
    auto hinted = eng.ResolveTermsWithSplits({"compelling", "rec"});
    CHECK(hinted.ok() && hinted.value().size() == 2);
    CHECK(hinted.value()[1].term != "rec");
    CHECK(hinted.value()[1].term.rfind("rec", 0) == 0);
    CHECK(hinted.value()[1].candidates.empty());

    // A fully typed misspelling is still corrected, tail or not — "recieve" is not
    // a prefix of anything the user meant.
    auto typo = eng.ResolveTermsWithSplits({"recieve"}, /*typingTail=*/true);
    CHECK(typo.ok() && typo.value().size() == 1);
    CHECK(typo.value()[0].term == "receive");
    CHECK(typo.value()[0].weight < 1.0);

    CHECK(eng.Shutdown().ok());
}

// The candidate ladder: most confident (most used) first, and the half-typed
// tail finds the document whichever reading it carries.
void TestTypingTailSearch() {
    auto& eng = s::SearchEngine::Instance();
    CHECK(eng.Initialize().ok());
    CHECK(eng.Start().ok());
    IndexTypingTailCorpus(eng);

    CHECK(eng.PrefixCandidates("").empty());                  // nothing to expand
    const auto ladder = eng.PrefixCandidates("rec");
    CHECK(ladder.size() >= 3);
    CHECK(!TailListHas(ladder, "rec"));                       // the typed word is not a candidate
    CHECK(ladder.front() == "receive");                       // the corpus says this most
    CHECK(TailListHas(ladder, "received"));
    CHECK(TailListHas(ladder, "record"));
    // ONLY a candidate list: the most used reading first, the others after it.
    CHECK(ladder.front() != "record");

    // The half-typed tail finds the "receive" paragraph, and the reading the
    // ladder is most confident about leads the merely possible ones ("record").
    auto hits = eng.Search("compelling that you rec");
    CHECK(hits.ok() && !hits.value().empty());
    CHECK(hits.value().front().documentId == "tail-0");

    auto none = eng.Search("compelling ghost rec");
    for (const auto& r : none.value())
        CHECK(r.documentId != "tail-1");   // "received", but no compelling/ghost

    CHECK(eng.Shutdown().ok());
}