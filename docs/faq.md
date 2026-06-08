---
sidebar_position: 4
---

# FAQ

Answers to the questions that come up most often.

---

## General

**What is Grove?**

Grove is a loose octree for Roblox Luau. You create a tree covering a cubic volume of your world, insert objects with a 3D position and optional radius, then query that space by sphere, box, or nearest neighbor.

---

**What does Grove depend on?**

Nothing. Grove is a single-file module with no external dependencies.

---

**Can I use Grove on both server and client?**

Yes. Grove has no service dependencies. Require it on the server, the client, or both. Each call to `Grove.new` creates an independent tree.

---

**Is Grove free to use?**

Yes. Grove is open-source software released under the MIT License.

---

## Setup

**How do I pick the right `halfSize`?**

Use roughly half the playable volume of your map. If your map runs from -1000 to 1000 on X, Y, and Z, use `halfSize = 1000`. Objects inserted outside the root bounds still work but land in the root node and do not benefit from subdivision.

---

**When should I change `LooseFactor`?**

The default of `1.5` is a well-tested value (Ulrich 2000). Increase it toward `2.0` if you have many fast-moving objects and see high Update call counts triggering the slow path. Decrease it closer to `1.0` for static or slow-moving scenes to get tighter query pruning.

---

**When should I change `MaxCapacity` or `MaxDepth`?**

Increase `MaxCapacity` if your objects cluster tightly and you see very deep trees with few objects per node. Decrease it if you have uniformly distributed objects and want earlier splits. `MaxDepth` is a safety cap; 8 is rarely a bottleneck in practice.

---

## Objects

**What is an OctreeObject?**

An `OctreeObject` is the handle returned by `Insert`. It holds the object's `Id`, `Position`, `Radius`, and `UserData`. Keep this handle -- it is required for `Remove` and `Update`. Do not modify `_node` or `_index` directly.

---

**Can I store any Lua value as `UserData`?**

Yes. `UserData` is an untyped field. Store an instance, a table, a string, or anything else. Grove does not inspect it.

---

**What happens if I call `Remove` twice on the same object?**

The second call is a no-op. `Remove` clears `obj._node` after the first call, and the guard `if not node then return end` exits immediately on subsequent calls.

---

## Queries

**What does "bounding-sphere overlap" mean for QueryRadius and QueryBox?**

An object with center `P` and radius `r` overlaps a query sphere at `Q` with radius `R` when `distance(P, Q) <= r + R`. For `QueryBox`, the object overlaps the box when its sphere intersects the AABB (nearest-point test). Point objects (`radius = 0`) behave like infinitely small spheres.

---

**How does Nearest measure distance?**

Distance is measured from the query point to the surface of the object's bounding sphere: `max(0, centerDistance - objectRadius)`. An object whose sphere contains the query point has distance 0.

---

**Can I reuse the results table across frames?**

Yes. Pass the same table as the optional `results` argument to `QueryRadius` or `QueryBox`. Grove writes results into it starting at index 1 and trims any excess entries from the previous call. This eliminates per-call table allocation.

---

## Performance

**Is it safe to call Update every frame for moving objects?**

Yes, that is the intended use case. The fast path (object stays within loose bounds) only updates `obj.Position` with no structural change. The loose bounds dampen structural churn for smoothly moving objects.

---

**When does GetStats become expensive?**

`GetStats` performs a full iterative traversal of all live nodes. For large trees (thousands of nodes), this is noticeable. Use it for debugging and monitoring, not per-frame logic.

---

**What happens to nodes when objects are removed?**

After a `Remove`, Grove walks the parent chain and collapses any internal node whose eight children are all empty leaves, returning those nodes to the internal pool. Pooled nodes are reused on the next subdivision, so GC pressure stays low.
