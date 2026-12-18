#pragma once

#include "core/common/Common.hpp"
#include "core/config/Json.hpp"
#include "modules/production/ProductionTypes.hpp"

#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <set>
#include <string>
#include <vector>

namespace bps::production {
struct GraphSnapshot {
    std::map<std::string, NodeInfo, std::less<>> nodes;
    std::map<std::string, std::set<std::string>, std::less<>> edges;
};

// WHERE A BUS'S SOUND GOES — the one rule the mixer and the audio engine share. A bus plays only where it is
// routed, by its kind: an AUDIO or BOTH bus is heard where its sound plane ("bus:N#a") is wired; a VIDEO bus has
// no audio wiring of its own, so its sources' sound goes wherever its PICTURE plane ("bus:N#v") is wired. Returns
// the targets for `planeId` (empty when it goes nowhere). Pass a sound plane id; any other id is its own edges.
inline const std::set<std::string> &SoundTargetsOf(const GraphSnapshot &snap, std::string_view planeId)
{
    static const std::set<std::string> kNone;
    std::string_view wiredFrom = planeId;
    std::string twin;
    if (planeId.ends_with("#a")) {
        const auto node = snap.nodes.find(planeId);
        if (node != snap.nodes.end()) {
            const auto type = node->second.meta.find("uiBusType");
            if (type != node->second.meta.end() && type->second == "video") {
                twin = std::string(planeId.substr(0, planeId.size() - 2)) + "#v";
                wiredFrom = twin;
            }
        }
    }
    const auto wired = snap.edges.find(wiredFrom);
    return wired == snap.edges.end() ? kNone : wired->second;
}

// Safe to call from any thread: every public call takes mutex_. The app writes it from the interface thread (connecting
// a source to a bus) and the engine worker (that source's sound settings) at the same moment. The lock is per call and
// never held between them, so an edit window another thread opened does not block this one.
class ProductionGraph {
public:
    // --- Node management ---
    // `id` may be empty to auto-generate; returns the actual id.
    Result<std::string> AddSource(std::string_view id, std::string_view name,
                                  SignalType type, ResourceCost cost = {});
    Result<std::string> AddBus(std::string_view id, std::string_view name,
                               BusRole role, SignalType type);
    Result<std::string> AddProcessor(std::string_view id, std::string_view name,
                                     SignalType type, ResourceCost cost = {});
    Result<std::string> AddMixer(std::string_view id, std::string_view name,
                                 SignalType type);
    Result<std::string> AddScene(std::string_view id, std::string_view name,
                                 SignalType type);
    Result<std::string> AddOutput(std::string_view id, std::string_view name,
                                  SignalType type, const OutputConfig& cfg);
    Result<std::string> AddVirtualSource(std::string_view id, std::string_view name,
                                         SignalType type);
    Result<std::string> AddDataNode(std::string_view id, std::string_view name);
    Result<std::string> AddControlNode(std::string_view id, std::string_view name);
    Result<void> RemoveNode(std::string_view id);

    Result<void> Connect(std::string_view from, std::string_view to, SignalType type);
    Result<void> Disconnect(std::string_view from, std::string_view to);
    bool CanConnect(std::string_view from, std::string_view to, SignalType type) const;
    bool WouldCreateCycle(std::string_view from, std::string_view to) const;
    // Deterministic dependency order (Kahn) used by planner + inspector.
    std::vector<std::string> TopologicalOrder() const;
    std::vector<std::string> Downstream(std::string_view id) const;
    std::vector<std::string> Upstream(std::string_view id) const;

    // --- Node configuration ---
    Result<void> SetEnabled(std::string_view id, bool enabled);
    // Display-name change (rename flows through the graph so every view of
    // the node sees one truth).
    Result<void> RenameNode(std::string_view id, std::string_view name);
    Result<void> SetSourceState(std::string_view id, SourceState state);
    Result<void> SetSceneState(std::string_view id, SceneState state);
    Result<void> SetVolume(std::string_view id, const VolumeControl& vol);
    Result<VolumeControl> Volume(std::string_view id) const;
    // Free-form node metadata (serialized with the graph; see NodeInfo::meta).
    Result<void> SetMeta(std::string_view id, std::string_view key,
                         std::string_view value);
    // One source's own settings at node `id` (see SendSettings); settings that change nothing and remember nothing
    // are dropped.
    Result<void> SetSend(std::string_view id, std::string_view source, const SendSettings &send);
    Result<void> SetLayout(std::string_view id, ChannelLayout layout);
    Result<void> AddProcessing(std::string_view id, const ProcessingStage& stage);
    Result<void> ClearProcessing(std::string_view id);
    Result<void> SetFallback(std::string_view sourceId, std::string_view fallbackId);
    Result<NodeInfo> GetNode(std::string_view id) const;
    bool HasNode(std::string_view id) const;
    std::vector<std::string> NodeIds() const;
    std::vector<std::string> BusIds() const;
    std::vector<std::string> SourceIds() const;
    std::vector<std::string> OutputIds() const;
    std::vector<std::string> SceneIds() const;
    std::vector<std::string> VirtualSourceIds() const;

    // --- Outputs ---
    // Every output is a complete signal destination (video bus + audio bus).
    Result<void> AssignOutputBuses(std::string_view outputId,
                                   std::string_view videoBusId,
                                   std::string_view audioBusId);
    Result<void> ClearOutputBusAssignment(std::string_view outputId, SignalType type);
    Result<OutputConfig> GetOutputConfig(std::string_view outputId) const;
    Result<void> SetOutputPriority(std::string_view outputId, OutputPriority p);
    Result<void> SetOutputGroup(std::string_view outputId, std::string_view group);
    Result<void> SetOutputFailover(std::string_view outputId,
                                   const std::vector<std::string>& order);
    Result<void> SetOutputEncoder(std::string_view outputId, std::string_view encoder);
    // The destination a network output pushes to (rtmp://..., srt://...). A STREAM
    // row's preset decides it; changing it keeps the node, so its wires survive.
    Result<void> SetOutputNetworkTarget(std::string_view outputId, std::string_view target);

    // --- Bus scenes (user brief §5, §6) ---
    Result<void> SaveBusScene(std::string_view busId, std::string_view sceneName);
    Result<void> ApplyBusScene(std::string_view busId, std::string_view sceneName);
    std::vector<std::string> BusSceneNames(std::string_view busId) const;

    // --- Production snapshots (user brief §49) ---
    Result<std::string> SaveSnapshot(std::string_view name);
    Result<void> RestoreSnapshot(std::string_view name);
    std::vector<std::string> SnapshotNames() const;
    Result<ProductionSnapshot> GetSnapshot(std::string_view name) const;

    // --- Validation + inspection (user brief §44, §45) ---
    std::vector<ValidationIssue> Validate() const;
    std::vector<GraphInspectorEntry> Inspect() const;
    size_t NodeCount() const;
    size_t EdgeCount() const;

    Result<json::Value> Serialize() const;
    Result<void> Restore(const json::Value& doc);
    // Flush a pending auto-save immediately (called at engine shutdown).
    Result<void> PersistDirty();
    void InstallSaver(std::function<void(json::Value)> saver);

    Result<void> BeginEdit();
    Result<void> CommitEdit();
    void RollbackEdit();
    bool InEdit() const {
        std::lock_guard<std::recursive_mutex> lock(mutex_);
        return inEdit_;
    }

    // The last committed state, safe to read from any thread. Null until the first
    // commit publishes one.
    std::shared_ptr<const GraphSnapshot> PublishedSnapshot() const;

private:
    static std::string NextId(const std::map<std::string, NodeInfo, std::less<>>& nodes,
                              std::string_view kind, std::string_view requested);
    void QueuePersist();   // run the installed saver (skipped during edits)
    void PublishSnapshot();
    Result<void> EnsureNode(std::string_view id) const;
    bool Reachable(std::string_view from, std::string_view to,
                   const std::map<std::string, std::set<std::string>, std::less<>>& edges) const;
    void ApplySnapshot(const ProductionSnapshot& snap);
    std::vector<ValidationIssue> ValidateGraph(
        const std::map<std::string, NodeInfo, std::less<>>& nodes,
        const std::map<std::string, std::set<std::string>, std::less<>>& edges,
        const std::map<std::string, OutputConfig, std::less<>>& outputs) const;

    std::map<std::string, NodeInfo, std::less<>> nodes_;
    std::map<std::string, std::set<std::string>, std::less<>> edges_;   // from -> {to}
    std::map<std::string, std::set<std::string>, std::less<>> reverse_; // to -> {from}
    std::map<std::string, OutputConfig, std::less<>> outputs_;
    std::map<std::string, std::map<std::string, BusSnapshot, std::less<>>, std::less<>>
        busScenes_;                                                   // busId -> scene -> snapshot
    std::map<std::string, ProductionSnapshot, std::less<>> snapshots_;

    std::map<std::string, NodeInfo, std::less<>> baseNodes_;          // edit base
    std::map<std::string, OutputConfig, std::less<>> baseOutputs_;
    std::map<std::string, std::set<std::string>, std::less<>> baseEdges_;
    std::map<std::string, std::map<std::string, BusSnapshot, std::less<>>, std::less<>>
        baseBusScenes_;
    std::map<std::string, ProductionSnapshot, std::less<>> baseSnapshots_;
    bool inEdit_ = false;
    uint64_t nodeSeq_ = 0;

    std::function<void(json::Value)> saver_;   // auto-save sink (engine wires the DB)

    mutable std::recursive_mutex mutex_;       // guards everything above (recursive: public calls use each other)
    // Its own lock, so the audio thread reading the published state never waits for an edit.
    mutable std::mutex snapshotMutex_;         // guards published_ only
    std::shared_ptr<const GraphSnapshot> published_;
};
} // namespace bps::production