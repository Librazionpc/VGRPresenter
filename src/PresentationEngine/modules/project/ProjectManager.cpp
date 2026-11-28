#include "modules/project/ProjectManager.hpp"

#include "core/database/DatabaseManager.hpp"
#include "core/events/EventBus.hpp"
#include "core/events/Events.hpp"
#include "core/logging/Logger.hpp"
#include "core/recovery/DocumentRecovery.hpp"
#include "platform/PlatformAccessor.hpp"

#include <chrono>
#include <cstring>
#include <format>
#include <functional>
#include <thread>
#include "core/common/Common.hpp"

namespace bps::project {
namespace {

// v4-shaped UUID without OS-specific calls (PAL DoD §1). Kept here, beside its only caller: in Common.hpp it pulled
// <thread> into every translation unit that includes the core header.
std::string GenerateUuid() {
    unsigned char b[16] = {0};
    auto t = std::chrono::high_resolution_clock::now().time_since_epoch().count();
    std::uint64_t v = static_cast<std::uint64_t>(t);
    v ^= static_cast<std::uint64_t>(reinterpret_cast<std::uintptr_t>(&v)) << 3;
    v ^= std::hash<std::thread::id>{}(std::this_thread::get_id());
    for (int i = 0; i < 16; ++i)
        b[i] = static_cast<unsigned char>((v >> ((i % 8) * 8)) & 0xFF);
    b[6] = static_cast<unsigned char>((b[6] & 0x0F) | 0x40);
    b[8] = static_cast<unsigned char>((b[8] & 0x3F) | 0x80);

    static const char* kHex = "0123456789abcdef";
    std::string s;
    s.reserve(36);
    for (int i = 0; i < 16; ++i) {
        if (i == 4 || i == 6 || i == 8 || i == 10) s += '-';
        s += kHex[b[i] >> 4];
        s += kHex[b[i] & 0xF];
    }
    return s;
}

std::string SanitizeName(std::string_view name) {
    std::string out;
    for (char c : name) {
        if (c == '/' || c == '\\' || c == ':' || c == '*' || c == '?' || c == '"' ||
            c == '<' || c == '>' || c == '|')
            out += '_';
        else
            out += c;
    }
    return out.empty() ? "Untitled" : out;
}
} // namespace

ProjectManager& ProjectManager::Instance() {
    static ProjectManager instance;
    return instance;
}

void ProjectManager::SetDataDir(std::string_view dir) {
    std::lock_guard<std::mutex> lock(mutex_);
    dataDir_ = std::string(dir);
}

Result<Project> ProjectManager::Create(std::string_view name, std::string_view templateId) {
    Project p;
    p.id = GenerateUuid();
    p.name = std::string(name);
    if (p.name.empty()) p.name = "Untitled Project";
    p.createdAtMs = MsNow();
    p.modifiedAtMs = p.createdAtMs;
    p.settings.defaultTemplateId = std::string(templateId);

    if (auto r = registry_.Register(p); !r.ok()) return r.error();
    if (auto r = Persist(p); !r.ok()) {
        (void)registry_.Unregister(p.id);
        return r.error();
    }
    {
        std::lock_guard<std::mutex> lock(mutex_);
        if (activeId_.empty()) activeId_ = p.id;
    }
    (void)EventBus::Instance().Publish(events::ProjectCreated{p.id, p.name});
    Logger::Instance().Info("Project created: '" + p.name + "'", "ProjectManager");
    return Result<Project>{p};
}

Result<Project> ProjectManager::Open(std::string_view hostPath) {
    auto& fs = platform::PlatformAccessor::Get().Filesystem();
    auto text = fs.ReadText(hostPath);
    if (!text.ok()) return text.error();
    auto parsed = json::Parse(text.value());
    auto p = parsed.ok() ? ProjectFromJson(parsed.value())
                         : Result<Project>(parsed.error());
    if (!p.ok()) {
        const auto report = recovery::SetAsideDamagedDocument(
            hostPath, "ProjectManager", p.error().message);
        return Error::Make(p.error().code, "ProjectManager",
                           report.preserved
                               ? std::format("this file is not a readable show; its contents "
                                             "were kept as '{}' so they can be recovered",
                                             report.quarantine)
                               : std::string("this file is not a readable show and could not be "
                                             "set aside; open it in a text editor to inspect it"));
    }
    // The on-disk path is authoritative.
    p.value().path = std::string(hostPath);
    p.value().modifiedAtMs = MsNow();

    if (auto r = registry_.Register(p.value()); !r.ok())
        return Error::Make(Err::Project_AlreadyOpen, "ProjectManager",
                           "project '" + p.value().name + "' is already open");
    if (auto r = Persist(p.value()); !r.ok()) {
        (void)registry_.Unregister(p.value().id);
        return r.error();
    }
    {
        std::lock_guard<std::mutex> lock(mutex_);
        activeId_ = p.value().id;
    }
    (void)EventBus::Instance().Publish(events::ProjectOpened{p.value().id, p.value().name});
    Logger::Instance().Info("Project opened: '" + p.value().name + "'", "ProjectManager");
    return p;
}

Result<void> ProjectManager::Persist(const Project& p) {
    auto& db = DatabaseManager::Instance();
    return db.Put("projects", p.id, ProjectToJson(p));
}

Result<void> ProjectManager::Save(std::string_view id, bool autosave) {
    auto p = registry_.Find(id);
    if (!p.ok()) return p.error();
    Project proj = p.value();
    proj.modifiedAtMs = MsNow();

    // Write the project file through the PAL (create dirs as needed).
    auto& fs = platform::PlatformAccessor::Get().Filesystem();
    std::string path = proj.path;
    if (path.empty()) {
        path = dataDir_ + "/" + SanitizeName(proj.name) + ".bpsproj";
        if (!dataDir_.empty()) (void)fs.CreateDirectories(dataDir_);
        proj.path = path;
    }
    auto bytes = ProjectToJson(proj).ToString();
    if (auto r = fs.WriteAtomic(path, bytes); !r.ok()) return r.error();

    if (auto r = registry_.Update(proj); !r.ok()) return r.error();
    if (auto r = Persist(proj); !r.ok()) return r.error();
    (void)EventBus::Instance().Publish(events::ProjectSaved{proj.id, proj.name, autosave});
    return Ok();
}

Result<Project> ProjectManager::SaveAs(std::string_view id, std::string_view hostPath) {
    auto p = registry_.Find(id);
    if (!p.ok()) return p.error();
    Project proj = p.value();
    proj.path = std::string(hostPath);
    proj.modifiedAtMs = MsNow();

    auto& fs = platform::PlatformAccessor::Get().Filesystem();
    if (auto r = fs.WriteAtomic(proj.path, ProjectToJson(proj).ToString()); !r.ok()) return r.error();
    if (auto r = registry_.Update(proj); !r.ok()) return r.error();
    if (auto r = Persist(proj); !r.ok()) return r.error();
    (void)EventBus::Instance().Publish(events::ProjectSaved{proj.id, proj.name, false});
    return Result<Project>{proj};
}

Result<void> ProjectManager::Close(std::string_view id) {
    auto p = registry_.Find(id);
    if (!p.ok()) return p.error();
    if (auto r = registry_.Unregister(id); !r.ok()) return r.error();
    {
        std::lock_guard<std::mutex> lock(mutex_);
        if (activeId_ == id) activeId_.clear();
    }
    (void)EventBus::Instance().Publish(events::ProjectClosed{p.value().id, p.value().name});
    Logger::Instance().Info("Project closed: '" + p.value().name + "'", "ProjectManager");
    return Ok();
}

Result<Project> ProjectManager::Rename(std::string_view id, std::string_view newName) {
    auto p = registry_.Find(id);
    if (!p.ok()) return p.error();
    if (std::string(newName).empty())
        return Error::Make(Err::InvalidArgument, "ProjectManager", "name must not be empty");
    Project proj = p.value();
    proj.name = std::string(newName);
    proj.modifiedAtMs = MsNow();
    if (auto r = registry_.Update(proj); !r.ok()) return r.error();
    if (auto r = Persist(proj); !r.ok()) return r.error();
    // Keep the on-disk file in sync so Open() sees the new name.
    if (!proj.path.empty()) {
        if (auto w = platform::PlatformAccessor::Get().Filesystem().WriteAtomic(
                proj.path, ProjectToJson(proj).ToString());
            !w.ok())
            return w.error();
    }
    return Result<Project>{proj};
}

Result<Project> ProjectManager::Duplicate(std::string_view id) {
    auto p = registry_.Find(id);
    if (!p.ok()) return p.error();
    Project copy = p.value();
    copy.id = GenerateUuid();
    copy.name = copy.name + " (copy)";
    copy.path.clear();   // unsaved until SaveAs
    copy.createdAtMs = MsNow();
    copy.modifiedAtMs = copy.createdAtMs;
    if (auto r = registry_.Register(copy); !r.ok()) return r.error();
    if (auto r = Persist(copy); !r.ok()) {
        (void)registry_.Unregister(copy.id);
        return r.error();
    }
    return Result<Project>{copy};
}

Result<void> ProjectManager::SetAssetReferences(std::string_view id,
                                                const std::vector<std::string>& uuids) {
    auto p = registry_.Find(id);
    if (!p.ok()) return p.error();
    Project proj = p.value();
    proj.assetUuids = uuids;
    proj.modifiedAtMs = MsNow();
    if (auto r = registry_.Update(proj); !r.ok()) return r.error();
    if (auto r = Persist(proj); !r.ok()) return r.error();
    if (!proj.path.empty()) {
        if (auto w = platform::PlatformAccessor::Get().Filesystem().WriteAtomic(
                proj.path, ProjectToJson(proj).ToString());
            !w.ok())
            return w.error();
    }
    (void)EventBus::Instance().Publish(events::ProjectSaved{proj.id, proj.name, false});
    return Ok();
}

Result<void> ProjectManager::Delete(std::string_view id) {
    auto p = registry_.Find(id);
    if (!p.ok()) return p.error();
    // Remove the persisted document + the project file (best effort).
    (void)DatabaseManager::Instance().Remove("projects", std::string(id));
    if (!p.value().path.empty())
        (void)platform::PlatformAccessor::Get().Filesystem().Remove(p.value().path);
    if (auto r = registry_.Unregister(id); !r.ok()) return r.error();
    Logger::Instance().Info("Project deleted: '" + p.value().name + "'", "ProjectManager");
    return Ok();
}

Result<void> ProjectManager::Archive(std::string_view id, bool archived) {
    auto p = registry_.Find(id);
    if (!p.ok()) return p.error();
    Project proj = p.value();
    proj.archived = archived;
    proj.modifiedAtMs = MsNow();
    if (auto r = registry_.Update(proj); !r.ok()) return r.error();
    return Persist(proj);
}

std::vector<Project> ProjectManager::OpenProjects() const { return registry_.All(); }

Result<Project> ProjectManager::Active() const {
    std::lock_guard<std::mutex> lock(mutex_);
    if (activeId_.empty())
        return Error::Make(Err::Project_NotFound, "ProjectManager", "no active project");
    return registry_.Find(activeId_);
}

Result<void> ProjectManager::SetActive(std::string_view id) {
    auto p = registry_.Find(id);
    if (!p.ok()) return p.error();
    std::lock_guard<std::mutex> lock(mutex_);
    activeId_ = std::string(id);
    return Ok();
}

Result<Project> ProjectManager::Get(std::string_view id) const { return registry_.Find(id); }

Result<void> ProjectManager::LoadAll() {
    auto& db = DatabaseManager::Instance();
    for (const auto& key : db.Keys("projects")) {
        auto doc = db.Get("projects", key);
        if (!doc.ok()) continue;
        auto p = ProjectFromJson(doc.value());
        if (!p.ok()) continue;
        // Only restore non-archived projects that were open at shutdown.
        if (p.value().archived) continue;
        (void)registry_.Register(p.value());
        {
            std::lock_guard<std::mutex> lock(mutex_);
            if (activeId_.empty()) activeId_ = p.value().id;
        }
        Logger::Instance().Info("Restored project: '" + p.value().name + "'", "ProjectManager");
    }
    return Ok();
}

Result<void> ProjectManager::AutosaveAll() {
    for (const auto& p : registry_.All()) {
        if (!p.archived) (void)Save(p.id, true);
    }
    return Ok();
}
} // namespace bps::project