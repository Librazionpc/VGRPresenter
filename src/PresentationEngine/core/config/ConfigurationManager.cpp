#include "core/config/ConfigurationManager.hpp"

#include "core/recovery/DocumentRecovery.hpp"
#include "platform/PlatformAccessor.hpp"

#include <algorithm>
#include <fstream>
#include <sstream>
#include <format>

namespace bps {
ConfigurationManager& ConfigurationManager::Instance() {
    // THE PAL MUST OUTLIVE THIS SINGLETON. Its destructor cancels the file watches through the PAL at process
    // exit, and statics are destroyed in the reverse order they were made: asking the accessor first makes
    // its slot (and its mutex) before `instance`, so they are destroyed after it. Without this the unit
    // tests crashed on exit (SIGSEGV in StopWatch) whenever the config was first used before the PAL was.
    static const bool palFirst = (static_cast<void>(platform::PlatformAccessor::Installed()), true);
    (void)palFirst;
    static ConfigurationManager instance;
    return instance;
}

ConfigurationManager::~ConfigurationManager() {
    std::vector<ConfigScope> scopes;
    {
        std::lock_guard<std::mutex> lock(mutex_);
        for (const auto& [scope, token] : watchTokens_) {
            (void)token;
            scopes.push_back(scope);
        }
    }
    for (const ConfigScope scope : scopes) StopWatch(scope);
}

Result<void> ConfigurationManager::Initialize() {
    return Initialize(json::Value(json::Value::Object{}), {});
}

Result<void> ConfigurationManager::Initialize(const json::Value& defaults,
                                              std::string_view globalPath) {
    std::string path;
    {
        std::lock_guard<std::mutex> lock(mutex_);
        defaults_ = defaults;
        for (int i = 0; i <= static_cast<int>(ConfigScope::Runtime); ++i) {
            scopes_[static_cast<ConfigScope>(i)] = json::Value(json::Value::Object{});
        }
        if (!globalPath.empty()) {
            scopePaths_[ConfigScope::Global] = std::string(globalPath);
            path = scopePaths_[ConfigScope::Global];
        }
    }
    if (!path.empty()) {
        if (auto r = Load(ConfigScope::Global); !r.ok()) return r;
        // The global file is the one an admin or another program edits: follow it, so the change is applied
        // at once instead of on the next poll.
        StartWatch(ConfigScope::Global);
    }
    return Ok();
}

Result<void> ConfigurationManager::SetScopePath(ConfigScope scope, std::string path) {
    StopWatch(scope);   // the old path's watcher goes first, and without the lock held
    {
        std::lock_guard<std::mutex> lock(mutex_);
        scopePaths_[scope] = std::move(path);
    }
    StartWatch(scope);
    return Ok();
}

Result<void> ConfigurationManager::LoadFileInto(ConfigScope scope, const std::string& path) {
    std::ifstream in(path);
    if (!in.is_open())
        return Error::Make(Err::IoError, "ConfigurationManager", "cannot open: " + path);

    std::stringstream ss;
    ss << in.rdbuf();
    auto parsed = json::Parse(ss.str());
    if (!parsed.ok()) {
        loadErrors_.fetch_add(1);
        (void)recovery::SetAsideDamagedDocument(path, "ConfigurationManager",
                                               parsed.error().message);
        std::lock_guard<std::mutex> lock(mutex_);
        scopes_[scope] = json::Value(json::Value::Object{});
        return Ok();
    }
    if (parsed.value().type() != json::Value::Type::Object) {
        loadErrors_.fetch_add(1);
        (void)recovery::SetAsideDamagedDocument(path, "ConfigurationManager",
                                               "config root is not an object");
        std::lock_guard<std::mutex> lock(mutex_);
        scopes_[scope] = json::Value(json::Value::Object{});
        return Ok();
    }

    std::lock_guard<std::mutex> lock(mutex_);
    scopes_[scope] = parsed.value();
    return Ok();
}

Result<void> ConfigurationManager::Load(ConfigScope scope) {
    std::string path;
    {
        std::lock_guard<std::mutex> lock(mutex_);
        auto it = scopePaths_.find(scope);
        if (it == scopePaths_.end() || it->second.empty()) {
            // No file configured for this scope: initialize empty and treat as ok.
            scopes_[scope] = json::Value(json::Value::Object{});
            return Ok();
        }
        path = it->second;
    }
    return LoadFileInto(scope, path);
}

Result<void> ConfigurationManager::Save(ConfigScope scope) {
    std::string path;
    json::Value value;
    {
        std::lock_guard<std::mutex> lock(mutex_);
        auto it = scopePaths_.find(scope);
        if (it == scopePaths_.end() || it->second.empty())
            return Error::Make(Err::InvalidArgument, "ConfigurationManager",
                               "no path configured for scope " + std::string(ToString(scope)));
        path = it->second;
        value = scopes_[scope];
    }
    auto& fs = platform::PlatformAccessor::Get().Filesystem();
    if (auto wrote = fs.WriteAtomic(path, value.ToString() + "\n"); !wrote.ok())
        return Error::Make(Err::IoError, "ConfigurationManager",
                           "cannot write: " + path + ": " + wrote.error().message);
    // Remember the stamp this write left. The watch fires for it within its poll interval; StartWatch's
    // callback compares that stamp and skips the event it already knows, so this save is parsed once (or not
    // at all) and two quick saves cost nothing. The stat is bounded and comes before the lock.
    if (auto meta = fs.Metadata(path); meta.ok()) {
        std::lock_guard<std::mutex> lock(mutex_);
        writtenStampMs_[scope] = meta.value().modifiedEpochNs / 1000000;
    }
    StartWatch(scope);   // a first save creates the file: the watch could not start before it
    return Ok();
}

Result<void> ConfigurationManager::Reload(ConfigScope scope) { return Load(scope); }

Result<void> ConfigurationManager::Reset(ConfigScope scope) {
    std::lock_guard<std::mutex> lock(mutex_);
    scopes_[scope] = json::Value(json::Value::Object{});
    return Ok();
}

bool ConfigurationManager::Has(std::string_view key) const {
    return Get(key).type() != json::Value::Type::Null;
}

json::Value ConfigurationManager::Get(std::string_view key) const {
    std::lock_guard<std::mutex> lock(mutex_);
    // Resolve from highest priority scope down to Global, then defaults.
    for (int i = static_cast<int>(ConfigScope::Runtime); i >= static_cast<int>(ConfigScope::Global); --i) {
        auto it = scopes_.find(static_cast<ConfigScope>(i));
        if (it == scopes_.end()) continue;
        if (const json::Value* v = it->second.Find(key)) return *v;
    }
    if (const json::Value* v = defaults_.Find(key)) return *v;
    return json::Value::Null();
}

bool ConfigurationManager::GetBool(std::string_view key, bool dflt) const {
    return Get(key).asBool(dflt);
}
long long ConfigurationManager::GetInt(std::string_view key, long long dflt) const {
    return Get(key).asInt(dflt);
}
double ConfigurationManager::GetDouble(std::string_view key, double dflt) const {
    return Get(key).asNumber(dflt);
}
std::string ConfigurationManager::GetString(std::string_view key, std::string dflt) const {
    return std::string(Get(key).asString(dflt));
}

Result<void> ConfigurationManager::Set(std::string_view key, json::Value value, ConfigScope scope) {
    std::lock_guard<std::mutex> lock(mutex_);
    json::Value root = scopes_[scope];
    // Build the dot path into the object.
    json::Value::Object* cur = nullptr;
    // Ensure root is an object.
    if (root.type() != json::Value::Type::Object) root = json::Value(json::Value::Object{});
    cur = const_cast<json::Value::Object*>(root.asObject());

    std::string k(key);
    size_t start = 0;
    while (true) {
        size_t dot = k.find('.', start);
        if (dot == std::string::npos) {
            (*cur)[k.substr(start)] = std::move(value);
            break;
        }
        std::string part = k.substr(start, dot - start);
        auto& child = (*cur)[part];
        if (child.type() != json::Value::Type::Object)
            child = json::Value(json::Value::Object{});
        cur = const_cast<json::Value::Object*>(child.asObject());
        start = dot + 1;
    }
    scopes_[scope] = root;
    return Ok();
}

Result<void> ConfigurationManager::AddMigration(int toVersion, MigrationFn fn) {
    if (!fn) return Error::Make(Err::InvalidArgument, "ConfigurationManager", "null migration");
    std::lock_guard<std::mutex> lock(mutex_);
    migrations_.push_back(MigrationEntry{toVersion, std::move(fn)});
    std::stable_sort(migrations_.begin(), migrations_.end(),
                     [](const MigrationEntry& a, const MigrationEntry& b) {
                         return a.toVersion < b.toVersion;
                     });
    return Ok();
}

Result<void> ConfigurationManager::Migrate(ConfigScope scope) {
    json::Value root;
    std::vector<MigrationEntry> migrations;
    {
        std::lock_guard<std::mutex> lock(mutex_);
        root = scopes_[scope];
        if (root.type() != json::Value::Type::Object) root = json::Value(json::Value::Object{});
        migrations = migrations_;
    }
    int current =
        root.Find("_schema") ? static_cast<int>(root.Find("_schema")->asInt(0)) : 0;
    for (const auto& m : migrations) {
        if (m.toVersion <= current) continue;
        auto r = m.fn(root);
        if (!r.ok())
            return Error::Make(Err::Config_MigrationMissing, "ConfigurationManager",
                               std::format("migration to schema v{} failed for scope {}",
                                            m.toVersion, ToString(scope)),
                               &r.error());
        current = m.toVersion;
    }
    {
        std::lock_guard<std::mutex> lock(mutex_);
        json::Value::Object* obj = const_cast<json::Value::Object*>(root.asObject());
        if (obj) (*obj)["_schema"] = json::Value::Number(static_cast<double>(current));
        scopes_[scope] = root;
    }
    return Ok();
}

Result<void> ConfigurationManager::SetProfileDir(std::string dir) {
    std::lock_guard<std::mutex> lock(mutex_);
    profileDir_ = std::move(dir);
    return Ok();
}

Result<void> ConfigurationManager::ApplyProfile(std::string_view name) {
    std::string dir;
    {
        std::lock_guard<std::mutex> lock(mutex_);
        dir = profileDir_;
        profile_ = std::string(name);
    }
    if (dir.empty())
        return Error::Make(Err::InvalidArgument, "ConfigurationManager", "profile dir not set");
    std::string path = dir + "/" + std::string(name) + ".json";
    return LoadFileInto(ConfigScope::Global, path);
}

Result<void> ConfigurationManager::Validate() const {
    std::lock_guard<std::mutex> lock(mutex_);
    for (const auto& [scope, value] : scopes_) {
        if (value.type() != json::Value::Type::Object)
            return Error::Make(Err::Config_ValidationFailed, "ConfigurationManager",
                               "scope " + std::string(ToString(scope)) + " is not an object");
    }
    return Ok();
}

void ConfigurationManager::StartWatch(ConfigScope scope) {
    if (!platform::PlatformAccessor::Installed()) return;
    std::string path;
    {
        std::lock_guard<std::mutex> lock(mutex_);
        const auto it = scopePaths_.find(scope);
        if (it == scopePaths_.end() || it->second.empty()) return;
        if (watchTokens_.count(scope)) return;   // one watch per scope
        path = it->second;
    }
    auto& fs = platform::PlatformAccessor::Get().Filesystem();
    if (!fs.Exists(path)) return;   // Save() asks again once the file is written
    const std::string watchedPath = path;
    auto watched = fs.Watch(path, [this, scope, watchedPath](std::string_view) {
        // A Save() of ours is a change like any other, so the watch fires for it. Compare the file's stamp
        // with the one that write left: when they match, this event IS our write — skip it, so the file is
        // parsed once by the writer and not a second time here. Any other stamp is another program's save or
        // a hand edit and reloads as before. The stat happens before the lock; nothing is held across it, and
        // nothing waits for the interface thread.
        int64_t stamp = -1;
        if (auto meta = platform::PlatformAccessor::Get().Filesystem().Metadata(watchedPath); meta.ok())
            stamp = meta.value().modifiedEpochNs / 1000000;
        {
            std::lock_guard<std::mutex> lock(mutex_);
            const auto it = writtenStampMs_.find(scope);
            if (it != writtenStampMs_.end() && stamp >= 0 && it->second == stamp) {
                writtenStampMs_.erase(it);   // one event per write: the next event is not ours
                return;
            }
        }
        // The watcher's own thread reloads just this scope. Reload/LoadFileInto take the lock themselves and
        // read the file.
        if (auto r = Reload(scope); !r.ok()) loadErrors_.fetch_add(1);
    });
    if (!watched.ok()) return;
    std::lock_guard<std::mutex> lock(mutex_);
    watchTokens_[scope] = watched.value();
}

void ConfigurationManager::StopWatch(ConfigScope scope) {
    platform::IFilesystem::WatchToken token = 0;
    {
        std::lock_guard<std::mutex> lock(mutex_);
        writtenStampMs_.erase(scope);   // a marker for a watch that no longer exists would match by accident
        const auto it = watchTokens_.find(scope);
        if (it == watchTokens_.end()) return;
        token = it->second;
        watchTokens_.erase(it);
    }
    if (token != 0 && platform::PlatformAccessor::Installed())
        (void)platform::PlatformAccessor::Get().Filesystem().CancelWatch(token);
}

HealthReport ConfigurationManager::GetHealth() const {
    HealthReport r;
    r.errorCount = loadErrors_.load();
    r.state = loadErrors_.load() == 0 ? HealthState::Healthy : HealthState::Degraded;
    r.detail = loadErrors_.load() == 0 ? "config loaded" : "config load errors present";
    return r;
}
} // namespace bps