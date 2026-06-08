-- MIT License
--
-- Copyright (c) 2026 Ve Development

--[=[
	@class Grove

	A production-grade loose octree for Roblox Luau, operating in full 3D space.

	Grove stores objects inside a recursive grid of cubic nodes. Each node has
	a tight boundary for subdivision decisions and a loose boundary (LooseFactor x)
	for storage and query pruning. The loose bounds allow moving objects to shift
	without triggering structural updates, keeping GC pressure near zero in
	steady state.

	Accepts `Vector3` for all position inputs.

	```lua
	local Grove = require(ReplicatedStorage.Grove)

	local tree = Grove.new(Vector3.new(0, 0, 0), 512)

	local obj = tree:Insert(Vector3.new(10, 5, 20), 5, "payload")

	local results = tree:QueryRadius(Vector3.new(0, 0, 0), 50)
	for _, o in results do
	    print(o.UserData)
	end

	tree:Update(obj, Vector3.new(15, 5, 25))
	tree:Remove(obj)
	```
]=]
local Grove = {}

--[=[
	@function new
	@within Grove

	Creates a new octree. The root node covers a cube of `halfSize * 2` on
	each side, centered at `center`.

	```lua
	local tree = Grove.new(Vector3.new(0, 0, 0), 512)

	-- With config
	local tree = Grove.new(Vector3.new(0, 0, 0), 1024, {
	    LooseFactor = 1.5,
	    MaxCapacity = 16,
	    MaxDepth    = 8,
	})
	```

	@param center Vector3 -- World-space center of the root volume.
	@param halfSize number -- Half-extent of the root cube in world units.
	@param config GroveConfig? -- Optional tuning parameters.
	@return Grove
]=]
function Grove.new(center, halfSize, config) end

--[=[
	@method Insert
	@within Grove

	Inserts an object into the octree and returns a handle. The handle is
	required for `Remove` and `Update`. Do not discard it.

	```lua
	local obj = tree:Insert(Vector3.new(100, 5, 200), 5, workspace.Part)

	-- Point object (radius 0)
	local pt = tree:Insert(Vector3.new(50, 0, 75), nil, "marker")
	```

	@param position Vector3 -- World-space position of the object.
	@param radius number? -- Bounding-sphere radius. Defaults to 0 (point).
	@param userData any -- Arbitrary caller payload stored on the object.
	@return OctreeObject -- Handle required for Remove and Update.
]=]
function Grove:Insert(position, radius, userData) end

--[=[
	@method Remove
	@within Grove

	Removes an object from the octree in O(1) via its back-reference. Triggers
	a conservative collapse pass up the parent chain to recycle empty nodes.

	Calling `Remove` on an already-removed object is a no-op.

	```lua
	tree:Remove(obj)
	```

	@param obj OctreeObject -- Handle returned by Insert.
]=]
function Grove:Remove(obj) end

--[=[
	@method Update
	@within Grove

	Moves an object to a new position.

	**Fast path:** when the new position still fits within the current node's
	loose bounds, only `obj.Position` is updated. No structural change occurs.

	**Slow path:** when the object leaves its node's loose bounds, it is detached
	and reinserted from the root.

	```lua
	RunService.Heartbeat:Connect(function()
	    tree:Update(obj, character.PrimaryPart.Position)
	end)
	```

	@param obj OctreeObject
	@param newPosition Vector3
]=]
function Grove:Update(obj, newPosition) end

--[=[
	@method QueryRadius
	@within Grove

	Returns all objects whose bounding spheres overlap a query sphere.

	An object at position `P` with radius `r` overlaps a query sphere at `Q`
	with radius `R` when `distance(P, Q) <= r + R`.

	Pass a pre-allocated table as `results` to avoid per-call allocation.

	```lua
	local hits = tree:QueryRadius(Vector3.new(0, 0, 0), 50)

	-- Reuse buffer
	local buffer = {}
	tree:QueryRadius(position, 50, buffer)
	```

	@param position Vector3 -- Query sphere center.
	@param radius number -- Query sphere radius in world units.
	@param results { OctreeObject }? -- Optional reuse buffer.
	@return { OctreeObject }
]=]
function Grove:QueryRadius(position, radius, results) end

--[=[
	@method QueryBox
	@within Grove

	Returns all objects whose bounding spheres overlap an axis-aligned box.

	The box is defined by its minimum and maximum corners.

	```lua
	local hits = tree:QueryBox(
	    Vector3.new(-50, -50, -50),
	    Vector3.new( 50,  50,  50)
	)
	```

	@param boxMin Vector3 -- Minimum corner of the box.
	@param boxMax Vector3 -- Maximum corner of the box.
	@param results { OctreeObject }? -- Optional reuse buffer.
	@return { OctreeObject }
]=]
function Grove:QueryBox(boxMin, boxMax, results) end

--[=[
	@method Nearest
	@within Grove

	Returns up to `k` nearest objects to `position`, sorted nearest-first.

	Distance is measured to the bounding-sphere surface:
	`max(0, centerDistance - objectRadius)`. An object whose sphere contains the
	query point has distance 0.

	The result may have fewer than `k` entries if there are not enough objects
	within `maxRadius`.

	```lua
	-- Nearest 1 object (default)
	local results = tree:Nearest(position)

	-- Nearest 5 within 100 studs
	local results = tree:Nearest(position, 5, 100)
	```

	@param position Vector3 -- Query position.
	@param k number? -- Maximum results to return. Defaults to 1.
	@param maxRadius number? -- Hard distance cutoff in world units. Defaults to math.huge.
	@return { OctreeObject } -- Sorted nearest-first.
]=]
function Grove:Nearest(position, k, maxRadius) end

--[=[
	@method Clear
	@within Grove

	Removes all objects and resets the tree. All non-root nodes are returned to
	the internal pool. The root is reset in place.

	Optionally repositions or resizes the root for the new session.

	```lua
	tree:Clear()

	-- Reposition and resize
	tree:Clear(Vector3.new(0, 0, 0), 2048)
	```

	@param newCenter Vector3? -- New root center. Unchanged if omitted.
	@param newHalfSize number? -- New root half-extent. Unchanged if omitted.
]=]
function Grove:Clear(newCenter, newHalfSize) end

--[=[
	@method Size
	@within Grove

	Returns the number of objects currently in the octree. O(1).

	```lua
	print(tree:Size())
	```

	@return number
]=]
function Grove:Size() end

--[=[
	@method GetStats
	@within Grove

	Returns a diagnostic snapshot of the current tree state. Performs a full
	iterative traversal. Do not call every frame in production.

	```lua
	local stats = tree:GetStats()
	print(stats.TotalNodes, stats.TotalObjects, stats.PooledNodes, stats.MaxDepth)
	```

	@return GroveStats
]=]
function Grove:GetStats() end

return Grove
