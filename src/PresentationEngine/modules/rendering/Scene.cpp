#include "modules/rendering/Scene.hpp"

#include <algorithm>
#include <chrono>
#include <cmath>

namespace bps::rendering {

// ---------------------------------------------------------------------------
// SceneNode
// ---------------------------------------------------------------------------

SceneNode* SceneNode::AddChild(std::shared_ptr<SceneNode> child) {
    if (!child) return nullptr;
    child->parent_ = this;
    children_.push_back(std::move(child));
    return children_.back().get();
}

bool SceneNode::RemoveChild(std::string_view childId) {
    for (auto it = children_.begin(); it != children_.end(); ++it) {
        if ((*it)->id_ == childId) {
            children_.erase(it);
            return true;
        }
    }
    return false;
}

Transform SceneNode::World() const {
    Transform w = local_;
    if (!parent_) return w;
    Transform pw = parent_->World();
    // Compose: world = parentPos + localPos (rotated+scaled), rotation sums.
    const float cosR = std::cos(pw.rotationRad), sinR = std::sin(pw.rotationRad);
    const float lx = local_.position.x * pw.scale.x;
    const float ly = local_.position.y * pw.scale.y;
    w.position.x = pw.position.x + lx * cosR - ly * sinR;
    w.position.y = pw.position.y + lx * sinR + ly * cosR;
    w.rotationRad = pw.rotationRad + local_.rotationRad;
    w.scale.x = pw.scale.x * local_.scale.x;
    w.scale.y = pw.scale.y * local_.scale.y;
    return w;
}

void SceneNode::AddComponent(std::shared_ptr<Component> c) {
    if (c) components_.push_back(std::move(c));
}

// ---------------------------------------------------------------------------
// Scene
// ---------------------------------------------------------------------------

Result<void> Scene::AddLayer(const Layer& layer) {
    std::lock_guard<std::mutex> lock(mutex_);
    for (const auto& l : layers_)
        if (l.id == layer.id)
            return Error::Make(Err::AlreadyExists, "Scene",
                               "layer '" + layer.id + "' exists");
    layers_.push_back(layer);
    std::stable_sort(layers_.begin(), layers_.end(),
                     [](const Layer& a, const Layer& b) { return a.order < b.order; });
    return Ok();
}

Result<void> Scene::RemoveLayer(std::string_view id) {
    std::lock_guard<std::mutex> lock(mutex_);
    for (auto it = layers_.begin(); it != layers_.end(); ++it) {
        if (it->id == id) {
            layers_.erase(it);
            return Ok();
        }
    }
    return Error::Make(Err::Render_LayerNotFound, "Scene",
                       "layer '" + std::string(id) + "' not found");
}

Layer* Scene::FindLayer(std::string_view id) {
    std::lock_guard<std::mutex> lock(mutex_);
    for (auto& l : layers_)
        if (l.id == id) return &l;
    return nullptr;
}

std::vector<Layer> Scene::LayersSorted() const {
    std::lock_guard<std::mutex> lock(mutex_);
    std::vector<Layer> out = layers_;
    std::stable_sort(out.begin(), out.end(),
                     [](const Layer& a, const Layer& b) { return a.order < b.order; });
    return out;
}

void Scene::SetLayerEnabled(std::string_view id, bool enabled) {
    std::lock_guard<std::mutex> lock(mutex_);
    for (auto& l : layers_)
        if (l.id == id) {
            l.enabled = enabled;
            return;
        }
}

SceneNode* Scene::FindNode(std::string_view id) const {
    return root_ ? FindNodeRec(root_.get(), id) : nullptr;
}

SceneNode* Scene::FindNodeRec(SceneNode* n, std::string_view id) const {
    if (!n) return nullptr;
    if (n->Id() == id) return n;
    for (const auto& c : n->Children()) {
        if (auto* found = FindNodeRec(c.get(), id)) return found;
    }
    return nullptr;
}

// ---------------------------------------------------------------------------
// SceneGraph
// ---------------------------------------------------------------------------

Result<std::shared_ptr<Scene>> SceneGraph::CreateScene(std::string_view id,
                                                       std::string_view name, Size size,
                                                       std::vector<std::string>* retired) {
    std::vector<std::shared_ptr<Scene>> dropped;   // destroyed after the lock: a scene can be big
    std::shared_ptr<Scene> scene;
    {
        std::lock_guard<std::mutex> lock(mutex_);
        if (scenes_.find(id) != scenes_.end())
            return Error::Make(Err::AlreadyExists, "SceneGraph",
                               "scene '" + std::string(id) + "' exists");
        scene = std::make_shared<Scene>(std::string(id), std::string(name), size);
        const int64_t nowMs = std::chrono::duration_cast<std::chrono::milliseconds>(
            std::chrono::steady_clock::now().time_since_epoch()).count();
        scenes_[std::string(id)] = Slot{scene, nowMs};
        if (retainCap_ > 0 && id.starts_with(kRetirePrefix)) {
            size_t kept = 1;   // the scene just made counts against the cap too
            std::vector<std::pair<int64_t, std::string_view>> retirable;
            for (const auto& [key, slot] : scenes_) {
                if (!key.starts_with(kRetirePrefix) || key == id)
                    continue;
                if (nowMs - slot.lastUseMs < retireIdleMs_)
                    ++kept;   // drawn just now: stays, but still fills the cap
                else
                    retirable.emplace_back(slot.lastUseMs, key);
            }
            if (kept + retirable.size() > retainCap_ && !retirable.empty()) {
                const size_t excess =
                    std::min(retirable.size(), kept + retirable.size() - retainCap_);
                std::partial_sort(retirable.begin(), retirable.begin() + excess, retirable.end());
                std::vector<std::string> ids;
                ids.reserve(excess);
                for (size_t i = 0; i < excess; ++i)
                    ids.emplace_back(retirable[i].second);   // copy before the erase frees the key
                for (const std::string& gone : ids) {
                    auto it = scenes_.find(gone);
                    dropped.push_back(std::move(it->second.scene));
                    scenes_.erase(it);
                }
                if (retired)
                    for (std::string& gone : ids) retired->push_back(std::move(gone));
            }
        }
    }
    dropped.clear();
    return scene;
}

Result<std::shared_ptr<Scene>> SceneGraph::GetScene(std::string_view id) const {
    std::lock_guard<std::mutex> lock(mutex_);
    auto it = scenes_.find(id);
    if (it == scenes_.end())
        return Error::Make(Err::Render_SceneNotFound, "SceneGraph",
                           "scene '" + std::string(id) + "' not found");
    it->second.lastUseMs = std::chrono::duration_cast<std::chrono::milliseconds>(
        std::chrono::steady_clock::now().time_since_epoch()).count();
    return it->second.scene;
}

bool SceneGraph::HasScene(std::string_view id) const {
    std::lock_guard<std::mutex> lock(mutex_);
    return scenes_.find(id) != scenes_.end();
}

Result<void> SceneGraph::DestroyScene(std::string_view id) {
    std::shared_ptr<Scene> dropped;
    {
        std::lock_guard<std::mutex> lock(mutex_);
        auto it = scenes_.find(id);
        if (it == scenes_.end())
            return Error::Make(Err::Render_SceneNotFound, "SceneGraph",
                               "scene '" + std::string(id) + "' not found");
        dropped = std::move(it->second.scene);
        scenes_.erase(it);
    }
    return Ok();
}

std::vector<std::shared_ptr<Scene>> SceneGraph::Scenes() const {
    std::lock_guard<std::mutex> lock(mutex_);
    std::vector<std::shared_ptr<Scene>> out;
    out.reserve(scenes_.size());
    for (const auto& [id, slot] : scenes_) {
        (void)id;
        out.push_back(slot.scene);
    }
    return out;
}

size_t SceneGraph::Count() const {
    std::lock_guard<std::mutex> lock(mutex_);
    return scenes_.size();
}

void SceneGraph::Clear() {
    std::map<std::string, Slot, std::less<>> dropped;
    {
        std::lock_guard<std::mutex> lock(mutex_);
        dropped.swap(scenes_);
    }
}

void SceneGraph::SetRetainCap(size_t cap) {
    std::lock_guard<std::mutex> lock(mutex_);
    retainCap_ = cap;
}

void SceneGraph::SetRetireIdleMs(int64_t ms) {
    std::lock_guard<std::mutex> lock(mutex_);
    retireIdleMs_ = ms;
}

size_t SceneGraph::RetainCap() const {
    std::lock_guard<std::mutex> lock(mutex_);
    return retainCap_;
}

} // namespace bps::rendering
