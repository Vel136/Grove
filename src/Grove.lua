-- MIT License
--
-- Copyright (c) 2026 VeDevelopment
--
-- Permission is hereby granted, free of charge, to any person obtaining a copy
-- of this software and associated documentation files (the "Software"), to deal
-- in the Software without restriction, including without limitation the rights
-- to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
-- copies of the Software, and to permit persons to whom the Software is
-- furnished to do so, subject to the following conditions:
--
-- The above copyright notice and this permission notice shall be included in all
-- copies or substantial portions of the Software.
--
-- THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
-- IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
-- FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
-- AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
-- LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
-- OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
-- SOFTWARE.

-- Grove
-- A production-grade loose octree for Roblox (Luau).
-- Provides O(log n) insert/update and O(log n + k) spatial queries over
-- large, non-uniformly distributed 3D point sets with near-zero allocations
-- in steady state.
--
-- Design pillars:
--   · Loose bounds (LooseFactor 1.5×)  — dampens reinsertion churn for moving objects
--   · Node pooling                     — structural nodes recycled; zero GC in steady state
--   · Iterative stack traversal        — no recursion; predictable Luau stack usage
--   · Back-references per object       — O(1) removal without tree scan
--   · Swap-remove on object lists      — O(1) slot reclamation inside nodes
--   · Option-A occupancy               — objects live in the smallest node that fully
--                                        contains them; multi-node split is not used

local Grove = {}
Grove.__index = Grove

-- ─── Internal defaults ────────────────────────────────────────────────────────

local DEFAULT_LOOSE    = 1.5   -- Ulrich 2000 recommended multiplier
local DEFAULT_CAPACITY = 16    -- objects per node before subdivision attempt
local DEFAULT_DEPTH    = 8     -- maximum subdivision depth; prevents degenerate splits
local INF              = math.huge

-- Child octant offset table (unit ±1 per axis, indices 1–8).
-- Index bit layout: (index - 1) = x_pos | (y_pos << 1) | (z_pos << 2)
-- Precomputed as Vector3 constants to avoid per-call construction.
local CHILD_OFFSETS: { Vector3 } = {
	Vector3.new(-1, -1, -1),   -- 0  ---
	Vector3.new( 1, -1, -1),   -- 1  +--
	Vector3.new(-1,  1, -1),   -- 2  -+-
	Vector3.new( 1,  1, -1),   -- 3  ++-
	Vector3.new(-1, -1,  1),   -- 4  --+
	Vector3.new( 1, -1,  1),   -- 5  +-+
	Vector3.new(-1,  1,  1),   -- 6  -++
	Vector3.new( 1,  1,  1),   -- 7  +++
}

-- ─── Type definitions ─────────────────────────────────────────────────────────

--- A spatial object managed by Grove.
-- Never construct directly; use Grove:Insert().
export type OctreeObject = {
	Id:       number,   -- monotonic unique identifier
	Position: Vector3,  -- world-space centre
	Radius:   number,   -- bounding-sphere radius (0 = point)
	UserData: any,      -- arbitrary caller payload

	-- Internal fields (treat as opaque)
	_node:  any,        -- owning Node; typed `any` to avoid circular export ref
	_index: number,     -- slot index within _node.Objects for O(1) swap-remove
}

--- Per-instance configuration passed to Grove.new().
export type GroveConfig = {
	LooseFactor: number?,   -- loose-bounds multiplier     (default 1.5)
	MaxCapacity: number?,   -- objects per node cap        (default 16)
	MaxDepth:    number?,   -- maximum subdivision depth   (default 8)
}

--- Diagnostic snapshot from Grove:GetStats().
export type GroveStats = {
	TotalNodes:   number,
	TotalObjects: number,
	PooledNodes:  number,
	MaxDepth:     number,
}

-- Node is intentionally not exported; callers only hold OctreeObject handles.
type Node = {
	Center:    Vector3,
	HalfSize:  number,
	LooseHalf: number,    -- HalfSize × LooseFactor; the actual query/storage region
	Objects:   { any },   -- { OctreeObject }; typed `any` to avoid circular ref
	Count:     number,
	Children:  { any }?,  -- { Node }; nil until subdivided
	Parent:    any?,      -- Node?
	Depth:     number,
}

-- ─── Private geometry helpers ─────────────────────────────────────────────────

-- Map a position to its octant index (1–8) relative to a node centre.
-- Bit 0 = X≥center, bit 1 = Y≥center, bit 2 = Z≥center.
local function octantOf(center: Vector3, pos: Vector3): number
	local x = if pos.X >= center.X then 1 else 0
	local y = if pos.Y >= center.Y then 2 else 0
	local z = if pos.Z >= center.Z then 4 else 0
	return x + y + z + 1
end

-- Tight containment test: does a bounding sphere (pos, radius) fit entirely
-- within the axis-aligned cube defined by (center, halfSize)?
-- "Tight" = exact node boundary; used when deciding which child to descend into.
local function fitsInTight(center: Vector3, half: number, pos: Vector3, radius: number): boolean
	local bound = half - radius
	return bound >= 0
		and math.abs(pos.X - center.X) <= bound
		and math.abs(pos.Y - center.Y) <= bound
		and math.abs(pos.Z - center.Z) <= bound
end

-- Loose containment test: does a sphere fit within (center, looseHalf)?
-- Used by Update to check whether a moved object still belongs in its node
-- without requiring a full remove + reinsert.
local function fitsInLoose(center: Vector3, looseHalf: number, pos: Vector3, radius: number): boolean
	local bound = looseHalf - radius
	return bound >= 0
		and math.abs(pos.X - center.X) <= bound
		and math.abs(pos.Y - center.Y) <= bound
		and math.abs(pos.Z - center.Z) <= bound
end

-- Sphere vs loose-AABB overlap test.
-- Computes the squared distance from sCenter to the nearest point on the box,
-- then compares against sRadius².  Used to prune nodes during traversal.
local function sphereIntersectsBox(sCenter: Vector3, sRadius: number, boxCenter: Vector3, boxHalf: number): boolean
	local dx = math.max(0, math.abs(sCenter.X - boxCenter.X) - boxHalf)
	local dy = math.max(0, math.abs(sCenter.Y - boxCenter.Y) - boxHalf)
	local dz = math.max(0, math.abs(sCenter.Z - boxCenter.Z) - boxHalf)
	return dx * dx + dy * dy + dz * dz <= sRadius * sRadius
end

-- AABB vs loose-AABB overlap test (separating-axis theorem, 3 axes).
-- Used to prune nodes during QueryBox traversal.
local function aabbIntersectsBox(qMin: Vector3, qMax: Vector3, boxCenter: Vector3, boxHalf: number): boolean
	return qMin.X <= boxCenter.X + boxHalf and qMax.X >= boxCenter.X - boxHalf
		and qMin.Y <= boxCenter.Y + boxHalf and qMax.Y >= boxCenter.Y - boxHalf
		and qMin.Z <= boxCenter.Z + boxHalf and qMax.Z >= boxCenter.Z - boxHalf
end

-- Minimum squared distance from a point to the surface of a loose-AABB.
-- Returns 0 when the point is inside the box.
-- Used by Nearest to prune nodes that cannot improve the current best distance.
local function pointToBoxSq(pos: Vector3, boxCenter: Vector3, boxHalf: number): number
	local dx = math.max(0, math.abs(pos.X - boxCenter.X) - boxHalf)
	local dy = math.max(0, math.abs(pos.Y - boxCenter.Y) - boxHalf)
	local dz = math.max(0, math.abs(pos.Z - boxCenter.Z) - boxHalf)
	return dx * dx + dy * dy + dz * dz
end

-- ─── Private pool helpers ─────────────────────────────────────────────────────

-- Acquire a node from the pool (or allocate fresh) and initialise its fields.
-- Centralising initialisation here keeps acquireNode and subdivide in sync.
local function acquireNode(self, center: Vector3, halfSize: number, parent: Node?, depth: number): Node
	local node: Node
	if self._poolTop > 0 then
		node                     = self._pool[self._poolTop]
		self._pool[self._poolTop] = nil
		self._poolTop            -= 1
	else
		-- First-time allocation; Objects array is reused on subsequent acquires.
		node = { Objects = table.create(self._maxCapacity) } :: any
	end

	node.Center    = center
	node.HalfSize  = halfSize
	node.LooseHalf = halfSize * self._looseFactor
	node.Count     = 0
	node.Children  = nil
	node.Parent    = parent
	node.Depth     = depth

	self._nodeCount += 1
	return node
end

-- Return a node to the pool.  Objects array is cleared inline to release object
-- references promptly and keep the pool from holding stale data.
local function releaseNode(self, node: Node)
	local objs = node.Objects
	for i = node.Count, 1, -1 do
		objs[i] = nil
	end
	node.Count    = 0
	node.Children = nil
	node.Parent   = nil

	self._poolTop            += 1
	self._pool[self._poolTop] = node
	self._nodeCount           -= 1
end

-- ─── Private tree operations ──────────────────────────────────────────────────

-- Subdivide a leaf node into 8 children and push its objects downward
-- wherever they fit (tight containment).  Objects that straddle child
-- boundaries remain in the parent (Option-A occupancy).
local function subdivide(self, node: Node)
	local childHalf = node.HalfSize * 0.5
	local cx        = node.Center
	local children  = table.create(8)

	for i = 1, 8 do
		local off = CHILD_OFFSETS[i]
		children[i] = acquireNode(
			self,
			Vector3.new(cx.X + off.X * childHalf, cx.Y + off.Y * childHalf, cx.Z + off.Z * childHalf),
			childHalf,
			node,
			node.Depth + 1
		)
	end
	node.Children = children

	-- Re-distribute existing objects.  Clear each slot first so the kept-count
	-- write cannot alias a slot we haven't processed yet.
	local objs  = node.Objects
	local count = node.Count
	local kept  = 0

	for i = 1, count do
		local obj   = objs[i]
		objs[i]     = nil   -- clear before potential kept-slot write below

		local child = children[octantOf(cx, obj.Position)]
		if fitsInTight(child.Center, child.HalfSize, obj.Position, obj.Radius) then
			-- Push down into the matching child
			local cc        = child.Count + 1
			child.Count     = cc
			child.Objects[cc] = obj
			obj._node       = child
			obj._index      = cc
		else
			-- Straddles child bounds; keep at this level
			kept           += 1
			objs[kept]      = obj
			obj._index      = kept
		end
	end
	node.Count = kept
end

-- Attempt to collapse an internal node whose children have all become empty
-- leaves.  Only triggered by Remove, propagated up the parent chain.
-- Conservative: does not recursively collapse ancestors in a single pass;
-- collapseChain handles the walk.
local function tryCollapse(self, node: Node)
	local children = node.Children
	if not children then return end

	for i = 1, 8 do
		local child = children[i]
		if child.Children or child.Count > 0 then return end
	end

	for i = 1, 8 do
		releaseNode(self, children[i])
	end
	node.Children = nil
end

-- Walk the parent chain from `leaf` toward the root, calling tryCollapse at
-- each level.  Stops at the root (Parent == nil).
local function collapseChain(self, leaf: Node)
	local current = leaf.Parent
	while current do
		tryCollapse(self, current)
		current = current.Parent
	end
end

-- Iterative descent: place obj into `startNode` or one of its descendants.
-- Descends as deep as the object's tight bounds allow, then stores it there.
-- Triggers subdivision when a node exceeds MaxCapacity and depth allows.
local function insertDown(self, startNode: Node, obj: OctreeObject)
	local current: Node = startNode

	while true do
		local children = current.Children
		if children then
			-- Attempt descent into the natural child octant
			local child = children[octantOf(current.Center, obj.Position)]
			if fitsInTight(child.Center, child.HalfSize, obj.Position, obj.Radius) then
				current = child
				continue
			end
			-- Object spans child boundaries; store at this level
		end

		-- Store in current node
		local slot             = current.Count + 1
		current.Objects[slot]  = obj
		current.Count          = slot
		obj._node              = current
		obj._index             = slot

		-- Subdivide if overcrowded and depth budget remains
		if slot > self._maxCapacity and current.Depth < self._maxDepth and not current.Children then
			subdivide(self, current)
		end
		break
	end
end

-- ─── Public API ───────────────────────────────────────────────────────────────

--- Construct a new Octree.
-- The root node's tight bounds = [center ± halfSize].
-- Its loose bounds = [center ± halfSize × LooseFactor].
-- @param center   Vector3      World-space centre of the root volume
-- @param halfSize number       Half-extent of the root cube (world units)
-- @param config   GroveConfig? Optional per-instance tuning
-- @return         Grove
function Grove.new(center: Vector3, halfSize: number, config: GroveConfig?): any
	local cfg = config or {}
	local self = setmetatable({}, Grove)

	self._looseFactor = cfg.LooseFactor or DEFAULT_LOOSE
	self._maxCapacity = cfg.MaxCapacity or DEFAULT_CAPACITY
	self._maxDepth    = cfg.MaxDepth    or DEFAULT_DEPTH

	-- Node pool
	self._pool      = {}
	self._poolTop   = 0
	self._nodeCount = 0

	-- Object tracking
	self._objectCount = 0
	self._nextId      = 1

	-- Shared traversal stack; reused every query to eliminate per-call allocs.
	-- Safe because Luau is single-threaded (no concurrent queries).
	self._stack = table.create(64)

	self._root = acquireNode(self, center, halfSize, nil, 0)
	return self
end

--- Insert a new object into the octree.
-- @param position  Vector3   World-space position of the object
-- @param radius    number?   Bounding-sphere radius; 0 or nil = point object
-- @param userData  any       Arbitrary caller payload stored on the object
-- @return          OctreeObject   Handle required for Remove / Update
function Grove:Insert(position: Vector3, radius: number?, userData: any): OctreeObject
	local obj: OctreeObject = {
		Id       = self._nextId,
		Position = position,
		Radius   = radius or 0,
		UserData = userData,
		_node    = nil,
		_index   = 0,
	}
	self._nextId      += 1
	self._objectCount += 1
	insertDown(self, self._root, obj)
	return obj
end

--- Remove an object from the octree.
-- O(1) via the back-reference stored on obj.  Triggers conservative collapse.
-- @param obj  OctreeObject   Handle returned by Insert
function Grove:Remove(obj: OctreeObject)
	local node = obj._node
	if not node then return end

	-- Swap-remove: fill the vacated slot with the last object, fix its index.
	local idx   = obj._index
	local count = node.Count
	local objs  = node.Objects

	if idx ~= count then
		local last  = objs[count]
		objs[idx]   = last
		last._index = idx
	end
	objs[count] = nil
	node.Count  = count - 1

	obj._node  = nil
	obj._index = 0
	self._objectCount -= 1

	collapseChain(self, node)
end

--- Move an object to a new position.
-- Fast path: when the object still fits within its current node's loose bounds,
-- only the position field is updated — no structural change occurs.
-- Slow path: remove + reinsert from the root.
-- @param obj          OctreeObject
-- @param newPosition  Vector3
function Grove:Update(obj: OctreeObject, newPosition: Vector3)
	obj.Position   = newPosition
	local node: Node = obj._node
	if not node then return end

	if fitsInLoose(node.Center, node.LooseHalf, newPosition, obj.Radius) then
		return  -- Still belongs here; no tree surgery needed
	end

	-- Detach from current node without triggering collapse (reinsert is immediate)
	local idx   = obj._index
	local count = node.Count
	local objs  = node.Objects

	if idx ~= count then
		local last  = objs[count]
		objs[idx]   = last
		last._index = idx
	end
	objs[count] = nil
	node.Count  = count - 1
	obj._node   = nil

	insertDown(self, self._root, obj)
end

--- Collect all objects whose bounding spheres overlap a query sphere.
-- Results are written into `results` when provided, otherwise a new table
-- is allocated.  Passing a pre-allocated buffer eliminates per-call allocs.
-- @param position  Vector3
-- @param radius    number
-- @param results   { OctreeObject }?   Optional reuse buffer
-- @return          { OctreeObject }
function Grove:QueryRadius(
	position: Vector3,
	radius: number,
	results: { OctreeObject }?
): { OctreeObject }

	local out   = results or {}
	local found = 0
	local stack = self._stack
	local top   = 1
	stack[1]    = self._root

	while top > 0 do
		local node: Node = stack[top]
		stack[top]       = nil
		top             -= 1

		-- Node-level rejection: sphere vs loose AABB
		if not sphereIntersectsBox(position, radius, node.Center, node.LooseHalf) then
			continue
		end

		-- Object-level test: sphere vs sphere
		local objs = node.Objects
		for i = 1, node.Count do
			local obj     = objs[i]
			local dx      = obj.Position.X - position.X
			local dy      = obj.Position.Y - position.Y
			local dz      = obj.Position.Z - position.Z
			local combined = obj.Radius + radius
			if dx * dx + dy * dy + dz * dz <= combined * combined then
				found      += 1
				out[found]  = obj
			end
		end

		-- Push children for next iterations
		local children = node.Children
		if children then
			for i = 1, 8 do
				top       += 1
				stack[top] = children[i]
			end
		end
	end

	-- Trim stale entries when reusing a buffer that previously held more results
	for i = found + 1, #out do
		out[i] = nil
	end
	return out
end

--- Collect all objects whose bounding spheres overlap an axis-aligned box.
-- The box is defined by its minimum and maximum corners.
-- @param boxMin  Vector3
-- @param boxMax  Vector3
-- @param results { OctreeObject }?
-- @return        { OctreeObject }
function Grove:QueryBox(
	boxMin: Vector3,
	boxMax: Vector3,
	results: { OctreeObject }?
): { OctreeObject }

	local out   = results or {}
	local found = 0
	local stack = self._stack
	local top   = 1
	stack[1]    = self._root

	while top > 0 do
		local node: Node = stack[top]
		stack[top]       = nil
		top             -= 1

		if not aabbIntersectsBox(boxMin, boxMax, node.Center, node.LooseHalf) then
			continue
		end

		-- Object-level test: sphere vs AABB
		local objs = node.Objects
		for i = 1, node.Count do
			local obj = objs[i]
			local p   = obj.Position
			local r   = obj.Radius
			if p.X + r >= boxMin.X and p.X - r <= boxMax.X
				and p.Y + r >= boxMin.Y and p.Y - r <= boxMax.Y
				and p.Z + r >= boxMin.Z and p.Z - r <= boxMax.Z
			then
				found      += 1
				out[found]  = obj
			end
		end

		local children = node.Children
		if children then
			for i = 1, 8 do
				top       += 1
				stack[top] = children[i]
			end
		end
	end

	for i = found + 1, #out do
		out[i] = nil
	end
	return out
end

--- Find the k nearest objects to a position within an optional radius cap.
-- Uses distance-to-AABB pruning so entire subtrees are rejected early.
-- Distance is measured to the object's bounding-sphere surface (center dist − radius).
-- Results are returned sorted nearest-first.
-- @param position   Vector3
-- @param k          number?   Max results to return (default 1)
-- @param maxRadius  number?   Hard search cutoff in world units (default math.huge)
-- @return           { OctreeObject }   Sorted nearest-first; may have fewer than k entries
function Grove:Nearest(position: Vector3, k: number?, maxRadius: number?): { OctreeObject }
	local kk     = k or 1
	local cutSq  = (maxRadius or INF) ^ 2

	-- Sorted result heap: { [1]=distSq, [2]=OctreeObject }
	-- Kept sorted ascending by distSq (insertion-sort; k is small in practice).
	local heap:     { { any } } = table.create(kk + 1)
	local heapSize: number      = 0

	local stack = self._stack
	local top   = 1
	stack[1]    = self._root

	while top > 0 do
		local node: Node = stack[top]
		stack[top]       = nil
		top             -= 1

		-- Prune: the closest possible point in this node is farther than cutoff
		if pointToBoxSq(position, node.Center, node.LooseHalf) > cutSq then
			continue
		end

		-- Score each object by surface distance squared
		local objs = node.Objects
		for i = 1, node.Count do
			local obj       = objs[i]
			local dx        = obj.Position.X - position.X
			local dy        = obj.Position.Y - position.Y
			local dz        = obj.Position.Z - position.Z
			local centerD   = math.sqrt(dx * dx + dy * dy + dz * dz)
			local surfaceD  = math.max(0, centerD - obj.Radius)
			local dSq       = surfaceD * surfaceD

			if dSq > cutSq then continue end

			-- Sorted insertion (O(k); acceptable for typical k ≤ 20)
			heapSize        += 1
			heap[heapSize]   = { dSq, obj }

			local j = heapSize
			while j > 1 and (heap[j][1] :: number) < (heap[j - 1][1] :: number) do
				heap[j], heap[j - 1] = heap[j - 1], heap[j]
				j -= 1
			end

			-- Evict worst and tighten cutoff once the heap is full
			if heapSize > kk then
				heap[heapSize] = nil
				heapSize       = kk
				cutSq          = heap[kk][1] :: number
			end
		end

		local children = node.Children
		if children then
			for i = 1, 8 do
				top       += 1
				stack[top] = children[i]
			end
		end
	end

	local out = table.create(heapSize)
	for i = 1, heapSize do
		out[i] = heap[i][2] :: OctreeObject
	end
	return out
end

--- Remove all objects and reset the octree.
-- All nodes except the root are returned to the pool; the root is reinitialised.
-- Optionally repositions or resizes the root volume for the new session.
-- @param newCenter    Vector3?   New root centre  (default: unchanged)
-- @param newHalfSize  number?    New root halfSize (default: unchanged)
function Grove:Clear(newCenter: Vector3?, newHalfSize: number?)
	-- Iterative teardown: release every node except root back to the pool
	local stack = self._stack
	local top   = 1
	stack[1]    = self._root

	while top > 0 do
		local node: Node = stack[top]
		stack[top]       = nil
		top             -= 1

		local children = node.Children
		if children then
			for i = 1, 8 do
				top       += 1
				stack[top] = children[i]
			end
		end

		if node ~= self._root then
			releaseNode(self, node)
		end
	end

	-- Reset root in-place (avoids releasing and re-acquiring it)
	local root  = self._root
	local objs  = root.Objects
	for i = root.Count, 1, -1 do
		objs[i] = nil
	end
	root.Count    = 0
	root.Children = nil

	if newCenter then
		root.Center = newCenter
	end
	if newHalfSize then
		root.HalfSize  = newHalfSize
		root.LooseHalf = newHalfSize * self._looseFactor
	end

	self._objectCount = 0
	self._nextId      = 1
end

--- Return the number of objects currently in the octree.
-- O(1); reads a cached counter.
-- @return number
function Grove:Size(): number
	return self._objectCount
end

--- Return diagnostic statistics about the current tree state.
-- Performs a full traversal; intended for debugging and monitoring only.
-- Do not call every frame in production.
-- @return GroveStats
function Grove:GetStats(): GroveStats
	local nodeCount = 0
	local maxDepth  = 0

	local stack = self._stack
	local top   = 1
	stack[1]    = self._root

	while top > 0 do
		local node: Node = stack[top]
		stack[top]       = nil
		top             -= 1

		nodeCount += 1
		if node.Depth > maxDepth then
			maxDepth = node.Depth
		end

		local children = node.Children
		if children then
			for i = 1, 8 do
				top       += 1
				stack[top] = children[i]
			end
		end
	end

	return {
		TotalNodes   = nodeCount,
		TotalObjects = self._objectCount,
		PooledNodes  = self._poolTop,
		MaxDepth     = maxDepth,
	}
end

return Grove