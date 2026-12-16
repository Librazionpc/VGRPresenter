// Unit tests: the app's settings (Settings > General and Smart Config), the hardware report, and backups / recovery.
//   ./bps_unit_tests settings
#include "TestHarness.hpp"

#include <algorithm>
#include <set>

#include "modules/settings/AppSettings.hpp"
#include "modules/settings/DataProtection.hpp"
#include "modules/settings/SmartConfig.hpp"

namespace {
namespace st = bps::settings;
using J = bps::json::Value;

const std::string kRoot = "/tmp/bps_settings_test";

bps::platform::IFilesystem& Fs() { return bps::platform::PlatformAccessor::Get().Filesystem(); }
} // namespace

void TestAppSettings() {
    (void)Fs().RemoveAll(kRoot);
    const std::string file = kRoot + "/settings.json";
    st::AppSettings s(file);
    CHECK(s.Load().ok());   // no file yet: just the defaults

    // ---- the defaults the engine ships ----
    CHECK(!s.GetBool("appearance.lockInMode"));
    CHECK(s.GetString("appearance.accent") == "purple" && s.GetString("appearance.theme") == "dark");
    CHECK(!s.GetBool("startup.openLastProject") && !s.GetBool("startup.launchAtLogin") && !s.GetBool("startup.autosave"));
    // Restore-last-session is OFF by default: the app starts on the home (Show)
    // screen with nothing opened. Resuming is opt-in (see AppSettings.cpp).
    CHECK(!s.GetBool("preferences.restoreLastSession") && !s.GetBool("preferences.closeToTray") && !s.GetBool("preferences.startMinimized"));
    CHECK(s.GetBool("backups.automatic") && s.GetInt("backups.intervalMinutes") == 30 && s.GetInt("backups.keepLast") == 10);
    CHECK(s.GetBool("backups.crashRecovery") && s.GetBool("notifications.show") && s.GetString("notifications.logLevel") == "info");
    // The extra categories a backup may carry: opt-in, so a fresh store backs up
    // only the show.
    CHECK(!s.GetBool("backups.includeSettings") && !s.GetBool("backups.includeOverlays")
          && !s.GetBool("backups.includeTemplates"));
    CHECK(s.Profile() == "performance" && s.Mode() == "smart");
    CHECK(s.GetInt("smart.gpuBudgetPct") == 80 && s.GetInt("smart.cpuBudgetPct") == 60);

    // Every definition is sound: a unique key under its group, and a default that passes its own rules.
    std::set<std::string> keys;
    for (const st::SettingDef& d : st::AppSettings::Definitions()) {
        CHECK(keys.insert(d.key).second);
        CHECK(d.key.rfind(d.group + ".", 0) == 0);
        CHECK(!d.label.empty());
        CHECK(st::AppSettings::Find(d.key) == &d);
        CHECK(s.Set(d.key, d.dflt).ok());
        CHECK(s.Get(d.key).ToString() == d.dflt.ToString());
        if (d.kind == st::SettingKind::Choice) CHECK(!d.choices.empty());
    }
    CHECK(st::AppSettings::Find("nope.nothing") == nullptr);

    // ---- every rule, one at a time; a refused write changes nothing ----
    CHECK(!s.Set("nope.nothing", J::Bool(true)).ok());
    CHECK(s.Get("nope.nothing").isNull() && !s.GetBool("nope.nothing") && s.GetInt("nope.nothing") == 0);
    CHECK(!s.Set("appearance.lockInMode", J::String("yes")).ok());          // wrong type
    CHECK(!s.Set("appearance.accent", J::String("pink")).ok());             // not a choice
    CHECK(!s.Set("appearance.accent", J::Bool(true)).ok());
    CHECK(!s.Set("smart.gpuBudgetPct", J::Number(5)).ok());                 // below the range
    CHECK(!s.Set("smart.gpuBudgetPct", J::Number(101)).ok());               // above it
    CHECK(!s.Set("smart.gpuBudgetPct", J::Number(55.5)).ok());              // not whole
    CHECK(!s.Set("smart.gpuBudgetPct", J::String("55")).ok());
    CHECK(!s.Set("backups.keepLast", J::Number(7)).ok());                   // only the listed values
    CHECK(!s.Set("session.lastShowPath", J::String(std::string(5000, 'x'))).ok());
    CHECK(s.GetString("appearance.accent") == "purple" && s.GetInt("smart.gpuBudgetPct") == 80 && s.GetInt("backups.keepLast") == 10);

    // ---- listeners hear a real change, and only that ----
    std::vector<std::string> heard;
    const size_t id = s.Subscribe([&](const std::string& key) { heard.push_back(key); });
    CHECK(s.Set("appearance.accent", J::String("green")).ok());
    CHECK(s.Set("appearance.accent", J::String("green")).ok());             // the same value: nobody is told
    CHECK(!s.Set("appearance.accent", J::String("pink")).ok());             // a refused value: nobody is told
    CHECK(heard.size() == 1 && heard[0] == "appearance.accent");
    s.Unsubscribe(id);
    CHECK(s.Set("appearance.accent", J::String("blue")).ok() && heard.size() == 1);

    // ---- what changed is kept, and only that ----
    CHECK(s.Set("startup.autosave", J::Bool(true)).ok());
    CHECK(s.Set("backups.keepLast", J::Number(20)).ok());
    CHECK(s.Set("session.lastShowPath", J::String("C:/shows/Sunday.vgr")).ok());
    {
        st::AppSettings again(file);
        CHECK(again.Load().ok());
        CHECK(again.GetString("appearance.accent") == "blue" && again.GetBool("startup.autosave"));
        CHECK(again.GetInt("backups.keepLast") == 20 && again.GetString("session.lastShowPath") == "C:/shows/Sunday.vgr");
        CHECK(!again.GetBool("appearance.lockInMode"));
        auto text = Fs().ReadText(file);
        CHECK(text.ok() && text.value().find("lockInMode") == std::string::npos && text.value().find("appearance.accent") != std::string::npos);
    }

    // ---- a damaged file SELF-HEALS: set aside as evidence, then rebuilt ----
    // (was: Load() failed outright and the damaged bytes were left in place for
    // the next save to overwrite — the file could be neither read nor recovered)
    CHECK(Fs().Write(file, "{ not json").ok());
    {
        st::AppSettings broken(file);
        CHECK(broken.Load().ok());                        // damage never fails the read
        CHECK(broken.GetString("appearance.accent") == "purple");   // the defaults stand

        // The damaged bytes are preserved VERBATIM under a name that says what
        // they are — the evidence a "why did my settings reset?" needs.
        std::vector<std::string> quarantine;
        auto entries = Fs().FindFiles(kRoot, "");
        CHECK(entries.ok());
        if (entries.ok())
            for (const auto& e : entries.value())
                if (e.find(".corrupt-") != std::string::npos) quarantine.push_back(e);
        CHECK(quarantine.size() == 1);
        if (quarantine.size() == 1) {
            auto kept = Fs().ReadText(quarantine.front());
            CHECK(kept.ok() && kept.value() == "{ not json");
        }

        // ...and the next save REBUILDS a healthy file at the original path, so
        // the very next launch reads a real settings file again.
        CHECK(broken.Set("appearance.accent", J::String("green")).ok());
        auto rebuilt = Fs().ReadText(file);
        CHECK(rebuilt.ok() && json::Parse(rebuilt.value()).ok());
        if (rebuilt.ok()) CHECK(rebuilt.value().find("green") != std::string::npos);
        CHECK(broken.GetString("appearance.accent") == "green");
    }
    // ...and a value the rules refuse is dropped while the good ones stay
    CHECK(Fs().Write(file, R"({"version":1,"settings":{"appearance.accent":"pink","smart.gpuBudgetPct":55,"unknown.key":1}})").ok());
    { st::AppSettings partial(file); CHECK(partial.Load().ok());
      CHECK(partial.GetString("appearance.accent") == "purple" && partial.GetInt("smart.gpuBudgetPct") == 55); }

    // ---- the video board's roster rides the SAME registered-key contract as the audio one ----
    // (an unregistered key refuses every write — the old undeclared session.videoRoster toasted
    // "there is no setting 'session.videoRoster'" from Settings · Audio & Video)
    CHECK(s.Set("session.videoRoster", J::String(R"([{\"label\":\"Cam\",\"kind\":\"ndi\"}])")).ok());
    CHECK(!s.Set("session.notASetting", J::String("x")).ok());
    {
        st::AppSettings again(file);
        CHECK(again.Load().ok());
        CHECK(again.GetString("session.videoRoster") == R"([{\"label\":\"Cam\",\"kind\":\"ndi\"}])");
    }

    // ---- Settings · Outputs' default media fit ----
    // (undeclared, it refused every pick with a red "there is no setting
    // 'outputs.defaultMediaFit'" toast and forgot the choice on the next launch)
    CHECK(s.Set("outputs.defaultMediaFit", J::String("cover")).ok());
    CHECK(s.GetString("outputs.defaultMediaFit") == "cover");
    CHECK(!s.Set("outputs.defaultMediaFit", J::String("stretch")).ok());   // not one of the three choices
    {
        st::AppSettings again(file);
        CHECK(again.Load().ok());
        CHECK(again.GetString("outputs.defaultMediaFit") == "cover");
    }

    // ---- the main screen's Projects sidebar: a dragged width, with -1 meaning "auto" ----
    // (an unregistered key refused every write — the new session.projectsColumnWidth toasted
    // "there is no setting 'session.projectsColumnWidth'" as soon as the pane's save timer fired)
    CHECK(s.Set("session.projectsColumnWidth", J::Number(360)).ok());
    CHECK(s.GetInt("session.projectsColumnWidth") == 360);
    CHECK(!s.Set("session.projectsColumnWidth", J::Number(900)).ok());   // wider than the handle can ever drag
    {
        st::AppSettings again(file);
        CHECK(again.Load().ok());
        CHECK(again.GetInt("session.projectsColumnWidth") == 360);
    }
    CHECK(s.Set("session.projectsColumnWidth", J::Number(-1)).ok());     // double-click: back to auto
    CHECK(s.GetInt("session.projectsColumnWidth") == -1);
    {
        auto text = Fs().ReadText(file);   // auto is the default, so nothing of it is kept in the file
        CHECK(text.ok() && text.value().find("projectsColumnWidth") == std::string::npos);
    }

    // ---- the other two main-screen side columns: independent widths, both remembered ----
    // (the output monitors column and the template inspector were runtime-only, so
    // every restart put them back to their defaults and one drag moved the other)
    CHECK(s.Set("session.outputsColumnWidth", J::Number(420)).ok());
    CHECK(s.Set("session.templateColumnWidth", J::Number(300)).ok());
    CHECK(s.GetInt("session.outputsColumnWidth") == 420 && s.GetInt("session.templateColumnWidth") == 300);
    CHECK(!s.Set("session.outputsColumnWidth", J::Number(-40)).ok());     // below the -1 "auto" sentinel
    CHECK(!s.Set("session.templateColumnWidth", J::Number(561)).ok());     // wider than the handle can drag
    {
        st::AppSettings again(file);
        CHECK(again.Load().ok());
        CHECK(again.GetInt("session.outputsColumnWidth") == 420);
        CHECK(again.GetInt("session.templateColumnWidth") == 300);
    }

    // ---- the Shows template inspector: the All default plus ONE JSON key for the per-category picks ----
    CHECK(s.Set("shows.defaultTemplate", J::String("tpl-default")).ok());
    CHECK(s.Set("session.showsCategoryTemplates", J::String(R"({"Verse":"tpl-verse"})")).ok());
    CHECK(s.Set("song.template", J::String("tpl-default")).ok());               // Quick Lyrics' song profile
    CHECK(!s.Set("shows.categoryTemplate.Verse", J::String("tpl-verse")).ok());  // a per-name key is still not a setting
    {
        st::AppSettings again(file);
        CHECK(again.Load().ok());
        CHECK(again.GetString("shows.defaultTemplate") == "tpl-default");
        CHECK(again.GetString("session.showsCategoryTemplates") == R"({"Verse":"tpl-verse"})");
        CHECK(again.GetString("song.template") == "tpl-default");
    }

    // ---- the library tabs' remembered PLACE (user call: "make the app remember its
    const std::string scripturePlace =
        R"({"source":"ENGLISHK21","book":"Psalms","chapter":119,"picked":[35],"row":{"number":35,"partIndex":0}})";
    const std::string tablePlace =
        R"({"source":"table","book":"Y1953","chapter":12,"picked":[35],"row":{"number":35,"partIndex":1}})";
    CHECK(s.Set("session.scriptureReading", J::String(scripturePlace)).ok());
    CHECK(s.Set("session.tableReading", J::String(tablePlace)).ok());
    CHECK(s.Set("session.showsReading", J::String(R"({"category":2,"top":"C:/shows/Sunday.vgr"})")).ok());
    CHECK(s.Set("session.overlaysReading", J::String(R"({"selection":"cat-1","top":"ov-3"})")).ok());
    CHECK(s.Set("session.templatesReading", J::String(R"({"selection":"all","top":"tpl-2"})")).ok());
    CHECK(s.Set("session.tableReading", J::String(std::string(5000, 'x'))).ok() == false);   // still a bounded Text
    {
        st::AppSettings again(file);
        CHECK(again.Load().ok());
        CHECK(again.GetString("session.scriptureReading") == scripturePlace);
        CHECK(again.GetString("session.tableReading") == tablePlace);
        CHECK(again.GetString("session.showsReading") == R"({"category":2,"top":"C:/shows/Sunday.vgr"})");
        CHECK(again.GetString("session.overlaysReading") == R"({"selection":"cat-1","top":"ov-3"})");
        CHECK(again.GetString("session.templatesReading") == R"({"selection":"all","top":"tpl-2"})");
    }
    for (const char* key : { "session.scriptureReading", "session.tableReading",
                             "session.showsReading", "session.overlaysReading",
                             "session.templatesReading" }) {
        const st::SettingDef* def = st::AppSettings::Find(key);
        CHECK(def != nullptr && def->group == "session" && def->kind == st::SettingKind::Text);
    }

    // ---- ResetAll: back to the defaults, remembering where the user was ----
    CHECK(s.Set("smart.mode", J::String("manual")).ok());
    const size_t changed = s.ResetAll();
    CHECK(changed >= 4);
    CHECK(s.Mode() == "smart" && s.GetString("appearance.accent") == "purple" && !s.GetBool("startup.autosave"));
    CHECK(s.GetString("session.lastShowPath") == "C:/shows/Sunday.vgr");
    // A reset is not a reason to lose the reader's place: the reading keys are
    // session state, and ResetAll deliberately leaves the whole group alone.
    CHECK(s.GetString("session.tableReading") == tablePlace);
    CHECK(s.GetString("session.scriptureReading") == scripturePlace);
    CHECK(s.ResetAll() == 0);

    // ---- the resource caps: the profile's own, until the user takes over in Manual ----
    CHECK(s.EffectiveCaps().gpuPct == 80 && s.EffectiveCaps().cpuPct == 60);
    CHECK(s.Set("resources.profile", J::String("balanced")).ok());
    CHECK(s.EffectiveCaps().gpuPct == 65 && s.EffectiveCaps().cpuPct == 50);
    CHECK(s.Set("resources.profile", J::String("powerSaver")).ok());
    CHECK(s.EffectiveCaps().gpuPct == 40 && s.EffectiveCaps().cpuPct == 35);
    CHECK(s.Set("smart.mode", J::String("manual")).ok() && s.Set("smart.gpuBudgetPct", J::Number(90)).ok() && s.Set("smart.cpuBudgetPct", J::Number(70)).ok());
    CHECK(s.EffectiveCaps().gpuPct == 90 && s.EffectiveCaps().cpuPct == 70);
    const auto perf = st::AppSettings::AllocationFor("performance");
    CHECK(perf.renderingPct == 68 && perf.encodingPct == 42 && perf.outputPct == 55);
    for (const char* p : { "performance", "balanced", "powerSaver" }) {
        const auto a = st::AppSettings::AllocationFor(p);
        const auto c = st::AppSettings::CapsFor(p);
        CHECK(a.renderingPct > 0 && a.renderingPct <= 100 && a.encodingPct > 0 && a.outputPct > 0 && c.gpuPct > 0 && c.cpuPct > 0);
    }
    (void)Fs().RemoveAll(kRoot);
}

void TestSmartConfig() {
    namespace ad = bps::adaptive;

    // ---- what the report says about a strong machine, a modest one, and a laptop on battery ----
    const auto rowOf = [](const st::HardwareReport& r, const char* key) {
        for (const auto& row : r.rows)
            if (row.key == key) return row;
        return st::HardwareRow{};
    };

    ad::HardwareInfo strong;
    strong.coreCount = 12; strong.totalRamBytes = 32ull << 30;
    strong.gpuDetected = true; strong.gpuName = "NVIDIA GeForce RTX 4060"; strong.gpuVramTotalBytes = 8ull << 30;
    strong.displayCount = 3;
    strong.diskTotalBytes = 512ull << 30; strong.diskFreeBytes = 200ull << 30; strong.storageIsSsd = true;
    const auto report = st::BuildHardwareReport(strong, true, { 4, 2 });
    CHECK(rowOf(report, "cpu").ok && rowOf(report, "cpu").value == "12 cores");
    CHECK(rowOf(report, "memory").ok && rowOf(report, "memory").value == "32 GB");
    CHECK(rowOf(report, "gpu").ok && rowOf(report, "gpu").value == "NVIDIA GeForce RTX 4060 · 8 GB");
    CHECK(rowOf(report, "storage").value == "SSD · 200 GB free of 512 GB");
    CHECK(rowOf(report, "encoder").ok && rowOf(report, "encoder").value == "NVENC available");
    CHECK(rowOf(report, "audio").ok && rowOf(report, "audio").value == "4 outputs, 2 inputs");
    CHECK(rowOf(report, "displays").ok && rowOf(report, "displays").value == "3 connected");
    // A desktop has no battery row (nothing to say about one).
    CHECK(rowOf(report, "battery").key.empty());
    CHECK(report.recommendedProfile == "performance" && !report.headline.empty() && !report.detail.empty());
    // 32 GB and 12 cores are worth knowing, not things to fix.
    CHECK(report.advice.size() == 2);
    CHECK(report.adviceSummary == "No problems detected for this machine.");

    ad::HardwareInfo modest;
    modest.coreCount = 2; modest.totalRamBytes = 4ull << 30; modest.displayCount = 1;
    const auto lean = st::BuildHardwareReport(modest, false, { 1, 0 });
    CHECK(!rowOf(lean, "cpu").ok && rowOf(lean, "cpu").value == "2 cores");
    CHECK(!rowOf(lean, "memory").ok && rowOf(lean, "memory").value == "4 GB");
    CHECK(!rowOf(lean, "gpu").ok && rowOf(lean, "gpu").value.find("Not detected") != std::string::npos);
    CHECK(rowOf(lean, "storage").key.empty());   // no volume reported: no storage row
    CHECK(!rowOf(lean, "encoder").ok && rowOf(lean, "encoder").value == "Software encoding only");
    CHECK(rowOf(lean, "audio").value == "1 output, 0 inputs" && rowOf(lean, "displays").value == "1 connected");
    CHECK(lean.recommendedProfile == "balanced");
    // Three things to fix (memory, GPU, cores) and one to know (no encoder).
    CHECK(lean.adviceSummary == "3 things to look at before going live.");
    CHECK(!st::BuildHardwareReport(modest, false, { 0, 0 }).advice.empty());
    {
        ad::HardwareInfo none; none.displayCount = 0;
        const auto bare = st::BuildHardwareReport(none, false, {});
        CHECK(rowOf(bare, "cpu").value == "Not detected" && rowOf(bare, "memory").value == "Not detected");
        CHECK(rowOf(bare, "displays").value == "None found" && !rowOf(bare, "displays").ok);
        // No display is something to act on; the summary counts it.
        CHECK(bare.adviceSummary.find("to look at") != std::string::npos);
    }

    ad::HardwareInfo laptop = strong;
    laptop.hasBattery = true; laptop.onBattery = true; laptop.batteryPercent = 40;
    CHECK(st::RecommendProfile(laptop) == "powerSaver");
    {
        const auto onBattery = st::BuildHardwareReport(laptop, true, {});
        CHECK(rowOf(onBattery, "battery").value == "On battery · 40%");
        CHECK(onBattery.adviceSummary == "1 thing to look at before going live.");
    }
    laptop.onBattery = false;
    CHECK(st::RecommendProfile(laptop) == "performance");
    CHECK(rowOf(st::BuildHardwareReport(laptop, true, {}), "battery").value == "Plugged in · 40%");
    // Plugged in AND topping up is its own state, not "plugged in": the row the
    // user reads (and the Smart Config battery dial) has to say Charging.
    laptop.batteryCharging = true;
    CHECK(rowOf(st::BuildHardwareReport(laptop, true, {}), "battery").value == "Charging · 40%");
    CHECK(rowOf(st::BuildHardwareReport(laptop, true, {}), "battery").ok);
    laptop.batteryPercent = -1;   // no readable charge, but the state is known
    CHECK(rowOf(st::BuildHardwareReport(laptop, true, {}), "battery").value == "Charging");
    laptop.batteryCharging = false;
    CHECK(rowOf(st::BuildHardwareReport(laptop, true, {}), "battery").value == "Plugged in");
    {
        // Thermals appear only when the backend exposes a temperature.
        ad::HardwareInfo warm = strong; warm.thermalCelsius = 91.0;
        const auto hot = st::BuildHardwareReport(warm, true, {});
        CHECK(rowOf(hot, "thermal").value == "91 °C" && !rowOf(hot, "thermal").ok);
        CHECK(rowOf(hot, "thermal").key == "thermal");
        ad::HardwareInfo cool = strong; cool.thermalCelsius = 55.4;
        CHECK(rowOf(st::BuildHardwareReport(cool, true, {}), "thermal").ok);
    }
    ad::HardwareInfo fewCores = strong; fewCores.coreCount = 2;
    CHECK(st::RecommendProfile(fewCores) == "balanced");
    ad::HardwareInfo amd = strong; amd.gpuName = "AMD Radeon RX 7800"; CHECK(rowOf(st::BuildHardwareReport(amd, true, {}), "encoder").value == "AMF available");
    ad::HardwareInfo intel = strong; intel.gpuName = "Intel Arc"; CHECK(rowOf(st::BuildHardwareReport(intel, true, {}), "encoder").value == "Quick Sync available");

    // The report for this machine always describes the essentials and offers advice.
    const auto here = st::CurrentHardwareReport();
    CHECK(!rowOf(here, "cpu").key.empty() && !rowOf(here, "memory").key.empty() && !rowOf(here, "gpu").key.empty());
    CHECK(!rowOf(here, "displays").key.empty());
    CHECK(!here.advice.empty() && !here.adviceSummary.empty());
    CHECK(here.recommendedProfile == "performance" || here.recommendedProfile == "balanced" || here.recommendedProfile == "powerSaver");

    // ---- the settings, put to work in the adaptive runtime ----
    auto& rt = ad::AdaptiveRuntime::Instance();
    CHECK(rt.Initialize().ok());
    CHECK(rt.Start().ok());
    CHECK(!rt.SetResourceCaps(5, 50).ok() && !rt.SetResourceCaps(50, 101).ok());
    CHECK(rt.GpuCapPct() == 100 && rt.CpuCapPct() == 100);   // refused: nothing changed

    (void)Fs().RemoveAll(kRoot);
    st::AppSettings s(kRoot + "/settings.json");
    CHECK(s.Load().ok());
    CHECK(st::ApplyToEngine(s, rt).ok());                      // the defaults: Smart, Performance
    CHECK(rt.GetConfigLayer() == ad::ConfigLayer::Automatic && rt.GetUserMode() == ad::UserMode::Performance);
    CHECK(rt.GpuCapPct() == 80 && rt.CpuCapPct() == 60);
    CHECK(rt.Snapshot().gpuCapPct == 80 && rt.Snapshot().cpuCapPct == 60);
    {   // the CPU cap bounds the worker count
        const unsigned cores = std::max(1u, rt.Hardware().coreCount);
        CHECK(rt.GetRecommendedThreadCount() >= 1 && rt.GetRecommendedThreadCount() <= std::max(1u, (cores * 60 + 99) / 100));
    }

    CHECK(s.Set("resources.profile", J::String("powerSaver")).ok() && st::ApplyToEngine(s, rt).ok());
    CHECK(rt.GetUserMode() == ad::UserMode::Battery && rt.GpuCapPct() == 40 && rt.CpuCapPct() == 35);
    CHECK(s.Set("resources.profile", J::String("balanced")).ok() && st::ApplyToEngine(s, rt).ok());
    CHECK(rt.GetUserMode() == ad::UserMode::Balanced);

    CHECK(s.Set("smart.mode", J::String("strict")).ok() && st::ApplyToEngine(s, rt).ok());
    CHECK(rt.GetConfigLayer() == ad::ConfigLayer::Assisted && rt.GetPreference() == ad::Preference::PreferLowMemory);

    CHECK(s.Set("smart.mode", J::String("manual")).ok() && s.Set("smart.gpuBudgetPct", J::Number(90)).ok() && s.Set("smart.cpuBudgetPct", J::Number(100)).ok());
    CHECK(st::ApplyToEngine(s, rt).ok());
    CHECK(rt.GetConfigLayer() == ad::ConfigLayer::Expert && rt.GetPreference() == ad::Preference::None);
    CHECK(rt.GpuCapPct() == 90 && rt.CpuCapPct() == 100);

    CHECK(s.Set("appearance.lockInMode", J::Bool(true)).ok() && st::ApplyToEngine(s, rt).ok());
    CHECK(rt.GetUserMode() == ad::UserMode::Presentation);   // Lock In Mode: background work paused
    CHECK(!rt.BackgroundWorkAllowed());
    CHECK(s.Set("appearance.lockInMode", J::Bool(false)).ok() && st::ApplyToEngine(s, rt).ok());
    CHECK(rt.GetUserMode() == ad::UserMode::Balanced && rt.BackgroundWorkAllowed());

    // The stored level filters engine.log ITSELF (that sink's own level), not the global
    // gate: a quiet file must not silence the console, and "Debug" has to reach the file
    // to mean anything. VGR_LOG_LEVEL overrides both, so the expectation includes it.
    CHECK(bps::LogLevelFromName("DEBUG") == bps::LogLevel::Debug);
    CHECK(bps::LogLevelFromName("warning") == bps::LogLevel::Warning);
    CHECK(!bps::LogLevelFromName("loud").has_value());   // not a level, not a default
    auto& log = bps::Logger::Instance();
    CHECK(log.Initialize().ok());          // seeds the File sink when no earlier test did
    const auto forced = bps::LogLevelEnvOverride();
    const auto before = log.GlobalLevel();
    const auto beforeFile = log.SinkLevel("File");
    CHECK(s.Set("notifications.logLevel", J::String("error")).ok() && st::ApplyToEngine(s, rt).ok());
    CHECK(log.SinkLevel("File") == forced.value_or(bps::LogLevel::Error));
    CHECK(log.GlobalLevel() == before);    // the gate is not the preference's business
    CHECK(s.Set("notifications.logLevel", J::String("debug")).ok() && st::ApplyToEngine(s, rt).ok());
    CHECK(log.SinkLevel("File") == forced.value_or(bps::LogLevel::Debug));
    CHECK(log.SetSinkLevel("File", beforeFile));

    CHECK(rt.Stop().ok());
    CHECK(rt.Shutdown().ok());
    CHECK(rt.Reset().ok());
    (void)Fs().RemoveAll(kRoot);
}

void TestDataProtection() {
    (void)Fs().RemoveAll(kRoot);
    const std::string shows = kRoot + "/shows";
    CHECK(Fs().CreateDirectories(shows).ok());
    const std::string sunday = shows + "/Sunday Service.vgr";
    const std::string youth = shows + "/Youth.vgr";
    CHECK(Fs().Write(sunday, "sunday v1").ok() && Fs().Write(youth, "youth v1").ok());

    st::BackupStore backups(kRoot + "/backups");
    CHECK(backups.List().empty());                                   // no folder yet: nothing, not an error
    CHECK(!backups.Create(shows + "/missing.vgr", "20260101-000000").ok());

    // ---- dated copies, named after the show ----
    auto first = backups.Create(sunday, "20260921-100000");
    CHECK(first.ok() && first.value().find("Sunday Service__20260921-100000.vgr") != std::string::npos);
    CHECK(first.ok() && Fs().ReadText(first.value()).value() == "sunday v1");
    CHECK(Fs().Write(sunday, "sunday v2").ok());
    auto second = backups.Create(sunday, "20260921-103000");
    auto third = backups.Create(sunday, "20260921-110000");
    auto sameSecond = backups.Create(sunday, "20260921-110000");     // never overwrites
    CHECK(second.ok() && third.ok() && sameSecond.ok() && sameSecond.value() != third.value());
    CHECK(Fs().ReadText(third.value()).value() == "sunday v2");
    CHECK(backups.Create(youth, "20260921-090000").ok());
    CHECK(!backups.Create(youth).value().empty());                   // stamped with the time now
    CHECK(!st::NowStamp().empty() && st::NowStamp().size() == 15);

    // ---- listing: newest first, per show ----
    const auto sundays = backups.List("Sunday Service");
    CHECK(sundays.size() == 4);
    CHECK(sundays[0].stamp == "20260921-110000-2" && sundays[1].stamp == "20260921-110000" && sundays[3].stamp == "20260921-100000");
    CHECK(sundays[0].show == "Sunday Service" && sundays[0].sizeBytes == 9);
    CHECK(backups.List("Youth").size() == 2 && backups.List().size() == 6);
    CHECK(backups.List("Nobody").empty());
    // a stray file in the folder is not a backup
    CHECK(Fs().Write(kRoot + "/backups/notes.txt", "hi").ok() && Fs().Write(kRoot + "/backups/odd__name.vgr", "x").ok());
    CHECK(backups.List().size() == 6);

    // ---- CreateIfChanged: a timer can ask as often as it likes ----
    CHECK(Fs().Write(youth, "youth v2").ok());
    auto changed = backups.CreateIfChanged(youth, "20990101-120000");
    CHECK(changed.ok() && !changed.value().empty() && backups.List("Youth").size() == 3);
    auto unchanged = backups.CreateIfChanged(youth, "20990101-123000");
    CHECK(unchanged.ok() && unchanged.value().empty() && backups.List("Youth").size() == 3);   // identical to the newest: no new copy
    CHECK(Fs().Write(youth, "youth v3").ok() && !backups.CreateIfChanged(youth, "20990101-130000").value().empty());
    // Four Youth backups exist now (090000, the now-stamped one, 120000,
    // 130000 — "123000" was checked to NOT copy): keeping 2 removes 2.
    CHECK(backups.Prune("Youth", 2) == 2);   // back to two

    // ---- pruning keeps the newest N of THAT show ----
    CHECK(backups.Prune("Sunday Service", 2) == 2);
    const auto kept = backups.List("Sunday Service");
    CHECK(kept.size() == 2 && kept[0].stamp == "20260921-110000-2" && kept[1].stamp == "20260921-110000");
    CHECK(backups.List("Youth").size() == 2);                        // another show's backups are left alone
    CHECK(backups.Prune("Sunday Service", 10) == 0);
    CHECK(backups.Prune("Sunday Service", 0) == 2 && backups.List("Sunday Service").empty());

    // ---- Remove: one named backup, and only one of this store's own ----
    const auto youthLeft = backups.List("Youth");
    CHECK(youthLeft.size() == 2);
    CHECK(backups.Remove(youthLeft[0].path).ok() && backups.List("Youth").size() == 1);
    // a path the store did not enumerate is refused — the stray notes.txt and
    // odd__name.vgr written above (and a real show file) must survive.
    CHECK(!backups.Remove(kRoot + "/backups/notes.txt").ok());
    CHECK(!backups.Remove(kRoot + "/backups/odd__name.vgr").ok());
    CHECK(!backups.Remove(youth).ok());
    CHECK(Fs().IsRegularFile(kRoot + "/backups/notes.txt") && Fs().IsRegularFile(youth));

    // ---- recovery ----
    st::RecoveryStore recovery(kRoot + "/recovery");
    CHECK(!recovery.Info().has_value());
    CHECK(recovery.Clear().ok());                                    // nothing to clear is fine
    CHECK(Fs().CreateDirectories(kRoot + "/recovery").ok());
    CHECK(Fs().Write(recovery.Path(), "unsaved work").ok());
    CHECK(recovery.Note("Sunday Service", "C:/shows/Sunday Service.vgr").ok());
    auto found = recovery.Info();
    CHECK(found.has_value() && found->path == recovery.Path());
    CHECK(found && found->showName == "Sunday Service" && found->originalPath == "C:/shows/Sunday Service.vgr");
    CHECK(recovery.Clear().ok() && !recovery.Info().has_value());
    // a copy with no note (the app died between the two writes) is still recoverable
    CHECK(Fs().Write(recovery.Path(), "unsaved work").ok());
    CHECK(recovery.Info().has_value() && recovery.Info()->showName == "Untitled show" && recovery.Info()->originalPath.empty());
    CHECK(recovery.Clear().ok() && !recovery.Info().has_value());

    // A DAMAGED note never costs the operator their crashed work: the offer
    // stands with a generic name and the unreadable bytes are kept as evidence.
    CHECK(Fs().Write(recovery.Path(), "unsaved work").ok());
    const std::string note = kRoot + "/recovery/unsaved-show.json";
    CHECK(Fs().Write(note, "{ showName: ").ok());
    auto damaged = recovery.Info();
    CHECK(damaged.has_value() && damaged->showName == "Untitled show");
    std::vector<std::string> quarantine;
    auto listed = Fs().Enumerate(kRoot + "/recovery");
    CHECK(listed.ok());
    if (listed.ok())
        for (const auto& f : listed.value())
            if (f.find("unsaved-show.json.corrupt-") != std::string::npos) quarantine.push_back(f);
    CHECK(quarantine.size() == 1);
    if (quarantine.size() == 1) CHECK(Fs().ReadText(quarantine.front()).value() == "{ showName: ");
    CHECK(recovery.RestoreTo(shows + "/Recovered2.vgr").ok());      // the work is still recoverable
    CHECK(Fs().ReadText(shows + "/Recovered2.vgr").value() == "unsaved work");

    // restoring writes a new file, never over an existing one, and clears what was waiting
    CHECK(!recovery.RestoreTo(shows + "/Recovered.vgr").ok());                     // nothing to recover
    CHECK(Fs().Write(recovery.Path(), "unsaved work").ok() && recovery.Note("Sunday Service", "").ok());
    CHECK(!recovery.RestoreTo(sunday).ok() && recovery.Info().has_value());         // would overwrite: refused, still waiting
    CHECK(recovery.RestoreTo(shows + "/Recovered.vgr").ok());
    CHECK(Fs().ReadText(shows + "/Recovered.vgr").value() == "unsaved work" && !recovery.Info().has_value());
    (void)Fs().RemoveAll(kRoot);
}

// Privacy & Sensors upgrade: a setup that already routes a microphone / camera keeps it working after the
// update (the grant is switched on ONCE), a fresh install stays off, and the operator's later "off" sticks.
void TestSensorGrantSeeding() {
    (void)Fs().RemoveAll(kRoot);
    const std::string file = kRoot + "/settings.json";
    {   // a fresh install: nothing routed, nothing granted — and the check is recorded as done
        st::AppSettings fresh(file);
        CHECK(fresh.Load().ok());
        CHECK(fresh.SeedSensorGrantsOnce().empty());
        CHECK(!fresh.GetBool("privacy.microphone") && !fresh.GetBool("privacy.camera"));
        CHECK(fresh.GetBool("session.privacyGrantsSeeded"));
    }
    (void)Fs().RemoveAll(kRoot);
    {   // an upgrade: a routed mic and a routed camera from before the page existed
        st::AppSettings old(file);
        CHECK(old.Load().ok());
        CHECK(old.Set("session.audioRoster", J::String(
            R"j([{"id":"a1","name":"Pulpit","kind":"device","sublabel":"Microphone (USB)"},)j"
            R"j({"id":"a2","name":"Spare","kind":"device","sublabel":"  "}])j")).ok());
        CHECK(old.Set("session.videoRoster", J::String(
            R"j([{"id":"v1","name":"Cam","sublabel":"Integrated Webcam"},)j"
            R"j({"id":"v2","name":"Feed","kind":"ndi","sublabel":"HOST (NDI)"}])j")).ok());
    }
    {
        st::AppSettings upgraded(file);
        CHECK(upgraded.Load().ok());
        const auto granted = upgraded.SeedSensorGrantsOnce();
        CHECK(granted.size() == 2);
        CHECK(upgraded.GetBool("privacy.microphone") && upgraded.GetBool("privacy.camera"));
        // the operator then switches the camera off: a later launch must not switch it back on
        CHECK(upgraded.Set("privacy.camera", J::Bool(false)).ok());
    }
    {
        st::AppSettings later(file);
        CHECK(later.Load().ok());
        CHECK(later.SeedSensorGrantsOnce().empty());
        CHECK(later.GetBool("privacy.microphone") && !later.GetBool("privacy.camera"));
    }
    (void)Fs().RemoveAll(kRoot);
    {   // only an NDI source (not a camera) and an unassigned audio row: nothing is granted
        st::AppSettings ndiOnly(file);
        CHECK(ndiOnly.Load().ok());
        CHECK(ndiOnly.Set("session.audioRoster", J::String(R"j([{"id":"a1","kind":"device","sublabel":""}])j")).ok());
        CHECK(ndiOnly.Set("session.videoRoster", J::String(R"j([{"id":"v1","kind":"ndi","sublabel":"HOST (NDI)"}])j")).ok());
        CHECK(ndiOnly.SeedSensorGrantsOnce().empty());
        CHECK(!ndiOnly.GetBool("privacy.microphone") && !ndiOnly.GetBool("privacy.camera"));
    }
    (void)Fs().RemoveAll(kRoot);
}

void TestAppSettingsShippedBaseline() {
    (void)Fs().RemoveAll(kRoot);
    const std::string file = kRoot + "/settings.json";
    const std::string shipped = kRoot + "/settings.shipped.json";

    // The install has made ONE choice of its own.
    {
        st::AppSettings s(file);
        CHECK(s.Load().ok());
        CHECK(s.Set("appearance.theme", J::String("light")).ok());
    }

    // The build ships a baseline that names that same key differently, plus keys
    // this store has never set, an unknown key and an invalid value.
    const std::string baseline = R"({"version":1,"settings":{
        "appearance.theme":"dark",
        "appearance.accent":"blue",
        "backups.includeSettings":true,
        "nope.nothing":true,
        "appearance.lockInMode":"not-a-bool"}})";
    CHECK(Fs().WriteAtomic(shipped, baseline).ok());

    st::AppSettings s(file, shipped);
    CHECK(s.Load().ok());
    CHECK(s.GetString("appearance.theme") == "light");   // the install's own choice, untouched
    CHECK(s.GetString("appearance.accent") == "blue");   // never set here: the build's value
    CHECK(s.GetBool("backups.includeSettings"));         // ditto
    CHECK(s.Get("nope.nothing").isNull());               // not a setting: ignored
    CHECK(!s.GetBool("appearance.lockInMode"));          // an invalid value is refused, never stored
    CHECK(s.Profile() == "performance");                 // the code default still answers for the rest

    // Nothing was written back at load: the store still holds only its one choice.
    auto stored = Fs().ReadText(file);
    CHECK(stored.ok());
    CHECK(std::string(stored.value()).find("blue") == std::string::npos);

    // With no baseline file (a dev build, or an install predating this) behaviour
    // is exactly what it was.
    st::AppSettings plain(file, kRoot + "/absent.json");
    CHECK(plain.Load().ok());
    CHECK(plain.GetString("appearance.accent") == "purple" && plain.GetString("appearance.theme") == "light");
    (void)Fs().RemoveAll(kRoot);
}
// The reference pane is one component shown by two tabs (Scripture and The Table). Every option it offers belongs to
// the tab it was changed in: changing one tab's max words, numbers, split or columns must leave the other's alone.
void TestReferencePaneSettingsArePerTab() {
    (void)Fs().RemoveAll(kRoot);
    const std::string file = kRoot + "/settings.json";
    {
        st::AppSettings s(file);
        CHECK(s.Load().ok());

        // The shipped defaults, read through the pane's own two entry points.
        const auto scripture = s.Scripture();
        const auto table = s.TheTable();
        CHECK(scripture.maxPerSlide == 3 && table.maxPerSlide == 1);   // the one deliberate difference
        CHECK(s.GetInt("session.tableReferencePaneBooksWidth") == 150);
        CHECK(s.GetInt("session.scriptureReferencePaneBooksWidth") == 150);

        // Scripture chooses; The Table keeps every one of its own.
        CHECK(s.Set("scripture.wordsPerSlide", J::Number(28)).ok());
        CHECK(s.Set("scripture.splitLongVerses", J::Bool(true)).ok());
        CHECK(s.Set("scripture.verseNumbers", J::Bool(false)).ok());
        CHECK(s.Set("scripture.template", J::String("tpl-a")).ok());
        CHECK(s.Set("scripture.stepLines", J::Number(7)).ok());
        CHECK(s.Set("scripture.stepMs", J::Number(220)).ok());
        CHECK(s.Set("scripture.stepEasing", J::String("even")).ok());
        CHECK(s.Set("session.scriptureReferencePaneBooksWidth", J::Number(200)).ok());
        // The centre page is a per-tab mode too: leaving it up in Scripture is not The Table's answer.
        CHECK(s.Set("session.scriptureCenterPreview", J::Bool(true)).ok());
        CHECK(!s.GetBool("session.tableCenterPreview"));
        CHECK(s.GetInt("table.wordsPerSlide") == table.wordsPerSlide);
        CHECK(s.GetBool("table.splitLongVerses") == table.splitLongItems);
        CHECK(s.GetBool("table.verseNumbers") == table.numbers);
        CHECK(s.GetString("table.template") != "tpl-a");
        CHECK(s.GetInt("table.stepLines") == 1);
        CHECK(s.GetInt("table.stepMs") == 190);
        CHECK(s.GetString("table.stepEasing") == "smooth");
        CHECK(s.GetInt("session.tableReferencePaneBooksWidth") == 150);
        CHECK(s.Scripture().wordsPerSlide == 28 && s.Scripture().splitLongItems);

        // And back: The Table chooses, Scripture's choices stand.
        CHECK(s.Set("table.wordsPerSlide", J::Number(44)).ok());
        CHECK(s.Set("table.splitLongVerses", J::Bool(false)).ok());
        CHECK(s.Set("table.stepLines", J::Number(3)).ok());
        CHECK(s.Set("table.stepMs", J::Number(120)).ok());
        CHECK(s.Set("table.stepEasing", J::String("settle")).ok());
        CHECK(s.GetInt("scripture.wordsPerSlide") == 28);
        CHECK(s.GetBool("scripture.splitLongVerses"));
        CHECK(s.GetInt("scripture.stepLines") == 7);
        CHECK(s.GetInt("scripture.stepMs") == 220);
        CHECK(s.GetString("scripture.stepEasing") == "even");
        CHECK(s.GetInt("session.scriptureReferencePaneBooksWidth") == 200);
        CHECK(s.TheTable().wordsPerSlide == 44 && !s.TheTable().splitLongItems);
    }
    // Both tabs' choices come back after a restart, each under its own key.
    st::AppSettings again(file);
    CHECK(again.Load().ok());
    CHECK(again.GetInt("scripture.wordsPerSlide") == 28);
    CHECK(again.GetInt("table.wordsPerSlide") == 44);
    CHECK(again.GetInt("session.scriptureReferencePaneBooksWidth") == 200);
    CHECK(again.GetInt("session.tableReferencePaneBooksWidth") == 150);
    CHECK(again.GetInt("scripture.stepLines") == 7);
    CHECK(again.GetInt("table.stepMs") == 120);
    CHECK(again.GetString("scripture.stepEasing") == "even");
    CHECK(again.GetBool("session.scriptureCenterPreview"));      // the centre page comes back on its own tab
    CHECK(!again.GetBool("session.tableCenterPreview"));

    // An older file's shared widths carry over to both tabs when it loads, once: a tab that already chose keeps its own
    // choice, and the retired shared key stops answering.
    (void)Fs().RemoveAll(kRoot);
    const std::string older = kRoot + "/settings.json";
    CHECK(Fs().WriteAtomic(older, "{\"version\":1,\"settings\":{\"session.referencePaneBooksWidth\":200,"
                                   "\"session.referencePaneChaptersWidth\":90,"
                                   "\"session.tableReferencePaneChaptersWidth\":70,"
                                   "\"reading.stepMs\":120}}")
              .ok());
    st::AppSettings carried(older);
    CHECK(carried.Load().ok());
    CHECK(carried.GetInt("session.scriptureReferencePaneBooksWidth") == 200);   // carried over
    CHECK(carried.GetInt("session.tableReferencePaneBooksWidth") == 200);
    CHECK(carried.GetInt("session.scriptureReferencePaneChaptersWidth") == 90);
    CHECK(carried.GetInt("session.tableReferencePaneChaptersWidth") == 70);     // already its own
    CHECK(carried.GetInt("scripture.stepMs") == 120);                           // carried over
    CHECK(carried.GetInt("table.stepMs") == 120);
    CHECK(carried.GetInt("reading.stepMs") == 190);                             // retired: its default again
    (void)Fs().RemoveAll(kRoot);
}
