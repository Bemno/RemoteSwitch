--[[
    RemoteSwitch for The Last Caretaker
    Pair electric junction boxes (cable extenders) on the boat with a remote switch,
    then turn all of them off and on with one key. Uses each box's own button, so the
    game handles the power exactly as when the player presses it.

    PAIR_KEY    look at a junction box on the boat and press: paired / unpaired
    TOGGLE_KEY  turns every paired box off, or on again when all are off
]]

local PAIR_KEY = "F8"
local TOGGLE_KEY = "F9"
local AIM_RANGE = 400       -- cm from the camera
local AIM_COS = math.cos(math.rad(12))
local PAIRS_FILE = "ue4ss/Mods/RemoteSwitch/pairs.txt"
local TITLE = "Remote switch"

local EXTENDER_CLASS = "BP_Cable_Extender_Socket_Electric_C"
local MESSAGE_CLASS = "/Game/UI/Game/Message/BP_ResourceMessage.BP_ResourceMessage_C"
local PERSIST_CLASS = "/Script/Voyage.VoyagePersistentActorComponent"
local CAC_CLASS = "/Script/Engine.ChildActorComponent"
local KML = "/Script/Engine.Default__KismetMathLibrary"
local UTILS = "/Script/Voyage.Default__VoyageGameUtils"

local function log(fmt, ...) print("[RemoteSwitch] " .. string.format(fmt, ...) .. "\n") end

-- Paired boxes by save id, in the order they were paired (their number).
local pairs_ = {}

local function load()
    pairs_ = {}
    local f = io.open(PAIRS_FILE, "r")
    if not f then return end
    for line in f:lines() do
        local id = line:match("^%s*(%-?%d+)%s*$")
        if id then pairs_[#pairs_ + 1] = id end
    end
    f:close()
end

local function save()
    local f = io.open(PAIRS_FILE, "w")
    if not f then log("cannot write %s", PAIRS_FILE) return end
    for _, id in ipairs(pairs_) do f:write(id, "\n") end
    f:close()
end

local function indexOf(id)
    for i, v in ipairs(pairs_) do if v == id then return i end end
end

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

local function idOf(actor)
    local pc = actor:GetComponentByClass(StaticFindObject(PERSIST_CLASS))
    if pc and pc:IsValid() then
        local id = pc.PersistentUniqueId
        if id and id ~= 0 then return tostring(id) end
    end
end

local function onBoat(actor)
    local p, n = actor:GetAttachParentActor(), 0
    while p and p:IsValid() and n < 8 do
        if p:GetClass():GetFName():ToString():find("^BP_Boat") then return true end
        p, n = p:GetAttachParentActor(), n + 1
    end
    return false
end

local function buttonOf(box)
    for _, e in ipairs(box:K2_GetComponentsByClass(StaticFindObject(CAC_CLASS)) or {}) do
        local c = e
        pcall(function() c = e:get() end)
        local sw = c.ChildActor
        if sw and sw:IsValid() and sw.IsOn then return sw end
    end
end

-- Every electric junction box in the world, with its save id.
local function boxes()
    local out = {}
    for _, m in ipairs(FindObjects(0, "VoyageModuleComponent", "", 0, 0x30, false) or {}) do
        pcall(function()
            local a = m:GetOwner()
            if a and a:IsValid() and a:GetClass():GetFName():ToString() == EXTENDER_CLASS then
                local id = idOf(a)
                if id then out[#out + 1] = { actor = a, id = id } end
            end
        end)
    end
    return out
end

local function aimedBox()
    local pc = localPC()
    local cam = pc and pc.PlayerCameraManager
    if not (cam and cam:IsValid()) then return end
    local from = cam:GetCameraLocation()
    local fw = StaticFindObject(KML):GetForwardVector(cam:GetCameraRotation())
    local best, bestCos
    for _, b in ipairs(boxes()) do
        local l = b.actor:K2_GetActorLocation()
        local d = { X = l.X - from.X, Y = l.Y - from.Y, Z = l.Z - from.Z }
        local len = math.sqrt(d.X ^ 2 + d.Y ^ 2 + d.Z ^ 2)
        if len > 1 and len < AIM_RANGE then
            local c = (d.X * fw.X + d.Y * fw.Y + d.Z * fw.Z) / len
            if c > AIM_COS and (not bestCos or c > bestCos) then best, bestCos = b, c end
        end
    end
    return best
end

local function pair()
    local b = aimedBox()
    if not b then say("Look at a junction box on the boat") return end
    if not onBoat(b.actor) then say("Only junction boxes on the boat can be paired") return end
    local i = indexOf(b.id)
    if i then
        table.remove(pairs_, i)
        save()
        say(string.format("Unpaired junction box %d", i))
    else
        pairs_[#pairs_ + 1] = b.id
        save()
        say(string.format("Paired: junction box %d", #pairs_))
    end
end

local function toggle()
    local found = {}
    for _, b in ipairs(boxes()) do
        if indexOf(b.id) then
            local sw = buttonOf(b.actor)
            if sw then found[#found + 1] = sw end
        end
    end
    if #found == 0 then say("No paired junction boxes here") return end
    local anyOn = false
    for _, sw in ipairs(found) do if sw:IsOn() then anyOn = true end end
    local n = 0
    for _, sw in ipairs(found) do
        if sw:IsOn() == anyOn then
            pcall(function() sw:ToggleSwitch() end)
            n = n + 1
        end
    end
    say(string.format("Power %s (%d junction box%s)", anyOn and "off" or "on", n, n == 1 and "" or "es"))
end

local held = {}
local function pressed(pc, key)
    local ok, down = pcall(function() return pc:IsInputKeyDown({ KeyName = FName(key) }) end)
    down = ok and down
    local edge = down and not held[key]
    held[key] = down
    return edge
end

load()
log("loaded, %d paired junction boxes; %s pairs, %s switches", #pairs_, PAIR_KEY, TOGGLE_KEY)

LoopInGameThreadWithDelay(50, function()
    local pc = localPC()
    if not pc then return end
    if pressed(pc, PAIR_KEY) then
        local ok, err = pcall(pair)
        if not ok then log("pair: %s", tostring(err)) end
    end
    if pressed(pc, TOGGLE_KEY) then
        local ok, err = pcall(toggle)
        if not ok then log("toggle: %s", tostring(err)) end
    end
end)
