#include "TestHarness.hpp"

#include "modules/library/TheTableLibrary.hpp"
#include "modules/search/SearchEngine.hpp"

#include <cstdio>
#include <filesystem>
#include <fstream>

namespace lib = bps::library;

namespace {
// A Windows-real temp dir (Git-Bash's /tmp is a virtual path the engine's
// file layer cannot open for writing).
const std::string kRoot =
    (std::filesystem::temp_directory_path() / "bps_table_test").generic_string();

std::string PathOf(const std::string& name) { return kRoot + "/" + name; }

void WriteFileBytes(const std::string& path, const std::string& data) {
    std::filesystem::create_directories(kRoot);
    std::ofstream out(path, std::ios::binary);
    out.write(data.data(), static_cast<std::streamsize>(data.size()));
}

// The bytes a damaged document was set aside as, read back from the first
// `<name>.corrupt-*` beside it ("" when there is none).
std::string QuarantineOf(const std::string& dir, const std::string& name) {
    std::error_code ec;
    for (const auto& entry : std::filesystem::directory_iterator(dir, ec)) {
        const std::string leaf = entry.path().filename().string();
        if (leaf.rfind(name + ".corrupt-", 0) != 0) continue;
        std::ifstream in(entry.path(), std::ios::binary);
        return std::string((std::istreambuf_iterator<char>(in)), std::istreambuf_iterator<char>());
    }
    return {};
}

std::string MinimalPdf(const std::string& line1, const std::string& line2) {
    std::string stream;
    stream += "BT /F1 12 Tf 72 720 Td (" + line1 + ") Tj 0 -20 Td (" + line2 + ") Tj ET\n";
    std::string pdf = "%PDF-1.4\n";
    pdf += "1 0 obj << /Length " + std::to_string(stream.size()) + " >>\nstream\n";
    pdf += stream;
    pdf += "endstream\nendobj\n";
    pdf += "trailer << /Root 1 0 R >>\n%%EOF";
    return pdf;
}

// A PDF of several pages (one content stream each) that all carry a running head ("The Spoken Word"), a "Page N" footer and a bare
// page number, around one changing body line - what the clean-up stage has to take out.
std::string RunningHeadPdf(int pages) {
    std::string pdf = "%PDF-1.4\n";
    for (int p = 1; p <= pages; ++p) {
        std::string stream = "BT /F1 12 Tf 72 760 Td (The Spoken Word) Tj ET\n";
        static const char* const kWords[] = { "alpha", "bravo", "charlie", "delta", "echo", "foxtrot", "golf", "hotel" };
        stream += "BT /F1 12 Tf 72 700 Td (Body " + std::string(kWords[p % 8]) + " of the sermon carries its own words and ends here.) Tj ET\n";
        stream += "BT /F1 12 Tf 72 40 Td (Page " + std::to_string(p) + ") Tj ET\n";
        stream += "BT /F1 12 Tf 300 20 Td (" + std::to_string(p) + ") Tj ET\n";
        pdf += std::to_string(p) + " 0 obj << /Length " + std::to_string(stream.size()) + " >>\nstream\n" + stream + "endstream\nendobj\n";
    }
    pdf += "trailer << /Root 1 0 R >>\n%%EOF";
    return pdf;
}
} // namespace

void TestTheTableLibrary() {
    std::filesystem::remove_all(kRoot);

    auto lib = lib::TheTableLibrary::Open(PathOf("table.json"));
    CHECK(lib->Books().empty());

    // ---- txt import: year from the path, code+title from the file name ----
    auto r1 = lib->ImportSermon("downloads/1953/53_0217_Only_Believe.txt",
                                "Only believe, all things are possible to them that believe.\n\n"
                                "The second paragraph carries more words so it survives the length filter easily.");
    CHECK(r1.ok());

    // ---- PDF import (real parser path) ----
    WriteFileBytes(PathOf("53_0218_My_Angel.pdf"),
                   MinimalPdf("My angel shall go before thee this night, and the road is prepared.",
                              "And the second line of the angel sermon continues with more text content."));
    auto r2 = lib->ImportSermon("downloads/1953/53_0218_My_Angel.pdf",
                                 PathOf("53_0218_My_Angel.pdf") /* not read here: content passed in */);
    CHECK(!r2.ok());   // raw path string is not PDF bytes — the honest failure

    // Correct call: bytes as content.
    std::ifstream in(PathOf("53_0218_My_Angel.pdf"), std::ios::binary);
    std::string bytes((std::istreambuf_iterator<char>(in)), std::istreambuf_iterator<char>());
    auto r3 = lib->ImportSermon("downloads/1953/53_0218_My_Angel.pdf", bytes);
    CHECK(r3.ok());

    // ---- shape: one book, two chapters, paragraphs as verses ----
    // The PDF's two source lines are hard-wrapped halves of ONE paragraph, so
    // its chapter is one verse; the txt's blank line splits it in two.
    auto books = lib->Books();
    CHECK(books.size() == 1);
    CHECK(books[0].name == "1953");
    CHECK(books[0].id == "Y1953");
    CHECK(books[0].chapters.size() == 2);
    CHECK(books[0].chapters[0].title == "0217 Only Believe");
    CHECK(books[0].chapters[0].verses.size() == 2);
    CHECK(books[0].chapters[0].verses[0].heading == "0217 Only Believe");
    CHECK(books[0].chapters[1].title == "0218 My Angel");
    CHECK(books[0].chapters[1].verses.size() == 1);
    CHECK(books[0].chapters[1].verses[0].text.find("My angel") == 0);
    CHECK(books[0].chapters[1].verses[0].text.find("second line") != std::string::npos);

    // ---- chapter lookup ----
    auto ch = lib->GetChapter("Y1953", 2);
    CHECK(ch.ok());
    CHECK(ch.value().verses[0].text.find("My angel") == 0);

    // ---- persistence: reopen, everything still there ----
    auto reopened = lib::TheTableLibrary::Open(PathOf("table.json"));
    auto books2 = reopened->Books();
    CHECK(books2.size() == 1);
    CHECK(books2[0].chapters.size() == 2);
    CHECK(reopened->VerseCount() == 3);

    // ---- search: all-terms matching, reference shape ----
    CHECK(lib->IndexWithSearchEngine().ok());

    auto hits = reopened->Search("angel road");
    CHECK(hits.ok());
    CHECK(hits.value().size() == 1);
    CHECK(hits.value()[0].reference == "53-0218 - My Angel 1");
    CHECK(hits.value()[0].bookId == "Y1953");
    CHECK(hits.value()[0].chapter == 2);

    // ---- citation(): sermon-level and paragraph-level ----
    CHECK(lib->Citation("Y1953", 1, 0) == "53-0217 - Only Believe");
    CHECK(lib->Citation("Y1953", 1, 2) == "53-0217 - Only Believe 2");
    CHECK(lib->Citation("Y1953", 2, 1) == "53-0218 - My Angel 1");
    CHECK(lib->Citation("Y1953", 99).empty());   // unknown chapter
    // ---- the citation's leading code alone ({table_code}) ----
    CHECK(lib->CitationCode("Y1953", 1) == "53-0217");
    CHECK(lib->CitationCode("Y1953", 2) == "53-0218");
    CHECK(lib->CitationCode("Y1953", 99).empty());   // unknown chapter
    // ---- a typed HANDLE reads the same however its dash is spaced ----
    CHECK(bps::library::TheTableLibrary::CitationNeedle("47-1020") == "47-1020");
    CHECK(bps::library::TheTableLibrary::CitationNeedle("47 - 1020") == "47-1020");
    CHECK(bps::library::TheTableLibrary::CitationNeedle("47 -1020") == "47-1020");
    CHECK(bps::library::TheTableLibrary::CitationNeedle("47- 1020") == "47-1020");
    CHECK(bps::library::TheTableLibrary::CitationNeedle("  47  -  1020  ") == "47-1020");
    // A title's own spaces survive: they are what makes a typed word findable.
    CHECK(bps::library::TheTableLibrary::CitationNeedle("Faith Is The Substance") == "faith is the substance");
    CHECK(bps::library::TheTableLibrary::CitationNeedle(lib->Citation("Y1953", 1, 0))
              .rfind(bps::library::TheTableLibrary::CitationNeedle("53 - 0217"), 0) == 0);
    // A code-less sermon keeps its slot empty instead of inventing one.
    auto rNoCode = lib->ImportSermon("downloads/1953/Believest Thou This.txt",
                                     "Believest thou this? We would know for sure here.\n\n"
                                     "The second paragraph stands on its own words entirely.");
    CHECK(rNoCode.ok());
    CHECK(lib->Citation("Y1953", 3, 1) == "53 - Believest Thou This 1");
    // Punctuation runs collapse to one space, alphanumerics only.
    auto rPunct = lib->ImportSermon("downloads/1947/47_0412_Faith_Is_The_Substance.txt",
                                    "Faith is the substance of things hoped for, the evidence unseen.\n\n"
                                    "The second paragraph carries more words so it survives the length filter easily.");
    CHECK(rPunct.ok());
    CHECK(lib->Citation("Y1947", 1, 3) == "47-0412 - Faith Is The Substance 3");
    // The later code-tier searches need the newer sermons indexed too (upsert,
    // same as production's re-index after an import).
    CHECK(lib->IndexWithSearchEngine().ok());

    auto miss = reopened->Search("angel unmountable");
    CHECK(miss.ok());
    CHECK(miss.value().empty());

    // ---- code-tier: a citation-CODE query names the sermon itself ----
    auto exact = lib->Search("47-0412");
    CHECK(exact.ok() && !exact.value().empty());
    CHECK(exact.value()[0].reference == "47-0412 - Faith Is The Substance");   // sermon-level row (verse 0)
    CHECK(exact.value()[0].verse == 0);
    auto prefix = lib->Search("47-");
    CHECK(prefix.ok() && prefix.value().size() >= 1);   // the year's sermon(s), one row each
    bool found47 = false;
    for (const auto& h : prefix.value())
        found47 |= h.bookId == "Y1947" && h.verse == 0;
    CHECK(found47);
    auto lettered = lib->Search("53-0218a");   // typed letter ("x" shape) vs stored "0218"
    CHECK(lettered.ok() && !lettered.value().empty());
    CHECK(lettered.value()[0].bookId == "Y1953");
    auto bare = lib->Search("0218");
    CHECK(bare.ok() && !bare.value().empty());
    CHECK(bare.value()[0].bookId == "Y1953");
    // A bare "47" is NOT a code (Genesis 47, Luke 1:47): the tier stays out —
    // the word scan answers (or nothing does), never a sermon listing.
    auto bareYear = lib->Search("47");
    CHECK(bareYear.ok());
    for (const auto& h : bareYear.value())
        CHECK(!(h.verse == 0 && h.bookId == "Y1947"));   // no sermon-level code row
    // ---- citation + paragraph: the paragraph answers as its OWN row ----
    auto paraHit = lib->Search("47-0412 2");
    CHECK(paraHit.ok() && paraHit.value().size() == 1);
    CHECK(paraHit.value()[0].bookId == "Y1947");
    CHECK(paraHit.value()[0].chapter == 1);
    CHECK(paraHit.value()[0].verse == 2);
    CHECK(paraHit.value()[0].reference == "47-0412 - Faith Is The Substance 2");
    CHECK(paraHit.value()[0].snippet.find("second paragraph") != std::string::npos);
    // A paragraph the sermon does NOT have falls back to the sermon-level row
    // (never an empty answer, and never a verse number past the sermon's end).
    auto paraMiss = lib->Search("47-0412 54");
    CHECK(paraMiss.ok() && !paraMiss.value().empty());
    CHECK(paraMiss.value()[0].bookId == "Y1947");
    CHECK(paraMiss.value()[0].verse == 0);
    // ---- exact words (the search boxes' padlock) ----
    auto looseWord = lib->Search("word");            // fuzzy: "words" completes it
    CHECK(looseWord.ok() && !looseWord.value().empty());
    auto exactWord = lib->Search("word", 60, true);
    CHECK(exactWord.ok() && exactWord.value().empty());   // ...but nothing says "word"
    auto exactRoad = lib->Search("road", 60, true);      // a whole word: still found
    CHECK(exactRoad.ok() && exactRoad.value().size() == 1);
    CHECK(exactRoad.value()[0].reference == "53-0218 - My Angel 1");
    auto exactApart = lib->Search("angel road", 60, true);
    CHECK(exactApart.ok() && exactApart.value().empty());
    auto looseApart = lib->Search("angel road");   // loose: the same pair is found
    CHECK(looseApart.ok() && looseApart.value().size() == 1);
    CHECK(looseApart.value()[0].chapter == 2);
    // A citation CODE is not a word search: the padlock leaves the code tier
    // alone (locking must not make a sermon citation stop resolving).
    auto exactCode = lib->Search("47-0412", 60, true);
    CHECK(exactCode.ok() && !exactCode.value().empty());
    CHECK(exactCode.value()[0].verse == 0);
    // ---- the sentence first, then the NEXT COMBINATION (never lone words) ----
    auto rSent = lib->ImportSermon("downloads/1947/47_0513_Test_Words.txt",
                                   "My wife and the children went out into the field, and the work waited.\n\n"
                                   "My brother said that my wife would help us, and my mother agreed.");
    CHECK(rSent.ok());
    CHECK(lib->IndexWithSearchEngine().ok());
    auto loosePhrase = lib->Search("my wife");
    CHECK(loosePhrase.ok() && loosePhrase.value().size() == 2);
    // The sentence itself is there ("my wife" verbatim) in both paragraphs; the
    // earlier one leads (reading order breaks the tie).
    auto exactPhrase = lib->Search("my wife", 60, true);
    CHECK(exactPhrase.ok() && exactPhrase.value().size() == 2);
    CHECK(exactPhrase.value()[0].bookId == "Y1947");
    CHECK(exactPhrase.value()[0].chapter == 2);
    CHECK(exactPhrase.value()[0].verse == 1);
    CHECK(exactPhrase.value()[1].verse == 2);
    // NO LONE WORDS: ¶2 carries both words, but never as a combination — locked,
    // it is not a match at all.
    auto exactSprinkle = lib->Search("wife brother", 60, true);
    CHECK(exactSprinkle.ok() && exactSprinkle.value().empty());
    auto looseSprinkle = lib->Search("wife brother");
    CHECK(looseSprinkle.ok() && looseSprinkle.value().size() == 1);   // loose: found
    auto exactCombos = lib->Search("my wife and brother", 60, true);
    CHECK(exactCombos.ok() && exactCombos.value().size() == 2);
    CHECK(exactCombos.value()[0].verse == 1);
    CHECK(exactCombos.value()[1].verse == 2);

    // ---- the chapter lock: search inside the sermon that is open --------------
    {
        auto wholeLibrary = lib->Search("my wife", 60, false);
        CHECK(wholeLibrary.ok() && wholeLibrary.value().size() == 2);

        auto lockedBook = lib->Search("my wife", 60, false, "Y1947", 0);
        CHECK(lockedBook.ok() && lockedBook.value().size() == 2);
        for (const auto& h : lockedBook.value())
            CHECK(h.bookId == "Y1947");

        // Locked to the ONE sermon that is open (47-0513, chapter 2 of Y1947):
        // its own two paragraphs, both of which really carry the words.
        auto lockedSermon = lib->Search("my wife", 60, false, "Y1947", 2);
        CHECK(lockedSermon.ok() && lockedSermon.value().size() == 2);
        CHECK(lockedSermon.ok() && lockedSermon.value()[0].bookId == "Y1947");
        CHECK(lockedSermon.ok() && lockedSermon.value()[0].chapter == 2);
        CHECK(lockedSermon.ok() && lockedSermon.value()[0].verse == 1);
        CHECK(lockedSermon.ok() && lockedSermon.value()[1].verse == 2);

        auto siblingOnly = lib->Search("substance", 60, false, "Y1947", 2);
        CHECK(siblingOnly.ok() && siblingOnly.value().empty());
        auto siblingIn = lib->Search("substance", 60, false, "Y1947", 1);
        CHECK(siblingIn.ok() && !siblingIn.value().empty());
        auto siblingInBook = lib->Search("substance", 60, false, "Y1947", 0);
        CHECK(siblingInBook.ok() && !siblingInBook.value().empty());
        for (const auto& h : siblingInBook.value())
            CHECK(h.bookId == "Y1947" && h.chapter == 1);

        // A scope outside the query's reach answers NOTHING — the lock must not
        // fall back to the whole library (loose == the same query unscoped above).
        auto unreached = lib->Search("my wife", 60, false, "Y1953", 0);
        CHECK(unreached.ok() && unreached.value().empty());

        // A sermon CITATION is scoped too (the code tier shares the lock).
        auto codeIn = lib->Search("47-0513", 60, false, "Y1947", 2);
        CHECK(codeIn.ok() && !codeIn.value().empty());
        auto codeOut = lib->Search("47-0513", 60, false, "Y1953", 0);
        CHECK(codeOut.ok() && codeOut.value().empty());

        // ---- a BARE PARAGRAPH NUMBER inside the lock is a LOCATION -----------
        auto paraInScope = lib->Search("2", 60, false, "Y1953", 1);
        CHECK(paraInScope.ok() && paraInScope.value().size() == 1);
        CHECK(paraInScope.value()[0].bookId == "Y1953");
        CHECK(paraInScope.value()[0].chapter == 1);
        CHECK(paraInScope.value()[0].verse == 2);
        CHECK(paraInScope.value()[0].reference == "53-0217 - Only Believe 2");
        CHECK(paraInScope.value()[0].snippet.find("second paragraph") != std::string::npos);
        // The written forms mean the same thing, and a one-digit number is a
        // paragraph too (the word rule would have rejected it).
        auto marked = lib->Search("¶2", 60, false, "Y1953", 1);
        CHECK(marked.ok() && marked.value().size() == 1 && marked.value()[0].verse == 2);
        auto written = lib->Search("paragraph 2", 60, false, "Y1953", 1);
        CHECK(written.ok() && written.value().size() == 1 && written.value()[0].verse == 2);
        auto singleDigit = lib->Search("1", 60, false, "Y1953", 1);
        CHECK(singleDigit.ok() && singleDigit.value().size() == 1 && singleDigit.value()[0].verse == 1);
        auto tooHigh = lib->Search("54", 60, false, "Y1953", 1);
        CHECK(tooHigh.ok() && tooHigh.value().empty());
        // A YEAR keeps its word meaning inside the lock (three digits is the most a
        // paragraph number takes), so searching for "1959" is still a text search.
        auto yearInLock = lib->Search("1959", 60, false, "Y1953", 1);
        CHECK(yearInLock.ok() && yearInLock.value().empty());
        // Locked only to the YEAR: every sermon in it that has the paragraph
        // answers, which is the "current book" reading of the same number.
        auto bookWide = lib->Search("1", 60, false, "Y1953", 0);
        CHECK(bookWide.ok() && bookWide.value().size() == 3);
        for (const auto& h : bookWide.value())
            CHECK(h.bookId == "Y1953" && h.verse == 1);
        // UNLOCKED, the same text stays an ordinary word search: no numbered row
        // appears, because nothing has said which book the number belongs to.
        auto unlockedNumber = lib->Search("50");
        CHECK(unlockedNumber.ok() && unlockedNumber.value().empty());
        CHECK(!lib->Search("2").ok());   // one character is not a word, and nothing scopes it
    }
    CHECK(lib->UnindexFromSearchEngine().ok());

    // ---- second year becomes a second book ----
    auto r4 = reopened->ImportSermon("downloads/1954/54_0101_New_Year.txt",
                                     "A new year sermon with enough words in its first paragraph to stand as a verse.\n\n"
                                     "And the closing paragraph also carries more than the forty characters needed.");
    CHECK(r4.ok());
    auto books3 = reopened->Books();
    CHECK(books3.size() == 2);
    CHECK(books3[1].name == "1954");
    auto saved = reopened->Save();
    CHECK(saved.ok());

    // ---- folder import: a year tree in one sweep, duplicates skipped ----
    const std::string folder = kRoot + "/downloads";
    std::filesystem::create_directories(folder + "/1955");
    WriteFileBytes(folder + "/1955/55_0101_First.txt",
                   "The first folder sermon opens with a paragraph long enough to survive the forty character filter.\n\n"
                   "And its second paragraph also carries more than the forty characters needed to stand.");
    WriteFileBytes(folder + "/1955/55_0102_Second.txt",
                   "The second folder sermon also opens with a paragraph long enough to survive the length filter here.\n\n"
                   "Its closing paragraph likewise carries more than the forty characters needed to stand as one.");
    auto batch = lib::TheTableLibrary::Open(PathOf("table.json"));
    auto imported = batch->ImportFolder(folder);
    CHECK(imported.ok());
    CHECK(imported.value().imported == 2);
    CHECK(imported.value().skipped == 0);
    CHECK(batch->Books().size() == 3);

    // Re-running the same folder imports nothing new (year + title dedup).
    auto again = batch->ImportFolder(folder);
    CHECK(again.ok());
    CHECK(again.value().imported == 0);
    CHECK(again.value().skipped == 2);
    CHECK(batch->Books().size() == 3);

    // The extension's case does not matter (a "SERMON.PDF" is a sermon), and the year is the folder NEAREST the file - not one far above it.
    std::filesystem::create_directories(folder + "/1956");
    WriteFileBytes(folder + "/1956/56_0103_Upper_Case.PDF",
                   MinimalPdf("The uppercase-extension sermon has a first line long enough to pass the paragraph filter,",
                              "and a second line that carries the same paragraph on to its end."));
    std::filesystem::create_directories(folder + "/2099/1957");
    WriteFileBytes(folder + "/2099/1957/57_0104_Nested.txt",
                   "A sermon under a far-away 2099 folder still belongs to the 1957 folder beside it, as this long paragraph shows.");
    auto more = batch->ImportFolder(folder);
    CHECK(more.ok() && more.value().imported == 2 && more.value().skipped == 2);
    bool has1956 = false, has1957 = false, has2099 = false;
    for (const auto& b : batch->Books()) { has1956 |= b.name == "1956"; has1957 |= b.name == "1957"; has2099 |= b.name == "2099"; }
    CHECK(has1956 && has1957 && !has2099);

    // ---- a folder of MIXED files: what is not a sermon is counted and NAMED ----
    // The walk dropped every other file silently, so a folder of sermons beside a
    // pile of spreadsheets and images answered "4 imported" and said nothing else.
    WriteFileBytes(folder + "/1955/55_0201_Notes.docx", std::string("PK\x03\x04\x14\x00", 6) + " a document that is not a sermon");
    WriteFileBytes(folder + "/1955/55_0202_Chart.png", std::string("\x89PNG\r\n\x1a\n", 8) + " image bytes");
    WriteFileBytes(folder + "/1955/55_0203_Renamed.txt", std::string("PK\x03\x04\x14\x00", 6) + " a spreadsheet named .txt");
    {
        const size_t booksBefore = batch->Books().size();
        auto mixed = batch->ImportFolder(folder);
        CHECK(mixed.ok());
        CHECK(mixed.value().imported == 0);          // nothing new in the sermons that were already in
        CHECK(mixed.value().skipped == 4);
        CHECK(mixed.value().unsupported == 2);       // the .docx and the .png: never read
        CHECK(mixed.value().failed == 1);            // the .txt that is really a ZIP
        CHECK(mixed.value().rejected.size() == 3);   // ...and each refusal is named
        int named = 0;
        for (const std::string& why : mixed.value().rejected) {
            const bool isOne = why.find("55_0201_Notes.docx") != std::string::npos
                            || why.find("55_0202_Chart.png") != std::string::npos
                            || why.find("55_0203_Renamed.txt") != std::string::npos;
            if (isOne && why.find(':') != std::string::npos) ++named;
        }
        CHECK(named == 3);
        const auto reasonFor = [&](const std::string& base) -> std::string {
            for (const std::string& why : mixed.value().rejected)
                if (why.rfind(base + ":", 0) == 0)
                    return why;
            return {};
        };
        CHECK(reasonFor("55_0201_Notes.docx")
              == "55_0201_Notes.docx: not a sermon file (the library reads .txt and .pdf)");
        CHECK(reasonFor("55_0202_Chart.png")
              == "55_0202_Chart.png: not a sermon file (the library reads .txt and .pdf)");
        CHECK(reasonFor("55_0203_Renamed.txt")
              == "55_0203_Renamed.txt: \"55_0203_Renamed.txt\" is a ZIP or Office document "
                 "(.docx/.xlsx/.pptx), not a sermon (.txt or .pdf)");
        CHECK(batch->Books().size() == booksBefore); // refused files added no book
    }

    // ---- MORE REFUSALS THAN THE OLD CAP: every one is still named ----
    {
        for (int i = 0; i < 8; ++i)
            WriteFileBytes(folder + "/1955/55_030" + std::to_string(i) + "_Sheet.xlsx",
                           std::string("PK\x03\x04\x14\x00", 6) + " a spreadsheet");
        auto capped = batch->ImportFolder(folder);
        CHECK(capped.ok());
        CHECK(capped.value().unsupported == 10);   // the 2 earlier + these 8
        CHECK(capped.value().failed == 1);         // the earlier renamed .txt
        // ONE REASON PER REFUSED FILE — six more than the old cap of five, and
        // all of them present. (This assertion is what the cap would fail.)
        CHECK(capped.value().rejected.size() == 11);
        CHECK(capped.value().rejected.size() == static_cast<size_t>(
                  capped.value().failed + capped.value().unsupported));
    }

    // ---- the clean-up stage, before anything is imported ----
    // A .txt of unknown make: BOM, Windows-1252 quotes, control characters, a soft hyphen, runs of spaces and blank lines.
    {
        const std::string messy = std::string("\xEF\xBB\xBF") + "  He said,\x93" "Come\x94   unto\xAD" " me.\r\n\r\n\r\n\r\n\tSecond\x0C" "  paragraph\x01" " here.\r\n";
        auto clean = lib::TheTableLibrary::ConvertToCleanText("x/1958/58_0101_Messy.txt", messy);
        CHECK(clean.ok());
        CHECK(clean.value() == "He said,\xE2\x80\x9C" "Come\xE2\x80\x9D unto me.\n\nSecond paragraph here.");
        CHECK(!lib::TheTableLibrary::ConvertToCleanText("x/1958/58_0102_Empty.txt", " \r\n\t\r\n").ok());
        CHECK(!lib::TheTableLibrary::ConvertToCleanText("x/1958/58_0103_Bad.pdf", "not a pdf at all, sorry").ok());
    }
    // ---- the FORMAT gate: a file the library cannot read is refused, by name ----
    {
        const std::string sermon = "This paragraph is long enough to survive the forty character filter, and it is real text.";
        std::string why;
        const auto accepted = [](const char* name, const std::string& content) {
            std::string reason;
            return lib::TheTableLibrary::IsSermonFile(name, content, reason) && reason.empty();
        };

        // 1. The extension decides the format.
        CHECK(!lib::TheTableLibrary::IsSermonFile("x/1958/58_0201_Notes.docx", sermon, why));
        CHECK(why.find(".docx") != std::string::npos && why.find(".txt") != std::string::npos);
        CHECK(!lib::TheTableLibrary::ConvertToCleanText("x/1958/58_0201_Notes.docx", sermon).ok());
        CHECK(!lib::TheTableLibrary::ConvertToCleanText("x/1958/58_0202_Slides.pptx", sermon).ok());
        CHECK(!lib::TheTableLibrary::ConvertToCleanText("x/1958/58_0203_Art.png", sermon).ok());
        CHECK(!lib::TheTableLibrary::ConvertToCleanText("x/1958/58_0204_No_Extension", sermon).ok());
        // ...and its case does not matter, exactly like the folder walk's test.
        CHECK(accepted("x/1958/58_0205_UPPER.TXT", sermon));
        CHECK(accepted("x/1958/58_0206_Upper.PDF", "%PDF-1.4\n"));

        // 2. A name that LIES is caught by the file's own first bytes: a .txt that
        //    is really a ZIP (sermon.docx renamed), an image, a program, or a PDF.
        CHECK(!lib::TheTableLibrary::IsSermonFile("x/1958/58_0207_Renamed.txt", std::string("PK\x03\x04\x14\x00rest of a zip"), why));
        CHECK(why.find("ZIP or Office document") != std::string::npos);
        CHECK(!lib::TheTableLibrary::ConvertToCleanText("x/1958/58_0207_Renamed.txt", std::string("PK\x03\x04\x14\x00rest of a zip")).ok());
        CHECK(!lib::TheTableLibrary::IsSermonFile("x/1958/58_0208_Shot.txt", std::string("\x89PNG\r\n\x1a\n and the rest"), why));
        CHECK(why.find("PNG image") != std::string::npos);
        CHECK(!lib::TheTableLibrary::IsSermonFile("x/1958/58_0209_Tool.txt", std::string("\x7F\x45\x4C\x46\x02\x01"), why));
        // A PDF saved under the wrong name gets the sentence that fixes it.
        CHECK(!lib::TheTableLibrary::IsSermonFile("x/1958/58_0210_Scanned.txt", "%PDF-1.4\n%not really", why));
        CHECK(why.find("rename it .pdf") != std::string::npos);

        // 3. A real .txt is NOT refused, whatever is in it: control characters,
        CHECK(accepted("x/1958/58_0211_Plain.txt", sermon));
        const std::string messy = std::string("BMW\x0Cthe car\x01 in the story\r\n\r\n\x93" "Come\x94 to Me, \xADnow.\r\n");
        CHECK(accepted("x/1958/58_0212_Odd.txt", messy));
        CHECK(lib::TheTableLibrary::ConvertToCleanText("x/1958/58_0212_Odd.txt", messy).ok());
        // A string that begins with a signature's letters but is not the signature.
        CHECK(accepted("x/1958/58_0213_Gift.txt", "GIF87b is not a GIF, and PKX is not a zip."));
        // A real PDF is accepted (the magic is what its own reader demands) - a
        // gate that refused it would refuse every sermon PDF there is.
        CHECK(accepted("x/1958/58_0214_Real.pdf", MinimalPdf("This line carries real sermon text for the gate to accept.", "And a second line.")));
    }
    // A PDF's running head, footer and page numbers are not sermon text; its body lines are.
    {
        auto clean = lib::TheTableLibrary::ConvertToCleanText("x/1958/58_0104_Heads.pdf", RunningHeadPdf(5));
        CHECK(clean.ok());
        CHECK(clean.value().find("Spoken Word") == std::string::npos);
        CHECK(clean.value().find("Page ") == std::string::npos);
        CHECK(clean.value().find("Body bravo") != std::string::npos);
        CHECK(clean.value().find("Body foxtrot") != std::string::npos);
        // the pages' own numbers (1..5) went with the footers; nothing but the body text is left
        CHECK(clean.value().find(" 1") == std::string::npos && clean.value().find("\n\n1") == std::string::npos);
    }
    // The PDFs' stand-in punctuation: "_" a dash, "^" a broken-off sentence.
    {
        auto clean = lib::TheTableLibrary::ConvertToCleanText(
            "x/1958/58_0105_Marks.pdf", MinimalPdf("We will^Some of them said after_after that it was so, and it was so.", "^me feel good to hear that, brethren."));
        CHECK(clean.ok());
        CHECK(clean.value().find("will\xE2\x80\xA6 Some") != std::string::npos);
        CHECK(clean.value().find("after\xE2\x80\x94" "after") != std::string::npos);
        CHECK(clean.value().find("^") == std::string::npos && clean.value().find("_") == std::string::npos);

        // the running head, glued with no spaces to a page number on either side, is struck; an ordinary sentence saying "the spoken
        // Word" (mixed case, spaced) is untouched.
        auto banner = lib::TheTableLibrary::ConvertToCleanText(
            "x/1958/58_0106_Banner.pdf", MinimalPdf("Coming down 2THESPOKENWORD the road, when Billy come down, he had faith in",
                                                     "the spoken Word of God, THESPOKENWORDIS what He believed with his whole heart."));
        CHECK(banner.ok());
        CHECK(banner.value().find("SPOKENWORD") == std::string::npos);
        CHECK(banner.value().find("Coming down  the road") == std::string::npos);   // no leftover double space
        CHECK(banner.value().find("Coming down the road") != std::string::npos);
        CHECK(banner.value().find("the spoken Word of God") != std::string::npos);   // the sermon's own words, left alone

        // the early sermons' inline "E-2" labels start paragraphs
        auto coded = lib::TheTableLibrary::ConvertToCleanText(
            "x/1953/53_0106_Coded.pdf", MinimalPdf("E-1 The first coded paragraph opens here and it ends with a full stop. E-2 The second one",
                                                    "follows straight on with more words, and E-3 inside a sentence is left alone."));
        CHECK(coded.ok());
        CHECK(coded.value().find("full stop.\n\nE-2 The second one follows") != std::string::npos);
        CHECK(coded.value().find("\n\nE-3") == std::string::npos);
    }
    {
        auto numbered = lib::TheTableLibrary::Open(PathOf("numbered.json"));
        auto r = numbered->ImportSermon("x/1959/59_0101_Opening.txt",
            "The opening carries on for a while, long enough to pass the paragraph length filter on its own here.\n\n"
            "And it keeps going in a second unlabeled block that is still part of that same opening, not a verse of its own.\n\n"
            "2 Here the sermon starts numbering its own paragraphs, and this one easily clears the length filter too.\n\n"
            "3 And a third numbered paragraph follows it, again long enough on its own to pass the same filter.");
        CHECK(r.ok());
        auto ch = numbered->GetChapter("Y1959", 1);
        CHECK(ch.ok());
        if (ch.ok()) {
            CHECK(ch.value().verses.size() == 3);
            CHECK(ch.value().verses[0].number == 1);
            CHECK(ch.value().verses[0].text.find("opening carries on") != std::string::npos);
            CHECK(ch.value().verses[0].text.find("second unlabeled block") != std::string::npos);
            CHECK(ch.value().verses[1].number == 2 && ch.value().verses[1].text.view().rfind("2 ", 0) == std::string::npos);
            CHECK(ch.value().verses[2].number == 3 && ch.value().verses[2].text.find("third numbered paragraph") != std::string::npos);
        }

        auto plain = lib::TheTableLibrary::Open(PathOf("plain.json"));
        auto r2 = plain->ImportSermon("x/1959/59_0102_Plain.txt",
            "A sermon with no numbering of its own carries plain paragraphs, this one long enough to pass the filter easily.\n\n"
            "And its second paragraph, likewise long enough on its own, stays its own separate verse - not merged with the first.");
        CHECK(r2.ok());
        auto ch2 = plain->GetChapter("Y1959", 1);
        CHECK(ch2.ok());
        if (ch2.ok()) {
            CHECK(ch2.value().verses.size() == 2);
            CHECK(ch2.value().verses[0].number == 1 && ch2.value().verses[1].number == 2);
        }
    }
    // The folder import keeps each PDF's converted text (in its year's folder) and reuses it - edited text is what goes in.
    {
        const std::string kept = kRoot + "/converted";
        std::filesystem::remove_all(kept);
        auto first = lib::TheTableLibrary::Open(PathOf("kept1.json"));
        auto done = first->ImportFolder(folder, {}, kept);
        CHECK(done.ok());
        const std::string txt = kept + "/v1/1956/56_0103_Upper_Case.txt";
        CHECK(std::filesystem::exists(txt));
        CHECK(!std::filesystem::exists(kept + "/v1/1955"));   // (a .txt source is already text: nothing to keep)
        {
            std::ifstream f(txt, std::ios::binary);
            const std::string text((std::istreambuf_iterator<char>(f)), std::istreambuf_iterator<char>());
            CHECK(text.find("uppercase-extension sermon") != std::string::npos);
            std::ofstream out(txt, std::ios::binary | std::ios::app);
            out << "\n\nA line added to the kept text by hand, long enough to be a paragraph of its own here.\n";
        }
        auto second = lib::TheTableLibrary::Open(PathOf("kept2.json"));
        CHECK(second->ImportFolder(folder, {}, kept).ok());
        bool edited = false;
        for (const auto& b : second->Books())
            for (const auto& c : b.chapters)
                for (const auto& v : c.verses) edited |= v.text.find("added to the kept text by hand") != std::string::npos;
        CHECK(edited);
    }

    // The index lists the years and their sermons without the words (Books() copies every paragraph of every sermon).
    const auto index = batch->BookIndex();
    const auto full = batch->Books();
    CHECK(index.size() == full.size());
    for (size_t i = 0; i < index.size() && i < full.size(); ++i) {
        CHECK(index[i].id == full[i].id && index[i].name == full[i].name && index[i].chapters.size() == full[i].chapters.size());
        for (size_t c = 0; c < index[i].chapters.size() && c < full[i].chapters.size(); ++c)
            CHECK(index[i].chapters[c].verseCount == full[i].chapters[c].verses.size() && index[i].chapters[c].title == full[i].chapters[c].title);
    }
}

// Real sermon PDFs, when the folder is on this machine (src/downloads): the ones an earlier reader could not decode - hex glyph codes
// through a ToUnicode table - must now read as text. Skipped where the folder is not there.
void TestTheTableRealPdfs() {
    const char* candidates[] = { "../src/downloads_vgr", "../../src/downloads_vgr", "src/downloads_vgr", "../../../src/downloads_vgr",
                                  "../src/downloads", "../../src/downloads", "src/downloads", "../../../src/downloads" };
    std::string root;
    for (const char* c : candidates)
        if (std::filesystem::exists(c)) { root = c; break; }
    if (root.empty()) return;

    const std::string file = (std::filesystem::temp_directory_path() / "bps_real_pdfs" / "t.json").generic_string();
    std::filesystem::create_directories(std::filesystem::path(file).parent_path());
    std::filesystem::remove(file);
    auto library = lib::TheTableLibrary::Open(file);
    const std::vector<std::string> samples = {
        "1960/60_0515E_Adoption_#1.pdf", "1962/62_0117_Presuming.pdf", "1964/64_0125_Turn_On_The_Light.pdf",
        "1953/53_0215_Jesus_Christ_The_Same_Yesterday,_Today,_And_Forever.pdf",
        "1960/60_0515E__Adoption_1.pdf", "1962/62_0117_Presuming.pdf", "1964/64_0125_Turn_On_The_Light.pdf",
        "1953/53_0215_Jesus_Christ_The_Same_Yesterday_Today_And_Forever.pdf",
    };
    for (const std::string& s : samples) {
        const std::string path = root + "/" + s;
        if (!std::filesystem::exists(path)) continue;
        std::ifstream in(path, std::ios::binary);
        const std::string bytes((std::istreambuf_iterator<char>(in)), std::istreambuf_iterator<char>());
        // the converted text, written out to read
        if (auto clean = lib::TheTableLibrary::ConvertToCleanText(path, bytes); clean.ok()) {
            const std::string out = (std::filesystem::temp_directory_path() / "bps_real_pdfs" / (std::filesystem::path(s).stem().string() + ".txt")).generic_string();
            std::ofstream(out, std::ios::binary) << clean.value() << "\n";
            std::printf("[sermon] converted text: %s\n", out.c_str());
        }
        auto r = library->ImportSermon(path, bytes);
        std::printf("[sermon] %s -> %s\n", s.c_str(), r.ok() ? r.value().c_str() : r.error().message.c_str());
        CHECK(r.ok());
        if (!r.ok()) continue;
        const auto index = library->BookIndex();
        const auto& book = index.back();
        auto ch = library->GetChapter(book.id, book.chapters.back().number);
        CHECK(ch.ok());
        if (!ch.ok()) continue;
        std::printf("         %zu paragraphs\n", ch.value().verses.size());
        for (size_t i = 0; i < ch.value().verses.size() && i < 4; ++i)
            std::printf("         [%zu] %.160s\n", i + 1, ch.value().verses[i].text.str().c_str());
        CHECK(ch.value().verses.size() >= 5);
    }
    // The whole folder, when asked for (VGR_TABLE_FULL=1; it takes about half a minute): how many sermons convert, and what the rest say.
    if (std::getenv("VGR_TABLE_FULL")) {
        const std::string all = (std::filesystem::temp_directory_path() / "bps_real_pdfs" / "full.json").generic_string();
        const std::string kept = (std::filesystem::temp_directory_path() / "bps_real_pdfs" / "texts").generic_string();
        std::filesystem::remove(all);
        std::filesystem::remove_all(kept);
        auto whole = lib::TheTableLibrary::Open(all);
        auto report = whole->ImportFolder(root, {}, kept);
        CHECK(report.ok());
        if (report.ok())
            std::printf("[folder] %d imported, %d skipped, %d failed; converted texts in %s\n", report.value().imported, report.value().skipped, report.value().failed, kept.c_str());
    }
    std::fflush(stdout);
}

void TestTheTableUserData() {
    std::filesystem::remove_all(kRoot);
    auto lib = lib::TheTableLibrary::Open(PathOf("userdata.json"));
    auto r1 = lib->ImportSermon("downloads/1953/53_0217_Only_Believe.txt",
                                "Only believe, all things are possible to them that believe.\n\n"
                                "The second paragraph carries more words so it survives the length filter easily.");
    CHECK(r1.ok());

    // A note on paragraph 1; an unknown sermon/paragraph is refused.
    CHECK(lib->AddNote("Y1953", 1, 1, "start here every time").ok());
    CHECK(!lib->AddNote("Y1953", 1, 9, "no such paragraph").ok());
    CHECK(!lib->AddNote("Y9999", 1, 1, "no such sermon").ok());
    CHECK(!lib->AddNote("Y1953", 1, 1, "").ok());
    auto one = lib->Notes("Y1953", 1, 1);
    CHECK(one.ok() && one.value().size() == 1);
    CHECK(one.ok() && one.value().front().text == "start here every time");
    CHECK(one.ok() && one.value().front().ref == "53-0217 - Only Believe 1");
    CHECK(lib->Notes("Y1953", 1, 2).ok() && lib->Notes("Y1953", 1, 2).value().empty());

    // Adding to the same paragraph REPLACES the note (one note per paragraph).
    CHECK(lib->AddNote("Y1953", 1, 1, "revised wording").ok());
    CHECK(lib->Notes("Y1953", 1, 1).ok() && lib->Notes("Y1953", 1, 1).value().size() == 1);
    CHECK(lib->Notes("Y1953", 1, 1).value().front().text == "revised wording");

    // A second note (later paragraph) sorts most-recent-first in the sweep.
    CHECK(lib->AddNote("Y1953", 1, 2, "the closing thought").ok());
    auto all = lib->Notes();
    CHECK(all.ok() && all.value().size() == 2);
    CHECK(all.ok() && all.value().front().text == "the closing thought");

    // Highlights: set, query, clear.
    CHECK(lib->SetHighlight("Y1953", 1, 1, true).ok());
    CHECK(!lib->SetHighlight("Y1953", 1, 9, true).ok());
    CHECK(lib->IsHighlighted("Y1953", 1, 1).ok() && lib->IsHighlighted("Y1953", 1, 1).value());
    CHECK(lib->IsHighlighted("Y1953", 1, 2).ok() && !lib->IsHighlighted("Y1953", 1, 2).value());
    auto marks = lib->Highlights();
    CHECK(marks.ok() && marks.value().size() == 1 && marks.value().front() == "Y1953:1:1");

    // PERSISTENCE: reopen the file from disk — notes and highlights both come back.
    auto reopened = lib::TheTableLibrary::Open(PathOf("userdata.json"));
    auto survived = reopened->Notes("Y1953", 1, 1);
    CHECK(survived.ok() && survived.value().size() == 1);
    CHECK(survived.ok() && survived.value().front().text == "revised wording");
    auto allSurvived = reopened->Notes();
    CHECK(allSurvived.ok() && allSurvived.value().size() == 2);
    auto marksSurvived = reopened->Highlights();
    CHECK(marksSurvived.ok() && marksSurvived.value().size() == 1
          && marksSurvived.value().front() == "Y1953:1:1");
    CHECK(reopened->IsHighlighted("Y1953", 1, 1).ok() && reopened->IsHighlighted("Y1953", 1, 1).value());

    // Clearing a highlight persists too.
    CHECK(reopened->SetHighlight("Y1953", 1, 1, false).ok());
    auto rechecked = lib::TheTableLibrary::Open(PathOf("userdata.json"));
    CHECK(rechecked->IsHighlighted("Y1953", 1, 1).ok() && !rechecked->IsHighlighted("Y1953", 1, 1).value());
    CHECK(rechecked->Notes().ok() && rechecked->Notes().value().size() == 2);

    // Removal: gone from memory AND from the reopened file (the delete must
    // write through, not just drop the in-memory entry).
    CHECK(rechecked->RemoveNote("Y1953", 1, 2).ok());
    CHECK(rechecked->Notes("Y1953", 1, 2).ok() && rechecked->Notes("Y1953", 1, 2).value().empty());
    CHECK(rechecked->Notes().ok() && rechecked->Notes().value().size() == 1);
    auto reagain = lib::TheTableLibrary::Open(PathOf("userdata.json"));
    CHECK(reagain->Notes().ok() && reagain->Notes().value().size() == 1);
    CHECK(reagain->Notes("Y1953", 1, 1).ok() && reagain->Notes("Y1953", 1, 1).value().front().text == "revised wording");

    std::filesystem::remove_all(kRoot);
}

// What the search boxes must answer with, on text written the way the real library is: curly apostrophes and quotes,
// ellipses and em dashes against the words, little words and words that come twice.
void TestTheTableSearchSentences() {
    auto& eng = s::SearchEngine::Instance();
    CHECK(eng.Initialize().ok());

    const std::string dir = kRoot + "_sentences";
    const std::string file = dir + "/table.json";
    std::filesystem::remove_all(dir);
    std::filesystem::create_directories(dir);
    {
        auto lib = lib::TheTableLibrary::Open(file);
        CHECK(lib->ImportSermon("downloads/1950/50_0101_Curly.txt",
            "What it is about, brother, we will find out together in this meeting tonight.\n\n"
            "I told them that I don\xE2\x80\x99t know what it is all about, but the Lord does.\n\n"
            "He saw it coming from the hills\xE2\x80\xA6 sweeping forward with great terrific speed.\n\n"
            "And He said to them that day, \xE2\x80\x9C" "Come\xE2\x80\x94" "follow me,\xE2\x80\x9D and they rose up.").ok());
        CHECK(lib->ImportSermon("downloads/1951/51_0101_Twice.txt",
            "The man of one hour is not enough for what we have need of in this day.\n\n"
            "He is the man of the hour, I believe that with everything that is in me.").ok());
        CHECK(lib->ImportSermon("downloads/1952/52_0101_Distance.txt",
            "He came down, and from a long way off, after many days, you could at last see the west.\n\n"
            "It came straight from the west while we were standing there in the field.\n\n"
            "Now, the Third came from the west, sweeping forward with a great sound.\n\n"
            "I will go out to the west country tonight and preach there to the people.").ok());
        CHECK(lib->ImportSermon("downloads/1953/53_0101_Marks.txt",
            "We stand tonight on God\xE2\x80\x99s Word and on nothing else that any man can say.\n\n"
            "There were 144,000 of them standing on the mount, and they sang a new song there.\n\n"
            "That was Abraham's seed after him, and they didn't turn back from following.\n\n"
            "He said I'm going, you're coming, and we'll see what they've done by morning.").ok());
    }

    // Twice over: from strings (a small library), and from the mapped lowercase copy (the real library's path).
    for (int pass = 0; pass < 2; ++pass) {
        lib::TheTableLibrary::SetMapThresholdBytes(pass == 0 ? (4u << 20) : 0);
        auto lib = lib::TheTableLibrary::Open(file);
        CHECK(lib->IndexVocabularyWithSearchEngine().ok());
        const auto find = [&](const char* q, bool exact) {
            auto r = lib->Search(q, 60, exact);
            CHECK(r.ok());
            return r.ok() ? r.value() : std::vector<lib::TheTableSearchHit>{};
        };
        const auto only = [&](const char* q, const char* year, int verse) {
            const auto hits = find(q, true);
            const bool ok = hits.size() == 1 && hits[0].bookId == year && hits[0].verse == verse;
            if (!ok) std::printf("    exact \"%s\" pass %d: %zu hits%s%s\n", q, pass, hits.size(),
                                 hits.empty() ? "" : ", first ", hits.empty() ? "" : hits[0].reference.c_str());
            CHECK(ok);
        };

        // The whole sentence, over a curly apostrophe - typed straight, and pasted curly.
        only("I don't know what it is", "Y1950", 2);
        only("I don\xE2\x80\x99t know what it is", "Y1950", 2);
        only("don't", "Y1950", 2);
        // ...an ellipsis against a word, and quotes with an em dash between two words.
        only("from the hills sweeping forward", "Y1950", 3);
        only("hills", "Y1950", 3);
        only("come follow me", "Y1950", 4);
        // A word typed twice ("the ... the") is still the sentence.
        only("the man of the hour", "Y1951", 2);
        // The sentence is there, so paragraphs holding only its last words are not an answer.
        only("came from the west", "Y1952", 3);

        // Nobody types apostrophes or commas in a hurry: with them or without, it is the same search.
        only("dont know what it is", "Y1950", 2);
        only("i dont know what", "Y1950", 2);
        only("dont", "Y1950", 2);
        only("gods word", "Y1953", 1);
        only("god's word", "Y1953", 1);
        only("God\xE2\x80\x99s Word", "Y1953", 1);
        only("on god", "Y1953", 1);
        only("144000 of them", "Y1953", 2);
        only("144,000 of them", "Y1953", 2);
        only("144000", "Y1953", 2);
        only("144,000", "Y1953", 2);
        only("abrahams seed", "Y1953", 3);
        only("abraham", "Y1953", 3);
        only("they didnt turn back", "Y1953", 3);
        only("im going youre coming", "Y1953", 4);
        only("well see what theyve done", "Y1953", 4);
        const auto quick = find("gods word", false);
        CHECK(!quick.empty() && quick[0].bookId == "Y1953" && quick[0].verse == 1);

        // Loose: the sentence, then the words close together, then the words far apart.
        const auto loose = find("came from the west", false);
        std::vector<int> order;
        for (const auto& h : loose)
            if (h.bookId == "Y1952" && !h.spanned) order.push_back(h.verse);
        CHECK(order.size() >= 3);
        CHECK(order.size() >= 3 && order[0] == 3 && order[1] == 2 && order[2] == 1);

        // Locked to the open sermon: nothing from outside it.
        auto inside = lib->Search("came from the west", 60, true, "Y1952", 1);
        CHECK(inside.ok() && inside.value().size() == 1);
        auto outside = lib->Search("came from the west", 60, true, "Y1951", 1);
        CHECK(outside.ok() && outside.value().empty());
    }
    lib::TheTableLibrary::SetMapThresholdBytes(4u << 20);

    // Exact never "corrects" a word the library really has into a commoner one that looks like it.
    {
        auto lib = lib::TheTableLibrary::Open(file);
        for (int i = 0; i < 26; ++i) {
            const std::string n = std::to_string(10 + i);
            CHECK(lib->ImportSermon("downloads/1960/60_01" + n + "_Common.txt",
                "They went away west over the mountains in the evening of that long day.").ok());
        }
        CHECK(lib->ImportSermon("downloads/1961/61_0101_Rare.txt",
            "And there at the grave the Scripture tells us plainly that Jesus wept for him.").ok());
        CHECK(lib->IndexVocabularyWithSearchEngine().ok());
        auto rare = lib->Search("jesus wept", 60, true);
        CHECK(rare.ok() && rare.value().size() == 1);
        CHECK(rare.ok() && rare.value().size() == 1 && rare.value()[0].bookId == "Y1961");
    }
    eng.ClearVocabulary("table");
    std::filesystem::remove_all(dir);
}

void TestTheTableSearchIndexing() {
    auto& eng = s::SearchEngine::Instance();
    CHECK(eng.Initialize().ok());

    std::filesystem::remove_all(kRoot);
    auto lib = lib::TheTableLibrary::Open(PathOf("index.json"));
    CHECK(lib->UnindexFromSearchEngine().ok());
    CHECK(lib->Books().empty());

    // Two sermons in one year book.
    CHECK(lib->ImportSermon("downloads/1953/53_0217_Only_Believe.txt",
                            "Only believe, all things are possible to them that believe in His name today.\n\n"
                            "The second paragraph carries more words so it survives the length filter easily.").ok());
    CHECK(lib->ImportSermon("downloads/1953/53_0218_My_Angel.txt",
                            "My angel shall go before thee and the road is prepared for the journey ahead of you.\n\n"
                            "Its closing paragraph also carries more than the forty characters needed to stand.").ok());

    // Indexing: one document per sermon.
    auto indexed = lib->IndexWithSearchEngine();
    CHECK(indexed.ok());
    CHECK(indexed.value() == 2);

    // The library's own documents are searchable through the engine, by text...
    auto hit = eng.Search("road is prepared");
    CHECK(hit.ok() && !hit.value().empty());
    bool foundAngel = false;
    for (const auto& r : hit.value())
        foundAngel |= r.documentId == "table:Y1953:2" && r.type == "table";
    CHECK(foundAngel);

    // ...by title (the sermon code keeps it unique)...
    auto byTitle = eng.Search("0217");
    CHECK(byTitle.ok() && !byTitle.value().empty());
    bool foundOnly = false;
    for (const auto& r : byTitle.value())
        foundOnly |= r.documentId == "table:Y1953:1";
    CHECK(foundOnly);

    // ...and through the type filter.
    s::SearchFilter tableOnly;
    tableOnly.type = "table";
    auto typed = eng.Search("paragraph", tableOnly);
    CHECK(typed.ok());
    for (const auto& r : typed.value()) CHECK(r.type == "table");

    // A re-index upserts (no duplicates), and the document content follows the library.
    CHECK(lib->IndexWithSearchEngine().ok());
    auto afterUpsert = eng.Search("road is prepared", tableOnly);
    CHECK(afterUpsert.ok());
    size_t angelDocs = 0;
    for (const auto& r : afterUpsert.value())
        angelDocs += r.documentId == "table:Y1953:2" ? 1u : 0u;
    CHECK(angelDocs == 1);

    // Cancellation (the app's quit-crash fix): a pre-set flag ends the walk
    // BEFORE the first upsert — ok, zero indexed, the existing documents stay.
    std::atomic<bool> stop{true};
    auto cancelledRun = lib->IndexWithSearchEngine(&stop);
    CHECK(cancelledRun.ok());
    CHECK(cancelledRun.value() == 0);
    auto stillThere = eng.Search("road is prepared", tableOnly);
    CHECK(stillThere.ok() && !stillThere.value().empty());

    // Other content in the index is untouched (the upsert never clobbers the rest).
    s::SearchDocument song;
    song.id = "index-test-song";
    song.type = "song";
    song.title = "Index Test Song";
    song.content = "unrelated hymn words entirely";
    CHECK(eng.IndexDocument(song).ok());
    CHECK(lib->IndexWithSearchEngine().ok());
    auto songStill = eng.Search("unrelated hymn");
    CHECK(songStill.ok() && !songStill.value().empty());

    // Unindexing drops exactly this library's documents.
    CHECK(lib->UnindexFromSearchEngine().ok());
    auto gone = eng.Search("road is prepared", tableOnly);
    CHECK(gone.ok() && gone.value().empty());
    auto songRemains = eng.Search("unrelated hymn");
    CHECK(songRemains.ok() && !songRemains.value().empty());

    CHECK(eng.Shutdown().ok());
    CHECK(eng.Initialize().ok());   // other tests re-start the engine

    // ---- a DAMAGED store never fails the read, and its bytes survive -------
    {
        const std::string path = PathOf("damaged.json");
        WriteFileBytes(path, "{ not json");
        auto broken = lib::TheTableLibrary::Open(path);
        CHECK(broken->Books().empty());                       // the read goes on
        CHECK(QuarantineOf(kRoot, "damaged.json") == "{ not json");
        CHECK(broken->ImportSermon("downloads/1953/53_0401_Healed.txt",
                                   "A sermon imported after the store was rebuilt still lands, with paragraphs this long.\n\n"
                                   "And its second paragraph is long enough to be kept as well, which is the point.").ok());
        std::ifstream rebuilt(path, std::ios::binary);
        const std::string text((std::istreambuf_iterator<char>(rebuilt)), std::istreambuf_iterator<char>());
        CHECK(text.find("\"books\"") != std::string::npos);   // a healthy document again
    }

    // ---- a store that PARSES but has no 'books' is damaged too ------------
    {
        const std::string path = PathOf("shapeless.json");
        WriteFileBytes(path, R"({"schema":1,"notes":[{"id":"n1","ref":"John 1:1"}]})");
        auto broken = lib::TheTableLibrary::Open(path);
        auto shapelessNotes = broken->Notes();
        CHECK(broken->Books().empty() && shapelessNotes.ok() && shapelessNotes.value().empty());
        // nothing loadable was in it, and it was not silently thrown away either
        CHECK(!QuarantineOf(kRoot, "shapeless.json").empty());
    }
}

// The app indexes the sermons as a WORD LIST (no documents in the engine), and a paragraph that says the typed words
// together outranks one where they are a page apart — even when the scattered one comes from the sermon listed first.
void TestTheTableVocabularyAndRanking() {
    auto& eng = s::SearchEngine::Instance();
    CHECK(eng.Initialize().ok());
    std::filesystem::remove_all(kRoot);
    auto lib = lib::TheTableLibrary::Open(PathOf("vocab.json"));
    CHECK(lib->UnindexFromSearchEngine().ok());

    // Sermon 1 is read first, and holds the words scattered; sermon 2 says them together.
    CHECK(lib->ImportSermon("downloads/1953/53_0101_Scattered.txt",
                            "The farmer went out early and worked the fields through a very long season of rain and sun "
                            "until at last the harvest finally came in and was carried home to the old red barn.\n\n"
                            "A closing paragraph with nothing in it that matters, only enough words to stand on its own.").ok());
    CHECK(lib->ImportSermon("downloads/1953/53_0102_Together.txt",
                            "Tell me about the farmer harvest barn story, said the boy, and the old man smiled at him.\n\n"
                            "A closing paragraph with nothing in it that matters, only enough words to stand on its own.").ok());

    const size_t docsBefore = eng.DocumentCount();
    for (const bool exact : { false, true }) {
        auto found = lib->Search("farmer harvest barn", 10, exact);
        // Loose finds both paragraphs; locked wants the words together, so the scattered one drops out altogether.
        CHECK(found.ok() && found.value().size() >= (exact ? 1u : 2u));
        if (found.ok() && !found.value().empty()) {
            // The paragraph with the three words side by side is first — the sermon order would have put the other there.
            CHECK(found.value().front().reference.find("0102") != std::string::npos);
            CHECK(found.value().front().reference.find("0101") == std::string::npos);
        }
    }
    // Typed out of order, the in-order paragraph still leads the scattered one (the order typed counts).
    auto reordered = lib->Search("barn harvest farmer", 10, false);
    CHECK(reordered.ok() && !reordered.value().empty());

    // THE WORD LIST: the sermons' words reach the engine's term queries, with no sermon document stored there.
    auto indexed = lib->IndexVocabularyWithSearchEngine();
    CHECK(indexed.ok() && indexed.value() == 2);
    CHECK(eng.DocumentCount() == docsBefore);                       // not one sermon became a document
    s::SearchFilter tableOnly;
    tableOnly.type = "table";
    auto none = eng.Search("harvest", tableOnly);
    CHECK(none.ok() && none.value().empty());
    const auto prefix = eng.PrefixCandidates("farm");
    CHECK(std::find(prefix.begin(), prefix.end(), "farmer") != prefix.end());
    // A re-run replaces the list; unindexing clears it.
    CHECK(lib->IndexVocabularyWithSearchEngine().ok());
    CHECK(lib->UnindexFromSearchEngine().ok());
    const auto gone = eng.PrefixCandidates("farm");
    CHECK(std::find(gone.begin(), gone.end(), "farmer") == gone.end());

    // A library that is saved and read back comes back whole (the loader reads one sermon at a time).
    auto reopened = lib::TheTableLibrary::Open(PathOf("vocab.json"));
    CHECK(reopened->BookIndex().size() == lib->BookIndex().size());
    auto again = reopened->Search("farmer harvest barn", 10, false);
    CHECK(again.ok() && !again.value().empty());

    std::filesystem::remove_all(kRoot);
}

// ===========================================================================
// THE TYPING TAIL (the sermon pane's own search box)
// ===========================================================================
void TestTheTableTypingTail() {
    const std::string path = PathOf("tail/library.json");
    std::filesystem::remove_all(kRoot + "/tail");
    auto lib = lib::TheTableLibrary::Open(path);
    CHECK(lib->Books().empty());

    // The sermon the user expected to see, and two decoys: one that carries only
    // some of the typed words, one whose paragraph says a different "rec" word.
    CHECK(lib->ImportSermon(
        "downloads/1959/59_1217_What_Was_The_Holy_Ghost_Given_For.txt",
        "You people, it's absolutely essential and necessary, and compelling and compulsory, "
        "that you receive the Holy Ghost now. For, if you don't, you can't come in.\n\n"
        "And the second paragraph of this sermon stands on its own words entirely, which keeps it.").ok());
    CHECK(lib->ImportSermon(
        "downloads/1957/57_1211_Sirs_We_Would_See_Jesus.txt",
        "Whoever who has his heart right with God, God will honor that person, because the people "
        "of the world are watching the church and the living God they claim to serve.\n\n"
        "And a second paragraph here is long enough to be kept by the importer, without fail.").ok());
    CHECK(lib->ImportSermon(
        "downloads/1947/47_0412_Faith_Is_The_Substance.txt",
        "Faith is the substance of things hoped for, compelling every man to record what he has "
        "seen and heard in this life among the people of God in the earth.\n\n"
        "And its second paragraph is a little longer so that it survives the length filter.").ok());
    CHECK(lib->IndexWithSearchEngine().ok());

    // 1. The half-typed tail finds the "receive" paragraph — the bug's whole point.
    auto halfTyped = lib->Search("compelling that you rec", 20);
    CHECK(halfTyped.ok() && !halfTyped.value().empty());
    bool foundReceive = false;
    for (const auto& h : halfTyped.value())
        foundReceive |= h.fullText.find("that you receive the Holy Ghost") != std::string::npos;
    CHECK(foundReceive);

    // 2. And it LEADS: the likeliest reading of "rec" (the one the corpus uses
    //    most) is ranked above the merely possible one ("record").
    CHECK(halfTyped.value()[0].fullText.find("you receive the Holy Ghost") != std::string::npos);
    CHECK(halfTyped.value()[0].reference.rfind("59-1217", 0) == 0);

    // 3. Every typed word still counts: a paragraph carrying only "that you" is
    //    not an answer to a query that also typed "compelling".
    auto withoutFirst = lib->Search("compelling his heart right", 20);
    for (const auto& h : withoutFirst.value())
        CHECK(h.fullText.find("compelling") != std::string::npos);

    // 4. The same query with the word COMPLETE behaves identically (nothing about
    //    a finished word changed).
    auto complete = lib->Search("compelling that you receive", 20);
    CHECK(complete.ok() && !complete.value().empty());
    CHECK(complete.value()[0].fullText.find("you receive the Holy Ghost") != std::string::npos);

    // 5. The padlock stays verbatim: locked, "rec" is not a word and the
    //    half-typed query finds nothing — completion is exactly what it refuses.
    auto locked = lib->Search("compelling that you rec", 20, /*exactWords=*/true);
    CHECK(locked.ok() && locked.value().empty());
}

void TestTheTableCitationSuffixCode() {
    const std::string path = PathOf("suffix/library.json");
    std::filesystem::remove_all(kRoot + "/suffix");
    auto lib = lib::TheTableLibrary::Open(path);
    CHECK(lib->Books().empty());
    CHECK(lib->ImportSermon(
        "downloads/1955/1955 0109E Beginning And Ending Of The Gentile Dispensation.txt",
        "And Daniel was the prophet to the Gentiles, and Daniel saw all the Gentile ages rise and "
        "fall before the God of heaven set up His kingdom upon the earth in these last days, and "
        "the prophet spoke of every age that would follow it, one after another, until the end.").ok());

    auto books = lib->Books();
    CHECK(books.size() == 1);
    CHECK(books[0].chapters.size() == 1);
    // The list still names the sermon by its code ("0109E Beginning …").
    CHECK(books[0].chapters[0].title == "0109E Beginning And Ending Of The Gentile Dispensation");

    // ...and the citation prints it once: year, code, the title WITHOUT the code.
    CHECK(lib->Citation("Y1955", 1, 0)
          == "55-0109E - Beginning And Ending Of The Gentile Dispensation");
    CHECK(lib->Citation("Y1955", 1, 1)
          == "55-0109E - Beginning And Ending Of The Gentile Dispensation 1");
    CHECK(lib->CitationCode("Y1955", 1) == "55-0109E");

    // A title that only IS its code keeps it (nothing is left to print otherwise).
    CHECK(lib->ImportSermon("downloads/1955/1955 0200.txt",
                            "A sermon whose file name carries no title words at all, only its own "
                            "date code, still has to read as something in the library list today.")
              .ok());
    CHECK(lib->Citation("Y1955", 2, 0) == "55-0200 - 0200");
}

// The sermon text kept in a memory-mapped file (TheTableLibrary::Load): same words, same search, copies that outlive
// the library, imports after the load, a save and reload, and the file gone once nothing uses it.
void TestTheTableMappedText() {
    const std::string dir = kRoot + "/mapped";
    std::filesystem::remove_all(dir);
    std::filesystem::create_directories(dir);
    const std::string file = dir + "/table.json";
    const std::string para2 = "The second paragraph carries more words so it survives the length filter easily, mapped.";
    {
        auto lib = lib::TheTableLibrary::Open(file);
        CHECK(lib->ImportSermon("downloads/1953/53_0217_Only_Believe.txt",
                                "Only believe, all things are possible to them that believe.\n\n" + para2).ok());
        CHECK(lib->ImportSermon("downloads/1954/54_0101_Second_Sermon.txt",
                                "Another sermon begins with a different opening line of text for the mapped test.\n\n"
                                "And a closing paragraph about believing that reads long enough to be kept as text.").ok());
    }
    // The cache's text blob (it used to be a per-run "<library>.text.<seq>-<tick>" swap).
    const auto textFiles = [&] {
        size_t n = 0;
        for (const auto& e : std::filesystem::directory_iterator(dir))
            if (e.path().filename().string().find(".cache.text") != std::string::npos) ++n;
        return n;
    };

    lib::TheTableLibrary::SetMapThresholdBytes(0);   // map even this tiny library
    std::vector<lib::TheTableVerse> keptCopy;
    {
        auto lib = lib::TheTableLibrary::Open(file);
        CHECK(textFiles() == 1);
        auto ch = lib->GetChapter("Y1953", 1);
        CHECK(ch.ok());
        CHECK(ch.value().verses.size() == 2);
        CHECK(ch.value().verses[0].text.view().rfind("Only believe", 0) == 0);
        CHECK(ch.value().verses[1].text == para2);
        CHECK(ch.value().verses[0].heading == "0217 Only Believe");   // the first paragraph keeps the title
        CHECK(ch.value().verses[1].heading.empty());
        keptCopy = ch.value().verses;   // a copy that will outlive the library

        auto hits = lib->Search("believing paragraph");
        CHECK(hits.ok() && !hits.value().empty());
        if (hits.ok() && !hits.value().empty())
            CHECK(hits.value().front().fullText.find("believing") != std::string::npos);

        // An import after the load adds owned text next to the mapped; both save and read back.
        CHECK(lib->ImportSermon("downloads/1955/55_0301_Third_Sermon.txt",
                                "A third sermon added after the load has its own paragraph of sufficient length.\n\n"
                                "With another paragraph following it so that the chapter holds two of them.").ok());
        CHECK(lib->Save().ok());
    }
    // The library is gone, but a copied verse still reads (it shares what keeps the file alive). The blob is the CACHE's
    // text now, not a per-run swap: it stays for the next launch.
    CHECK(textFiles() == 1);
    CHECK(keptCopy.size() == 2 && keptCopy[1].text == para2);
    keptCopy.clear();
    CHECK(textFiles() == 1);

    {
        auto lib = lib::TheTableLibrary::Open(file);   // reload from the saved JSON
        auto books = lib->Books();
        CHECK(books.size() == 3);
        auto ch = lib->GetChapter("Y1955", 1);
        CHECK(ch.ok() && ch.value().verses.size() == 2);
        if (ch.ok() && !ch.value().verses.empty())
            CHECK(ch.value().verses[0].text.view().rfind("A third sermon", 0) == 0);
    }
    lib::TheTableLibrary::SetMapThresholdBytes(4u << 20);
    CHECK(textFiles() == 1);   // (the cache outlives the library object)
    std::filesystem::remove_all(dir);
}

// The persisted cache (TheTableLibrary::Load): an unchanged library is adopted on the next launch (its text is mapped,
// nothing is parsed or tokenized), a note RE-KEYS it, an import drops it, and a torn payload, a missing key or a moved
// library file is discarded rather than trusted.
void TestTheTableCache() {
    const std::string dir = kRoot + "/cache";
    std::filesystem::remove_all(dir);
    std::filesystem::create_directories(dir);
    const std::string file = dir + "/table.json";
    const std::string cacheFile = file + ".cache";
    const std::string keyFile = file + ".cache.key";
    const auto exists = [](const std::string& path) {
        std::error_code ec;
        return std::filesystem::exists(path, ec);
    };
    // Same bytes, a new modification time: what an external rewrite of the library looks like.
    const auto touch = [&](const std::string& path) {
        std::string bytes;
        {
            std::ifstream in(path, std::ios::binary);
            bytes.assign(std::istreambuf_iterator<char>(in), std::istreambuf_iterator<char>());
        }
        WriteFileBytes(path, bytes);
    };

    lib::TheTableLibrary::SetMapThresholdBytes(0);
    {
        auto lib = lib::TheTableLibrary::Open(file);
        CHECK(lib->ImportSermon("downloads/1953/53_0217_Only_Believe.txt",
                                "Only believe, all things are possible to them that believe.\n\n"
                                "The second paragraph carries more words so it survives the length filter easily, cached.").ok());
        CHECK(lib->ImportSermon("downloads/1954/54_0101_Second_Sermon.txt",
                                "Another sermon begins with a different opening line of text for the cache test.\n\n"
                                "And a closing paragraph about believing that reads long enough to be kept as text.").ok());
    }
    // The first real load builds the cache; the word-list pass adds its words and blooms to it.
    {
        auto lib = lib::TheTableLibrary::Open(file);
        CHECK(!lib->LoadedFromCache());
        CHECK(exists(cacheFile) && exists(keyFile));
        CHECK(lib->IndexVocabularyWithSearchEngine().ok());
    }

    // 1. AN UNCHANGED LIBRARY IS ADOPTED ON THE NEXT LAUNCH, and it still reads and searches.
    {
        auto lib = lib::TheTableLibrary::Open(file);
        CHECK(lib->LoadedFromCache());
        auto ch = lib->GetChapter("Y1953", 1);
        CHECK(ch.ok() && ch.value().verses.size() == 2);
        if (ch.ok() && ch.value().verses.size() == 2)
            CHECK(ch.value().verses[1].text.view().find("cached") != std::string::npos);
        auto hits = lib->Search("believing paragraph");
        CHECK(hits.ok() && !hits.value().empty());
        // The word list and blooms came back with the cache: no second walk of every paragraph.
        CHECK(lib->IndexVocabularyWithSearchEngine().ok());
        CHECK(lib->Books().size() == 2);
    }

    // 2. A NOTE DOES NOT TOUCH THE LIBRARY FILE: it goes to the small notes file beside it, so the library (and the cache
    //    keyed on it) are exactly as they were, and the next launch still maps.
    const std::string notesFile = dir + "/table.userdata.json";
    {
        auto lib = lib::TheTableLibrary::Open(file);
        CHECK(lib->LoadedFromCache());
        const auto sizeBefore = std::filesystem::file_size(file);
        const auto timeBefore = std::filesystem::last_write_time(file);
        CHECK(lib->AddNote("Y1953", 1, 1, "a note to keep").ok());
        CHECK(lib->SetHighlight("Y1953", 1, 2, true).ok());
        CHECK(std::filesystem::file_size(file) == sizeBefore && std::filesystem::last_write_time(file) == timeBefore);
        CHECK(exists(notesFile));
    }
    {
        auto lib = lib::TheTableLibrary::Open(file);
        CHECK(lib->LoadedFromCache());
        auto notes = lib->Notes();
        CHECK(notes.ok() && notes.value().size() == 1);
        if (notes.ok() && !notes.value().empty())
            CHECK(notes.value().front().text == "a note to keep");
        CHECK(lib->IsHighlighted("Y1953", 1, 2).ok() && lib->IsHighlighted("Y1953", 1, 2).value());
    }
    // 2b. A LIBRARY FROM BEFORE THE SPLIT: notes only inside the library file, no notes file. The open reads them from the
    //     library (once), writes the notes file, and the next open — still from the cache — has them from that file.
    {
        std::filesystem::remove(notesFile);
        {
            std::ifstream in(file, std::ios::binary);
            std::string body((std::istreambuf_iterator<char>(in)), std::istreambuf_iterator<char>());
            const size_t close = body.rfind('}');
            CHECK(close != std::string::npos);
            body.insert(close, ",\"notes\":[{\"id\":\"n1\",\"ref\":\"r\",\"bookId\":\"Y1953\",\"chapter\":1,\"verse\":1,"
                               "\"text\":\"from the old layout\",\"createdMs\":1,\"modifiedMs\":1}],\"highlights\":[\"Y1953:1:1\"]");
            WriteFileBytes(file, body);
        }
        {
            auto lib = lib::TheTableLibrary::Open(file);   // the library changed: parsed, and the notes file written
            auto notes = lib->Notes();
            CHECK(notes.ok() && notes.value().size() == 1 && notes.value().front().text == "from the old layout");
            CHECK(exists(notesFile));
        }
        {
            auto lib = lib::TheTableLibrary::Open(file);
            CHECK(lib->LoadedFromCache());
            auto notes = lib->Notes();
            CHECK(notes.ok() && notes.value().size() == 1 && notes.value().front().text == "from the old layout");
            CHECK(lib->IsHighlighted("Y1953", 1, 1).ok() && lib->IsHighlighted("Y1953", 1, 1).value());
        }
    }

    // 3. A TORN PAYLOAD IS DISCARDED, not trusted (half the bytes, the key still naming the whole).
    {
        std::string bytes;
        {
            std::ifstream in(cacheFile, std::ios::binary);
            bytes.assign(std::istreambuf_iterator<char>(in), std::istreambuf_iterator<char>());
        }
        CHECK(bytes.size() > 16);
        WriteFileBytes(cacheFile, bytes.substr(0, bytes.size() / 2));
        auto lib = lib::TheTableLibrary::Open(file);
        CHECK(!lib->LoadedFromCache());
        auto ch = lib->GetChapter("Y1954", 1);
        CHECK(ch.ok() && ch.value().verses.size() == 2);
    }
    // 4. A MISSING KEY IS NOT ENOUGH: the load above rebuilt the set, and one missing file discards all of it.
    {
        auto lib = lib::TheTableLibrary::Open(file);
        CHECK(lib->LoadedFromCache());
    }
    {
        std::filesystem::remove(keyFile);
        auto lib = lib::TheTableLibrary::Open(file);
        CHECK(!lib->LoadedFromCache());
    }
    {
        auto lib = lib::TheTableLibrary::Open(file);
        CHECK(lib->LoadedFromCache());
    }

    // 5. THE LIBRARY MOVED (same bytes, later mtime): parsed again, and a fresh cache taken after that.
    {
        touch(file);
        auto lib = lib::TheTableLibrary::Open(file);
        CHECK(!lib->LoadedFromCache());
        CHECK(lib->Books().size() == 2);
    }
    {
        auto lib = lib::TheTableLibrary::Open(file);
        CHECK(lib->LoadedFromCache());
    }

    // 6. AN IMPORT DROPS THE CACHE: its blobs no longer hold every paragraph, so nothing may name them.
    {
        auto lib = lib::TheTableLibrary::Open(file);
        CHECK(lib->LoadedFromCache());
        CHECK(lib->ImportSermon("downloads/1955/55_0301_Third_Sermon.txt",
                                "A third sermon added after the load has its own paragraph of sufficient length.\n\n"
                                "With another paragraph following it so that the chapter holds two of them.").ok());
    }
    CHECK(!exists(keyFile));
    {
        auto lib = lib::TheTableLibrary::Open(file);
        CHECK(!lib->LoadedFromCache());
        CHECK(lib->Books().size() == 3);
        auto ch = lib->GetChapter("Y1955", 1);
        CHECK(ch.ok() && ch.value().verses.size() == 2);
    }
    lib::TheTableLibrary::SetMapThresholdBytes(4u << 20);
    std::filesystem::remove_all(dir);
}
