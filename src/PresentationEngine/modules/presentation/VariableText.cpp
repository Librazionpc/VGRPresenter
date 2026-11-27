#include "modules/presentation/VariableText.hpp"

#include <mutex>
#include <unordered_map>

namespace bps::presentation {

namespace {

std::mutex g_mutex;
std::unordered_map<std::string, VariableEntry> g_variables;
// See VariableRevision(): only a real change moves it.
std::uint64_t g_revision = 0;
// The list variables' derived words (see SetListTexts).
std::unordered_map<std::string, std::string> g_listTexts;

} // namespace

void SetVariables(std::vector<VariableEntry> entries) {
    // Built before the lock (a publish can be several entries, and a resolve on a
    // composition thread must never wait on that build).
    std::unordered_map<std::string, VariableEntry> next;
    next.reserve(entries.size());
    for (VariableEntry& entry : entries)
        if (!entry.id.empty())
            next[entry.id] = std::move(entry);
    std::lock_guard<std::mutex> lock(g_mutex);
    if (g_variables == next)
        return;   // the same list again (a settings load): nothing to re-draw
    g_variables = std::move(next);
    ++g_revision;
}

bool SetListTexts(std::unordered_map<std::string, std::string> texts) {
    std::lock_guard<std::mutex> lock(g_mutex);
    if (g_listTexts == texts)
        return false;
    g_listTexts = std::move(texts);
    ++g_revision;
    return true;
}

std::uint64_t VariableRevision() {
    std::lock_guard<std::mutex> lock(g_mutex);
    return g_revision;
}

std::string VariableText(std::string_view id, bool* found) {
    std::lock_guard<std::mutex> lock(g_mutex);
    const auto it = g_variables.find(std::string(id));
    if (found)
        *found = it != g_variables.end();
    if (it == g_variables.end() || !it->second.enabled)
        return {};
    // A list variable's words come from the list layer; every other variable holds its own.
    const auto list = g_listTexts.find(it->first);
    return list != g_listTexts.end() ? list->second : it->second.text;
}

} // namespace bps::presentation
