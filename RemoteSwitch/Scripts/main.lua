--[[
    RemoteSwitch for The Last Caretaker
    Adds "Remote switch" to the build menu from level 3: the boat's main power switch. Aim its blueprint at
    an electric junction box and press E to pair the box (again to unpair); pair as many as you like.
    Flipping the built switch turns its paired boxes off or on, each with its own button, so the game
    handles the power exactly as when the player presses it. Sawing the switch apart removes its
    pairings.

    It goes on the boat or at a location, never loose in the world, and it only ever switches
    boxes at that same place - everything under the boat counts as the boat, so a switch and its
    boxes there always resolve to the same one. It needs at least one pairing. The junction box it is under the
    hood would refuse "Blocked output" because of its sockets; the switch hides those, so that
    one reason is accepted and every other refusal of the game stays. In Caretakers Multiplayer
    both players see and flip every switch.

    The built switch is an ordinary junction box to the game (the save keeps it as one); the mod
    knows it by its save id in switches.txt and dresses it as the main switch every session.
]]

local VERSION = "1.2.0"
local UNLOCK_LEVEL = 3
local GAMEPLAY_LIB = "/Script/Voyage.Default__VoyageGameplayBlueprintFunctionLibrary"
local AIM_RANGE = 600       -- cm from the camera
local AIM_COS = math.cos(math.rad(20))
local MATCH_RANGE = 60      -- cm between where a remote switch was placed and the box that was built there
local SWITCHES_FILE = "ue4ss/Mods/RemoteSwitch/switches.txt"
local TITLE = "Remote switch"
local DESCRIPTION = "A switch for the junction boxes you pair with it, on the boat or at a location. It only switches boxes where it stands. Aim the blueprint at a box and press E to pair it."

local SOURCE_ITEM = "/Game/Data/Assets/Cable/DA_Cable_Extender_Electricity.DA_Cable_Extender_Electricity"
local SOURCE_NAME = "DA_Cable_Extender_Electricity"
local ITEM_NAME = "DA_RemoteSwitch"
local CLONE_ITEM = "/Game/Data/Assets/Cable/DA_Cable_Extender_Electricity." .. ITEM_NAME
local ICON_ITEM = "DA_Module_Signal_Switch"
local EXTENDER_CLASS = "BP_Cable_Extender_Socket_Electric_C"
local MAIN_SWITCH = "/Game/Data/Switches/DA_BoatMainSwitch.DA_BoatMainSwitch"
local PLACEMENT = "/Game/Blueprints/Fabrication/BP_FabricationPlacementComponent.BP_FabricationPlacementComponent_C"
local MESSAGE_CLASS = "/Game/UI/Game/Message/BP_ResourceMessage.BP_ResourceMessage_C"
local PERSIST_CLASS = "/Script/Voyage.VoyagePersistentActorComponent"
local CAC_CLASS = "/Script/Engine.ChildActorComponent"
local SCENE_CLASS = "/Script/Engine.SceneComponent"
local MESH_CLASS = "/Script/Engine.StaticMeshComponent"
local KML = "/Script/Engine.Default__KismetMathLibrary"
local UTILS = "/Script/Voyage.Default__VoyageGameUtils"

-- The box's button turned so that the main switch's plate lies on the surface the box stands on.
local SWITCH_ROT = { Pitch = -90, pitch = -90, Yaw = 0, yaw = 0, Roll = 0, roll = 0 }
local LEVER_ON_ROT = { Pitch = 0, pitch = 0, Yaw = 0, yaw = 0, Roll = 90, roll = 90 }
local ONE = { X = 1, Y = 1, Z = 1 }
local ZERO = { X = 0, Y = 0, Z = 0 }

local function log(fmt, ...) print("[RemoteSwitch] " .. string.format(fmt, ...) .. "\n") end

---------------------------------------------------------------- saved switches

-- Built remote switches: save id of the switch's box -> list of paired box save ids.
local switches = {}

-- Co-op role from Caretakers Multiplayer: "host", "guest" or "" (none). The host owns the
-- switches; the guest's switches.txt is left alone and its map comes from the host.
local role = ""

local function load()
    switches = {}
    local f = io.open(SWITCHES_FILE, "r")
    if not f then return end
    for line in f:lines() do
        local ids = {}
        for id in line:gmatch("%-?%d+") do ids[#ids + 1] = id end
        if #ids > 0 then switches[table.remove(ids, 1)] = ids end
    end
    f:close()
end

local function save()
    if role == "guest" then return end
    local f = io.open(SWITCHES_FILE, "w")
    if not f then log("cannot write %s", SWITCHES_FILE) return end
    for id, paired in pairs(switches) do f:write(id, " ", table.concat(paired, " "), "\n") end
    f:close()
end

---------------------------------------------------------------- helpers

local function localPC()
    local pc = FindFirstOf("VoyagePlayerController")
    if pc and pc:IsValid() then return pc end
end

local function say(text)
    pcall(function()
        StaticFindObject(UTILS):SendMessage("remoteswitch", localPC(), StaticFindObject(MESSAGE_CLASS),
            FText(TITLE), FText(text), FText(""), false, 0)
    end)
    log("%s", text)
end

local function className(o) return o:GetClass():GetFName():ToString() end

local function components(actor, cls)
    local out = {}
    for _, e in ipairs(actor:K2_GetComponentsByClass(StaticFindObject(cls)) or {}) do
        local c = e
        pcall(function() c = e:get() end)
        out[#out + 1] = c
    end
    return out
end

local function meshName(c)
    local n
    pcall(function() n = c.StaticMesh:GetFName():ToString() end)
    return n
end

local function idOf(actor)
    local pc = actor:GetComponentByClass(StaticFindObject(PERSIST_CLASS))
    if pc and pc:IsValid() then
        local id = pc.PersistentUniqueId
        if id and id ~= 0 then return tostring(id) end
    end
end

-- An actor without a parent gives an empty UObject that crashes on any call: always IsValid first.

-- An actor without a parent gives an empty UObject that crashes on any call: always IsValid first.
-- The place a part stands in: the outermost actor it hangs in that is the boat or a location.
--
-- The boat wins at any depth, and always the OUTERMOST one, never the nearest. One vessel is made
-- of several BP_Boat* actors (hull, deck, a lifeboat hanging in the davits), and a part on deck can
-- sit inside a BP_Location_* actor (a fabricator's place). Taking the nearest would give a switch on
-- the deck and a box in the hull two different places, and the boat case - which works today - would
-- stop switching. So everything anywhere under the boat resolves to the same outermost boat, and
-- the place of a boat switch and of its boxes is identical by construction.
-- Otherwise the outermost location. nil when the chain names neither: the open world.
local PLACE_DEPTH = 32    -- deeper than the walk ever needs, so the limit is never why two parts differ
local function hostAt(actor)
    if not (actor and actor:IsValid()) then return end
    local a, n, boat, loc = actor, 0, nil, nil
    while a and a:IsValid() and n <= PLACE_DEPTH do
        local c = className(a)
        if c:find("^BP_Boat") then boat = a
        elseif c:find("BP_Location_", 1, true) then loc = a end
        a, n = a:GetAttachParentActor(), n + 1
    end
    local place = boat or loc
    if place and place:IsValid() then return place end
end

local function childSwitch(actor)
    for _, c in ipairs(components(actor, CAC_CLASS)) do
        local sw = c.ChildActor
        if sw and sw:IsValid() and sw.IsOn then return sw, c end
    end
end

local function dist2(a, b) return (a.X - b.X) ^ 2 + (a.Y - b.Y) ^ 2 + (a.Z - b.Z) ^ 2 end

local function indexOf(list, id)
    for i, v in ipairs(list) do if v == id then return i end end
end

-- Every electric junction box in the world with a save id. Fetched fresh each time: a reference kept
-- to an actor that has since been destroyed stays IsValid for a while and crashes the game when used.
local function boxes()
    local out = {}
    for _, a in ipairs(FindAllOf(EXTENDER_CLASS) or {}) do
        pcall(function()
            if not a:IsValid() then return end
            local id = idOf(a)
            if id then out[#out + 1] = { actor = a, id = id } end
        end)
    end
    return out
end

local function mainSwitchAsset()
    local da = StaticFindObject(MAIN_SWITCH)
    if da and da:IsValid() then return da end
end

---------------------------------------------------------------- the build menu item

local cloneItem

local function isRemoteItem(item)
    return item and item:IsValid() and item:GetFName():ToString() == ITEM_NAME
end

-- The vault does not keep the clone through a save, so it is put back every session, from UNLOCK_LEVEL on.
local function ensureItem(pc)
    local vault = pc:GetInventoryComponent(2)
    if not (vault and vault:IsValid()) then return end
    if not (cloneItem and cloneItem:IsValid()) or vault:GetNumItems(cloneItem) < 1 then
        local level = StaticFindObject(GAMEPLAY_LIB):GetLevelFromController(pc)
        if level < UNLOCK_LEVEL then return end
    end
    local src = StaticFindObject(SOURCE_ITEM)
    if not (src and src:IsValid()) then src = LoadAsset(SOURCE_ITEM) end
    if not (src and src:IsValid()) then return end
    if not (cloneItem and cloneItem:IsValid()) then
        cloneItem = StaticFindObject(CLONE_ITEM)
        if not (cloneItem and cloneItem:IsValid()) then
            cloneItem = StaticConstructObject(src:GetClass(), src:GetOuter(), FName(ITEM_NAME), 0, 0, src, false, false, nil)
            if not (cloneItem and cloneItem:IsValid()) then return end
            cloneItem.Name = FText(TITLE)
            cloneItem.Description = FText(DESCRIPTION)
            pcall(function()
                for _, e in ipairs(vault:GetAllItems() or {}) do
                    local it = e
                    pcall(function() it = e:get() end)
                    if it:IsValid() and it:GetFName():ToString() == ICON_ITEM then cloneItem.Icon = it.Icon end
                end
            end)
        end
    end
    if vault:GetNumItems(cloneItem) < 1 then
        vault:AddItems({ [cloneItem] = 1 }, true, false, 0)
        log("remote switch added to the build menu")
    end
end

---------------------------------------------------------------- co-op (Caretakers Multiplayer)
-- CoopSync passes lines between the two games through files in its io folder (its mods.lua); a field
-- "#<save id>" arrives as the receiving game's id of the same object, or "#?". The guest's lever is a
-- junction box button that CoopSync already syncs, so the host sees it flip and turns the paired boxes,
-- whose buttons CoopSync syncs back. The guest only dresses the switches the host names.

local coopDir
do
    local cmd = ""
    pcall(function() cmd = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary"):GetCommandLine():ToString() end)
    coopDir = "ue4ss/Mods/CoopSync/io/" .. (cmd:match("%-coopRole=(%S+)") or cmd:match("%-coopIo=(%S+)") or "main") .. "/"
end

local function readRole()
    local f = io.open(coopDir .. "mods_role.txt", "r")
    if not f then return "" end
    local r = f:read("*l") or ""
    f:close()
    return r
end

local function send(...)
    local f = io.open(coopDir .. "mods_out.txt", "ab")
    if not f then return end
    f:write(table.concat({ "remoteswitch", ... }, "|"), "\n")
    f:close()
end

local inOffset
local function receive()
    local out = {}
    local f = io.open(coopDir .. "mods_in.txt", "rb")
    if not f then return out end
    local size = f:seek("end")
    if not inOffset then inOffset = size end
    if size < inOffset then inOffset = 0 end
    if size > inOffset then
        f:seek("set", inOffset)
        local data = f:read(size - inOffset) or ""
        local last = data:match(".*()\n")
        if last then
            inOffset = inOffset + last
            for line in data:sub(1, last):gmatch("([^\n]*)\n") do
                local fields = {}
                for part in (line .. "|"):gmatch("([^|]*)|") do fields[#fields + 1] = part end
                if fields[1] == "remoteswitch" then out[#out + 1] = fields end
            end
        end
    end
    f:close()
    return out
end

local function hashed(ids)
    local out = {}
    for _, id in ipairs(ids) do out[#out + 1] = "#" .. id end
    return out
end

local function sendAll()
    local ids = {}
    for id in pairs(switches) do ids[#ids + 1] = id end
    log("co-op: sending %d remote switches", #ids)
    send("all", table.unpack(hashed(ids)))
end

-- Switches the guest built, until the host names them: save id -> { ids = paired, t = when built }.
local guestBuilt = {}

---------------------------------------------------------------- built switches

local function convert(actor)
    local da = mainSwitchAsset()
    if not da then return end
    local sw, swc = childSwitch(actor)
    if not sw then return end
    if sw.SwitchDataAsset:GetFName():ToString() ~= "DA_BoatMainSwitch" then
        sw.SwitchDataAsset = da
        sw:UserConstructionScript()
        swc:K2_SetRelativeLocation(ZERO, false, {}, true)
        swc:K2_SetRelativeRotation(SWITCH_ROT, false, {}, true)
        for _, c in ipairs(components(actor, SCENE_CLASS)) do
            local m = meshName(c)
            if m == "cable_extender" or m == "SM_Socket_Electrical_Output" then c:SetVisibility(false, false) end
            -- The box's collision cube stands over the plate and catches E before the lever; its grab box stays for grab and saw.
            -- The socket views would offer "Connect" in the air.
            if m == "SM_Cable_Extender" or className(c) == "VoyageModuleSocketViewComponent" then c:SetCollisionEnabled(0) end
        end
        -- The button's own base stays after the construction script adds the main switch's.
        for _, c in ipairs(components(sw, MESH_CLASS)) do
            if meshName(c) == "SM_RoundButtonBase" then c:SetVisibility(false, false) end
        end
        log("remote switch ready: %s", actor:GetFName():ToString())
    end
    return sw
end

-- Switches placed but not yet found as built boxes: { ids = paired, before = box ids and bpBefore = blueprints that
-- already existed, bp = its blueprint, loc = where it stands, seen = when it was last seen }.
local building = {}

-- Remote switches found in this world: save id -> { sw = switch child, on = last state }.
local remotes = {}
local world

-- Puts the given boxes in the given state with their own buttons. A switch only reaches the
-- boxes at its own place (Bemno, 2026-12-07). The rule is checked here, on every flip, because
-- a pairing is only a box id and can come from anywhere: a switch taken to another place would
-- otherwise work there too.
local function setPower(paired, on, host)
    local total, skipped = 0, 0
    for _, b in ipairs(boxes()) do
        if indexOf(paired, b.id) then
            local bh = hostAt(b.actor)
            if host and (not bh or bh:GetFullName() ~= host) then
                skipped = skipped + 1
            else
                local btn = childSwitch(b.actor)
                if btn then
                    total = total + 1
                    if btn:IsOn() ~= on then pcall(function() btn:ToggleSwitch() end) end
                end
            end
        end
    end
    -- Every flip says which place the switch resolved to, with the actor's class name in it, so one
    -- test tells whether BP_Location_* is the right guess and whether both sides split (2026-12-07).
    log("power %s: place %s, %d boxes here, %d elsewhere", on and "on" or "off",
        host or "none (no place in the switch's chain)", total, skipped)
    say(string.format("Power %s (%d junction box%s)", on and "on" or "off", total, total == 1 and "" or "es"))
    if role == "host" then send("power", on and "1" or "0", tostring(total)) end
end

local function scanSwitches(pc)
    local key = pc:GetFullName() .. tostring(pc:GetAddress())
    if key ~= world then world, remotes, building = key, {}, {} end
    local found = {}
    local changed = false
    for _, b in ipairs(boxes()) do
        pcall(function()
            if not switches[b.id] then
                for i, q in ipairs(building) do
                    if q.loc and not q.before[b.id] and dist2(b.actor:K2_GetActorLocation(), q.loc) < MATCH_RANGE ^ 2 then
                        switches[b.id] = q.ids
                        table.remove(building, i)
                        changed = true
                        if role == "guest" then
                            guestBuilt[b.id] = { ids = q.ids, t = os.time() }
                            send("add", "#" .. b.id, table.unpack(hashed(q.ids)))
                        end
                        say(string.format("Remote switch built: %d junction box%s", #q.ids, #q.ids == 1 and "" or "es"))
                        break
                    end
                end
            end
            if not switches[b.id] then return end
            found[b.id] = true
            local sw = convert(b.actor)
            if not sw then return end
            local r = remotes[b.id]
            if r then r.sw, r.missing = sw, 0 else remotes[b.id] = { sw = sw, on = sw:IsOn(), missing = 0 } end
        end)
    end
    for i = #building, 1, -1 do
        local q = building[i]
        if q.seen and os.time() - q.seen > 10 then table.remove(building, i) end
    end
    -- A switch seen in this world that is gone for a few seconds while the world stays was sawn apart (or scrapped).
    for id, r in pairs(remotes) do
        if not found[id] then r.missing = r.missing + 1 end
        if r.missing >= 3 then
            remotes[id] = nil
            -- The guest's map follows the host, who sees the same switch go.
            if role ~= "guest" then
                switches[id] = nil
                changed = true
                say("Remote switch removed, its pairings are gone")
            end
        end
    end
    if changed then
        save()
        if role == "host" then sendAll() end
    end
end

local function watchSwitches()
    for id, r in pairs(remotes) do
        if r.missing == 0 then
            local on = r.sw:IsOn()
            if on ~= r.on then
                r.on = on
                if switches[id] and role ~= "guest" then
                    local h = hostAt(r.sw:GetOwner())
                    setPower(switches[id], on, h and h:GetFullName() or nil)
                end
            end
        end
    end
end

---------------------------------------------------------------- placement: pairing and building

-- Boxes paired with the switch being placed.
local pending = {}
local aimed
local nearest, nearestD      -- closest box in reach, for the failure text

local function isRemoteBox(id) return switches[id] ~= nil end

local function aimedBox()
    local pc = localPC()
    local cam = pc and pc.PlayerCameraManager
    if not (cam and cam:IsValid()) then return end
    local from = cam:GetCameraLocation()
    local fw = StaticFindObject(KML):GetForwardVector(cam:GetCameraRotation())
    local best, bestCos
    nearest, nearestD = nil, nil
    for _, b in ipairs(boxes()) do
        if not isRemoteBox(b.id) then
            local l = b.actor:K2_GetActorLocation()
            local d = { X = l.X - from.X, Y = l.Y - from.Y, Z = l.Z - from.Z }
            local len = math.sqrt(d.X ^ 2 + d.Y ^ 2 + d.Z ^ 2)
            if len < AIM_RANGE and (not nearestD or len < nearestD) then nearest, nearestD = b, len end
            if len > 1 and len < AIM_RANGE then
                local c = (d.X * fw.X + d.Y * fw.Y + d.Z * fw.Z) / len
                if c > AIM_COS and (not bestCos or c > bestCos) and hostAt(b.actor) then best, bestCos = b, c end
            end
        end
    end
    return best
end

-- Parts of a hologram or blueprint by full name: original mesh, transform and material, and whether they show the remote switch.
local parts_ = {}
local holoLayout

local function layout()
    if holoLayout then return holoLayout end
    local da = mainSwitchAsset()
    if not da then return end
    local K = StaticFindObject(KML)
    local swT = K:MakeTransform(ZERO, SWITCH_ROT, ONE)
    local onT = K:MakeTransform(ZERO, LEVER_ON_ROT, ONE)
    holoLayout = {
        base = da.SwitchBaseMesh,
        lever = da.SwitchHandleMesh,
        baseT = K:ComposeTransforms(da.SwitchBaseMeshTransform, swT),
        leverT = K:ComposeTransforms(K:ComposeTransforms(da.SwitchHandleMeshTransform, onT), swT),
    }
    return holoLayout
end

local KIND = { cable_extender = "base", SM_RoundButton_Extender = "lever", SM_RoundButtonBase = "hide", SM_Socket_Electrical_Output = "hide" }

local function partOf(m)
    local key = m:GetFullName()
    local h = parts_[key]
    if not h then
        local kind = KIND[meshName(m) or ""]
        if not kind then return end
        h = { mesh = m.StaticMesh, transform = m:GetRelativeTransform(), material = m:GetMaterial(0), kind = kind, remote = false }
        parts_[key] = h
    end
    return h
end

-- Shows a junction box hologram or blueprint as the remote switch, or back. Every slot gets the
-- placement's material (MID), or each part keeps its own effect material.
local function swapParts(comps, remote, mid)
    local list = {}
    for _, m in ipairs(comps) do
        local h = partOf(m)
        if h then list[#list + 1] = { comp = m, h = h } end
    end
    if #list == 0 or list[1].h.remote == remote then return end
    local L = remote and layout()
    if remote and not L then return end
    for _, p in ipairs(list) do
        local m, h = p.comp, p.h
        if h.kind == "hide" then
            m:SetVisibility(not remote, false)
        else
            m:SetStaticMesh(remote and L[h.kind] or h.mesh)
            m:K2_SetRelativeTransform(remote and L[h.kind .. "T"] or h.transform, false, {}, true)
            local mat = mid or h.material
            for i = 0, m:GetNumMaterials() - 1 do m:SetMaterial(i, mat) end
        end
        h.remote = remote
    end
end

local function hologramComps(c)
    local out = {}
    pcall(function() c.Comps:ForEach(function(_, e) out[#out + 1] = e:get() end) end)
    return out
end

local function blueprints()
    local out = {}
    for _, a in ipairs(FindAllOf("BP_Location_Fabricator_C") or {}) do
        pcall(function()
            local item = a.FabricationItemOrPattern
            if a:IsValid() and item and item:IsValid() and item:GetFName():ToString() == SOURCE_NAME then out[#out + 1] = a end
        end)
    end
    return out
end

-- A remote switch is built as a plain junction box (see onFabricate), so its blueprint is the new junction box
-- blueprint that appeared after it was placed. It shows the remote switch while it builds.
local function swapBlueprints()
    if #building == 0 then return end
    for _, a in ipairs(blueprints()) do
        pcall(function()
            local key = a:GetFullName()
            local q
            for _, e in ipairs(building) do if e.bp == key then q = e end end
            if not q then
                for _, e in ipairs(building) do if not e.bp and not e.bpBefore[key] and not q then q = e end end
            end
            if not q then return end
            swapParts(components(a, MESH_CLASS), true)
            if not q.bp then
                -- Placed: the player goes on placing remote switches, not junction boxes.
                local c = q.placement
                if c and c:IsValid() and c.CurrentItem and c.CurrentItem:IsValid() and c.CurrentItem:GetFName():ToString() == SOURCE_NAME
                    and cloneItem and cloneItem:IsValid() then
                    c.CurrentItem = cloneItem
                end
            end
            q.bp, q.loc, q.seen = key, a:K2_GetActorLocation(), os.time()
        end)
    end
end

local swappedHologram = false
local lastRefused            -- the game's last refusal text, so it is logged once

local function onPlacement(c)
    if not isRemoteItem(c.CurrentItem) then
        if swappedHologram then
            swappedHologram = false
            swapParts(hologramComps(c), false)
        end
        aimed = nil
        return
    end
    swappedHologram = true
    swapParts(hologramComps(c), true, c.DynamicMaterialInstance)
    aimed = aimedBox()
    if aimed then
        c.CanPlace = true
        c.FailureReason = FText("")
        return
    end
    -- The boat or a location, not the open world (Bemno, 2026-12-07). A junction box
    -- under the hood would also refuse "Blocked output" because of its sockets; the
    -- switch hides those, so that one reason is accepted. Every other refusal of the
    -- game stays - a switch must not end up inside another part.
    local reason = tostring(c.FailureReason)
    local host
    pcall(function()
        local at = c.AttachToComponent
        if at and at:IsValid() then host = hostAt(at:GetOwner()) end
    end)
    if #pending == 0 then
        c.CanPlace = false
        c.FailureReason = FText(nearest
            and string.format("Aim at a junction box on the boat and press E to pair it (nearest box %d cm)", nearestD)
            or "Aim at a junction box on the boat and press E to pair it")
        return
    end
    if not host then
        c.CanPlace = false
        c.FailureReason = FText("Remote switch: build it on the boat or at a location")
        return
    end
    if not c.CanPlace and reason == "Blocked output" then
        c.CanPlace = true
        c.FailureReason = FText("")
        return
    end
    -- Anything else stays as the game says it: that text on screen is the answer to
    -- "why can't I place it", and the log line makes it survive into a report.
    if not c.CanPlace and reason ~= lastRefused then
        lastRefused = reason
        log("placement refused: %s (%d paired, on the boat)", reason, #pending)
    end
end

local function onFabricate(c)
    if not isRemoteItem(c.CurrentItem) then return end
    if aimed then
        local b = aimed
        local i = indexOf(pending, b.id)
        if i then
            table.remove(pending, i)
            say(string.format("Unpaired junction box (%d paired)", #pending))
        else
            pending[#pending + 1] = b.id
            say(string.format("Paired: junction box %d", #pending))
        end
        ExecuteInGameThread(function()
            local ok, e = pcall(function() c:CancelFabrication({}, {}) end)
            if not ok then log("cancel: %s", tostring(e)) end
        end)
        return
    end
    -- As before: without a pairing the switch could do nothing, and there is no way
    -- to pair it after it is built (Bemno, 2026-12-07).
    if #pending == 0 then return end
    -- The game keeps the item of a build in its queue and task list, and a save that names the mod's item
    -- cannot be loaded (even without the mod). So the remote switch is built as the plain junction box it is.
    local src = StaticFindObject(SOURCE_ITEM)
    if not (src and src:IsValid()) then return end
    c.CurrentItem = src
    local before, bpBefore = {}, {}
    for _, b in ipairs(boxes()) do before[b.id] = true end
    for _, a in ipairs(blueprints()) do bpBefore[a:GetFullName()] = true end
    building[#building + 1] = { ids = pending, before = before, bpBefore = bpBefore, placement = c }
    pending = {}
    log("building a remote switch with %d pairings", #building[#building].ids)
end

local hooked = false
local function hookPlacement()
    if hooked or not FindFirstOf("BP_FabricationPlacementComponent_C") then return end
    hooked = true
    local ok, err = pcall(RegisterHook, PLACEMENT .. ":GenerateAndSetLocation", function(ctx)
        local ok2, e = pcall(onPlacement, ctx:get())
        if not ok2 then log("placement: %s", tostring(e)) end
    end)
    log("placement hook: %s", ok and "ok" or tostring(err))
    ok, err = pcall(RegisterHook, PLACEMENT .. ":Fabricate", function(ctx)
        local ok2, e = pcall(onFabricate, ctx:get())
        if not ok2 then log("fabricate: %s", tostring(e)) end
    end)
    log("fabricate hook: %s", ok and "ok" or tostring(err))
end

---------------------------------------------------------------- co-op messages

local function handleCoop(msg)
    local kind = msg[2]
    if kind == "all" and role == "guest" then
        local map = {}
        for i = 3, #msg do
            local id = msg[i]:sub(2)
            if id ~= "?" and id ~= "" then map[id] = {} guestBuilt[id] = nil end
        end
        for id, g in pairs(guestBuilt) do
            if os.time() - g.t < 60 then map[id] = g.ids else guestBuilt[id] = nil end
        end
        local got = 0
        for _ in pairs(map) do got = got + 1 end
        if got ~= 0 then log("co-op: the host has %d remote switches", got) end
        switches = map
    elseif kind == "add" and role == "host" then
        local sw = (msg[3] or ""):sub(2)
        if sw == "?" or sw == "" then return end
        local ids = {}
        for i = 4, #msg do
            local id = msg[i]:sub(2)
            if id ~= "?" and id ~= "" then ids[#ids + 1] = id end
        end
        local had = switches[sw]
        if had and #had >= #ids then return end
        switches[sw] = ids
        save()
        sendAll()
        if not had then say(string.format("Remote switch built: %d junction box%s", #ids, #ids == 1 and "" or "es")) end
    elseif kind == "power" and role == "guest" then
        local total = tonumber(msg[4]) or 0
        say(string.format("Power %s (%d junction box%s)", msg[3] == "1" and "on" or "off", total, total == 1 and "" or "es"))
    end
end

local lastShare = 0
local function coopTick()
    local r = readRole()
    if r ~= role then
        local was = role
        role = r
        remotes, building, guestBuilt = {}, {}, {}
        if r == "guest" then switches = {} elseif was == "guest" then load() end
        log("co-op role: %s", r == "" and "none" or r)
    end
    for _, msg in ipairs(receive()) do
        local ok, err = pcall(handleCoop, msg)
        if not ok then log("co-op %s: %s", tostring(msg[2]), tostring(err)) end
    end
    if role == "" or os.time() - lastShare < 5 then return end
    lastShare = os.time()
    if role == "host" then sendAll() end
    if role == "guest" then
        for id, g in pairs(guestBuilt) do
            if os.time() - g.t < 60 then send("add", "#" .. id, table.unpack(hashed(g.ids))) end
        end
    end
end

---------------------------------------------------------------- main loop

load()
local n = 0
for _ in pairs(switches) do n = n + 1 end
log("%s loaded, %d remote switches", VERSION, n)

local tick = 0
LoopInGameThreadWithDelay(100, function()
    local pc = localPC()
    if not pc then return end
    tick = tick + 1
    if tick % 10 == 0 then
        hookPlacement()
        local okC, errC = pcall(coopTick)
        if not okC then log("co-op: %s", tostring(errC)) end
        local ok, err = pcall(ensureItem, pc)
        if not ok then log("item: %s", tostring(err)) end
        ok, err = pcall(scanSwitches, pc)
        if not ok then log("scan: %s", tostring(err)) end
    end
    local ok, err = pcall(watchSwitches)
    if not ok then log("watch: %s", tostring(err)) end
    ok, err = pcall(swapBlueprints)
    if not ok then log("blueprints: %s", tostring(err)) end
end)
