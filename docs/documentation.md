---
sidebar_position: 2
sidebar_label: "Overview"
---

# Grove

*Insert. Query. Move. Repeat.*

Production-grade loose octree for Roblox Luau.

Grove stores objects in 3D space inside a recursive grid of cubic nodes. Each node has a tight boundary used for subdivision decisions and a loose boundary (1.5x by default) used for storage and queries. The loose boundary means a moving object can shift slightly without triggering a structural update, keeping GC pressure near zero in steady state.

---

## One File. One Require.

Drop Grove into `ReplicatedStorage` and require it from any script. No external dependencies needed.

```lua
local Grove = require(ReplicatedStorage.Grove)
```

---

## Creating a Tree

```lua
local tree = Grove.new(Vector3.new(0, 0, 0), 512)
```

The first argument is the world-space center of the root cube. The second is the half-extent in world units. Everything inside `[-512, 512]` on X, Y, and Z fits in the root.

Pass an optional `GroveConfig` to tune the tree:

```lua
local tree = Grove.new(Vector3.new(0, 0, 0), 512, {
    LooseFactor = 1.5,
    MaxCapacity = 16,
    MaxDepth    = 8,
})
```

| Field | Default | Description |
|-------|---------|-------------|
| `LooseFactor` | `1.5` | Loose-bounds multiplier. Reduces Update churn for fast-moving objects. |
| `MaxCapacity` | `16` | Object count per node before subdivision. |
| `MaxDepth` | `8` | Maximum tree depth. Prevents degenerate splits in dense clusters. |

---

## Inserting Objects

```lua
local obj = tree:Insert(position, radius, userData)
```

Returns an `OctreeObject` handle. Store it -- you need it for `Update` and `Remove`.

| Field | Type | Description |
|-------|------|-------------|
| `Id` | `number` | Monotonic unique identifier assigned on insert. |
| `Position` | `Vector3` | Current world-space position. |
| `Radius` | `number` | Bounding-sphere radius. `0` = point. |
| `UserData` | `any` | Whatever you passed as the third argument. |

---

## Removing Objects

```lua
tree:Remove(obj)
```

O(1) removal. Uses a back-reference on the handle to locate the object's slot in its node, then swap-removes it. Triggers a conservative collapse pass up the parent chain.

---

## Updating Positions

```lua
tree:Update(obj, newPosition)
```

**Fast path:** if the new position still fits within the current node's loose bounds, only `obj.Position` is updated. No structural change.

**Slow path:** if the object leaves its node's loose bounds, it is detached and reinserted from the root.

Call `Update` every frame for moving objects. The loose bounds dampen reinsertion churn significantly for objects that move smoothly.

---

## Querying by Radius

```lua
local results = tree:QueryRadius(position, radius)
```

Returns all objects whose bounding spheres overlap the query sphere. An object at position `P` with radius `r` overlaps a query sphere at `Q` with radius `R` when `dist(P, Q) <= r + R`.

Pass a pre-allocated buffer to eliminate per-call table allocation:

```lua
local buffer = {}
while true do
    tree:QueryRadius(position, radius, buffer)
    -- use buffer
    task.wait()
end
```

---

## Querying by Box

```lua
local results = tree:QueryBox(boxMin, boxMax)
```

Returns all objects whose bounding spheres overlap the axis-aligned box defined by the min and max corners.

```lua
local results = tree:QueryBox(
    Vector3.new(-50, -50, -50),
    Vector3.new( 50,  50,  50)
)
```

Also accepts a reuse buffer as a third argument.

---

## Nearest Neighbor

```lua
local results = tree:Nearest(position, k, maxRadius)
```

Returns up to `k` nearest objects, sorted nearest-first. Distance is measured to the bounding-sphere surface (`centerDist - radius`, clamped to 0).

| Argument | Default | Description |
|----------|---------|-------------|
| `position` | -- | Query center. |
| `k` | `1` | Maximum number of results. |
| `maxRadius` | `math.huge` | Hard cutoff. Objects beyond this distance are excluded. |

The result may have fewer than `k` entries if there are not enough objects within `maxRadius`.

---

## Clearing the Tree

```lua
tree:Clear()

-- Optionally reposition or resize the root
tree:Clear(Vector3.new(0, 0, 0), 2048)
```

All objects are removed. Non-root nodes are returned to the internal pool. The root is reset in place (not reallocated).

---

## Size

```lua
local count = tree:Size()
```

O(1) read of an internal counter. Safe to call every frame.

---

## Diagnostics

```lua
local stats = tree:GetStats()
print(stats.TotalNodes, stats.TotalObjects, stats.PooledNodes, stats.MaxDepth)
```

| Field | Description |
|-------|-------------|
| `TotalNodes` | Live node count (including root). |
| `TotalObjects` | Object count (same as `Size()`). |
| `PooledNodes` | Nodes waiting in the recycle pool. |
| `MaxDepth` | Deepest live node depth. |

Performs a full tree traversal. Do not call every frame.

---

## Design Notes

- **Loose bounds (Option-A occupancy):** an object lives in the smallest node whose loose bounds contain it. Objects that straddle child boundaries stay in the parent. This avoids multi-node storage.
- **Node pooling:** structural nodes are recycled on collapse, so steady-state GC pressure is near zero.
- **Iterative traversal:** all operations use a shared stack, not recursion, for predictable Luau stack usage.
- **Back-references:** each `OctreeObject` holds a pointer to its node and its slot index, enabling O(1) remove without a tree scan.
- **Swap-remove:** removing an object swaps it with the last slot in its node, keeping the array dense with a single assignment.
