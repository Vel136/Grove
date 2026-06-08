# Grove

A production-grade loose octree for full 3D spatial queries in Roblox Luau.

**[Creator Store](https://create.roblox.com/store/asset/104991627324414/Grove)** | **Version:** v1.0.0

Grove stores objects in a recursive grid of cubic nodes covering full 3D space. Each node has a tight boundary for subdivision decisions and a loose boundary (1.5x by default) for storage and query pruning, so moving objects rarely trigger structural updates. It uses node pooling, iterative stack traversal, O(1) back-references, and swap-remove to deliver near-zero GC pressure in steady state -- suitable for large numbers of moving 3D objects queried every frame.

No external dependencies.

---

## Install

Drop `Grove` into `ReplicatedStorage` and require it:

```lua
local Grove = require(ReplicatedStorage.Grove)
```

---

## Quick Start

```lua
local Grove = require(ReplicatedStorage.Grove)

-- Center at origin, 512 studs half-extent
local tree = Grove.new(Vector3.new(0, 0, 0), 512)

-- Insert objects with position, radius, and payload
local objA = tree:Insert(Vector3.new(10, 5, 20), 5, "Player A")
local objB = tree:Insert(Vector3.new(15, 0, 22), 3, "Player B")

-- Query a 50-stud sphere around the origin
local results = tree:QueryRadius(Vector3.new(0, 0, 0), 50)
for _, obj in results do
    print(obj.UserData, obj.Position)
end

-- Move an object
tree:Update(objA, Vector3.new(12, 5, 25))

-- Remove an object
tree:Remove(objB)
```

---

## Configuration

Pass an optional `GroveConfig` table to `Grove.new`:

```lua
local tree = Grove.new(Vector3.new(0, 0, 0), 1024, {
    LooseFactor = 1.5,  -- loose-bounds multiplier (default 1.5)
    MaxCapacity = 16,   -- objects per node before split (default 16)
    MaxDepth    = 8,    -- maximum subdivision depth (default 8)
})
```

| Field | Type | Default | Description |
|-------|------|---------|-------------|
| `LooseFactor` | `number` | `1.5` | Loose-bounds multiplier. Higher values reduce Update churn for fast-moving objects. |
| `MaxCapacity` | `number` | `16` | Object count per node before subdivision. |
| `MaxDepth` | `number` | `8` | Maximum tree depth. Prevents degenerate splits in dense clusters. |

---

## Inserting Objects

```lua
local obj = tree:Insert(position, radius, userData)
```

Returns an `OctreeObject` handle. Hold onto this handle -- you need it for `Remove` and `Update`.

| Field | Type | Description |
|-------|------|-------------|
| `Id` | `number` | Monotonic unique identifier. |
| `Position` | `Vector3` | Current world-space position. |
| `Radius` | `number` | Bounding-sphere radius. `0` = point object. |
| `UserData` | `any` | Arbitrary caller payload. |

---

## Removing Objects

```lua
tree:Remove(obj)
```

O(1) removal via back-reference. Triggers conservative node collapse up the parent chain.

---

## Updating Positions

```lua
tree:Update(obj, newPosition)
```

Fast path when the object stays within its current node's loose bounds -- only the position field updates, no structural change. Slow path (remove + reinsert from root) when it leaves the node.

---

## Querying

### QueryRadius

Collect all objects whose bounding spheres overlap a query sphere.

```lua
local results = tree:QueryRadius(position, radius)

-- Reuse a buffer to avoid per-call allocation
local buffer = {}
tree:QueryRadius(position, radius, buffer)
```

### QueryBox

Collect all objects whose bounding spheres overlap an axis-aligned box.

```lua
local results = tree:QueryBox(boxMin, boxMax)
-- boxMin and boxMax are Vector3 corners
```

### Nearest

Find the k nearest objects to a position, sorted nearest-first. Distance is measured to the bounding-sphere surface (center distance minus radius).

```lua
-- Nearest 1 object
local results = tree:Nearest(position)

-- Nearest 5 objects within 100 studs
local results = tree:Nearest(position, 5, 100)
```

---

## Clearing the Tree

```lua
tree:Clear()

-- Optionally reposition/resize the root
tree:Clear(Vector3.new(0, 0, 0), 2048)
```

All objects are removed and nodes are returned to the pool. The root is reset in place.

---

## Size

```lua
local count = tree:Size()   -- O(1)
```

---

## Diagnostics

```lua
local stats = tree:GetStats()
-- {
--   TotalNodes   = 12,
--   TotalObjects = 340,
--   PooledNodes  = 4,
--   MaxDepth     = 5,
-- }
```

Performs a full traversal. Do not call every frame in production.

---

## API

**Constructor**

| Method | Description |
|--------|-------------|
| `Grove.new(center, halfSize, config?)` | Create a new octree rooted at `center` with the given half-extent. |

**Mutation**

| Method | Description |
|--------|-------------|
| `tree:Insert(position, radius?, userData)` | Insert an object; returns an `OctreeObject` handle. |
| `tree:Remove(obj)` | Remove an object in O(1). |
| `tree:Update(obj, newPosition)` | Move an object; fast path if it stays in its node. |
| `tree:Clear(newCenter?, newHalfSize?)` | Remove all objects and reset the tree. |

**Queries**

| Method | Description |
|--------|-------------|
| `tree:QueryRadius(position, radius, results?)` | All objects overlapping a sphere. |
| `tree:QueryBox(boxMin, boxMax, results?)` | All objects overlapping an AABB. |
| `tree:Nearest(position, k?, maxRadius?)` | Up to k nearest objects, sorted nearest-first. |

**Info**

| Method | Description |
|--------|-------------|
| `tree:Size()` | Number of objects currently in the tree. |
| `tree:GetStats()` | Diagnostic snapshot (node count, depth, pool size). |

---

## License

MIT License. Copyright (c) 2026 Ve Development.
