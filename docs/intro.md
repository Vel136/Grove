---
sidebar_position: 1
---

# Getting Started

Grove is a loose octree for Roblox Luau. Insert objects with a 3D position and optional radius, then query that space by sphere, box, or nearest neighbor.

---

## Installation

Get Grove from the Roblox Creator Store and drop the module into `ReplicatedStorage`.

```lua
local Grove = require(ReplicatedStorage.Grove)
```

Grove has no external dependencies.

---

## Creating a Tree

```lua
local Grove = require(ReplicatedStorage.Grove)

-- Center, half-extent (world units), optional config
local tree = Grove.new(Vector3.new(0, 0, 0), 512)
```

The root node covers a cubic region of `halfSize * 2` on each side, centered at `center`.

---

## Inserting Objects

```lua
local obj = tree:Insert(Vector3.new(10, 5, 20), 5, "my payload")
```

Hold onto the returned handle -- you need it for `Update` and `Remove`.

---

## Querying

```lua
-- All objects overlapping a 50-stud sphere
local results = tree:QueryRadius(Vector3.new(0, 0, 0), 50)

-- All objects overlapping a box
local results = tree:QueryBox(Vector3.new(-10, -10, -10), Vector3.new(10, 10, 10))

-- Nearest 3 objects within 200 studs
local results = tree:Nearest(Vector3.new(0, 0, 0), 3, 200)
```

---

## Moving and Removing

```lua
tree:Update(obj, Vector3.new(15, 5, 30))
tree:Remove(obj)
```

---

## Quick Reference

| I want to... | Method |
|--------------|--------|
| Create a tree | [`Grove.new`](../api/Grove#new) |
| Insert an object | [`tree:Insert`](../api/Grove#Insert) |
| Remove an object | [`tree:Remove`](../api/Grove#Remove) |
| Move an object | [`tree:Update`](../api/Grove#Update) |
| Query by radius | [`tree:QueryRadius`](../api/Grove#QueryRadius) |
| Query by box | [`tree:QueryBox`](../api/Grove#QueryBox) |
| Find nearest | [`tree:Nearest`](../api/Grove#Nearest) |
| Clear all objects | [`tree:Clear`](../api/Grove#Clear) |
| Count objects | [`tree:Size`](../api/Grove#Size) |
| See practical examples | [Use Cases](./guides/use-cases) |
