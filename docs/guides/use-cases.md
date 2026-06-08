---
sidebar_position: 1
---

# Use Cases

Practical patterns for common Grove scenarios.

---

## Basic Setup

Create a tree covering your map and insert a few objects.

```lua
local Grove = require(ReplicatedStorage.Grove)

local tree = Grove.new(Vector3.new(0, 0, 0), 1024)

local objA = tree:Insert(Vector3.new(100, 5, 200), 5, "Player A")
local objB = tree:Insert(Vector3.new(150, 0, 220), 3, workspace.PartB)

print(tree:Size())  --> 2
```

---

## Querying Nearby Players

Find all players within range of a position every frame.

```lua
local buffer = {}

RunService.Heartbeat:Connect(function()
    tree:QueryRadius(npcPosition, 50, buffer)
    for _, obj in buffer do
        local player = obj.UserData
        -- react to nearby player
    end
end)
```

Passing `buffer` avoids allocating a new table every heartbeat.

---

## Moving Objects

Update object positions as characters move.

```lua
RunService.Heartbeat:Connect(function()
    for _, player in Players:GetPlayers() do
        local handle = playerHandles[player]
        if handle and player.Character then
            local root = player.Character:FindFirstChild("HumanoidRootPart")
            if root then
                tree:Update(handle, root.Position)
            end
        end
    end
end)
```

The fast path fires when the object stays within its node's loose bounds, so this is cheap for smoothly moving characters.

---

## Removing Objects on Cleanup

Remove handles when players leave or entities are destroyed.

```lua
Players.PlayerRemoving:Connect(function(player)
    local handle = playerHandles[player]
    if handle then
        tree:Remove(handle)
        playerHandles[player] = nil
    end
end)
```

---

## Proximity-Based Interactions

Show an interaction prompt when a player enters range.

```lua
local INTERACT_RADIUS = 8

RunService.Heartbeat:Connect(function()
    local results = tree:QueryRadius(interactable.Position, INTERACT_RADIUS)
    for _, obj in results do
        showPrompt(obj.UserData)
    end
end)
```

---

## Area-of-Effect Damage

Apply damage to all objects inside a blast radius.

```lua
local function applyExplosion(center, radius, damage)
    local hits = tree:QueryRadius(center, radius)
    for _, obj in hits do
        local character = obj.UserData
        local humanoid = character:FindFirstChild("Humanoid")
        if humanoid then
            humanoid:TakeDamage(damage)
        end
    end
end

applyExplosion(explosionPosition, 20, 50)
```

---

## Zone Detection with QueryBox

Check whether objects are inside a 3D rectangular zone.

```lua
local zoneMin = Vector3.new(-50, 0, -50)
local zoneMax = Vector3.new( 50, 20,  50)

local function getObjectsInZone()
    return tree:QueryBox(zoneMin, zoneMax)
end
```

---

## Finding the Nearest Enemy

Locate the closest enemy to a target position.

```lua
local results = tree:Nearest(targetPosition, 1)
if results[1] then
    local nearest = results[1]
    print("Nearest enemy:", nearest.UserData, "at", nearest.Position)
end
```

---

## Finding k Nearest with a Range Cap

Return the 5 nearest objects within 100 studs.

```lua
local results = tree:Nearest(origin, 5, 100)
for i, obj in results do
    print(i, obj.UserData)
end
```

Results are sorted nearest-first. If fewer than 5 objects exist within 100 studs, the table has fewer entries.

---

## Vertical Slicing with QueryBox

Query only objects within a specific height band, such as the same floor of a building.

```lua
local floorMin = Vector3.new(-200, 10, -200)
local floorMax = Vector3.new( 200, 14,  200)

local objectsOnFloor = tree:QueryBox(floorMin, floorMax)
```

---

## Radar Display

Build a radar by querying a large radius and projecting positions.

```lua
local RADAR_RANGE = 200

RunService.Heartbeat:Connect(function()
    local blips = tree:QueryRadius(localPlayer.Position, RADAR_RANGE)
    updateRadarUI(blips)
end)
```

---

## Clearing Between Rounds

Wipe all objects at round end and reset the root size if needed.

```lua
local function onRoundEnd()
    tree:Clear(Vector3.new(0, 0, 0), 1024)
    playerHandles = {}
end
```

---

## Reusing Query Buffers Across Systems

Share a single buffer between multiple query sites to minimize allocation.

```lua
local sharedBuffer = {}

local function getEnemiesNear(pos, radius)
    return tree:QueryRadius(pos, radius, sharedBuffer)
end

local function getAlliesNear(pos, radius)
    return tree:QueryRadius(pos, radius, sharedBuffer)
end
```

Both calls write into the same table and trim it to the correct length. Do not hold references to `sharedBuffer` across frames if another system overwrites it.

---

## Diagnostics in Studio

Log tree health during development.

```lua
if RunService:IsStudio() then
    task.spawn(function()
        while true do
            task.wait(5)
            local s = tree:GetStats()
            print(string.format(
                "Grove | nodes=%d objects=%d pooled=%d depth=%d",
                s.TotalNodes, s.TotalObjects, s.PooledNodes, s.MaxDepth
            ))
        end
    end)
end
```
