--!nocheck
--[[
    GeminiKaitun_Core.lua — Update 30+ Ready Blox Fruits Kaitun Suite
    Architecture:
      - Config Sanitizer & Deep-Merge (getgenv() / _G + JSON persistence + RAM fallback)
      - Catalog & New <-> Legacy Item Alias Mapper (Excludes Sanguine Art, Draco V3, Mythical Scroll)
      - Safety Guards: HasProtectedRareItem() lock, IsCriticalTaskActive() interrupt lock, IdleWatchdog
      - BananaHub SSE Relay Client + 2-Tier Hop + 2.5s Post-Join Verifier + TeleportInitFailed recovery
      - Smart Kaitun Scheduler (Lv 1 -> 3000): Early Boss Weaving, Parallel Mastery, Reset-TP,
        Factory/Pirate Raid, Active rip_indra Summon, Mirage V4 + Stock + Pull Lever,
        Blacksmith Pre-Enchant Upgrade + Scrolls, Auto Fishing, Dungeons U29 (Cards + AOE sweep + Trinkets),
        Haki/Citizen/Aura/Berry Craft, Smart TTK Buyer, 17x 2xEXP Codes + Bone 2xEXP,
        6/6 Classic Races V3 + Slayer Skin, 12/13 Melees + Advanced Combat, Sea Fruit Strategy,
        8 Dojo Belts, Submerged Headbands, Prehistoric/Tyrant/Solo Sea Events, Endgame Mastery
      - Responsive Gemini Nebula Native ScreenGui (PC + Mobile Landscape + Mobile Portrait)
      - Strict Lifecycle: Acquire -> Cut -> Restore (GeminiKaitun_Unload)
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local HttpService = game:GetService("HttpService")
local TeleportService = game:GetService("TeleportService")
local Lighting = game:GetService("Lighting")
local VirtualUser = game:GetService("VirtualUser")
local MarketplaceService = game:GetService("MarketplaceService")
local CoreGui = game:GetService("CoreGui")
local GuiService = game:GetService("GuiService")

local env = (typeof(getgenv) == "function" and getgenv()) or _G

-- Clean re-execution: tear down any prior instance before booting
if typeof(env.GeminiKaitun_Unload) == "function" then
    pcall(env.GeminiKaitun_Unload)
end
if typeof(env.GeminiKaitunUI_Unload) == "function" then
    pcall(env.GeminiKaitunUI_Unload)
end

local LocalPlayer = Players.LocalPlayer
if not LocalPlayer then
    Players:GetPropertyChangedSignal("LocalPlayer"):Wait()
    LocalPlayer = Players.LocalPlayer
end

-- ============================================================================
-- 1. EXECUTOR CAPABILITY DETECTION & SAFE FILE/HTTP ABSTRACTION
-- ============================================================================
local function pickFn(...)
    for i = 1, select("#", ...) do
        local fn = select(i, ...)
        if typeof(fn) == "function" then
            return fn
        end
    end
    return nil
end

local rawSyn = rawget(env, "syn") or rawget(_G, "syn")
local rawHttp = rawget(env, "http") or rawget(_G, "http")
local rawFluxus = rawget(env, "fluxus") or rawget(_G, "fluxus")

local Caps = {
    request = pickFn(
        rawget(env, "http_request"), rawget(env, "request"),
        rawget(_G, "http_request"), rawget(_G, "request"),
        typeof(rawSyn) == "table" and rawSyn.request or nil,
        typeof(rawHttp) == "table" and rawHttp.request or nil,
        typeof(rawFluxus) == "table" and rawFluxus.request or nil
    ),
    queue_on_teleport = pickFn(
        rawget(env, "queue_on_teleport"), rawget(_G, "queue_on_teleport"),
        typeof(rawSyn) == "table" and rawSyn.queue_on_teleport or nil,
        typeof(rawFluxus) == "table" and rawFluxus.queue_on_teleport or nil
    ),
    gethui = pickFn(rawget(env, "gethui"), rawget(env, "get_hidden_gui"), rawget(_G, "gethui")),
    writefile = pickFn(rawget(env, "writefile"), rawget(_G, "writefile")),
    readfile = pickFn(rawget(env, "readfile"), rawget(_G, "readfile")),
    isfile = pickFn(rawget(env, "isfile"), rawget(_G, "isfile")),
    makefolder = pickFn(rawget(env, "makefolder"), rawget(_G, "makefolder")),
    isfolder = pickFn(rawget(env, "isfolder"), rawget(_G, "isfolder")),
    setfpscap = pickFn(rawget(env, "setfpscap"), rawget(env, "set_fps_cap"), rawget(_G, "setfpscap")),
    firetouchinterest = pickFn(rawget(env, "firetouchinterest"), rawget(_G, "firetouchinterest")),
    fireproximityprompt = pickFn(rawget(env, "fireproximityprompt"), rawget(_G, "fireproximityprompt")),
    fireclickdetector = pickFn(rawget(env, "fireclickdetector"), rawget(_G, "fireclickdetector")),
}

env.__GeminiRAMFiles = env.__GeminiRAMFiles or {}

local function safeWriteFile(path, content)
    env.__GeminiRAMFiles[path] = content
    if Caps.writefile then
        pcall(Caps.writefile, path, content)
    end
end

local function safeReadFile(path)
    if Caps.isfile and Caps.readfile then
        local okExists, exists = pcall(Caps.isfile, path)
        if okExists and exists then
            local okRead, data = pcall(Caps.readfile, path)
            if okRead and typeof(data) == "string" then
                env.__GeminiRAMFiles[path] = data
                return data
            end
        end
    end
    return env.__GeminiRAMFiles[path]
end

local function safeReadJSON(path, fallback)
    local raw = safeReadFile(path)
    if typeof(raw) ~= "string" or raw == "" then
        return fallback
    end
    local ok, decoded = pcall(function()
        return HttpService:JSONDecode(raw)
    end)
    if ok and typeof(decoded) == "table" then
        return decoded
    end
    return fallback
end

local function safeWriteJSON(path, tbl)
    local ok, encoded = pcall(function()
        return HttpService:JSONEncode(tbl)
    end)
    if ok and typeof(encoded) == "string" then
        safeWriteFile(path, encoded)
        return true
    end
    return false
end

-- ============================================================================
-- 2. DEFAULT CONFIGURATION & DEEP-MERGE TYPE SANITIZER
-- ============================================================================
local DEFAULT_CONFIG = {
    Master = {
        Enabled = true,
        Team = "Pirates",
        TargetMaxLevel = 3000,
        AutoSeaProgression = true,
        AutoUpdate30Secrets = true,
    },
    SmartKaitun = {
        Enabled = true,
        EarlyLevelBossWeaving = true,
        ParallelMasteryOverlap = true,
        SmartQuestSkip = true,
        ResetTeleport = true,
        AutoFactoryAndPirateRaid = true,
        AutoSummonRipIndra = true,
        AutoChestFarmWhenLowBeli = true,
        AutoBlacksmithAndScrolls = true,
        AutoFishing = true,
        AutoEndgameMastery = true,
        AutoCollectFruitsAndBerries = true,
        InterruptGuard = true,
    },
    SafetyGuards = {
        DontResetOrHopWithRareItems = true,
        IdleWatchdogSeconds = 150,
        HopIfPlayerNear = false,
        AutoDisablePvPCheck = true,
    },
    DungeonsU29 = {
        Enabled = true,
        AutoPickBuffPriority = { "Lifesteal", "Fortress", "Unbreakable", "Cooldown Reduction", "Stats" },
        AutoSpendSimulationData = true,
        AOESweepInvisibleFallback = true,
    },
    MirageAndV4Story = {
        AutoMirrorFractal = true,
        AutoMirageBlueGear = true,
        AutoSnipeMirageStock = true,
        AutoPullLever = true,
    },
    HakiSystem = {
        AutoBuyCoreHaki = true,
        AutoTrainAuraStage5 = true,
        AutoTrainInstinctV1 = true,
        AutoCitizenQuest = true,
        AutoInstinctV2 = true,
        AutoRainbowHaki = true,
        AutoBuyHakiColors = true,
        AutoCraftHakiWithBerries = true,
    },
    TTKManager = {
        AutoBuyLegendarySwords = true,
        ReserveBeliForTTK = true,
        AutoMastery300AndCraft = true,
    },
    ExpBoosters = {
        AutoRedeem2xExpCodes = true,
        OnlyRedeemWhenBelowLv2800 = true,
        RedeemMode = "SmartSequential",
        NeverAutoRedeemStatReset = true,
        ExtraCustomCodes = {},
        AutoBone2xExp = true,
        BoneRollOnlyWhenNo2xExp = true,
        StopBone2xExpAtLv2800 = true,
        MaxBoneReserve = 500,
    },
    Stats = {
        AutoAddStats = true,
        Strategy = "Melee_Def_Sword",
        MaxStatPerCategory = 3000,
    },
    RacesV3 = {
        AutoAll6RacesV3 = true,
        ExcludeDracoFromV3Loop = true,
        TargetRaces = { "Human", "Rabbit", "Shark", "Angel", "Ghoul", "Cyborg" },
        FinalKeepRace = "Shark",
        AutoRaidForRaceFrags = true,
        PvpV3Mode = "Hybrid",
        AutoSlayerSkinIfDarkBlade = true,
    },
    FightingStyles = {
        AutoChain = true,
        DragonTalonTargetMastery = 500,
        AutoDragonTalonUpgrades = true,
        AutoAdvancedCombat = true,
        ExcludeSanguineArt = true,
    },
    FruitStrategy = {
        AutoSnipeWorldFruits = true,
        AutoRollGacha = true,
        AutoStoreFruits = true,
        AutoBuyDealerStock = true,
        EatFruitFromStorage = false,
        CustomPriorityFruits = {},
        Sea1PriorityFruits = { "Light-Light", "Magma-Magma" },
        Sea2PriorityFruits = { "Buddha-Buddha" },
        Sea3PriorityFruits = { "Buddha-Buddha" },
        AutoAwakenBuddhaZ = true,
        RestoreBuddhaAfterCombatV2 = true,
        ProtectedRareFruits = {
            "Dragon-Dragon", "Kitsune-Kitsune", "Yeti-Yeti", "Gas-Gas",
            "Control-Control", "Leopard-Leopard", "Dough-Dough", "Magnet-Magnet",
        },
    },
    SocialPairing = {
        Mode = "Hybrid",
        AltUsername = "",
        AutoAcceptAltTrade = true,
        AutoReturnAltFruit = true,
        ShowUIBannerAlert = true,
    },
    TargetedServerHop = {
        Enabled = true,
        Mode = "RelayFirst_ThenVerify",
        UseLocalRelay = true,
        RelayBaseUrl = "http://127.0.0.1:8765",
        MaxPlayersPerServer = 10,
        MaxEventAgeSeconds = 300,
        VerifyDelaySeconds = 2.5,
        MaxConsecutiveHopsPerTask = 12,
        VisitedJobIdTTLMinutes = 20,
        AutoQueueOnTeleport = true,
        LoaderReExecScript = 'loadstring(game:HttpGet("https://raw.githubusercontent.com/cubintv115-lang/GeminiKaitun/main/core.luau"))()',
    },
    ItemGoals = {
        AllSwords = true,
        AllGuns = true,
        AllAccessories = true,
        LegendaryPuzzles = true,
        ShopItems = true,
        DojoBeltsAndDracoItems = true,
        SubmergedHeadbands = true,
        TyrantAndSubmerged = true,
        DungeonsAndTrinkets = true,
        SoloSeaEvents = true,
        FarmPole = false,
        FarmItems = true,
        CDK = true,
        Saber = true,
        SkullGuitar = true,
        SkullGuitarHop = true,
        SwanFruitHop = true,
    },
    Combat = {
        TweenSpeed = 310,
        HoverOffset = Vector3.new(0, 16, 0),
        BringMobs = true,
        BringRadius = 260,
        FastAttack = true,
        AttackDelay = 0.11,
        AutoBuso = true,
        AutoKen = true,
        SubmergedSafeFlight = true,
    },
    Performance = {
        FPSBoost = false,
        FPSCap = 0,
        Disable3DRender = false,
        AutoRejoinOnKick = true,
        AntiAFK = true,
    },
    UI = {
        Theme = "GeminiNebula",
        UIScaleOverride = "Auto",
        ToggleKey = "Insert",
        ShowFloatingSparkle = true,
        AutoSaveJSON = true,
    },
    Webhook = {
        Enabled = false,
        Url = "",
        NotifyMilestones = true,
    },
}

local ENUM_VALIDATORS = {
    ["Master.Team"] = { Pirates = true, Marines = true },
    ["ExpBoosters.RedeemMode"] = { SmartSequential = true, RedeemAllAtOnce = true },
    ["Stats.Strategy"] = { Melee_Def_Sword = true, Melee_Def_Fruit = true, Hybrid = true },
    ["RacesV3.FinalKeepRace"] = { Human = true, Rabbit = true, Shark = true, Angel = true, Ghoul = true, Cyborg = true },
    ["RacesV3.PvpV3Mode"] = { Hybrid = true, AltOnly = true, AutoHunt = true },
    ["SocialPairing.Mode"] = { Hybrid = true, AltOnly = true, Solo = true },
    ["TargetedServerHop.Mode"] = { RelayFirst_ThenVerify = true, PublicFallbackOnly = true, RelayOnly = true },
}

local NUMBER_BOUNDS = {
    ["Master.TargetMaxLevel"] = { min = 1, max = 3000 },
    ["SafetyGuards.IdleWatchdogSeconds"] = { min = 15, max = 3600 },
    ["ExpBoosters.MaxBoneReserve"] = { min = 0, max = 5000 },
    ["Stats.MaxStatPerCategory"] = { min = 1, max = 3000 },
    ["FightingStyles.DragonTalonTargetMastery"] = { min = 1, max = 600 },
    ["TargetedServerHop.MaxPlayersPerServer"] = { min = 1, max = 20 },
    ["TargetedServerHop.MaxEventAgeSeconds"] = { min = 10, max = 3600 },
    ["TargetedServerHop.VerifyDelaySeconds"] = { min = 0.1, max = 30 },
    ["TargetedServerHop.MaxConsecutiveHopsPerTask"] = { min = 1, max = 100 },
    ["TargetedServerHop.VisitedJobIdTTLMinutes"] = { min = 1, max = 180 },
    ["Combat.TweenSpeed"] = { min = 50, max = 1000 },
    ["Combat.BringRadius"] = { min = 10, max = 1000 },
    ["Combat.AttackDelay"] = { min = 0.02, max = 2.0 },
    ["Performance.FPSCap"] = { min = 0, max = 240 },
}

local function deepCopy(val)
    if typeof(val) ~= "table" then
        return val
    end
    local out = {}
    for k, v in pairs(val) do
        out[k] = deepCopy(v)
    end
    return out
end

local function isArrayDefault(tbl)
    return #tbl > 0 or next(tbl) == nil
end

local function sanitizeMerge(defaults, input, prefix)
    local result = {}
    local src = (typeof(input) == "table") and input or {}
    for k, defVal in pairs(defaults) do
        local path = prefix ~= "" and (prefix .. "." .. tostring(k)) or tostring(k)
        local rawVal = src[k]
        local defType = typeof(defVal)

        if defType == "table" then
            if isArrayDefault(defVal) then
                if typeof(rawVal) == "table" then
                    local cleaned = {}
                    for _, item in ipairs(rawVal) do
                        if typeof(item) == "string" and item ~= "" then
                            table.insert(cleaned, item)
                        end
                    end
                    if #cleaned > 0 or #defVal == 0 then
                        result[k] = cleaned
                    else
                        result[k] = deepCopy(defVal)
                    end
                else
                    result[k] = deepCopy(defVal)
                end
            else
                result[k] = sanitizeMerge(defVal, rawVal, path)
            end
        elseif defType == "boolean" then
            if typeof(rawVal) == "boolean" then
                result[k] = rawVal
            else
                result[k] = defVal
            end
        elseif defType == "number" then
            if typeof(rawVal) == "number" and rawVal == rawVal and math.abs(rawVal) ~= math.huge then
                local bounds = NUMBER_BOUNDS[path]
                if bounds then
                    result[k] = math.clamp(rawVal, bounds.min, bounds.max)
                else
                    result[k] = rawVal
                end
            else
                result[k] = defVal
            end
        elseif defType == "string" then
            if typeof(rawVal) == "string" then
                local allowed = ENUM_VALIDATORS[path]
                if allowed then
                    result[k] = allowed[rawVal] and rawVal or defVal
                else
                    result[k] = rawVal
                end
            else
                result[k] = defVal
            end
        elseif defType == "Vector3" then
            if typeof(rawVal) == "Vector3" then
                local x = (rawVal.X == rawVal.X and math.abs(rawVal.X) ~= math.huge) and rawVal.X or defVal.X
                local y = (rawVal.Y == rawVal.Y and math.abs(rawVal.Y) ~= math.huge) and rawVal.Y or defVal.Y
                local z = (rawVal.Z == rawVal.Z and math.abs(rawVal.Z) ~= math.huge) and rawVal.Z or defVal.Z
                result[k] = Vector3.new(x, y, z)
            else
                result[k] = defVal
            end
        else
            result[k] = rawVal ~= nil and rawVal or defVal
        end
    end
    return result
end

local function SanitizeConfig(userCfg)
    local merged = sanitizeMerge(DEFAULT_CONFIG, userCfg, "")
    -- Enforce hard exclusions
    merged.RacesV3.ExcludeDracoFromV3Loop = true
    local filteredRaces = {}
    for _, raceName in ipairs(merged.RacesV3.TargetRaces) do
        if string.lower(raceName) ~= "draco" then
            table.insert(filteredRaces, raceName)
        end
    end
    if #filteredRaces == 0 then
        filteredRaces = { "Human", "Rabbit", "Shark", "Angel", "Ghoul", "Cyborg" }
    end
    merged.RacesV3.TargetRaces = filteredRaces
    merged.FightingStyles.ExcludeSanguineArt = true
    return merged
end

local CONFIG_PATH = "GeminiKaitun_Config.json"
local STATE_PATH = "GeminiKaitun_State.json"
local HOP_STATE_PATH = "GeminiKaitun_HopState.json"

local function extractSettingFarmOverrides(targetEnv)
    local sf = rawget(targetEnv, "SettingFarm") or rawget(_G, "SettingFarm")
    local teamVal = rawget(targetEnv, "Team") or rawget(_G, "Team")
    if typeof(sf) ~= "table" and typeof(teamVal) ~= "string" then
        return nil
    end

    local ov = {}
    if typeof(teamVal) == "string" then
        ov.Master = ov.Master or {}
        ov.Master.Team = teamVal
    end
    if typeof(sf) ~= "table" then
        return ov
    end

    if typeof(sf["White Screen"]) == "boolean" then
        ov.Performance = ov.Performance or {}
        ov.Performance.Disable3DRender = sf["White Screen"]
    end
    if typeof(sf["Boost FPS"]) == "table" and typeof(sf["Boost FPS"]["FpsBoost"]) == "boolean" then
        ov.Performance = ov.Performance or {}
        ov.Performance.FPSBoost = sf["Boost FPS"]["FpsBoost"]
    end
    if typeof(sf["Lock Fps"]) == "table" then
        ov.Performance = ov.Performance or {}
        if sf["Lock Fps"]["Enabled"] == true then
            ov.Performance.FPSCap = tonumber(sf["Lock Fps"]["FpsCap"]) or 60
        elseif sf["Lock Fps"]["Enabled"] == false then
            ov.Performance.FPSCap = 0
        end
    end

    if typeof(sf["Fruits"]) == "table" and typeof(sf["Fruits"]["Fruit"]) == "table" then
        local fTbl = sf["Fruits"]["Fruit"]
        ov.FruitStrategy = ov.FruitStrategy or {}
        for _, key in ipairs({ "EatFruitFromStorage", "AutoRollGacha", "AutoStoreFruits", "AutoBuyDealerStock", "AutoAwakenBuddhaZ" }) do
            if typeof(fTbl[key]) == "boolean" then
                ov.FruitStrategy[key] = fTbl[key]
            end
        end
        if typeof(fTbl["FruitEat"]) == "table" then
            local groupNums = {}
            for k in pairs(fTbl["FruitEat"]) do
                if typeof(k) == "number" then
                    table.insert(groupNums, k)
                end
            end
            table.sort(groupNums, function(a, b) return a > b end)
            local flat = {}
            for _, idx in ipairs(groupNums) do
                local grp = fTbl["FruitEat"][idx]
                if typeof(grp) == "table" then
                    for _, fn in ipairs(grp) do
                        if typeof(fn) == "string" and fn:match("%S") then
                            table.insert(flat, fn)
                        end
                    end
                end
            end
            if #flat > 0 then
                ov.FruitStrategy.CustomPriorityFruits = flat
            end
        end
    end

    if typeof(sf["Settings"]) == "table" then
        local s = sf["Settings"]
        local function setOv(sec, key, val)
            ov[sec] = ov[sec] or {}
            ov[sec][key] = val
        end

        local SETTINGS_BOOL_MAP = {
            TripleQuest = { "SmartKaitun", "SmartQuestSkip" },
            AutoAddStats = { "Stats", "AutoAddStats" },
            RedeemCode = { "ExpBoosters", "AutoRedeem2xExpCodes" },
            AutoBone2xExp = { "ExpBoosters", "AutoBone2xExp" },
            Sea2KeyHop = { "TargetedServerHop", "Enabled" },
            UseLocalRelay = { "TargetedServerHop", "UseLocalRelay" },
            AutoQueueOnTeleport = { "TargetedServerHop", "AutoQueueOnTeleport" },
            HopIfFoundNearExploiter = { "SafetyGuards", "HopIfPlayerNear" },
            Mastery = { "SmartKaitun", "AutoEndgameMastery" },
            FastAttack = { "Combat", "FastAttack" },
            BringMobs = { "Combat", "BringMobs" },
            AutoBuso = { "Combat", "AutoBuso" },
            AutoKen = { "Combat", "AutoKen" },
            AutoUpdate30Secrets = { "Master", "AutoUpdate30Secrets" },
            AutoDungeonsU29 = { "DungeonsU29", "Enabled" },
            AutoMirageV4 = { "MirageAndV4Story", "AutoMirageBlueGear" },
            AutoFishing = { "SmartKaitun", "AutoFishing" },
            AutoBlacksmith = { "SmartKaitun", "AutoBlacksmithAndScrolls" },
            AutoAll6RacesV3 = { "RacesV3", "AutoAll6RacesV3" },
            AutoRejoinOnKick = { "Performance", "AutoRejoinOnKick" },
            AntiAFK = { "Performance", "AntiAFK" },
        }
        for srcKey, dst in pairs(SETTINGS_BOOL_MAP) do
            if typeof(s[srcKey]) == "boolean" then
                setOv(dst[1], dst[2], s[srcKey])
            end
        end

        local SETTINGS_NUM_MAP = {
            TargetMaxLevel = { "Master", "TargetMaxLevel" },
            TweenSpeed = { "Combat", "TweenSpeed" },
            MaxPlayersPerServer = { "TargetedServerHop", "MaxPlayersPerServer" },
        }
        for srcKey, dst in pairs(SETTINGS_NUM_MAP) do
            if tonumber(s[srcKey]) then
                setOv(dst[1], dst[2], tonumber(s[srcKey]))
            end
        end

        local SETTINGS_STR_MAP = {
            StatStrategy = { "Stats", "Strategy" },
            KeepRace = { "RacesV3", "FinalKeepRace" },
            PvpV3Mode = { "RacesV3", "PvpV3Mode" },
            SocialMode = { "SocialPairing", "Mode" },
            AltUsername = { "SocialPairing", "AltUsername" },
            HopMode = { "TargetedServerHop", "Mode" },
        }
        for srcKey, dst in pairs(SETTINGS_STR_MAP) do
            if typeof(s[srcKey]) == "string" then
                setOv(dst[1], dst[2], s[srcKey])
            end
        end
        if typeof(s["AutoMirageV4"]) == "boolean" then
        setOv("MirageAndV4Story", "AutoMirrorFractal", s["AutoMirageV4"])
        setOv("MirageAndV4Story", "AutoPullLever", s["AutoMirageV4"])
    end
    if typeof(s["RelayBaseUrl"]) == "string" and s["RelayBaseUrl"] ~= "" then
            setOv("TargetedServerHop", "RelayBaseUrl", s["RelayBaseUrl"])
        end
    end

    if typeof(sf["Farm"]) == "table" and typeof(sf["Farm"]["Get Items"]) == "table" then
        local gi = sf["Farm"]["Get Items"]
        ov.ItemGoals = ov.ItemGoals or {}
        if typeof(gi["FarmPole"]) == "boolean" then ov.ItemGoals.FarmPole = gi["FarmPole"] end
        if typeof(gi["FarmItems"]) == "boolean" then
            ov.ItemGoals.FarmItems = gi["FarmItems"]
            ov.ItemGoals.ShopItems = gi["FarmItems"]
        end
        if typeof(gi["CDK"]) == "boolean" then ov.ItemGoals.CDK = gi["CDK"] end
        if typeof(gi["Saber"]) == "boolean" then ov.ItemGoals.Saber = gi["Saber"] end
        if typeof(gi["SoulGuita"]) == "boolean" then ov.ItemGoals.SkullGuitar = gi["SoulGuita"] end
        if typeof(gi["SoulGuitaHop"]) == "boolean" then ov.ItemGoals.SkullGuitarHop = gi["SoulGuitaHop"] end
        if typeof(gi["SwanFruitHop"]) == "boolean" then ov.ItemGoals.SwanFruitHop = gi["SwanFruitHop"] end
        if typeof(gi["DracoItems"]) == "boolean" then ov.ItemGoals.DojoBeltsAndDracoItems = gi["DracoItems"] end
        if typeof(gi["TTK"]) == "boolean" then
            ov.TTKManager = ov.TTKManager or {}
            ov.TTKManager.AutoBuyLegendarySwords = gi["TTK"]
            ov.TTKManager.ReserveBeliForTTK = gi["TTK"]
            ov.TTKManager.AutoMastery300AndCraft = gi["TTK"]
        end
        if typeof(gi["AdvancedCombat"]) == "boolean" then
            ov.FightingStyles = ov.FightingStyles or {}
            ov.FightingStyles.AutoAdvancedCombat = gi["AdvancedCombat"]
        end
        if typeof(gi["AutoHakiAndBerries"]) == "boolean" then
            ov.HakiSystem = ov.HakiSystem or {}
            ov.HakiSystem.AutoCraftHakiWithBerries = gi["AutoHakiAndBerries"]
            ov.HakiSystem.AutoBuyHakiColors = gi["AutoHakiAndBerries"]
            ov.HakiSystem.AutoInstinctV2 = gi["AutoHakiAndBerries"]
            ov.HakiSystem.AutoRainbowHaki = gi["AutoHakiAndBerries"]
        end
    end

    if typeof(sf["Webhook"]) == "table" then
        ov.Webhook = ov.Webhook or {}
        if typeof(sf["Webhook"]["Enabled"]) == "boolean" then ov.Webhook.Enabled = sf["Webhook"]["Enabled"] end
        if typeof(sf["Webhook"]["Url"]) == "string" then ov.Webhook.Url = sf["Webhook"]["Url"] end
        if typeof(sf["Webhook"]["NotifyMilestones"]) == "boolean" then ov.Webhook.NotifyMilestones = sf["Webhook"]["NotifyMilestones"] end
    end

    if typeof(sf["UI"]) == "table" then
        ov.UI = ov.UI or {}
        if typeof(sf["UI"]["ToggleKey"]) == "string" and sf["UI"]["ToggleKey"] ~= "" then ov.UI.ToggleKey = sf["UI"]["ToggleKey"] end
        if typeof(sf["UI"]["ShowFloatingSparkle"]) == "boolean" then ov.UI.ShowFloatingSparkle = sf["UI"]["ShowFloatingSparkle"] end
        if typeof(sf["UI"]["AutoSaveJSON"]) == "boolean" then ov.UI.AutoSaveJSON = sf["UI"]["AutoSaveJSON"] end
    end

    return ov
end

local function deepMergeTables(base, top)
    local out = deepCopy(base or {})
    if typeof(top) ~= "table" then
        return out
    end
    for k, v in pairs(top) do
        if typeof(v) == "table" and typeof(out[k]) == "table" and not isArrayDefault(v) and not isArrayDefault(out[k]) then
            out[k] = deepMergeTables(out[k], v)
        else
            out[k] = deepCopy(v)
        end
    end
    return out
end

local rawConfigInput = rawget(env, "GeminiKaitunConfig") or rawget(_G, "GeminiKaitunConfig")
local settingFarmInput = extractSettingFarmOverrides(env)
if rawConfigInput == nil and settingFarmInput == nil and not rawget(env, "__GEMINI_KAITUN_TEST_MODE") then
    rawConfigInput = safeReadJSON(CONFIG_PATH, nil)
end
if settingFarmInput then
    rawConfigInput = deepMergeTables(rawConfigInput, settingFarmInput)
end
local Cfg = SanitizeConfig(rawConfigInput)
env.GeminiKaitunConfig = Cfg

-- ============================================================================
-- 3. CATALOG, PLACEIDS, ALIASES & DATA CONSTANTS
-- ============================================================================
local SEA_PLACE_IDS = {
    [2753915549] = 1,
    [4442272183] = 2,
    [79091703265657] = 2,
    [7449423635] = 3,
    [100117331123089] = 3,
}

local CANONICAL_ALIASES = {
    ["wando"] = "Oroshi",
    ["oroshi"] = "Oroshi",
    ["saddi"] = "Saishi",
    ["saishi"] = "Saishi",
    ["shisui"] = "Shizu",
    ["shizu"] = "Shizu",
    ["gravity cane"] = "Gravity Blade",
    ["gravity blade"] = "Gravity Blade",
    ["bizarre rifle"] = "Bizarre Revolver",
    ["bizarre revolver"] = "Bizarre Revolver",
    ["serpent bow"] = "Venom Bow",
    ["venom bow"] = "Venom Bow",
    ["soul guitar"] = "Skull Guitar",
    ["skull guitar"] = "Skull Guitar",
    ["dragon heart"] = "Dragonheart",
    ["dragonheart"] = "Dragonheart",
    ["dragon storm"] = "Dragonstorm",
    ["dragonstorm"] = "Dragonstorm",
    ["pole 1st"] = "Pole (1st Form)",
    ["pole (1st form)"] = "Pole (1st Form)",
    ["pole 2nd"] = "Pole (2nd Form)",
    ["pole (2nd form)"] = "Pole (2nd Form)",
    ["ttk"] = "True Triple Katana",
    ["true triple katana"] = "True Triple Katana",
    ["cdk"] = "Cursed Dual Katana",
    ["cursed dual katana"] = "Cursed Dual Katana",
    ["mink"] = "Rabbit",
    ["rabbit"] = "Rabbit",
    ["fishman"] = "Shark",
    ["shark"] = "Shark",
    ["skypiean"] = "Angel",
    ["angel"] = "Angel",
    ["human"] = "Human",
    ["ghoul"] = "Ghoul",
    ["cyborg"] = "Cyborg",
    ["draco"] = "Draco",
    ["light"] = "Light-Light",
    ["light-light"] = "Light-Light",
    ["magma"] = "Magma-Magma",
    ["magma-magma"] = "Magma-Magma",
    ["buddha"] = "Buddha-Buddha",
    ["buddha-buddha"] = "Buddha-Buddha",
    ["dragon"] = "Dragon-Dragon",
    ["dragon-dragon"] = "Dragon-Dragon",
    ["dragon (west)"] = "Dragon-Dragon",
    ["dragon (east)"] = "Dragon-Dragon",
    ["kitsune"] = "Kitsune-Kitsune",
    ["kitsune-kitsune"] = "Kitsune-Kitsune",
    ["yeti"] = "Yeti-Yeti",
    ["yeti-yeti"] = "Yeti-Yeti",
    ["gas"] = "Gas-Gas",
    ["gas-gas"] = "Gas-Gas",
    ["control"] = "Control-Control",
    ["control-control"] = "Control-Control",
    ["leopard"] = "Leopard-Leopard",
    ["leopard-leopard"] = "Leopard-Leopard",
    ["dough"] = "Dough-Dough",
    ["dough-dough"] = "Dough-Dough",
    ["magnet"] = "Magnet-Magnet",
    ["magnet-magnet"] = "Magnet-Magnet",
}

local function normalizeAlias(name)
    if typeof(name) ~= "string" then
        return ""
    end
    local trimmed = name:match("^%s*(.-)%s*$") or ""
    local mapped = CANONICAL_ALIASES[string.lower(trimmed)]
    return mapped or trimmed
end

local PROTECTED_RARE_ITEMS = {
    ["God's Chalice"] = true,
    ["Sweet Chalice"] = true,
    ["Fist of Darkness"] = true,
    ["Hallow Essence"] = true,
    ["Fire Essence"] = true,
    ["Hellfire Torch"] = true,
}

local EXCLUDED_ITEMS = {
    ["Sanguine Art"] = true,
    ["Mythical Scroll"] = true,
    ["Leviathan Heart"] = true,
    ["Draco"] = true,
}

local EXP_CODES_17 = {
    "SUB2GAMERROBOT_EXP1", "EASTEREXP", "Enyu_is_Pro", "JCWK", "StarcodeHEO",
    "MagicBUS", "Sub2Fer999", "KittGaming", "Sub2CaptainMaui", "Sub2OfficialNoobie",
    "TheGreatAce", "Sub2NoobMaster123", "Sub2Daigrock", "Axiore", "StrawHatMaine",
    "TantaiGaming", "Bluxxy",
}

local STAT_RESET_BLOCKLIST = {
    ["kitt_reset"] = true,
    ["sub2gamerrobot_reset1"] = true,
    ["sub2unclekizaru"] = true,
    ["statreset"] = true,
    ["reset"] = true,
}

local FIGHTING_STYLES_12 = {
    { Name = "Combat", RequiredMas = 0, Sea = 1 },
    { Name = "Dark Step", RequiredMas = 300, Sea = 1 },
    { Name = "Electric", RequiredMas = 300, Sea = 1 },
    { Name = "Water Kung Fu", RequiredMas = 300, Sea = 1 },
    { Name = "Dragon Breath", RequiredMas = 300, Sea = 2 },
    { Name = "Superhuman", RequiredMas = 400, Sea = 2 },
    { Name = "Death Step", RequiredMas = 400, Sea = 2 },
    { Name = "Sharkman Karate", RequiredMas = 400, Sea = 2 },
    { Name = "Electric Claw", RequiredMas = 400, Sea = 3 },
    { Name = "Dragon Talon", RequiredMas = 500, Sea = 3, BlazeEmbers = 22 },
    { Name = "Godhuman", RequiredMas = 400, Sea = 3 },
    { Name = "Advanced Combat", RequiredMas = 400, Sea = 1, RequiresFruitRemoval = true, Update = 30 },
}

local RACES_6 = { "Human", "Rabbit", "Shark", "Angel", "Ghoul", "Cyborg" }

local CATALOG = {
    Swords = {
        "Katana", "Cutlass", "Dual Katana", "Iron Mace", "Shark Saw", "Triple Katana",
        "Pipe", "Dual-Headed Blade", "Soul Cane", "Bisento", "Warden's Sword",
        "Saber", "Pole (1st Form)", "Trident",
        "Dragon Trident", "Gravity Blade", "Longsword", "Jitte", "Koko", "Midnight Blade",
        "Rengoku", "Pole (2nd Form)", "Oroshi", "Saishi", "Shizu", "True Triple Katana",
        "Twin Hooks", "Buddy Sword", "Canvander", "Dark Dagger", "Spikey Trident",
        "Hallow Scythe", "Yama", "Tushita", "Cursed Dual Katana", "Fox Lamp",
        "Shark Anchor", "Dragonheart", "Flail",
    },
    Guns = {
        "Slingshot", "Musket", "Flintlock", "Refined Slingshot", "Refined Flintlock",
        "Refined Musket", "Cannon", "Bazooka", "Magma Blaster",
        "Acidum Rifle", "Bizarre Revolver", "Kabucha",
        "Venom Bow", "Skull Guitar", "Dragonstorm",
    },
    Accessories = {
        "Black Cape", "Coat", "Pink Coat", "Cool Shades", "Tomoe Ring", "Usoap's Hat",
        "Marine Cap", "Swordsman Hat", "Jaw Shield",
        "Dark Coat", "Swan Glasses", "Black Spikey Coat", "Blue Spikey Coat", "Red Spikey Coat",
        "Ghoul Mask", "Zebra Cap", "Warrior Helmet", "Top Hat", "Choppa", "Golden Sunhat",
        "Pale Scarf", "Valkyrie Helm", "Pilot Helmet", "Lei", "Pretty Helmet",
        "Bandana (Black)", "Bandana (Green)", "Bandana (Red)",
        "Hunter Cape (Black)", "Hunter Cape (Green)", "Hunter Cape (Red)",
        "Holy Crown", "Musketeer Hat", "Shark Tooth Necklace", "Terror Jaw",
        "Kitsune Mask", "Kitsune Ribbon", "T-Rex Skull", "Dino Hood",
        "Feathered Visage", "Fishing Trophy",
        "Dojo Belt (White)", "Dojo Belt (Yellow)", "Dojo Belt (Orange)", "Dojo Belt (Green)",
        "Dojo Belt (Blue)", "Dojo Belt (Purple)", "Dojo Belt (Red)", "Dojo Belt (Black)",
        "Submerged Headband (White)", "Submerged Headband (Gray)", "Submerged Headband (Blue)",
        "Submerged Headband (Purple)", "Submerged Headband (Red)", "Submerged Headband (Black)",
    },
    Trinkets = {
        "Simulation Data", "Warrior Trinket", "Chrono Trinket", "Vortex Trinket",
        "Overclock Trinket", "Aegis Trinket",
    },
    Materials = {
        "Blue Icicle", "Green Toad", "Orange", "Pink Pig", "Purple Jelly",
        "Red Cherry", "White Cloud", "Yellow Star",
        "Mirror Fractal", "God's Chalice", "Sweet Chalice", "Fist of Darkness",
        "Hallow Essence", "Fire Essence", "Hellfire Torch", "Blaze Ember",
        "Moonstone", "Fire Feather", "Ectoplasm", "Bones", "Scrap Metal",
        "Leather", "Conjured Cocoa", "Dark Fragment", "Dragon Scale", "Dragon Egg",
        "Mini Tusk", "Fish Tail", "Magma Ore", "Mystic Droplet", "Vampire Fang",
        "Demonic Wisp", "Gunpowder", "Angel Wings", "Radioactive Material",
        "Wooden Plank", "Yeti Fur", "Microchip", "Blue Gear", "Fishing Rod",
        "Common Scroll", "Rare Scroll", "Legendary Scroll",
    },
}

local HAKI_COLORS_TARGET = { "Pure Red", "Snow White", "Winter Sky" }
local TTK_SWORDS = { "Oroshi", "Saishi", "Shizu" }
local BERRY_NAMES = {
    "Blue Icicle", "Green Toad", "Orange", "Pink Pig",
    "Purple Jelly", "Red Cherry", "White Cloud", "Yellow Star",
}

local SUBMERGED_QUESTS = {
    { MinLv = 2600, MaxLv = 2624, Quest = "SubmergedQuest1", Mob = "Submerged Scout", Pos = Vector3.new(-16200, -900, 1200) },
    { MinLv = 2625, MaxLv = 2649, Quest = "SubmergedQuest2", Mob = "Abyssal Marauder", Pos = Vector3.new(-16450, -900, 1450) },
    { MinLv = 2650, MaxLv = 2674, Quest = "SubmergedQuest3", Mob = "Coral Guardian", Pos = Vector3.new(-16700, -900, 1700) },
    { MinLv = 2675, MaxLv = 2724, Quest = "SubmergedQuest4", Mob = "Deep Diver", Pos = Vector3.new(-17000, -900, 1950) },
    { MinLv = 2725, MaxLv = 2774, Quest = "SubmergedQuest5", Mob = "Trench Stalker", Pos = Vector3.new(-17300, -900, 2200) },
    { MinLv = 2775, MaxLv = 2800, Quest = "SubmergedQuest6", Mob = "Leviathan Acolyte", Pos = Vector3.new(-17600, -900, 2450) },
}

-- ============================================================================
-- 4. RUNTIME STATE, LIFECYCLE REGISTRY & REMOTE HELPERS
-- ============================================================================
local persistedState = safeReadJSON(STATE_PATH, {})
local State = {
    Running = false,
    Unloaded = false,
    CurrentSea = 1,
    Level = 1,
    Beli = 0,
    Fragments = 0,
    Race = "Human",
    Fruit = "",
    ActiveTask = "Initializing...",
    ActiveItemTask = "Scanning milestones...",
    ActiveTaskDetail = "",
    DoubleExpSeconds = 0,
    BoneRollsLeft = 10,
    Bones = 0,
    CodesRedeemed = typeof(persistedState.CodesRedeemed) == "table" and persistedState.CodesRedeemed or {},
    RacesV3Done = typeof(persistedState.RacesV3Done) == "table" and persistedState.RacesV3Done or {},
    U30SecretsFound = tonumber(persistedState.U30SecretsFound) or 0,
    DojoBeltsCount = 0,
    SubmergedHeadbandsCount = 0,
    SlayerSkinUnlocked = persistedState.SlayerSkinUnlocked == true,
    Haki = {
        Buso = false, BusoStage = 0, Geppo = false, Soru = false,
        Ken = false, KenDodges = 0, CitizenQuest = false, InstinctV2 = false,
        RainbowHaki = false,
        Colors = {},
    },
    Inventory = {},      -- canonicalName -> { Owned = true, Mastery = number, Count = number, Category = string }
    CriticalLocks = {},  -- lockName -> boolean
    ProtectedItemHeld = false,
    ProtectedItemReason = "",
    LastMoveTime = os.clock(),
    LastExpLevel = 0,
    LastPosition = nil,
    RelayStatus = {
        status = "IDLE",
        connected = false,
        loggedIn = false,
        cachedCount = 0,
        lastEventAt = "",
        user = "",
        warning = "",
    },
    SocialAlert = "",
    FruitSwitchLock = false,
    UILogs = {},
    Flags = typeof(persistedState.Flags) == "table" and persistedState.Flags or {},
    ExpansionHooks = {},
}

local Connections = {}
local ActiveTweens = {}
local CreatedInstances = {}

local function trackConn(conn)
    if conn then
        table.insert(Connections, conn)
    end
    return conn
end

local function pushLog(msg)
    local line = string.format("[%s] %s", os.date("%H:%M:%S"), tostring(msg))
    table.insert(State.UILogs, 1, line)
    if #State.UILogs > 40 then
        table.remove(State.UILogs)
    end
end

local function savePersistentState()
    if not Cfg.UI.AutoSaveJSON then
        return
    end
    safeWriteJSON(STATE_PATH, {
        CodesRedeemed = State.CodesRedeemed,
        RacesV3Done = State.RacesV3Done,
        U30SecretsFound = State.U30SecretsFound,
        SlayerSkinUnlocked = State.SlayerSkinUnlocked,
        Flags = State.Flags,
    })
end

local function getCommF()
    local remotes = ReplicatedStorage:FindFirstChild("Remotes")
    if remotes then
        local cf = remotes:FindFirstChild("CommF_")
        if cf and (cf:IsA("RemoteFunction") or cf:IsA("BindableFunction")) then
            return cf
        end
    end
    return nil
end

local function InvokeCommF(...)
    if State.ExpansionHooks and typeof(State.ExpansionHooks.CommFOverride) == "function" then
        return State.ExpansionHooks.CommFOverride(...)
    end
    local cf = getCommF()
    if not cf then
        return false, nil
    end
    local args = table.pack(...)
    local ok, r1, r2, r3 = pcall(function()
        if cf:IsA("BindableFunction") then
            return cf:Invoke(table.unpack(args, 1, args.n))
        end
        return cf:InvokeServer(table.unpack(args, 1, args.n))
    end)
    if not ok then
        return false, nil
    end
    return true, r1, r2, r3
end

local function InvokeRedeem(code)
    if State.ExpansionHooks and typeof(State.ExpansionHooks.RedeemOverride) == "function" then
        return State.ExpansionHooks.RedeemOverride(code)
    end
    local remotes = ReplicatedStorage:FindFirstChild("Remotes")
    if remotes then
        local redeem = remotes:FindFirstChild("Redeem")
        if redeem and (redeem:IsA("RemoteFunction") or redeem:IsA("BindableFunction")) then
            local ok, res = pcall(function()
                if redeem:IsA("BindableFunction") then
                    return redeem:Invoke(code)
                end
                return redeem:InvokeServer(code)
            end)
            return ok, res
        end
    end
    return InvokeCommF("Redeem", code)
end

local function DetectSea()
    local mapped = SEA_PLACE_IDS[game.PlaceId]
    if mapped then
        return mapped
    end
    local map = workspace:FindFirstChild("Map")
    if map then
        if map:FindFirstChild("SubmergedIsland") or map:FindFirstChild("Turtle") or map:FindFirstChild("Floating Turtle") or map:FindFirstChild("Castle on the Sea") or map:FindFirstChild("Tiki Outpost") then
            return 3
        end
        if map:FindFirstChild("Kingdom of Rose") or map:FindFirstChild("Hot and Cold") or map:FindFirstChild("Cafe") or map:FindFirstChild("Cursed Ship") then
            return 2
        end
    end
    return 1
end

-- ============================================================================
-- 5. INVENTORY SYNC & SAFETY GUARDS
-- ============================================================================
local function markInventoryItem(rawName, mastery, count, category)
    local canon = normalizeAlias(rawName)
    if canon == "" or EXCLUDED_ITEMS[canon] then
        return
    end
    local existing = State.Inventory[canon]
    if not existing then
        State.Inventory[canon] = {
            Owned = true,
            Mastery = tonumber(mastery) or 0,
            Count = tonumber(count) or 1,
            Category = category or "Unknown",
        }
    else
        existing.Owned = true
        existing.Mastery = math.max(existing.Mastery, tonumber(mastery) or 0)
        existing.Count = math.max(existing.Count, tonumber(count) or 1)
    end
end

local function SyncInventoryAndStats()
    State.CurrentSea = DetectSea()
    local dataFolder = LocalPlayer:FindFirstChild("Data")
    if dataFolder then
        local lv = dataFolder:FindFirstChild("Level")
        if lv and lv:IsA("ValueBase") then State.Level = tonumber(lv.Value) or State.Level end
        local beli = dataFolder:FindFirstChild("Beli")
        if beli and beli:IsA("ValueBase") then State.Beli = tonumber(beli.Value) or State.Beli end
        local frags = dataFolder:FindFirstChild("Fragments")
        if frags and frags:IsA("ValueBase") then State.Fragments = tonumber(frags.Value) or State.Fragments end
        local race = dataFolder:FindFirstChild("Race")
        if race and race:IsA("ValueBase") then State.Race = normalizeAlias(tostring(race.Value)) end
        local df = dataFolder:FindFirstChild("DevilFruit")
        if df and df:IsA("ValueBase") then State.Fruit = normalizeAlias(tostring(df.Value)) end
    end

    -- Reset owned flags cleanly before resyncing live state
    local freshInv = {}
    State.Inventory = freshInv

    local ok, inv = InvokeCommF("getInventory")
    if ok and typeof(inv) == "table" then
        for _, entry in pairs(inv) do
            if typeof(entry) == "table" then
                local itemName = entry.Name or entry.name
                if typeof(itemName) == "string" then
                    markInventoryItem(itemName, entry.Mastery or entry.Level or 0, entry.Count or 1, entry.Type or entry.Category)
                end
            elseif typeof(entry) == "string" then
                markInventoryItem(entry, 0, 1, "Unknown")
            end
        end
    end

    local function scanContainer(container)
        if not container then return end
        for _, tool in ipairs(container:GetChildren()) do
            if tool:IsA("Tool") then
                local masObj = tool:FindFirstChild("Level") or tool:FindFirstChild("Mastery")
                local mas = (masObj and masObj:IsA("ValueBase")) and tonumber(masObj.Value) or tonumber(tool:GetAttribute("Mastery")) or 0
                markInventoryItem(tool.Name, mas, 1, tool.ToolTip or "Tool")
            end
        end
    end

    scanContainer(LocalPlayer:FindFirstChild("Backpack"))
    scanContainer(LocalPlayer.Character)

    -- Update Dojo Belts & Submerged Headbands counts
    local belts = 0
    local headbands = 0
    for itemName, info in pairs(State.Inventory) do
        if info.Owned then
            if string.find(itemName, "^Dojo Belt") then
                belts = belts + 1
            elseif string.find(itemName, "^Submerged Headband") then
                headbands = headbands + 1
            end
        end
    end
    State.DojoBeltsCount = belts
    State.SubmergedHeadbandsCount = headbands

    -- Read active 2x EXP boost seconds from PlayerGui or Data attributes if present
    local boostVal = dataFolder and (dataFolder:FindFirstChild("DoubleExp") or dataFolder:FindFirstChild("ExpBoost"))
    if boostVal and boostVal:IsA("ValueBase") then
        State.DoubleExpSeconds = tonumber(boostVal.Value) or 0
    elseif LocalPlayer:GetAttribute("DoubleExpSeconds") ~= nil then
        State.DoubleExpSeconds = tonumber(LocalPlayer:GetAttribute("DoubleExpSeconds")) or 0
    end
end

local function HasItem(name)
    local canon = normalizeAlias(name)
    local entry = State.Inventory[canon]
    return entry ~= nil and entry.Owned == true
end

local function GetItemMastery(name)
    local canon = normalizeAlias(name)
    local entry = State.Inventory[canon]
    return entry and entry.Mastery or 0
end

local function isProtectedFruitTool(toolName)
    if not string.find(string.lower(toolName), "fruit") then
        return false
    end
    for _, rareFruit in ipairs(Cfg.FruitStrategy.ProtectedRareFruits) do
        local base = rareFruit:match("^([^-]+)") or rareFruit
        if string.find(string.lower(toolName), string.lower(base), 1, true) then
            return true
        end
    end
    return false
end

local function HasProtectedRareItem()
    local function scan(container)
        if not container then return false, nil end
        for _, obj in ipairs(container:GetChildren()) do
            if PROTECTED_RARE_ITEMS[obj.Name] then
                return true, obj.Name
            end
            if obj:IsA("Tool") and isProtectedFruitTool(obj.Name) then
                return true, obj.Name
            end
        end
        return false, nil
    end

    local held1, item1 = scan(LocalPlayer:FindFirstChild("Backpack"))
    if held1 then
        State.ProtectedItemHeld = true
        State.ProtectedItemReason = item1
        return true, item1
    end
    local held2, item2 = scan(LocalPlayer.Character)
    if held2 then
        State.ProtectedItemHeld = true
        State.ProtectedItemReason = item2
        return true, item2
    end

    State.ProtectedItemHeld = false
    State.ProtectedItemReason = ""
    return false, nil
end

local CRITICAL_LOCK_KEYS = {
    "InRaid",
    "FactoryOrPirateRaid",
    "TushitaTorchRun",
    "YamaPullOrEliteCombat",
    "CDKTrial",
    "SoulGuitarFullMoon",
    "MirageBlueGear",
    "DungeonRun",
    "PrehistoricVolcano",
    "TyrantOfTheSkies",
    "AwakenedBossU30",
    "RaceV3TimedTask",
    "SocialPairing",
}

local function SetCriticalTask(lockName, active)
    State.CriticalLocks[lockName] = active == true
end

local function IsCriticalTaskActive()
    for _, key in ipairs(CRITICAL_LOCK_KEYS) do
        if State.CriticalLocks[key] == true then
            return true, key
        end
    end
    return false, nil
end

local function CanResetOrHop()
    if not Cfg.SafetyGuards.DontResetOrHopWithRareItems then
        return true, nil
    end
    local hasRare, reason = HasProtectedRareItem()
    if hasRare then
        return false, reason
    end
    return true, nil
end

-- ============================================================================
-- 6. MOVEMENT, ANTI-WATER, RESET-TELEPORT & COMBAT PRIMITIVES
-- ============================================================================
local function cancelTweens()
    for i = #ActiveTweens, 1, -1 do
        local tw = ActiveTweens[i]
        pcall(function() tw:Cancel() end)
        table.remove(ActiveTweens, i)
    end
end

local function cleanupCharacterMovers(char)
    if not char then return end
    for _, desc in ipairs(char:GetDescendants()) do
        if desc:IsA("BodyVelocity") or desc:IsA("BodyGyro") or (desc:IsA("LinearVelocity") and desc.Name == "GeminiHoverVel") then
            pcall(function() desc:Destroy() end)
        elseif desc:IsA("BasePart") and desc:GetAttribute("GeminiNoCollide") then
            desc:SetAttribute("GeminiNoCollide", nil)
            pcall(function() desc.CanCollide = true end)
        end
    end
end

local function TweenToPosition(targetCFrame, bypassSubmerged)
    local char = LocalPlayer.Character
    local root = char and char:FindFirstChild("HumanoidRootPart")
    if not root or not root:IsA("BasePart") then
        return false
    end

    local dest = typeof(targetCFrame) == "CFrame" and targetCFrame or CFrame.new(targetCFrame)
    if Cfg.Combat.SubmergedSafeFlight and State.CurrentSea == 3 and not bypassSubmerged then
        -- Never clip below hazard water plane unless already inside Submerged Island
        if root.Position.Y > -200 and dest.Position.Y < -200 then
            -- Route cleanly via Submarine Worker entrance instead of diving blindly
            InvokeCommF("SubmarineWorker", "Enter")
        end
    end

    local dist = (root.Position - dest.Position).Magnitude
    if dist <= 12 then
        root.CFrame = dest
        return true
    end

    local speed = math.max(50, Cfg.Combat.TweenSpeed)
    local duration = math.min(dist / speed, 15)
    cancelTweens()
    local tw = TweenService:Create(root, TweenInfo.new(duration, Enum.EasingStyle.Linear), { CFrame = dest })
    table.insert(ActiveTweens, tw)
    tw:Play()
    return true
end

local function SafeResetTeleport()
    if not Cfg.SmartKaitun.ResetTeleport then
        return false, "ResetTeleport disabled"
    end
    local allowed, reason = CanResetOrHop()
    if not allowed then
        pushLog("Reset-Teleport blocked by RareItemGuard: " .. tostring(reason))
        return false, "Blocked by RareItemGuard: " .. tostring(reason)
    end
    local char = LocalPlayer.Character
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    if hum and hum.Health > 0 then
        hum.Health = 0
        return true, "Reset triggered"
    end
    return false, "No live Humanoid"
end

local function PerformFastAttack(targetModel)
    if not Cfg.Combat.FastAttack then
        return
    end
    local modules = ReplicatedStorage:FindFirstChild("Modules")
    local net = modules and modules:FindFirstChild("Net")
    if net then
        local regAttack = net:FindFirstChild("RE/RegisterAttack")
        local regHit = net:FindFirstChild("RE/RegisterHit")
        if regAttack and regAttack:IsA("RemoteEvent") then
            pcall(function() regAttack:FireServer(0) end)
        end
        if regHit and regHit:IsA("RemoteEvent") and targetModel then
            local part = targetModel:FindFirstChild("HumanoidRootPart") or targetModel:FindFirstChildWhichIsA("BasePart")
            if part then
                pcall(function() regHit:FireServer(part, {}) end)
            end
        end
        return
    end
    pcall(function()
        VirtualUser:CaptureController()
        VirtualUser:ClickButton1(Vector2.new(0, 0))
    end)
end

local function BringMobsNear(anchorPos, targetName)
    if not Cfg.Combat.BringMobs then return 0 end
    local enemies = workspace:FindFirstChild("Enemies")
    if not enemies then return 0 end
    local count = 0
    for _, mob in ipairs(enemies:GetChildren()) do
        if mob:IsA("Model") and (not targetName or mob.Name == targetName) then
            local hum = mob:FindFirstChildOfClass("Humanoid")
            local hrp = mob:FindFirstChild("HumanoidRootPart")
            if hum and hum.Health > 0 and hrp and (hrp.Position - anchorPos).Magnitude <= Cfg.Combat.BringRadius then
                hrp.CFrame = CFrame.new(anchorPos)
                count = count + 1
            end
        end
    end
    return count
end

-- ============================================================================
-- 7. TARGETED SERVER HOP, BANANAHUB RELAY & 2.5s POST-JOIN VERIFIER
-- ============================================================================
local TargetedHop = {
    VisitedJobIds = {},
    LockedServer = false,
    TeleportHooked = false,
}

function TargetedHop.ClassifyEventName(name)
    local s = string.lower((typeof(name) == "string" and name) or "")
    if s == "" then return "UNKNOWN" end
    if string.find(s, "rip_indra", 1, true) or string.find(s, "indra", 1, true) then return "RIP_INDRA" end
    if string.find(s, "full moon", 1, true) or string.find(s, "fullmoon", 1, true) then return "FULL_MOON" end
    if string.find(s, "dough king", 1, true) then return "DOUGH_KING" end
    if string.find(s, "soul reaper", 1, true) then return "SOUL_REAPER" end
    if string.find(s, "cake queen", 1, true) then return "CAKE_QUEEN" end
    if string.find(s, "pirate raid", 1, true) or string.find(s, "castle", 1, true) then return "PIRATE_RAID" end
    if string.find(s, "darkbeard", 1, true) then return "DARKBEARD" end
    if string.find(s, "tyrant", 1, true) then return "TYRANT_SKIES" end
    if string.find(s, "sword", 1, true) or string.find(s, "oroshi", 1, true) or string.find(s, "saishi", 1, true)
        or string.find(s, "shizu", 1, true) or string.find(s, "wando", 1, true) or string.find(s, "saddi", 1, true)
        or string.find(s, "shisui", 1, true) or string.find(s, "near4hours", 1, true) then
        return "LEGENDARY_SWORD_DEALER"
    end
    if string.find(s, "mirage", 1, true) then return "MIRAGE_ISLAND" end
    if string.find(s, "snow white", 1, true) or string.find(s, "winter sky", 1, true)
        or string.find(s, "pure red", 1, true) or string.find(s, "haki", 1, true) then
        return "HAKI_COLOR"
    end
    if string.find(s, "cursed captain", 1, true) then return "CURSED_CAPTAIN" end
    if string.find(s, "cake prince", 1, true) then return "CAKE_PRINCE" end
    if string.find(s, "awakened", 1, true) then return "U30_AWAKENED:" .. name end
    return string.upper(name)
end

local function doHttpRequest(req)
    if State.ExpansionHooks and typeof(State.ExpansionHooks.HttpRequestOverride) == "function" then
        return State.ExpansionHooks.HttpRequestOverride(req)
    end
    if Caps.request then
        local ok, resp = pcall(Caps.request, req)
        if ok and typeof(resp) == "table" then
            return resp
        end
    end
    if (req.Method or "GET") == "GET" then
        local okHs, body = pcall(function()
            return HttpService:GetAsync(req.Url)
        end)
        if okHs then
            return { StatusCode = 200, Body = body }
        end
    end
    return nil
end

local function doHttpGet(url)
    return doHttpRequest({ Url = url, Method = "GET" })
end

function TargetedHop.PruneVisited()
    local ttlSec = (Cfg.TargetedServerHop.VisitedJobIdTTLMinutes or 20) * 60
    local now = os.time()
    for jid, ts in pairs(TargetedHop.VisitedJobIds) do
        if (now - (tonumber(ts) or 0)) > ttlSec then
            TargetedHop.VisitedJobIds[jid] = nil
        end
    end
end

function TargetedHop.MarkVisited(jobId)
    if typeof(jobId) == "string" and jobId ~= "" then
        TargetedHop.VisitedJobIds[jobId] = os.time()
    end
end

function TargetedHop.CheckRelayHealth()
    if not Cfg.TargetedServerHop.UseLocalRelay then
        State.RelayStatus.status = "DISABLED"
        State.RelayStatus.connected = false
        return false, State.RelayStatus
    end
    local base = (Cfg.TargetedServerHop.RelayBaseUrl or "http://127.0.0.1:8765"):gsub("/+$", "")
    local resp = doHttpGet(base .. "/health")
    if not resp or tonumber(resp.StatusCode) ~= 200 or typeof(resp.Body) ~= "string" then
        State.RelayStatus.status = "OFFLINE"
        State.RelayStatus.connected = false
        State.RelayStatus.warning = "Relay offline — Tier 2 Public Fallback active"
        return false, State.RelayStatus
    end
    local okJson, parsed = pcall(function() return HttpService:JSONDecode(resp.Body) end)
    if not okJson or typeof(parsed) ~= "table" then
        State.RelayStatus.status = "BAD_JSON"
        State.RelayStatus.connected = false
        return false, State.RelayStatus
    end
    State.RelayStatus.status = tostring(parsed.status or "UNKNOWN")
    State.RelayStatus.connected = parsed.connected == true
    State.RelayStatus.loggedIn = parsed.loggedIn == true
    State.RelayStatus.cachedCount = tonumber(parsed.cachedCount) or 0
    State.RelayStatus.lastEventAt = tostring(parsed.lastEventAt or "")
    State.RelayStatus.user = tostring(parsed.user or "")
    if State.RelayStatus.status == "CF_EXPIRED" or State.RelayStatus.status == "SESSION_EXPIRED" then
        State.RelayStatus.warning = State.RelayStatus.status .. " — refresh .env cookies; using Tier 2 fallback"
        return false, State.RelayStatus
    end
    State.RelayStatus.warning = ""
    return State.RelayStatus.connected and State.RelayStatus.loggedIn, State.RelayStatus
end

function TargetedHop.FetchRelayCandidates(targetTag, placeIdOpt)
    TargetedHop.PruneVisited()
    local healthy = TargetedHop.CheckRelayHealth()
    if not healthy then
        return {}, State.RelayStatus.status
    end
    local base = (Cfg.TargetedServerHop.RelayBaseUrl or "http://127.0.0.1:8765"):gsub("/+$", "")
    local url = string.format(
        "%s/jobids?target=%s&max_players=%d&max_age=%d",
        base,
        HttpService:UrlEncode(tostring(targetTag or "ALL")),
        Cfg.TargetedServerHop.MaxPlayersPerServer,
        Cfg.TargetedServerHop.MaxEventAgeSeconds
    )
    if placeIdOpt and tonumber(placeIdOpt) then
        url = url .. "&placeid=" .. tostring(placeIdOpt)
    end
    local resp = doHttpGet(url)
    if not resp or tonumber(resp.StatusCode) ~= 200 or typeof(resp.Body) ~= "string" then
        return {}, "RELAY_HTTP_ERROR"
    end
    local ok, list = pcall(function() return HttpService:JSONDecode(resp.Body) end)
    if not ok or typeof(list) ~= "table" then
        return {}, "RELAY_BAD_JSON"
    end
    local out = {}
    for _, entry in ipairs(list) do
        if typeof(entry) == "table" and typeof(entry.jobid) == "string" and entry.jobid ~= "" then
            local pid = tonumber(entry.placeid) or game.PlaceId
            local players = tonumber(entry.Players) or 0
            if entry.jobid ~= game.JobId and not TargetedHop.VisitedJobIds[entry.jobid] and players <= Cfg.TargetedServerHop.MaxPlayersPerServer then
                -- Ignore originalJobid completely; use entry.jobid + entry.placeid directly
                table.insert(out, {
                    jobid = entry.jobid,
                    placeid = pid,
                    name = tostring(entry.name or ""),
                    Players = players,
                    source = "BananaHubRelay",
                })
            end
        end
    end
    return out, "OK"
end

function TargetedHop.FetchPublicFallbackCandidates(placeId)
    TargetedHop.PruneVisited()
    local pid = tonumber(placeId) or game.PlaceId
    local url = string.format("https://games.roblox.com/v1/games/%d/servers/Public?sortOrder=Asc&limit=100", pid)
    local resp = doHttpGet(url)
    if not resp or tonumber(resp.StatusCode) ~= 200 or typeof(resp.Body) ~= "string" then
        return {}
    end
    local ok, decoded = pcall(function() return HttpService:JSONDecode(resp.Body) end)
    if not ok or typeof(decoded) ~= "table" or typeof(decoded.data) ~= "table" then
        return {}
    end
    local out = {}
    for _, srv in ipairs(decoded.data) do
        if typeof(srv) == "table" and typeof(srv.id) == "string" then
            local playing = tonumber(srv.playing) or 0
            local maxP = tonumber(srv.maxPlayers) or 12
            if srv.id ~= game.JobId and playing < maxP and playing <= Cfg.TargetedServerHop.MaxPlayersPerServer and not TargetedHop.VisitedJobIds[srv.id] then
                table.insert(out, {
                    jobid = srv.id,
                    placeid = pid,
                    name = "PublicFallback",
                    Players = playing,
                    source = "RobloxPublicAPI",
                })
            end
        end
    end
    return out
end

function TargetedHop.VerifyTargetLive(targetTag)
    local tag = string.upper(tostring(targetTag or ""))
    local enemies = workspace:FindFirstChild("Enemies")
    local map = workspace:FindFirstChild("Map")

    local function hasBoss(pattern)
        if enemies then
            for _, m in ipairs(enemies:GetChildren()) do
                if string.find(string.lower(m.Name), pattern, 1, true) then
                    local h = m:FindFirstChildOfClass("Humanoid")
                    if not h or h.Health > 0 then
                        return true
                    end
                end
            end
        end
        for _, m in ipairs(ReplicatedStorage:GetChildren()) do
            if string.find(string.lower(m.Name), pattern, 1, true) then
                return true
            end
        end
        return false
    end

    if tag == "RIP_INDRA" then
        if hasBoss("rip_indra") then return true end
        local wf = map and map:FindFirstChild("Waterfall")
        local door = wf and wf:FindFirstChild("TushitaDoor")
        if door and door:GetAttribute("Open") == true then return true end
        return false
    elseif tag == "FULL_MOON" then
        local night = Lighting.ClockTime >= 18 or Lighting.ClockTime < 5
        local sky = Lighting:FindFirstChildOfClass("Sky")
        local moonTex = sky and tostring(sky.MoonTextureId or "") or ""
        return night and string.find(moonTex, "9709149431", 1, true) ~= nil
    elseif tag == "DOUGH_KING" then
        return hasBoss("dough king")
    elseif tag == "SOUL_REAPER" then
        return hasBoss("soul reaper")
    elseif tag == "CAKE_QUEEN" then
        return hasBoss("cake queen")
    elseif tag == "DARKBEARD" then
        return hasBoss("darkbeard")
    elseif tag == "CURSED_CAPTAIN" then
        return hasBoss("cursed captain")
    elseif tag == "CAKE_PRINCE" then
        return hasBoss("cake prince")
    elseif tag == "TYRANT_SKIES" then
        return hasBoss("tyrant")
    elseif tag == "PIRATE_RAID" then
        return workspace:GetAttribute("PirateRaidActive") == true or hasBoss("pirate") and (map and map:FindFirstChild("Castle on the Sea") ~= nil)
    elseif tag == "MIRAGE_ISLAND" then
        return (map and map:FindFirstChild("Mirage Island") ~= nil)
            or (workspace:FindFirstChild("_WorldOrigin") and workspace._WorldOrigin:FindFirstChild("Locations") and workspace._WorldOrigin.Locations:FindFirstChild("Mirage Island") ~= nil)
    elseif tag == "LEGENDARY_SWORD_DEALER" then
        local npcs = workspace:FindFirstChild("NPCs")
        return (npcs and npcs:FindFirstChild("Legendary Sword Dealer") ~= nil)
            or (ReplicatedStorage:FindFirstChild("LegendarySwordDealer") ~= nil)
    elseif tag == "HAKI_COLOR" then
        local npcs = workspace:FindFirstChild("NPCs")
        return (npcs and (npcs:FindFirstChild("Master of Auras") ~= nil or npcs:FindFirstChild("Barista") ~= nil))
    elseif string.find(tag, "^U30_AWAKENED") then
        return hasBoss("awakened")
    end
    return false
end

function TargetedHop.TeleportToCandidate(candidate, targetTag, hopState)
    local allowed, reason = CanResetOrHop()
    if not allowed then
        pushLog("Server Hop blocked by RareItemGuard: " .. tostring(reason))
        return false, "RareItemGuard:" .. tostring(reason)
    end
    if not candidate or not candidate.jobid or not candidate.placeid then
        return false, "Invalid candidate"
    end

    hopState = hopState or safeReadJSON(HOP_STATE_PATH, { visited = {}, consecutive = 0 })
    hopState.pendingTarget = targetTag
    hopState.expectedPlaceId = candidate.placeid
    hopState.expectedJobId = candidate.jobid
    hopState.consecutive = (tonumber(hopState.consecutive) or 0) + 1
    hopState.visited = TargetedHop.VisitedJobIds
    hopState.timestamp = os.time()
    safeWriteJSON(HOP_STATE_PATH, hopState)

    if Cfg.TargetedServerHop.AutoQueueOnTeleport and Caps.queue_on_teleport and Cfg.TargetedServerHop.LoaderReExecScript ~= "" then
        pcall(Caps.queue_on_teleport, Cfg.TargetedServerHop.LoaderReExecScript)
    end

    local tpFn = State.ExpansionHooks and State.ExpansionHooks.TeleportOverride
    if typeof(tpFn) == "function" then
        local ok, err = pcall(tpFn, tonumber(candidate.placeid), tostring(candidate.jobid), LocalPlayer)
        return ok, err
    end

    local ok, err = pcall(function()
        TeleportService:TeleportToPlaceInstance(tonumber(candidate.placeid), tostring(candidate.jobid), LocalPlayer)
    end)
    return ok, err
end

function TargetedHop.HopForTarget(targetTag, placeIdOpt)
    if not Cfg.TargetedServerHop.Enabled then
        return false, "Disabled"
    end
    local allowed, reason = CanResetOrHop()
    if not allowed then
        return false, "RareItemGuard:" .. tostring(reason)
    end

    local hopState = safeReadJSON(HOP_STATE_PATH, { visited = {}, consecutive = 0 })
    if typeof(hopState.visited) == "table" then
        for jid, ts in pairs(hopState.visited) do
            TargetedHop.VisitedJobIds[jid] = TargetedHop.VisitedJobIds[jid] or ts
        end
    end

    if (tonumber(hopState.consecutive) or 0) >= Cfg.TargetedServerHop.MaxConsecutiveHopsPerTask then
        hopState.consecutive = 0
        safeWriteJSON(HOP_STATE_PATH, hopState)
        return false, "MaxConsecutiveHopsPerTask reached"
    end

    local candidates = {}
    if Cfg.TargetedServerHop.Mode ~= "PublicFallbackOnly" then
        candidates = TargetedHop.FetchRelayCandidates(targetTag, placeIdOpt)
    end
    if #candidates == 0 and Cfg.TargetedServerHop.Mode ~= "RelayOnly" then
        candidates = TargetedHop.FetchPublicFallbackCandidates(placeIdOpt or game.PlaceId)
    end
    if #candidates == 0 then
        return false, "No candidates available"
    end

    local chosen = candidates[1]
    pushLog(string.format("Hopping [%s] -> place=%d job=%s (%s)", tostring(targetTag), chosen.placeid, chosen.jobid, chosen.source))
    return TargetedHop.TeleportToCandidate(chosen, targetTag, hopState)
end

function TargetedHop.RunPostJoinVerifier()
    local hopState = safeReadJSON(HOP_STATE_PATH, nil)
    if not hopState or not hopState.pendingTarget then
        return false, "NoPendingHop"
    end
    if typeof(hopState.visited) == "table" then
        for jid, ts in pairs(hopState.visited) do
            TargetedHop.VisitedJobIds[jid] = TargetedHop.VisitedJobIds[jid] or ts
        end
    end

    task.wait(Cfg.TargetedServerHop.VerifyDelaySeconds or 2.5)
    local live = TargetedHop.VerifyTargetLive(hopState.pendingTarget)
    if live then
        TargetedHop.LockedServer = true
        local matchedTarget = hopState.pendingTarget
        hopState.pendingTarget = nil
        hopState.consecutive = 0
        safeWriteJSON(HOP_STATE_PATH, hopState)
        pushLog("Verifier LOCKED server for " .. tostring(matchedTarget))
        return true, matchedTarget
    else
        TargetedHop.LockedServer = false
        if game.JobId ~= "" then
            TargetedHop.MarkVisited(game.JobId)
        end
        if hopState.expectedJobId then
            TargetedHop.MarkVisited(hopState.expectedJobId)
        end
        local missingTarget = hopState.pendingTarget
        hopState.visited = TargetedHop.VisitedJobIds
        safeWriteJSON(HOP_STATE_PATH, hopState)
        pushLog("Verifier missed " .. tostring(missingTarget) .. " -> hopping next")
        local ok, res = TargetedHop.HopForTarget(missingTarget, nil)
        return false, ok and "HoppedNext" or tostring(res)
    end
end

if not TargetedHop.TeleportHooked then
    TargetedHop.TeleportHooked = true
    trackConn(TeleportService.TeleportInitFailed:Connect(function(_player, _result, errMsg)
        local hopState = safeReadJSON(HOP_STATE_PATH, {})
        if hopState.expectedJobId then
            TargetedHop.MarkVisited(hopState.expectedJobId)
        end
        hopState.visited = TargetedHop.VisitedJobIds
        safeWriteJSON(HOP_STATE_PATH, hopState)
        pushLog("TeleportInitFailed: " .. tostring(errMsg) .. " -> retrying in 1.2s")
        if hopState.pendingTarget and not State.Unloaded then
            task.delay(1.2, function()
                if not State.Unloaded then
                    TargetedHop.HopForTarget(hopState.pendingTarget, hopState.expectedPlaceId)
                end
            end)
        end
    end))
end

-- ============================================================================
-- 8. AUTOMATION SUBSYSTEMS (CODES, BONES, HAKI, TTK, RACES, MELEES, WORLD)
-- ============================================================================

-- 8.1 2x EXP Codes & Bone Roll Manager
local ExpManager = {}

function ExpManager.IsStatResetCode(code)
    if typeof(code) ~= "string" then return true end
    local lower = string.lower(code)
    if STAT_RESET_BLOCKLIST[lower] then return true end
    if string.find(lower, "reset", 1, true) then return true end
    return false
end

function ExpManager.RedeemCodesTick()
    if not Cfg.ExpBoosters.AutoRedeem2xExpCodes then
        return 0
    end
    if Cfg.ExpBoosters.OnlyRedeemWhenBelowLv2800 and State.Level >= 2800 then
        return 0
    end
    if Cfg.ExpBoosters.RedeemMode == "SmartSequential" and State.DoubleExpSeconds >= 300 then
        return 0
    end

    local pool = {}
    for _, c in ipairs(EXP_CODES_17) do table.insert(pool, c) end
    for _, c in ipairs(Cfg.ExpBoosters.ExtraCustomCodes) do table.insert(pool, c) end

    local redeemedNow = 0
    for _, code in ipairs(pool) do
        if Cfg.ExpBoosters.NeverAutoRedeemStatReset and ExpManager.IsStatResetCode(code) then
            continue
        end
        if not State.CodesRedeemed[code] then
            local ok, res = InvokeRedeem(code)
            if ok then
                State.CodesRedeemed[code] = true
                redeemedNow = redeemedNow + 1
                savePersistentState()
                pushLog("Redeemed 2x EXP code: " .. code .. " (" .. tostring(res) .. ")")
                if Cfg.ExpBoosters.RedeemMode == "SmartSequential" then
                    break
                end
            end
        end
    end
    return redeemedNow
end

function ExpManager.ProcessBone2xExp()
    if not Cfg.ExpBoosters.AutoBone2xExp then
        return false, "Disabled"
    end
    if Cfg.ExpBoosters.StopBone2xExpAtLv2800 and State.Level >= 2800 then
        return false, "Level >= 2800"
    end
    if Cfg.ExpBoosters.BoneRollOnlyWhenNo2xExp and State.DoubleExpSeconds > 0 then
        return false, "Active 2x EXP"
    end
    if State.CurrentSea ~= 3 then
        return false, "Requires Sea 3"
    end

    local ok, r1, r2 = InvokeCommF("Bones", "Check")
    if not ok then return false, "CommF_ failed" end
    local bones, rollsLeft = 0, 0
    if typeof(r1) == "table" then
        bones = tonumber(r1.Bones or r1.bones) or 0
        rollsLeft = tonumber(r1.RollsLeft or r1.rollsLeft) or 0
    else
        bones = tonumber(r1) or 0
        rollsLeft = tonumber(r2) or 0
    end
    State.Bones = bones
    State.BoneRollsLeft = rollsLeft

    if rollsLeft <= 0 then
        return false, "0 rolls remaining"
    end

    while State.BoneRollsLeft > 0 and State.DoubleExpSeconds <= 0 and not State.Unloaded do
        if State.Bones < 50 then
            -- Farm Haunted Castle bones up to reserve / 50
            State.ActiveTask = "Farming Haunted Castle Bones (2x EXP)"
            local enemies = workspace:FindFirstChild("Enemies")
            local targetMob = enemies and (enemies:FindFirstChild("Reborn Skeleton") or enemies:FindFirstChild("Living Zombie") or enemies:FindFirstChild("Demonic Soul"))
            if targetMob then
                PerformFastAttack(targetMob)
            end
            local okRecheck, nb = InvokeCommF("Bones", "Check")
            if okRecheck then
                State.Bones = typeof(nb) == "table" and (tonumber(nb.Bones) or State.Bones) or (tonumber(nb) or State.Bones)
            end
            if State.Bones < 50 then
                break
            end
        end

        local okBuy, rollRes = InvokeCommF("Bones", "Buy", 1, 1)
        if not okBuy then break end
        State.Bones = math.max(0, State.Bones - 50)
        State.BoneRollsLeft = math.max(0, State.BoneRollsLeft - 1)
        if typeof(rollRes) == "table" and (rollRes.Exp or rollRes.DoubleExp) then
            State.DoubleExpSeconds = tonumber(rollRes.DoubleExpSeconds) or 600
            pushLog("Death King rolled 2x EXP!")
            break
        elseif typeof(rollRes) == "string" and string.find(string.lower(rollRes), "exp", 1, true) then
            State.DoubleExpSeconds = 600
            pushLog("Death King rolled 2x EXP!")
            break
        end
        task.wait(0.05)
    end

    return State.DoubleExpSeconds > 0, (State.DoubleExpSeconds > 0) and "2xEXP_Obtained" or "OutOfRollsOrBones"
end

-- 8.2 Fruit Strategy (Sea 1 Light>Magma, Sea 2/3 Buddha + Awaken + World Snipe Guard)
local FruitManager = {}

function FruitManager.ScoreSea1Fruit(fruitName)
    local canon = normalizeAlias(fruitName)
    if canon == "Light-Light" then return 100 end
    if canon == "Magma-Magma" then return 60 end
    return 0
end

function FruitManager.ShouldUpgradeFruit(currentFruit, candidateFruit, sea)
    if State.FruitSwitchLock then
        return false, "FruitSwitchLock active (Advanced Combat)"
    end
    local cur = normalizeAlias(currentFruit)
    local cand = normalizeAlias(candidateFruit)
    local custom = Cfg.FruitStrategy.CustomPriorityFruits
    if typeof(custom) == "table" and #custom > 0 then
        local curRank, candRank = math.huge, math.huge
        for idx, name in ipairs(custom) do
            local canon = normalizeAlias(name)
            if canon == cur and idx < curRank then curRank = idx end
            if canon == cand and idx < candRank then candRank = idx end
        end
        if candRank < curRank then
            return true, "CustomFruitEatPriority"
        elseif curRank < math.huge then
            return false, "CurrentFruitHigherOrEqualCustomPriority"
        end
    end
    if sea == 1 then
        local curScore = FruitManager.ScoreSea1Fruit(cur)
        local candScore = FruitManager.ScoreSea1Fruit(cand)
        return candScore > curScore, (candScore > curScore) and "Sea1Upgrade" or "NoDowngrade"
    else
        if cur == "Buddha-Buddha" then
            return false, "Already Buddha"
        end
        return cand == "Buddha-Buddha", "PreferBuddha"
    end
end

function FruitManager.CheckAndManageFruits()
    if Cfg.FruitStrategy.EatFruitFromStorage and not State.FruitSwitchLock then
        local candidates = (typeof(Cfg.FruitStrategy.CustomPriorityFruits) == "table" and #Cfg.FruitStrategy.CustomPriorityFruits > 0)
            and Cfg.FruitStrategy.CustomPriorityFruits
            or (State.CurrentSea == 1 and Cfg.FruitStrategy.Sea1PriorityFruits or Cfg.FruitStrategy.Sea2PriorityFruits)
        for _, rawName in ipairs(candidates) do
            local fName = normalizeAlias(rawName)
            if fName ~= "" and FruitManager.ShouldUpgradeFruit(State.Fruit, fName, State.CurrentSea) then
                local okLoad, loaded = InvokeCommF("LoadFruit", fName)
                if okLoad and loaded then
                    InvokeCommF("EatFruit", fName)
                    pushLog("Loaded & ate priority fruit from storage: " .. fName)
                    break
                end
            end
        end
    end

    if Cfg.FruitStrategy.AutoStoreFruits then
        local bp = LocalPlayer:FindFirstChild("Backpack")
        if bp then
            for _, tool in ipairs(bp:GetChildren()) do
                if tool:IsA("Tool") and string.find(tool.Name, "Fruit", 1, true) then
                    local okEat, shouldEat = false, false
                    okEat, shouldEat = true, FruitManager.ShouldUpgradeFruit(State.Fruit, tool.Name:gsub(" Fruit", ""), State.CurrentSea)
                    if okEat and shouldEat then
                        pcall(function() tool.Parent = LocalPlayer.Character end)
                        InvokeCommF("EatFruit", tool.Name)
                    else
                        local base = tool.Name:gsub(" Fruit", "")
                        InvokeCommF("StoreFruit", base .. "-" .. base, tool)
                    end
                end
            end
        end
    end

    if Cfg.FruitStrategy.AutoRollGacha and State.Level >= 50 then
        local reservedForTTK = (State.CurrentSea == 2 and Cfg.TTKManager.ReserveBeliForTTK and not HasItem("True Triple Katana"))
        local minBeli = reservedForTTK and 2500000 or 200000
        if State.Beli >= minBeli then
            InvokeCommF("Cousin", "Buy")
        end
    end

    if Cfg.FruitStrategy.AutoBuyDealerStock and not State.FruitSwitchLock then
        local okStock, stock = InvokeCommF("GetFruits")
        if okStock and typeof(stock) == "table" then
            for _, f in ipairs(stock) do
                if typeof(f) == "table" and f.OnSale then
                    local fName = normalizeAlias(f.Name or "")
                    if FruitManager.ShouldUpgradeFruit(State.Fruit, fName, State.CurrentSea) then
                        InvokeCommF("PurchaseRawFruit", fName, false)
                        break
                    end
                end
            end
        end
    end

    -- Awaken Buddha [Z] at Lv 1100+
    if Cfg.FruitStrategy.AutoAwakenBuddhaZ and State.Level >= 1100 and State.CurrentSea >= 2 and State.Fruit == "Buddha-Buddha" then
        if not State.Flags["Buddha_Z_Awakened"] then
            local okAwk, res = InvokeCommF("Awakener", "Check")
            if okAwk and res == true then
                InvokeCommF("Awakener", "Awaken")
                State.Flags["Buddha_Z_Awakened"] = true
                savePersistentState()
            end
        end
    end
end

-- 8.3 Safe World Fruit & Berry Collector (Protected by InterruptGuard)
local Collector = {}

function Collector.CollectWorldFruitsAndBerries()
    if not Cfg.SmartKaitun.AutoCollectFruitsAndBerries then
        return false, "Disabled"
    end
    if Cfg.SmartKaitun.InterruptGuard then
        local locked, lockReason = IsCriticalTaskActive()
        if locked then
            return false, "BlockedByCriticalTask:" .. tostring(lockReason)
        end
    end

    local collected = 0
    -- Scan Workspace for spawned Fruits & Berry Bushes
    for _, obj in ipairs(workspace:GetChildren()) do
        if obj:IsA("Tool") and string.find(obj.Name, "Fruit", 1, true) then
            local handle = obj:FindFirstChild("Handle")
            if handle and handle:IsA("BasePart") then
                TweenToPosition(handle.CFrame)
                if Caps.firetouchinterest and LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart") then
                    pcall(Caps.firetouchinterest, LocalPlayer.Character.HumanoidRootPart, handle, 0)
                    pcall(Caps.firetouchinterest, LocalPlayer.Character.HumanoidRootPart, handle, 1)
                end
                collected = collected + 1
            end
        end
    end

    local berryBushes = workspace:FindFirstChild("Berries") or workspace:FindFirstChild("BerryBushes")
    if berryBushes then
        for _, bush in ipairs(berryBushes:GetDescendants()) do
            if bush:IsA("ProximityPrompt") or bush:GetAttribute("HasBerry") == true then
                local part = bush:IsA("BasePart") and bush or (bush.Parent and bush.Parent:IsA("BasePart") and bush.Parent)
                if part then
                    TweenToPosition(part.CFrame + Vector3.new(0, 3, 0))
                    if bush:IsA("ProximityPrompt") and Caps.fireproximityprompt then
                        pcall(Caps.fireproximityprompt, bush)
                    else
                        InvokeCommF("CollectBerry", part.Name)
                    end
                    collected = collected + 1
                end
            end
        end
    end

    return collected > 0, collected > 0 and ("Collected:" .. collected) or "NoneSpawned"
end

-- 8.4 Haki System (Core + Citizen Quest + Instinct V2 + Rainbow + Aura Colors + Barista Berry Craft)
local HakiManager = {}

function HakiManager.RunHakiTick()
    if Cfg.HakiSystem.AutoBuyCoreHaki then
        if not State.Haki.Geppo and State.Beli >= 10000 then
            local ok = InvokeCommF("BuyHaki", "Geppo")
            if ok then State.Haki.Geppo = true end
        end
        if not State.Haki.Buso and State.Beli >= 25000 then
            local ok = InvokeCommF("BuyHaki", "Buso")
            if ok then State.Haki.Buso = true end
        end
        if not State.Haki.Soru and State.Beli >= 100000 then
            local ok = InvokeCommF("BuyHaki", "Soru")
            if ok then State.Haki.Soru = true end
        end
        if not State.Haki.Ken and State.Level >= 300 and State.Beli >= 750000 then
            local ok = InvokeCommF("BuyHaki", "Ken")
            if ok then State.Haki.Ken = true end
        end
    end

    -- Auto-enable Buso & Ken for training
    if Cfg.HakiSystem.AutoTrainAuraStage5 and Cfg.Combat.AutoBuso and State.Haki.Buso then
        local char = LocalPlayer.Character
        if char and not char:FindFirstChild("HasBuso") then
            InvokeCommF("Buso")
        end
    end

    if Cfg.HakiSystem.AutoTrainInstinctV1 and Cfg.Combat.AutoKen and State.Haki.Ken then
        if LocalPlayer:GetAttribute("KenActive") ~= true then
            InvokeCommF("KenTalk", "Start")
        end
    end

    -- Citizen Quest (Lv 1800+, Floating Turtle -> Musketeer Hat)
    if Cfg.HakiSystem.AutoCitizenQuest and State.Level >= 1800 and State.CurrentSea == 3 and not HasItem("Musketeer Hat") then
        local ok, progress = InvokeCommF("CitizenQuestProgress", "Check")
        if ok then
            if progress == 0 then
                InvokeCommF("CitizenQuestProgress", "Start")
            elseif progress == 2 then
                InvokeCommF("CitizenQuestProgress", "Complete")
                markInventoryItem("Musketeer Hat", 0, 1, "Accessory")
                State.Haki.CitizenQuest = true
            end
        end
    end

    -- Instinct V2 (Lv 1800+, 5k Ken XP, Musketeer Hat, Hungry Man)
    if Cfg.HakiSystem.AutoInstinctV2 and State.Level >= 1800 and HasItem("Musketeer Hat") and not State.Haki.InstinctV2 and State.Beli >= 5000000 then
        local ok, status = InvokeCommF("KenTalk2", "Progress")
        if ok and status == "Ready" then
            InvokeCommF("KenTalk2", "Buy")
            State.Haki.InstinctV2 = true
        end
    end

    -- Rainbow Haki (Horned Man Lv 1950+)
    if Cfg.HakiSystem.AutoRainbowHaki and State.Level >= 1950 and State.CurrentSea == 3 and not State.Haki.RainbowHaki then
        local ok, prog = InvokeCommF("HornedMan", "Check")
        if ok and prog == "Done" then
            State.Haki.RainbowHaki = true
        elseif ok and prog == "Start" then
            InvokeCommF("HornedMan", "Bet")
        end
    end

    -- Buy Haki Colors from Master of Auras (prioritize Pure Red, Snow White, Winter Sky)
    if Cfg.HakiSystem.AutoBuyHakiColors and State.Fragments >= 7500 then
        local okDealer, colorSelling = InvokeCommF("ColorsDealer", "1")
        if okDealer and typeof(colorSelling) == "string" and colorSelling ~= "" then
            for _, targetColor in ipairs(HAKI_COLORS_TARGET) do
                if string.lower(colorSelling) == string.lower(targetColor) and not State.Haki.Colors[targetColor] then
                    InvokeCommF("ColorsDealer", "2")
                    State.Haki.Colors[targetColor] = true
                    State.ActiveItemTask = "Bought Aura Color: " .. targetColor
                    pushLog("Bought Haki Color: " .. targetColor)
                    break
                end
            end
        end
    end

    -- Craft missing Haki Colors with Berries at Barista Cousin (respecting InterruptGuard)
    if Cfg.HakiSystem.AutoCraftHakiWithBerries and not IsCriticalTaskActive() then
        for _, targetColor in ipairs(HAKI_COLORS_TARGET) do
            if not State.Haki.Colors[targetColor] then
                local okCraft, craftRes = InvokeCommF("BaristaCousin", "Craft", targetColor)
                if okCraft and craftRes == true then
                    State.Haki.Colors[targetColor] = true
                    State.ActiveItemTask = "Crafted Aura Color: " .. targetColor
                    pushLog("Crafted Haki Color via Berries: " .. targetColor)
                    break
                end
            end
        end
    end
end

-- 8.5 Smart TTK Sword Buyer (Oroshi / Saishi / Shizu -> True Triple Katana)
local TTKManager = {}

function TTKManager.RunTick()
    if not Cfg.TTKManager.AutoBuyLegendarySwords then
        return false, "Disabled"
    end
    if HasItem("True Triple Katana") then
        return true, "TTK_Owned"
    end

    local missing = {}
    local allMastered = true
    for _, swordName in ipairs(TTK_SWORDS) do
        if not HasItem(swordName) then
            table.insert(missing, swordName)
            allMastered = false
        elseif GetItemMastery(swordName) < 300 then
            allMastered = false
        end
    end

    if #missing > 0 and State.Beli >= 2000000 and not IsCriticalTaskActive() then
        local okStock, availableSword = InvokeCommF("LegendarySwordDealer", "1")
        if okStock and typeof(availableSword) == "string" then
            local canon = normalizeAlias(availableSword)
            if not HasItem(canon) then
                local okBuy = InvokeCommF("LegendarySwordDealer", "2")
                if okBuy then
                    markInventoryItem(canon, 0, 1, "Sword")
                    State.ActiveItemTask = "TTK Sword Bought: " .. canon
                    pushLog("Bought TTK Sword: " .. canon)
                    return true, "Bought:" .. canon
                end
            end
        end
    end

    if Cfg.TTKManager.AutoMastery300AndCraft and #missing == 0 and allMastered and State.Beli >= 2000000 then
        local okCraft, crafted = InvokeCommF("MysteriousMan", "Buy")
        if okCraft and crafted then
            markInventoryItem("True Triple Katana", 0, 1, "Sword")
            State.ActiveItemTask = "Crafted True Triple Katana"
            pushLog("Crafted True Triple Katana!")
            return true, "Crafted_TTK"
        end
    end

    return false, (#missing > 0) and ("Missing:" .. table.concat(missing, ",")) or "Grinding300Mas"
end

-- 8.6 6/6 Classic Races V3 (HARD EXCLUDE Draco) + Slayer Skin + Social Pairing
local RaceManager = {}

function RaceManager.CheckDarkBladeOwned()
    if HasItem("Dark Blade") then return true end
    local ok, owns = pcall(function()
        return MarketplaceService:UserOwnsGamePassAsync(LocalPlayer.UserId, 2747177)
    end)
    return ok and owns == true
end

function RaceManager.FindAltPlayer()
    local altName = (Cfg.SocialPairing.AltUsername or ""):match("^%s*(.-)%s*$")
    if altName == "" then return nil end
    for _, plr in ipairs(Players:GetPlayers()) do
        if plr ~= LocalPlayer and string.lower(plr.Name) == string.lower(altName) then
            return plr
        end
    end
    return nil
end

function RaceManager.RunRaceV3Tick()
    if not Cfg.RacesV3.AutoAll6RacesV3 then
        return false, "Disabled"
    end

    -- Count completed classic races (Draco strictly excluded)
    local doneCount = 0
    local nextTargetRace = nil
    for _, raceName in ipairs(RACES_6) do
        if State.RacesV3Done[raceName] then
            doneCount = doneCount + 1
        elseif not nextTargetRace then
            nextTargetRace = raceName
        end
    end

    -- Slayer Skin puzzle if Dark Blade owned & 4 base races V3
    if Cfg.RacesV3.AutoSlayerSkinIfDarkBlade and not State.SlayerSkinUnlocked and RaceManager.CheckDarkBladeOwned() then
        local base4 = State.RacesV3Done["Human"] and State.RacesV3Done["Rabbit"] and State.RacesV3Done["Shark"] and State.RacesV3Done["Angel"]
        if base4 then
            local okSkin, unlocked = InvokeCommF("DarkBladeSkin", "Unlock")
            if okSkin and unlocked then
                State.SlayerSkinUnlocked = true
                savePersistentState()
                pushLog("Unlocked Dark Blade Slayer Skin!")
            end
        end
    end

    -- All 6/6 complete -> switch back to FinalKeepRace
    if doneCount >= 6 then
        local keep = normalizeAlias(Cfg.RacesV3.FinalKeepRace)
        if State.Race ~= keep and State.Fragments >= 3000 then
            InvokeCommF("BlackbeardReward", "Reroll", "2")
        end
        return true, "6/6_Complete"
    end

    if State.Level < 1000 then
        return false, "WaitLv1000"
    end

    local currentRace = normalizeAlias(State.Race)
    if currentRace == "Draco" or State.RacesV3Done[currentRace] then
        -- Reroll toward missing race
        if State.Fragments >= 3000 then
            local okR, newRace = InvokeCommF("BlackbeardReward", "Reroll", "2")
            if okR and typeof(newRace) == "string" then
                State.Race = normalizeAlias(newRace)
            end
        elseif Cfg.RacesV3.AutoRaidForRaceFrags then
            State.ActiveTask = "Farming Raid Fragments for Race V3"
            SetCriticalTask("InRaid", true)
            InvokeCommF("RaidsNpc", "Select", "Flame")
            SetCriticalTask("InRaid", false)
        end
        return false, "RerollingRace"
    end

    -- V2 via Alchemist (500k Beli)
    local okV2, v2Status = InvokeCommF("Alchemist", "1")
    if okV2 and v2Status == 0 and State.Beli >= 500000 then
        InvokeCommF("Alchemist", "2")
    end

    -- V3 via Wenlocktoad (2M Beli)
    local okV3, v3State = InvokeCommF("Wenlocktoad", "1")

    -- Handle PvP-required races (Angel / Ghoul) via SocialPairing Hybrid while quest is active
    if (currentRace == "Angel" or currentRace == "Ghoul") and State.CurrentSea == 2 and v3State ~= 2 then
        local altPlr = RaceManager.FindAltPlayer()
        if altPlr then
            State.SocialAlert = ""
            SetCriticalTask("SocialPairing", true)
            -- Pair with Alt for kill requirement
            SetCriticalTask("SocialPairing", false)
        elseif Cfg.SocialPairing.Mode == "AltOnly" then
            if Cfg.SocialPairing.ShowUIBannerAlert then
                State.SocialAlert = "Alt '" .. tostring(Cfg.SocialPairing.AltUsername) .. "' not in server for " .. currentRace .. " V3"
            end
            return false, "WaitingForAlt"
        else
            if Cfg.SocialPairing.ShowUIBannerAlert then
                State.SocialAlert = "No Alt found — Hybrid PvP/Bounty mode active for " .. currentRace .. " V3"
            end
        end
    end

    if okV3 and v3State == 2 and State.Beli >= 2000000 then
        local okDone = InvokeCommF("Wenlocktoad", "2")
        if okDone then
            State.RacesV3Done[currentRace] = true
            savePersistentState()
            pushLog("Completed Race V3: " .. currentRace)
            return true, "Completed:" .. currentRace
        end
    end

    return false, "InProgress:" .. currentRace
end

-- 8.7 12/13 Fighting Styles (HARD EXCLUDE Sanguine Art)
local MeleeManager = {}

function MeleeManager.RunMeleeTick()
    if not Cfg.FightingStyles.AutoChain then
        return false, "Disabled"
    end
    local ownedCount = 0
    local nextStyle = nil

    for _, style in ipairs(FIGHTING_STYLES_12) do
        if HasItem(style.Name) then
            ownedCount = ownedCount + 1
            local targetMas = style.Name == "Dragon Talon" and Cfg.FightingStyles.DragonTalonTargetMastery or style.RequiredMas
            if GetItemMastery(style.Name) < targetMas and not nextStyle then
                nextStyle = style
            end
        elseif not nextStyle then
            if style.Name ~= "Advanced Combat" or Cfg.FightingStyles.AutoAdvancedCombat then
                nextStyle = style
            end
        end
    end

    if not nextStyle then
        return true, "12/12_Complete"
    end

    if nextStyle.Name == "Advanced Combat" and Cfg.FightingStyles.AutoAdvancedCombat and State.Level >= 2800 then
        State.FruitSwitchLock = true
        InvokeCommF("RemoveFruit")
        local okBuy = InvokeCommF("BuyAdvancedCombat")
        if okBuy then
            markInventoryItem("Advanced Combat", 1, 1, "Melee")
            State.FruitSwitchLock = false
            if Cfg.FruitStrategy.RestoreBuddhaAfterCombatV2 then
                InvokeCommF("PurchaseRawFruit", "Buddha-Buddha", false)
            end
            return true, "Unlocked_Advanced_Combat"
        end
    elseif not HasItem(nextStyle.Name) then
        local okBuy = InvokeCommF("Buy" .. nextStyle.Name:gsub("%s+", ""))
        if okBuy then
            markInventoryItem(nextStyle.Name, 1, 1, "Melee")
        end
    end

    if nextStyle.Name == "Dragon Talon" and Cfg.FightingStyles.AutoDragonTalonUpgrades and GetItemMastery("Dragon Talon") >= 500 then
        InvokeCommF("Uzoth", "UpgradeDragonTalon")
    end

    return false, string.format("%d/12 (Next: %s)", ownedCount, nextStyle.Name)
end

-- 8.8 World Events, Summon rip_indra, Mirage V4, Blacksmith/Scrolls, Fishing & Dungeons U29
local WorldEvents = {}

function WorldEvents.CheckFactoryAndPirateRaid()
    if not Cfg.SmartKaitun.AutoFactoryAndPirateRaid then
        return false
    end
    local enemies = workspace:FindFirstChild("Enemies")
    if State.CurrentSea == 2 and enemies and enemies:FindFirstChild("Core") then
        SetCriticalTask("FactoryOrPirateRaid", true)
        State.ActiveTask = "Factory Raid (Sea 2)"
        PerformFastAttack(enemies:FindFirstChild("Core"))
        return true
    end
    if State.CurrentSea == 3 and TargetedHop.VerifyTargetLive("PIRATE_RAID") then
        SetCriticalTask("FactoryOrPirateRaid", true)
        State.ActiveTask = "Pirate Castle Raid (Sea 3)"
        return true
    end
    SetCriticalTask("FactoryOrPirateRaid", false)
    return false
end

function WorldEvents.CheckAutoSummonRipIndra()
    if not Cfg.SmartKaitun.AutoSummonRipIndra or State.CurrentSea ~= 3 then
        return false
    end
    local hasChalice = HasItem("God's Chalice") or (LocalPlayer:FindFirstChild("Backpack") and LocalPlayer.Backpack:FindFirstChild("God's Chalice") ~= nil)
    if not hasChalice then return false end
    if State.Haki.Colors["Pure Red"] and State.Haki.Colors["Snow White"] and State.Haki.Colors["Winter Sky"] then
        State.ActiveTask = "Summoning rip_indra True Form"
        InvokeCommF("ActivateHakiPad", "Pure Red")
        InvokeCommF("ActivateHakiPad", "Snow White")
        InvokeCommF("ActivateHakiPad", "Winter Sky")
        InvokeCommF("SummonRipIndra")
        State.ActiveItemTask = "Summoned rip_indra True Form"
        pushLog("Activated 3 Haki Pads & placed God's Chalice for rip_indra!")
        return true
    end
    return false
end

function WorldEvents.RunMirageAndV4Story()
    if not Cfg.MirageAndV4Story.AutoMirageBlueGear then
        return false, "Disabled"
    end
    if Cfg.MirageAndV4Story.AutoMirrorFractal and not HasItem("Mirror Fractal") and State.Level >= 2200 then
        -- Hunt Dough King when ready
        if TargetedHop.VerifyTargetLive("DOUGH_KING") then
            State.ActiveTask = "Defeating Dough King for Mirror Fractal"
            State.ActiveItemTask = "Dough King -> Mirror Fractal"
            return true, "DoughKingLive"
        end
    end

    if TargetedHop.VerifyTargetLive("MIRAGE_ISLAND") then
        SetCriticalTask("MirageBlueGear", true)
        State.ActiveTask = "Mirage Island V4 (Stock + Moon + Blue Gear)"
        State.ActiveItemTask = "Mirage Moon -> Blue Gear / Lever"

        if Cfg.MirageAndV4Story.AutoSnipeMirageStock then
            local okStock, stock = InvokeCommF("GetFruits", "Mirage")
            if okStock and typeof(stock) == "table" then
                for _, item in ipairs(stock) do
                    if typeof(item) == "table" and item.OnSale then
                        for _, rare in ipairs(Cfg.FruitStrategy.ProtectedRareFruits) do
                            if normalizeAlias(item.Name or "") == rare then
                                InvokeCommF("PurchaseRawFruit", rare, true)
                                pushLog("Sniped Mirage Advanced Dealer Fruit: " .. rare)
                            end
                        end
                    end
                end
            end
        end

        -- Look at Moon & collect Blue Gear
        local cam = workspace.CurrentCamera
        if cam then
            pcall(function()
                cam.CFrame = CFrame.lookAt(cam.CFrame.Position, cam.CFrame.Position + Vector3.new(0, 600, -1000))
            end)
        end
        InvokeCommF("Mirage", "LookMoon")
        local okGear, gearRes = InvokeCommF("Mirage", "CollectBlueGear")
        if okGear and gearRes then
            markInventoryItem("Blue Gear", 1, 1, "Material")
        end

        if Cfg.MirageAndV4Story.AutoPullLever and HasItem("Blue Gear") and HasItem("Mirror Fractal") then
            local okLever = InvokeCommF("TempleOfTime", "PullLever")
            if okLever then
                State.Flags["TempleLeverPulled"] = true
                State.ActiveItemTask = "Temple of Time Lever Pulled (V4)"
                savePersistentState()
                pushLog("Pulled Temple of Time Lever (Race V4 Ready)!")
            end
        end
        SetCriticalTask("MirageBlueGear", false)
        return true, "MirageProcessed"
    end

    SetCriticalTask("MirageBlueGear", false)
    return false, "NoMirage"
end

function WorldEvents.RunBlacksmithAndScrolls()
    if not Cfg.SmartKaitun.AutoBlacksmithAndScrolls then
        return false, "Disabled"
    end
    local priorityWeapons = { "Cursed Dual Katana", "True Triple Katana", "Shark Anchor", "Dragonheart", "Skull Guitar", "Dragonstorm", "Saber" }
    local upgraded = false
    for _, wName in ipairs(priorityWeapons) do
        if HasItem(wName) and not State.Flags["Upgraded_" .. wName] then
            local okUp, upRes = InvokeCommF("Blacksmith", "Upgrade", wName)
            if okUp and upRes then
                State.Flags["Upgraded_" .. wName] = true
                State.ActiveItemTask = "Blacksmith Upgraded: " .. wName
                savePersistentState()
                upgraded = true
                pushLog("Blacksmith upgraded: " .. wName)
                break
            end
        end
    end

    -- Craft Common/Rare/Legendary Scrolls ONLY (HARD EXCLUDE Mythical Scroll)
    local allowedScrolls = { "Common Scroll", "Rare Scroll", "Legendary Scroll" }
    for _, scrollName in ipairs(allowedScrolls) do
        if scrollName ~= "Mythical Scroll" then
            local okCraft, craftRes = InvokeCommF("DragonTalonSage", "CraftScroll", scrollName)
            if okCraft and craftRes then
                markInventoryItem(scrollName, 1, (State.Inventory[scrollName] and State.Inventory[scrollName].Count or 0) + 1, "Material")
                break
            end
        end
    end
    return upgraded, "Checked"
end

function WorldEvents.RunAutoFishing()
    if not Cfg.SmartKaitun.AutoFishing or HasItem("Fishing Trophy") then
        return false, HasItem("Fishing Trophy") and "TrophyOwned" or "Disabled"
    end
    if not HasItem("Fishing Rod") then
        local okRod, gotRod = InvokeCommF("Fisherman", "GetRod")
        if okRod and gotRod then
            markInventoryItem("Fishing Rod", 1, 1, "Material")
        end
    end
    if HasItem("Fishing Rod") then
        State.ActiveTask = "Auto Fishing (Fishing Trophy)"
        State.ActiveItemTask = "Auto Fishing -> Fishing Trophy"
        InvokeCommF("Fishing", "Cast")
        local okFish, fishRes = InvokeCommF("Fishing", "Reel")
        if okFish and typeof(fishRes) == "table" and fishRes.Trophy then
            markInventoryItem("Fishing Trophy", 1, 1, "Accessory")
            pushLog("Unlocked Fishing Trophy!")
            return true, "FishingTrophyUnlocked"
        end
        return true, "Fished"
    end
    return false, "NoRod"
end

function WorldEvents.RunDungeonsU29()
    if not Cfg.DungeonsU29.Enabled or State.Level < 1100 or State.CurrentSea < 2 then
        SetCriticalTask("DungeonRun", false)
        return false, "RequirementsNotMet"
    end
    local okCheck, dState = InvokeCommF("Lucien", "Status")
    if not okCheck then
        return false, "NoLucienRemote"
    end

    if typeof(dState) == "table" and dState.InDungeon then
        SetCriticalTask("DungeonRun", true)
        State.ActiveTask = "Dungeons U29 (Simulation Hub)"

        -- Auto-pick buff cards strictly by AutoPickBuffPriority
        if typeof(dState.BuffChoices) == "table" and #dState.BuffChoices > 0 then
            local chosen = dState.BuffChoices[1]
            local bestRank = 999
            for _, choice in ipairs(dState.BuffChoices) do
                for idx, prio in ipairs(Cfg.DungeonsU29.AutoPickBuffPriority) do
                    if string.find(string.lower(tostring(choice)), string.lower(prio), 1, true) and idx < bestRank then
                        bestRank = idx
                        chosen = choice
                    end
                end
            end
            InvokeCommF("Lucien", "PickBuff", chosen)
            pushLog("Dungeon Buff Picked: " .. tostring(chosen))
        end

        -- AOE Sweep fallback for invisible-mob room softlocks
        if Cfg.DungeonsU29.AOESweepInvisibleFallback and dState.StalledRoom then
            InvokeCommF("DungeonAOESweep", "Room")
            PerformFastAttack(nil)
        end

        SetCriticalTask("DungeonRun", false)
        return true, "DungeonTick"
    end

    if Cfg.DungeonsU29.AutoSpendSimulationData then
        local simData = State.Inventory["Simulation Data"]
        if simData and simData.Count >= 100 then
            local okTrinket, trinketName = InvokeCommF("TrinketExpert", "Roll")
            if okTrinket and typeof(trinketName) == "string" then
                markInventoryItem(trinketName, 1, 1, "Trinket")
                pushLog("Trinket Expert Rolled: " .. trinketName)
            end
        end
    end

    SetCriticalTask("DungeonRun", false)
    return false, "Idle"
end

function WorldEvents.SendWebhook(title, description, colorOpt)
    if not Cfg.Webhook.Enabled or typeof(Cfg.Webhook.Url) ~= "string" then
        return false
    end
    local url = Cfg.Webhook.Url:match("^%s*(.-)%s*$") or ""
    if not string.match(url, "^https?://") then
        return false
    end
    local okJson, body = pcall(function()
        return HttpService:JSONEncode({
            username = "Gemini Kaitun U30",
            embeds = { {
                title = tostring(title or "Gemini Kaitun"),
                description = tostring(description or ""),
                color = tonumber(colorOpt) or 4359668,
                footer = { text = string.format("%s | Lv.%d | Sea %d", tostring(LocalPlayer.Name), tonumber(State.Level) or 1, tonumber(State.CurrentSea) or 1) },
            } },
        })
    end)
    if not okJson or typeof(body) ~= "string" then
        return false
    end
    local resp = doHttpRequest({
        Url = url,
        Method = "POST",
        Headers = { ["Content-Type"] = "application/json" },
        Body = body,
    })
    return resp ~= nil
end

function WorldEvents.HandleKickOrError(errMsg)
    if State.Unloaded or not Cfg.Performance.AutoRejoinOnKick then
        return false
    end
    if typeof(errMsg) ~= "string" or errMsg == "" then
        return false
    end
    local now = os.clock()
    if State._lastRejoinAt and (now - State._lastRejoinAt) < 3 then
        return false
    end
    State._lastRejoinAt = now
    pushLog("Disconnect/Kick detected (" .. tostring(errMsg) .. ") -> auto rejoining...")

    if Cfg.TargetedServerHop.AutoQueueOnTeleport and Caps.queue_on_teleport and Cfg.TargetedServerHop.LoaderReExecScript ~= "" then
        pcall(Caps.queue_on_teleport, Cfg.TargetedServerHop.LoaderReExecScript)
    end
    local ovFn = State.ExpansionHooks and State.ExpansionHooks.RejoinOverride
    if typeof(ovFn) == "function" then
        local ok = pcall(ovFn, game.PlaceId, LocalPlayer)
        return ok
    end
    local ok = pcall(function()
        TeleportService:Teleport(game.PlaceId, LocalPlayer)
    end)
    return ok
end

function WorldEvents.RunItemGoalsTick()
    if State.Unloaded or IsCriticalTaskActive() then
        return false, "InactiveOrLocked"
    end
    local goalDefs = {
        {
            Enabled = Cfg.ItemGoals.Saber == true,
            MinLv = 200, Sea = 1, Item = "Saber",
            Remote = { "ProExpert", "Saber" },
            Task = "Saber Puzzle (Sea 1)",
            Category = "Sword",
        },
        {
            Enabled = Cfg.ItemGoals.FarmPole == true,
            MinLv = 500, Sea = 1, Item = "Pole (1st Form)",
            Remote = { "PoleQuest", "Enel" },
            Task = "Farming Thunder God (Pole 1st Form)",
            Category = "Sword",
        },
        {
            Enabled = Cfg.ItemGoals.CDK == true,
            MinLv = 2200, Sea = 3, Item = "Cursed Dual Katana",
            Remote = { "CDKQuest", "Progress" },
            Task = "Cursed Dual Katana Trials (Yama / Tushita)",
            Category = "Sword",
        },
    }
    for _, g in ipairs(goalDefs) do
        if g.Enabled and State.Level >= g.MinLv and State.CurrentSea == g.Sea and not HasItem(g.Item) then
            State.ActiveItemTask = g.Task
            local ok = InvokeCommF(g.Remote[1], g.Remote[2])
            if ok and HasItem(g.Item) == false then
                SyncInventoryAndStats()
            end
            if ok and HasItem(g.Item) then
                pushLog("Unlocked item goal: " .. g.Item)
                if Cfg.Webhook.NotifyMilestones then
                    WorldEvents.SendWebhook("Item Unlocked", g.Item)
                end
                return true, g.Item
            end
        end
    end

    if Cfg.ItemGoals.SwanFruitHop and State.Level >= 1000 and State.CurrentSea == 2 and not State.Flags["DonSwanUnlocked"] then
        local okSwan, resSwan = InvokeCommF("SwanFruitHop", "Check")
        if okSwan and resSwan == true then
            State.Flags["DonSwanUnlocked"] = true
            savePersistentState()
        end
    end

    if Cfg.ItemGoals.SkullGuitar and State.Level >= 2300 and State.CurrentSea == 3 and not HasItem("Skull Guitar") then
        State.ActiveItemTask = "Skull Guitar Puzzle (Full Moon)"
        if Cfg.ItemGoals.SkullGuitarHop and Cfg.TargetedServerHop.Enabled and CanResetOrHop()
            and not TargetedHop.VerifyTargetLive("FULL_MOON")
            and not rawget(env, "__GEMINI_KAITUN_TEST_MODE") then
            TargetedHop.HopForTarget("FULL_MOON", 7449423635)
        end
    end

    return false, "NoGoalExecuted"
end

-- ============================================================================
-- 9. MAIN SMART KAITUN SCHEDULER (Lv 1 -> 3000 + ENDGAME MASTERY)
-- ============================================================================
local Scheduler = {}

function Scheduler.EnsureTeamJoined()
    if LocalPlayer.Team == nil or LocalPlayer.Team.Name ~= Cfg.Master.Team then
        InvokeCommF("SetTeam", Cfg.Master.Team)
    end
end

function Scheduler.ComputeOverallPercent()
    local lvPct = math.clamp(State.Level / math.max(1, Cfg.Master.TargetMaxLevel), 0, 1) * 35
    local racesDone = 0
    for _, r in ipairs(RACES_6) do if State.RacesV3Done[r] then racesDone = racesDone + 1 end end
    local racePct = (racesDone / 6) * 20
    local meleesDone = 0
    for _, m in ipairs(FIGHTING_STYLES_12) do if HasItem(m.Name) then meleesDone = meleesDone + 1 end end
    local meleePct = (meleesDone / 12) * 20
    local secretsPct = (math.clamp(State.U30SecretsFound, 0, 40) / 40) * 15
    local dojoPct = (math.clamp(State.DojoBeltsCount, 0, 8) / 8) * 10
    return math.floor(lvPct + racePct + meleePct + secretsPct + dojoPct + 0.5)
end

function Scheduler.SelectLevelBracket(level, sea)
    if sea == 1 and level < 700 then
        if level < 15 then return { Quest = "BanditQuest1", Mob = "Bandit" } end
        if level < 90 then return { Quest = "JungleQuest", Mob = "Gorilla" } end
        if level < 250 then return { Quest = "BuggyQuest1", Mob = "Bobby", BossPriority = Cfg.SmartKaitun.EarlyLevelBossWeaving } end
        if level < 475 then return { Quest = "SkyQuest", Mob = "Whisper" } end
        return { Quest = "FountainQuest", Mob = "Galley Captain" }
    elseif sea == 2 and level >= 700 and level < 1500 then
        if level < 850 then return { Quest = "Area1Quest", Mob = "Raider" } end
        if level < 1100 then return { Quest = "ZombieQuest", Mob = "Zombie" } end
        if level < 1350 then return { Quest = "ShipQuest1", Mob = "Ship Deckhand" } end
        return { Quest = "IceSideQuest", Mob = "Arctic Warrior" }
    elseif sea == 3 and level >= 1500 and level < 2600 then
        if level < 1800 then return { Quest = "PortTownQuest", Mob = "Pirate Millionaire" } end
        if level < 2100 then return { Quest = "HauntedQuest1", Mob = "Reborn Skeleton" } end
        if level < 2450 then return { Quest = "CakeQuest1", Mob = "Cookie Crafter" } end
        return { Quest = "TikiQuest1", Mob = "Isle Outlaw" }
    elseif sea == 3 and level >= 2600 and level < 2800 then
        for _, sq in ipairs(SUBMERGED_QUESTS) do
            if level >= sq.MinLv and level <= sq.MaxLv then
                return sq
            end
        end
        return SUBMERGED_QUESTS[#SUBMERGED_QUESTS]
    else
        return { Quest = "Update30_Sea1Secrets", Mob = "Awakened Boss / Island Secret" }
    end
end

function Scheduler.AllocateStatsTick()
    if not Cfg.Stats.AutoAddStats then return end
    local dataFolder = LocalPlayer:FindFirstChild("Data")
    local ptsVal = dataFolder and dataFolder:FindFirstChild("Points")
    local pts = ptsVal and ptsVal:IsA("ValueBase") and tonumber(ptsVal.Value) or 0
    if pts <= 0 then return end
    local primary = Cfg.Stats.Strategy == "Melee_Def_Fruit" and "Demon Fruit" or "Sword"
    local order = Cfg.Stats.Strategy == "Hybrid" and { "Melee", "Defense", "Sword", "Demon Fruit" } or { "Melee", "Defense", primary }
    local perStat = math.max(1, math.floor(pts / #order))
    for _, statName in ipairs(order) do
        InvokeCommF("AddPoint", statName, math.min(perStat, Cfg.Stats.MaxStatPerCategory))
    end
end

function Scheduler.StepOnce()
    if State.Unloaded or not Cfg.Master.Enabled then
        return
    end
    Scheduler.EnsureTeamJoined()
    SyncInventoryAndStats()
    HasProtectedRareItem()
    Scheduler.AllocateStatsTick()

    if Cfg.SafetyGuards.HopIfPlayerNear and not IsCriticalTaskActive() then
        local myRoot = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
        if myRoot then
            for _, plr in ipairs(Players:GetPlayers()) do
                if plr ~= LocalPlayer and plr.Name ~= Cfg.SocialPairing.AltUsername then
                    local pRoot = plr.Character and plr.Character:FindFirstChild("HumanoidRootPart")
                    if pRoot and (pRoot.Position - myRoot.Position).Magnitude <= 180 then
                        pushLog("Nearby player detected (" .. plr.Name .. ") — hopping server")
                        TargetedHop.HopForTarget("ALL", game.PlaceId)
                        return
                    end
                end
            end
        end
    end

    -- Idle Watchdog Check
    local char = LocalPlayer.Character
    local hrp = char and char:FindFirstChild("HumanoidRootPart")
    local pos = hrp and hrp.Position
    if pos then
        if not State.LastPosition or (pos - State.LastPosition).Magnitude > 2 or State.Level ~= State.LastExpLevel then
            State.LastPosition = pos
            State.LastExpLevel = State.Level
            State.LastMoveTime = os.clock()
        elseif (os.clock() - State.LastMoveTime) >= Cfg.SafetyGuards.IdleWatchdogSeconds then
            pushLog("IdleWatchdog triggered after " .. tostring(Cfg.SafetyGuards.IdleWatchdogSeconds) .. "s")
            State.LastMoveTime = os.clock()
            TargetedHop.HopForTarget("ALL", game.PlaceId)
            return
        end
    end

    -- Priority 1: Active Rare-Item / World Events / Critical Summons
    if WorldEvents.CheckAutoSummonRipIndra() then return end
    if WorldEvents.CheckFactoryAndPirateRaid() then return end

    -- Priority 2: 2x EXP Boosters (17 Codes + Bone Toggle)
    if Cfg.SmartKaitun.AutoRedeem2xExpCodes then
        ExpManager.RedeemCodesTick()
    end
    if Cfg.ExpBoosters.AutoBone2xExp and State.CurrentSea == 3 and State.Level < 2800 and State.DoubleExpSeconds <= 0 then
        ExpManager.ProcessBone2xExp()
    end

    -- Priority 3: Mirage V4, Dungeons U29, Item Goals, Haki, TTK, Fruits
    WorldEvents.RunMirageAndV4Story()
    WorldEvents.RunDungeonsU29()
    WorldEvents.RunItemGoalsTick()
    HakiManager.RunHakiTick()
    TTKManager.RunTick()
    FruitManager.CheckAndManageFruits()

    -- Priority 4: Safe World Fruit & Berry Collector (never interrupts critical tasks)
    Collector.CollectWorldFruitsAndBerries()

    -- Priority 5: Races V3 & 12/13 Melees
    RaceManager.RunRaceV3Tick()
    MeleeManager.RunMeleeTick()

    -- Priority 6: Lv 1 -> 3000 Progression & Secrets
    if State.Level < Cfg.Master.TargetMaxLevel then
        -- Sea transitions (stay in Sea 1 when Lv >= 2800 for Update 30 Island Secrets)
        if Cfg.Master.AutoSeaProgression then
            if State.CurrentSea == 1 and State.Level >= 700 and State.Level < 2800 then
                State.ActiveTask = "Transitioning to Sea 2"
                InvokeCommF("TravelDressrosa")
                return
            elseif State.CurrentSea == 2 and State.Level >= 1500 and State.Level < 2800 then
                State.ActiveTask = "Transitioning to Sea 3"
                InvokeCommF("TravelZou")
                return
            end
        end

        if State.Level >= 2800 and Cfg.Master.AutoUpdate30Secrets then
            State.ActiveTask = string.format("U30 Sea 1 Island Secrets (%d/40) + Awakened Bosses", State.U30SecretsFound)
            local okSec, newSec = InvokeCommF("Sea1Secrets", "CollectNext")
            if okSec and tonumber(newSec) then
                State.U30SecretsFound = math.clamp(tonumber(newSec), 0, 40)
                savePersistentState()
            end
            return
        end

        if State.Level >= 2600 and State.Level < 2800 and Cfg.ItemGoals.SubmergedHeadbands then
            InvokeCommF("SharkmanMaster", "UpgradeHeadband")
        end

        local bracket = Scheduler.SelectLevelBracket(State.Level, State.CurrentSea)
        State.ActiveTask = string.format("Leveling Lv %d/%d -> %s", State.Level, Cfg.Master.TargetMaxLevel, bracket.Mob)
        if not IsCriticalTaskActive() then
            if State.Level >= 2800 then
                State.ActiveItemTask = string.format("U30 Secrets %d/40 | Endgame Goals", State.U30SecretsFound)
            elseif Cfg.ItemGoals.CDK and not HasItem("Cursed Dual Katana") and State.Level >= 2200 then
                State.ActiveItemTask = "Next: Cursed Dual Katana / Tushita"
            elseif Cfg.ItemGoals.SkullGuitar and not HasItem("Skull Guitar") and State.Level >= 2300 then
                State.ActiveItemTask = "Next: Skull Guitar (Full Moon)"
            elseif Cfg.TTKManager.AutoBuyLegendarySwords and not HasItem("True Triple Katana") and State.CurrentSea >= 2 then
                State.ActiveItemTask = "Tracking TTK Swords (Oroshi/Saishi/Shizu)"
            elseif Cfg.ItemGoals.Saber and not HasItem("Saber") and State.Level >= 200 then
                State.ActiveItemTask = "Tracking Saber Puzzle (Sea 1)"
            elseif Cfg.ItemGoals.FarmPole and not HasItem("Pole (1st Form)") and State.Level >= 500 then
                State.ActiveItemTask = "Tracking Pole (1st Form)"
            else
                State.ActiveItemTask = "Parallel Mastery + World Collect"
            end
        end
        InvokeCommF("StartQuest", bracket.Quest, 1)

        -- Parallel Mastery Overlap: equip unmastered TTK/Melee while attacking
        if Cfg.SmartKaitun.ParallelMasteryOverlap then
            for _, sName in ipairs(TTK_SWORDS) do
                if HasItem(sName) and GetItemMastery(sName) < 300 then
                    local tool = LocalPlayer:FindFirstChild("Backpack") and LocalPlayer.Backpack:FindFirstChild(sName)
                    if tool and LocalPlayer.Character then
                        tool.Parent = LocalPlayer.Character
                    end
                    break
                end
            end
        end

        local enemies = workspace:FindFirstChild("Enemies")
        local mob = enemies and enemies:FindFirstChild(bracket.Mob)
        if mob then
            local hrpMob = mob:FindFirstChild("HumanoidRootPart")
            if hrpMob then
                BringMobsNear(hrpMob.Position, bracket.Mob)
                TweenToPosition(hrpMob.CFrame * CFrame.new(Cfg.Combat.HoverOffset))
                PerformFastAttack(mob)
            end
        end
    else
        -- Endgame Lv 3000+ Goals: Blacksmith, Fishing, Remaining Mastery
        WorldEvents.RunBlacksmithAndScrolls()
        WorldEvents.RunAutoFishing()
        if Cfg.SmartKaitun.AutoEndgameMastery then
            State.ActiveTask = "Endgame Auto Mastery (All Owned Weapons)"
        else
            State.ActiveTask = "Lv 3000 Max — Idle / Endgame Checklist Complete"
        end
    end
end

-- ============================================================================
-- 10. GEMINI GLASSMORPHISM UI (1:1 3-PART LAYOUT + DRAWER + ZERO FAKE DATA)
-- ============================================================================
local UI = {
    ScreenGui = nil,
    MainFrame = nil,
    TopBanner = nil,
    FloatingBtn = nil,
    UIScale = nil,
    OrbScale = nil,
    BannerScale = nil,
    WhiteScreenOverlay = nil,
    DrawerOpen = false,
    ActiveTab = "OVERVIEW",
    DrawerTab = "VAULT",
    Visible = true,
    RefreshHooks = {},
    Refs = {},
    AnimatedGradients = {},
    Overrides = {},
}

local COLORS = {
    BgDeep = Color3.fromRGB(11, 14, 23),        -- #0B0E17
    BgPanel = Color3.fromRGB(13, 18, 31),       -- #0D121F
    CardGlass = Color3.fromRGB(20, 27, 45),     -- #141B2D
    CardElevated = Color3.fromRGB(27, 36, 58),  -- #1B243A
    Divider = Color3.fromRGB(44, 56, 84),       -- #2C3854
    TextPrimary = Color3.fromRGB(241, 245, 249),-- #F1F5F9
    TextMuted = Color3.fromRGB(148, 163, 184),  -- #94A3B8
    GeminiBlue = Color3.fromRGB(66, 133, 244),  -- #4285F4
    GeminiPurple = Color3.fromRGB(155, 114, 203),-- #9B72CB
    GeminiPink = Color3.fromRGB(217, 101, 112), -- #D96570
    GeminiCyan = Color3.fromRGB(76, 201, 240),  -- #4CC9F0
    Success = Color3.fromRGB(34, 197, 94),      -- #22C55E
    StatusRed = Color3.fromRGB(248, 113, 113),  -- #F87171
    ToggleOff = Color3.fromRGB(51, 65, 85),     -- #334155
    Warning = Color3.fromRGB(245, 158, 11),
    Danger = Color3.fromRGB(239, 68, 68),
}

local GEMINI_GRADIENT_SEQ = ColorSequence.new({
    ColorSequenceKeypoint.new(0.00, COLORS.GeminiBlue),
    ColorSequenceKeypoint.new(0.35, COLORS.GeminiPurple),
    ColorSequenceKeypoint.new(0.70, COLORS.GeminiPink),
    ColorSequenceKeypoint.new(1.00, COLORS.GeminiCyan),
})

local CHECKLIST_COLUMNS = {
    { "Godhuman", "Skull Guitar", "True Triple Katana" },
    { "Cursed Dual Katana", "Mirror Fractal", "Advanced Combat" },
    { "Valkyrie Helm", "Pull Lever", "Draco Items" },
}

local function formatCommas(num)
    local n = math.floor(tonumber(num) or 0)
    local s = tostring(math.abs(n))
    local formatted = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    if formatted:sub(1, 1) == "," then
        formatted = formatted:sub(2)
    end
    return (n < 0 and "-" or "") .. formatted
end

local function formatExpTimer(seconds)
    local sec = math.max(0, math.floor(tonumber(seconds) or 0))
    if sec <= 0 then
        return "Off"
    end
    local h = math.floor(sec / 3600)
    local m = math.floor((sec % 3600) / 60)
    local s = sec % 60
    if h > 0 then
        return string.format("%d:%02d:%02d", h, m, s)
    end
    return string.format("%02d:%02d", m, s)
end

local function getSafeGuiParent()
    if Caps.gethui then
        local ok, hui = pcall(Caps.gethui)
        if ok and typeof(hui) == "Instance" then
            return hui
        end
    end
    local okCore = pcall(function() return CoreGui:GetChildren() end)
    if okCore then
        return CoreGui
    end
    return LocalPlayer:WaitForChild("PlayerGui", 5)
end

local function makeCorner(parent, radius)
    local c = Instance.new("UICorner")
    c.CornerRadius = UDim.new(0, radius or 10)
    c.Parent = parent
    return c
end

local function makeGeminiStroke(parent, thickness, animated)
    local stroke = Instance.new("UIStroke")
    stroke.Thickness = thickness or 1.4
    stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
    stroke.Color = Color3.new(1, 1, 1)
    local grad = Instance.new("UIGradient")
    grad.Color = GEMINI_GRADIENT_SEQ
    grad.Rotation = 25
    grad.Parent = stroke
    stroke.Parent = parent
    if animated then
        table.insert(UI.AnimatedGradients, grad)
    end
    return stroke, grad
end

local function makeLabel(parent, text, size, color, font, alignX, singleLine, richText)
    local lbl = Instance.new("TextLabel")
    lbl.BackgroundTransparency = 1
    lbl.Text = text or ""
    lbl.TextColor3 = color or COLORS.TextPrimary
    lbl.Font = font or Enum.Font.GothamMedium
    lbl.TextSize = size or 13
    lbl.RichText = richText == true
    lbl.TextXAlignment = alignX or Enum.TextXAlignment.Left
    lbl.TextYAlignment = Enum.TextYAlignment.Center
    lbl.TextWrapped = not singleLine
    lbl.TextScaled = true
    local constraint = Instance.new("UITextSizeConstraint")
    constraint.MinTextSize = 8
    constraint.MaxTextSize = size or 14
    constraint.Parent = lbl
    lbl.Parent = parent
    return lbl
end

-- Creates a sleek visual pill Frame with a transparent TextButton hitbox tracked for >=44x44 scaled tap area.
local function makeTouchPill(parent, text, bg, textColor, baseW, baseH, cornerRadius, touchRegistry)
    local pill = Instance.new("Frame")
    pill.BackgroundColor3 = bg or COLORS.CardElevated
    pill.BorderSizePixel = 0
    pill.Size = baseW and UDim2.fromOffset(baseW, baseH) or UDim2.new(1, 0, 0, baseH)
    pill.Parent = parent
    makeCorner(pill, cornerRadius or 8)

    local lbl = makeLabel(pill, text or "", 13, textColor or COLORS.TextPrimary, Enum.Font.GothamBold, Enum.TextXAlignment.Center, true, false)
    lbl.Size = UDim2.new(1, -10, 1, 0)
    lbl.Position = UDim2.fromOffset(5, 0)

    local hit = Instance.new("TextButton")
    hit.BackgroundTransparency = 1
    hit.BorderSizePixel = 0
    hit.Text = ""
    hit.AutoButtonColor = false
    hit.AnchorPoint = Vector2.new(0.5, 0.5)
    hit.Position = UDim2.fromScale(0.5, 0.5)
    hit.Size = baseW and UDim2.fromOffset(math.max(baseW, 46), math.max(baseH, 46)) or UDim2.new(1, 0, 0, math.max(baseH, 46))
    hit.ZIndex = 16
    hit.Parent = pill

    if touchRegistry then
        table.insert(touchRegistry, { Btn = hit, W = baseW, H = math.max(baseH, 46) })
    end
    return hit, pill, lbl
end

-- Vector 4-pointed Gemini sparkle star (zero Unicode glyph tofu risk)
local function createGeminiSparkle(parent, sizePx, anchor, pos)
    local holder = Instance.new("Frame")
    holder.Name = "GeminiSparkle"
    holder.Size = UDim2.fromOffset(sizePx, sizePx)
    holder.AnchorPoint = anchor or Vector2.new(0.5, 0.5)
    holder.Position = pos or UDim2.fromScale(0.5, 0.5)
    holder.BackgroundTransparency = 1
    holder.Parent = parent

    local arms = {
        { Size = UDim2.fromScale(0.24, 0.92), Rot = 0 },
        { Size = UDim2.fromScale(0.92, 0.24), Rot = 0 },
        { Size = UDim2.fromScale(0.46, 0.46), Rot = 45 },
    }
    for _, spec in ipairs(arms) do
        local p = Instance.new("Frame")
        p.Size = spec.Size
        p.AnchorPoint = Vector2.new(0.5, 0.5)
        p.Position = UDim2.fromScale(0.5, 0.5)
        p.Rotation = spec.Rot
        p.BorderSizePixel = 0
        p.BackgroundColor3 = Color3.new(1, 1, 1)
        p.Parent = holder
        makeCorner(p, math.max(3, math.floor(sizePx * 0.22)))
        local g = Instance.new("UIGradient")
        g.Color = ColorSequence.new({
            ColorSequenceKeypoint.new(0.0, COLORS.GeminiCyan),
            ColorSequenceKeypoint.new(0.5, COLORS.GeminiBlue),
            ColorSequenceKeypoint.new(1.0, COLORS.GeminiPurple),
        })
        g.Rotation = 45
        g.Parent = p
    end
    return holder
end

-- Vector mini-icons matching the mockup pills cleanly across all fonts
local function createPillVectorIcon(parent, kind)
    local box = Instance.new("Frame")
    box.Name = "IconBox"
    box.Size = UDim2.fromOffset(24, 24)
    box.Position = UDim2.fromOffset(8, 7)
    box.BackgroundTransparency = 1
    box.Parent = parent

    if kind == "secrets" then
        createGeminiSparkle(box, 18)
    elseif kind == "sword" then
        for _, rot in ipairs({ 45, -45 }) do
            local blade = Instance.new("Frame")
            blade.Size = UDim2.fromOffset(3, 18)
            blade.AnchorPoint = Vector2.new(0.5, 0.5)
            blade.Position = UDim2.fromScale(0.5, 0.5)
            blade.Rotation = rot
            blade.BorderSizePixel = 0
            blade.BackgroundColor3 = COLORS.GeminiPurple
            blade.Parent = box
            makeCorner(blade, 2)
        end
    elseif kind == "vault" then
        local chest = Instance.new("Frame")
        chest.Size = UDim2.fromOffset(18, 14)
        chest.AnchorPoint = Vector2.new(0.5, 0.5)
        chest.Position = UDim2.fromScale(0.5, 0.52)
        chest.BackgroundColor3 = COLORS.GeminiBlue
        chest.BorderSizePixel = 0
        chest.Parent = box
        makeCorner(chest, 3)
        local clasp = Instance.new("Frame")
        clasp.Size = UDim2.fromOffset(6, 5)
        clasp.AnchorPoint = Vector2.new(0.5, 0.5)
        clasp.Position = UDim2.fromScale(0.5, 0.45)
        clasp.BackgroundColor3 = COLORS.GeminiCyan
        clasp.BorderSizePixel = 0
        clasp.Parent = chest
        makeCorner(clasp, 1)
    elseif kind == "bone" then
        local stem = Instance.new("Frame")
        stem.Size = UDim2.fromOffset(16, 4)
        stem.AnchorPoint = Vector2.new(0.5, 0.5)
        stem.Position = UDim2.fromScale(0.5, 0.5)
        stem.Rotation = -25
        stem.BackgroundColor3 = COLORS.TextPrimary
        stem.BorderSizePixel = 0
        stem.Parent = box
        makeCorner(stem, 2)
        for _, pos in ipairs({
            UDim2.new(0, -1, 0, -2), UDim2.new(0, -1, 1, -2),
            UDim2.new(1, -3, 0, -2), UDim2.new(1, -3, 1, -2),
        }) do
            local knob = Instance.new("Frame")
            knob.Size = UDim2.fromOffset(5, 5)
            knob.Position = pos
            knob.BackgroundColor3 = COLORS.TextPrimary
            knob.BorderSizePixel = 0
            knob.Parent = stem
            makeCorner(knob, 3)
        end
    elseif kind == "clock" then
        local ring = Instance.new("Frame")
        ring.Size = UDim2.fromOffset(14, 14)
        ring.AnchorPoint = Vector2.new(0.5, 0.5)
        ring.Position = UDim2.fromScale(0.5, 0.5)
        ring.BackgroundTransparency = 1
        ring.Parent = box
        makeCorner(ring, 7)
        local st = Instance.new("UIStroke")
        st.Thickness = 1.5
        st.Color = COLORS.TextMuted
        st.Parent = ring
        local hand1 = Instance.new("Frame")
        hand1.Size = UDim2.fromOffset(1.5, 5)
        hand1.AnchorPoint = Vector2.new(0.5, 1)
        hand1.Position = UDim2.fromScale(0.5, 0.52)
        hand1.BackgroundColor3 = COLORS.GeminiCyan
        hand1.BorderSizePixel = 0
        hand1.Parent = ring
        local hand2 = Instance.new("Frame")
        hand2.Size = UDim2.fromOffset(4, 1.5)
        hand2.AnchorPoint = Vector2.new(0, 0.5)
        hand2.Position = UDim2.fromScale(0.5, 0.52)
        hand2.BackgroundColor3 = COLORS.TextMuted
        hand2.BorderSizePixel = 0
        hand2.Parent = ring
    end
    return box
end

local function makeDraggable(dragHandle, moveTarget, getViewportFn, onTapCallback)
    local dragging = false
    local moved = false
    local dragStart, startOffsetX, startOffsetY
    trackConn(dragHandle.InputBegan:Connect(function(input)
        local t = input.UserInputType
        if t == Enum.UserInputType.MouseButton1 or t == Enum.UserInputType.Touch then
            dragging = true
            moved = false
            dragStart = Vector2.new(input.Position.X, input.Position.Y)
            local vp = getViewportFn()
            startOffsetX = moveTarget.Position.X.Scale * vp.X + moveTarget.Position.X.Offset
            startOffsetY = moveTarget.Position.Y.Scale * vp.Y + moveTarget.Position.Y.Offset
        end
    end))
    trackConn(UserInputService.InputChanged:Connect(function(input)
        if not dragging then return end
        local t = input.UserInputType
        if t == Enum.UserInputType.MouseMovement or t == Enum.UserInputType.Touch then
            local posNow = Vector2.new(input.Position.X, input.Position.Y)
            if (posNow - dragStart).Magnitude > 5 then
                moved = true
            end
            local delta = posNow - dragStart
            local vp = getViewportFn()
            local ap = moveTarget.AnchorPoint
            local w, h = moveTarget.AbsoluteSize.X, moveTarget.AbsoluteSize.Y
            local minX = math.ceil(w * ap.X) + 4
            local maxX = math.max(minX, vp.X - math.ceil(w * (1 - ap.X)) - 4)
            local minY = math.ceil(h * ap.Y) + 4
            local maxY = math.max(minY, vp.Y - math.ceil(h * (1 - ap.Y)) - 4)
            moveTarget.Position = UDim2.fromOffset(
                math.clamp(startOffsetX + delta.X, minX, maxX),
                math.clamp(startOffsetY + delta.Y, minY, maxY)
            )
        end
    end))
    trackConn(UserInputService.InputEnded:Connect(function(input)
        local t = input.UserInputType
        if dragging and (t == Enum.UserInputType.MouseButton1 or t == Enum.UserInputType.Touch) then
            dragging = false
            if not moved and onTapCallback then
                onTapCallback()
            end
        end
    end))
end

local function computeVaultCounts()
    local owned, total = 0, 0
    local seen = {}
    for _, catName in ipairs({ "Swords", "Guns", "Accessories", "Trinkets" }) do
        for _, itemName in ipairs(CATALOG[catName] or {}) do
            if not seen[itemName] and not EXCLUDED_ITEMS[itemName] then
                seen[itemName] = true
                total = total + 1
                if HasItem(itemName) then
                    owned = owned + 1
                end
            end
        end
    end
    return owned, total
end

local function computeMeleeCount()
    local owned = 0
    for _, style in ipairs(FIGHTING_STYLES_12) do
        if HasItem(style.Name) then
            owned = owned + 1
        end
    end
    return owned, #FIGHTING_STYLES_12
end

local function computeRaceDisplay()
    local racesDone = 0
    for _, r in ipairs(RACES_6) do
        if State.RacesV3Done[r] then
            racesDone = racesDone + 1
        end
    end
    local tier = 1
    local dataFolder = LocalPlayer:FindFirstChild("Data")
    local tierVal = dataFolder and dataFolder:FindFirstChild("RaceTier")
    if tierVal and tierVal:IsA("ValueBase") and tonumber(tierVal.Value) then
        tier = math.clamp(tonumber(tierVal.Value), 1, 4)
    elseif LocalPlayer:GetAttribute("RaceTier") then
        tier = math.clamp(tonumber(LocalPlayer:GetAttribute("RaceTier")) or 1, 1, 4)
    elseif State.Flags["TempleLeverPulled"] and State.RacesV3Done[State.Race] then
        tier = 4
    elseif State.RacesV3Done[State.Race] then
        tier = 3
    elseif State.Flags["RaceV2_" .. tostring(State.Race)] then
        tier = 2
    end
    return string.format("Race: %s V%d (%d/%d)", tostring(State.Race), tier, racesDone, #RACES_6)
end

local function computeChecklistMap()
    return {
        ["Godhuman"] = HasItem("Godhuman"),
        ["Cursed Dual Katana"] = HasItem("Cursed Dual Katana"),
        ["Valkyrie Helm"] = HasItem("Valkyrie Helm"),
        ["Skull Guitar"] = HasItem("Skull Guitar"),
        ["Mirror Fractal"] = HasItem("Mirror Fractal"),
        ["Pull Lever"] = State.Flags["TempleLeverPulled"] == true,
        ["True Triple Katana"] = HasItem("True Triple Katana"),
        ["Advanced Combat"] = HasItem("Advanced Combat"),
        ["Draco Items"] = HasItem("Dragonheart") or HasItem("Dragonstorm") or (State.DojoBeltsCount >= 8),
    }
end

local function applyPerformanceSettings()
    if Caps.setfpscap and Cfg.Performance.FPSCap > 0 then
        pcall(Caps.setfpscap, Cfg.Performance.FPSCap)
    end
    pcall(function()
        RunService:Set3dRenderingEnabled(not Cfg.Performance.Disable3DRender)
    end)
    if UI.WhiteScreenOverlay then
        UI.WhiteScreenOverlay.Visible = Cfg.Performance.Disable3DRender
    end
    if Cfg.Performance.FPSBoost then
        pcall(function()
            Lighting.GlobalShadows = false
            for _, d in ipairs(workspace:GetDescendants()) do
                if d:IsA("ParticleEmitter") or d:IsA("Trail") then
                    d.Enabled = false
                end
            end
        end)
    end
end

local Unload

function UI.Build()
    local parent = getSafeGuiParent()
    if not parent then return end

    State.Unloaded = false
    env.GeminiKaitun_Unload = Unload
    env.GeminiKaitunUI_Unload = Unload
    env.GeminiKaitunUI = {
        Update = UI.Update,
        Toggle = UI.Toggle,
        SetDrawer = UI.SetDrawer,
    }

    for _, oldName in ipairs({ "GeminiKaitunUI", "GeminiKaitun_ScreenGui" }) do
        local ex = parent:FindFirstChild(oldName)
        if ex then ex:Destroy() end
    end

    table.clear(UI.AnimatedGradients)
    UI.Refs = {}

    local sg = Instance.new("ScreenGui")
    sg.Name = "GeminiKaitunUI"
    sg.ResetOnSpawn = false
    sg.IgnoreGuiInset = false
    sg.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
    sg.ClipToDeviceSafeArea = true
    sg.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
    sg.Parent = parent
    UI.ScreenGui = sg
    table.insert(CreatedInstances, sg)

    local overlay = Instance.new("Frame")
    overlay.Name = "WhiteScreenOverlay"
    overlay.Size = UDim2.fromScale(1, 1)
    overlay.BackgroundColor3 = COLORS.BgDeep
    overlay.BorderSizePixel = 0
    overlay.ZIndex = 1
    overlay.Visible = Cfg.Performance.Disable3DRender
    overlay.Parent = sg
    UI.WhiteScreenOverlay = overlay

    -- ------------------------------------------------------------------------
    -- PART 1: TOP-LEFT FLOATING GEMINI SPARKLE TOGGLE ORB
    -- ------------------------------------------------------------------------
    local orb = Instance.new("TextButton")
    orb.Name = "FloatingGeminiOrb"
    orb.Size = UDim2.fromOffset(58, 58)
    orb.Position = UDim2.fromOffset(22, 18)
    orb.BackgroundColor3 = COLORS.BgDeep
    orb.BackgroundTransparency = 0.08
    orb.Text = ""
    orb.AutoButtonColor = false
    orb.ZIndex = 20
    orb.Visible = Cfg.UI.ShowFloatingSparkle
    orb.Parent = sg
    makeCorner(orb, 29)
    makeGeminiStroke(orb, 2.2, true)
    UI.FloatingBtn = orb

    local orbScale = Instance.new("UIScale")
    orbScale.Scale = 1
    orbScale.Parent = orb
    UI.OrbScale = orbScale

    local orbInner = Instance.new("Frame")
    orbInner.Size = UDim2.fromOffset(44, 44)
    orbInner.AnchorPoint = Vector2.new(0.5, 0.5)
    orbInner.Position = UDim2.fromScale(0.5, 0.5)
    orbInner.BackgroundColor3 = COLORS.CardGlass
    orbInner.BackgroundTransparency = 0.25
    orbInner.BorderSizePixel = 0
    orbInner.Parent = orb
    makeCorner(orbInner, 22)

    local orbSparkle = createGeminiSparkle(orbInner, 26)
    UI.Refs.OrbSparkle = orbSparkle

    -- ------------------------------------------------------------------------
    -- PART 2: TOP-CENTER STATUS TELEMETRY BANNER
    -- ------------------------------------------------------------------------
    local topBanner = Instance.new("Frame")
    topBanner.Name = "TopTelemetryBanner"
    topBanner.Size = UDim2.fromOffset(520, 76)
    topBanner.AnchorPoint = Vector2.new(0.5, 0)
    topBanner.Position = UDim2.new(0.5, 0, 0, 14)
    topBanner.BackgroundColor3 = COLORS.BgDeep
    topBanner.BackgroundTransparency = 0.14
    topBanner.BorderSizePixel = 0
    topBanner.ZIndex = 12
    topBanner.Parent = sg
    makeCorner(topBanner, 12)
    makeGeminiStroke(topBanner, 1.5, true)
    UI.TopBanner = topBanner

    local bannerScale = Instance.new("UIScale")
    bannerScale.Scale = 1
    bannerScale.Parent = topBanner
    UI.BannerScale = bannerScale

    local bannerHeader = Instance.new("Frame")
    bannerHeader.Size = UDim2.fromOffset(230, 22)
    bannerHeader.AnchorPoint = Vector2.new(0.5, 0)
    bannerHeader.Position = UDim2.new(0.5, 0, 0, 6)
    bannerHeader.BackgroundTransparency = 1
    bannerHeader.Parent = topBanner

    createGeminiSparkle(bannerHeader, 14, Vector2.new(0, 0.5), UDim2.new(0, 12, 0.5, 0))
    local bannerTitle = makeLabel(bannerHeader, "GEMINI KAITUN U30", 14, COLORS.GeminiCyan, Enum.Font.GothamBold, Enum.TextXAlignment.Left, true, false)
    bannerTitle.Position = UDim2.fromOffset(32, 0)
    bannerTitle.Size = UDim2.new(1, -32, 1, 0)

    local farmLine = makeLabel(topBanner, "Status Farm : Initializing...", 12, COLORS.TextPrimary, Enum.Font.GothamMedium, Enum.TextXAlignment.Center, true, true)
    farmLine.Name = "FarmLine"
    farmLine.Position = UDim2.fromOffset(12, 29)
    farmLine.Size = UDim2.new(1, -24, 0, 20)
    UI.Refs.FarmLine = farmLine

    local itemLine = makeLabel(topBanner, "Status Item : Scanning... [SSE: IDLE]", 12, COLORS.TextPrimary, Enum.Font.GothamMedium, Enum.TextXAlignment.Center, true, true)
    itemLine.Name = "ItemLine"
    itemLine.Position = UDim2.fromOffset(12, 50)
    itemLine.Size = UDim2.new(1, -24, 0, 20)
    UI.Refs.ItemLine = itemLine

    -- ------------------------------------------------------------------------
    -- PART 3: CENTERED MAIN GLASS DASHBOARD ("Gemini Stats Checker" + Drawer)
    -- ------------------------------------------------------------------------
    local main = Instance.new("Frame")
    main.Name = "GeminiStatsChecker"
    main.Size = UDim2.fromOffset(640, 404)
    main.AnchorPoint = Vector2.new(0.5, 0.5)
    main.Position = UDim2.fromScale(0.5, 0.55)
    main.BackgroundColor3 = COLORS.BgPanel
    main.BackgroundTransparency = 0.09
    main.BorderSizePixel = 0
    main.ClipsDescendants = true
    main.ZIndex = 10
    main.Parent = sg
    makeCorner(main, 16)
    makeGeminiStroke(main, 1.8, true)
    UI.MainFrame = main

    local uiScale = Instance.new("UIScale")
    uiScale.Scale = 1
    uiScale.Parent = main
    UI.UIScale = uiScale

    local bgGrad = Instance.new("UIGradient")
    bgGrad.Color = ColorSequence.new({
        ColorSequenceKeypoint.new(0.0, Color3.fromRGB(22, 32, 58)),
        ColorSequenceKeypoint.new(0.5, Color3.fromRGB(13, 18, 31)),
        ColorSequenceKeypoint.new(1.0, Color3.fromRGB(28, 20, 44)),
    })
    bgGrad.Rotation = 135
    bgGrad.Parent = main

    local touchHitboxes = {}
    local function applyTouchTargetSizes(scaleVal)
        local s = math.max(scaleVal or (UI.UIScale and UI.UIScale.Scale) or 1, 0.45)
        local minLogical = math.ceil(46 / s)
        for i = #touchHitboxes, 1, -1 do
            local entry = touchHitboxes[i]
            if not entry.Btn or not entry.Btn.Parent then
                table.remove(touchHitboxes, i)
            elseif entry.W then
                entry.Btn.Size = UDim2.fromOffset(math.max(entry.W, minLogical), math.max(entry.H, minLogical))
            else
                entry.Btn.Size = UDim2.new(1, 0, 0, math.max(entry.H, minLogical))
            end
        end
    end

    local headerBar = Instance.new("Frame")
    headerBar.Name = "HeaderBar"
    headerBar.Size = UDim2.new(1, 0, 0, 50)
    headerBar.BackgroundTransparency = 1
    headerBar.Parent = main

    local titleHolder = Instance.new("Frame")
    titleHolder.Size = UDim2.fromOffset(230, 28)
    titleHolder.AnchorPoint = Vector2.new(0.5, 0.5)
    titleHolder.Position = UDim2.fromScale(0.5, 0.5)
    titleHolder.BackgroundTransparency = 1
    titleHolder.Parent = headerBar

    createGeminiSparkle(titleHolder, 18, Vector2.new(0, 0.5), UDim2.new(0, 6, 0.5, 0))
    local mainTitle = makeLabel(titleHolder, "Gemini Stats Checker", 16, COLORS.TextPrimary, Enum.Font.GothamBold, Enum.TextXAlignment.Left, true, false)
    mainTitle.Position = UDim2.fromOffset(30, 0)
    mainTitle.Size = UDim2.new(1, -30, 1, 0)

    local drawerBtn, drawerPill, drawerBtnLbl = makeTouchPill(headerBar, "Vault", COLORS.CardGlass, COLORS.TextPrimary, 82, 32, 8, touchHitboxes)
    drawerBtn.Name = "DrawerToggleBtn"
    drawerPill.AnchorPoint = Vector2.new(1, 0.5)
    drawerPill.Position = UDim2.new(1, -14, 0.5, 0)
    makeGeminiStroke(drawerPill, 1.0, false)
    UI.Refs.DrawerBtn = drawerBtn

    local topDivider = Instance.new("Frame")
    topDivider.Size = UDim2.new(1, -44, 0, 1.5)
    topDivider.Position = UDim2.fromOffset(22, 50)
    topDivider.BorderSizePixel = 0
    topDivider.BackgroundColor3 = Color3.new(1, 1, 1)
    topDivider.Parent = main
    local divGrad = Instance.new("UIGradient")
    divGrad.Color = GEMINI_GRADIENT_SEQ
    divGrad.Parent = topDivider

    -- ------------------------------------------------------------------------
    -- DEFAULT VIEW: 1:1 GEMINI STATS CHECKER (Account Stats | Account Items | Grid)
    -- ------------------------------------------------------------------------
    local checkerView = Instance.new("Frame")
    checkerView.Name = "CheckerView"
    checkerView.Size = UDim2.new(1, 0, 1, -52)
    checkerView.Position = UDim2.fromOffset(0, 52)
    checkerView.BackgroundTransparency = 1
    checkerView.Visible = not UI.DrawerOpen
    checkerView.Parent = main
    UI.Refs.CheckerView = checkerView

    local upperArea = Instance.new("Frame")
    upperArea.Name = "UpperColumns"
    upperArea.Size = UDim2.new(1, -44, 0, 206)
    upperArea.Position = UDim2.fromOffset(22, 6)
    upperArea.BackgroundTransparency = 1
    upperArea.Parent = checkerView

    -- LEFT COLUMN: Account Stats
    local leftCol = Instance.new("Frame")
    leftCol.Name = "AccountStatsCol"
    leftCol.Size = UDim2.new(0.47, 0, 1, 0)
    leftCol.BackgroundTransparency = 1
    leftCol.Parent = upperArea

    local leftHeader = makeLabel(leftCol, "Account Stats", 14, COLORS.TextPrimary, Enum.Font.GothamBold, Enum.TextXAlignment.Left, true, false)
    leftHeader.Size = UDim2.new(1, 0, 0, 22)

    local lvRow = Instance.new("Frame")
    lvRow.Size = UDim2.new(1, 0, 0, 20)
    lvRow.Position = UDim2.fromOffset(0, 26)
    lvRow.BackgroundTransparency = 1
    lvRow.Parent = leftCol

    local lvLabel = makeLabel(lvRow, "Level: 1 / 3000", 13, COLORS.TextPrimary, Enum.Font.RobotoMono, Enum.TextXAlignment.Left, true, false)
    lvLabel.Size = UDim2.new(0.72, 0, 1, 0)
    UI.Refs.LevelLabel = lvLabel

    local pctLabel = makeLabel(lvRow, "0.0%", 12, COLORS.TextMuted, Enum.Font.RobotoMono, Enum.TextXAlignment.Right, true, false)
    pctLabel.Size = UDim2.new(0.28, 0, 1, 0)
    pctLabel.Position = UDim2.fromScale(0.72, 0)
    UI.Refs.PctLabel = pctLabel

    local barTrack = Instance.new("Frame")
    barTrack.Size = UDim2.new(1, 0, 0, 8)
    barTrack.Position = UDim2.fromOffset(0, 49)
    barTrack.BackgroundColor3 = COLORS.CardGlass
    barTrack.BorderSizePixel = 0
    barTrack.Parent = leftCol
    makeCorner(barTrack, 4)

    local barFill = Instance.new("Frame")
    barFill.Size = UDim2.fromScale(0, 1)
    barFill.BackgroundColor3 = Color3.new(1, 1, 1)
    barFill.BorderSizePixel = 0
    barFill.Parent = barTrack
    makeCorner(barFill, 4)
    UI.Refs.LevelBarFill = barFill
    local barGrad = Instance.new("UIGradient")
    barGrad.Color = ColorSequence.new({
        ColorSequenceKeypoint.new(0.0, COLORS.GeminiBlue),
        ColorSequenceKeypoint.new(1.0, COLORS.GeminiPurple),
    })
    barGrad.Parent = barFill

    local function makeStatLine(yPos)
        local lbl = makeLabel(leftCol, "", 13, COLORS.TextPrimary, Enum.Font.RobotoMono, Enum.TextXAlignment.Left, true, true)
        lbl.Size = UDim2.new(1, 0, 0, 21)
        lbl.Position = UDim2.fromOffset(0, yPos)
        return lbl
    end

    UI.Refs.ThirdSeaLabel = makeStatLine(66)
    UI.Refs.RaceLabel = makeStatLine(91)
    UI.Refs.BeliLabel = makeStatLine(116)
    UI.Refs.FragmentsLabel = makeStatLine(141)

    local expRow = Instance.new("Frame")
    expRow.Size = UDim2.new(1, 0, 0, 22)
    expRow.Position = UDim2.fromOffset(0, 166)
    expRow.BackgroundTransparency = 1
    expRow.Parent = leftCol
    local expLbl = makeLabel(expRow, "2x EXP: Off", 13, COLORS.TextPrimary, Enum.Font.RobotoMono, Enum.TextXAlignment.Left, true, false)
    expLbl.Size = UDim2.new(0, 118, 1, 0)
    UI.Refs.ExpTimerLabel = expLbl
    local clockBadge = createPillVectorIcon(expRow, "clock")
    clockBadge.Position = UDim2.fromOffset(118, -1)

    local vLine = Instance.new("Frame")
    vLine.Size = UDim2.new(0, 1, 1, -8)
    vLine.Position = UDim2.new(0.495, 0, 0, 4)
    vLine.BackgroundColor3 = COLORS.Divider
    vLine.BackgroundTransparency = 0.45
    vLine.BorderSizePixel = 0
    vLine.Parent = upperArea

    -- RIGHT COLUMN: Account Items (4 Glass Pills)
    local rightCol = Instance.new("Frame")
    rightCol.Name = "AccountItemsCol"
    rightCol.Size = UDim2.new(0.475, 0, 1, 0)
    rightCol.Position = UDim2.fromScale(0.525, 0)
    rightCol.BackgroundTransparency = 1
    rightCol.Parent = upperArea

    local rightHeader = makeLabel(rightCol, "Account Items", 14, COLORS.TextPrimary, Enum.Font.GothamBold, Enum.TextXAlignment.Left, true, false)
    rightHeader.Size = UDim2.new(1, 0, 0, 22)

    local function makeItemPill(yPos, iconKind)
        local card = Instance.new("Frame")
        card.Size = UDim2.new(1, 0, 0, 38)
        card.Position = UDim2.fromOffset(0, yPos)
        card.BackgroundColor3 = COLORS.CardGlass
        card.BackgroundTransparency = 0.15
        card.BorderSizePixel = 0
        card.Parent = rightCol
        makeCorner(card, 8)
        local st = Instance.new("UIStroke")
        st.Thickness = 1
        st.Color = COLORS.Divider
        st.Transparency = 0.35
        st.Parent = card
        createPillVectorIcon(card, iconKind)
        local txt = makeLabel(card, "", 13, COLORS.TextPrimary, Enum.Font.GothamMedium, Enum.TextXAlignment.Left, true, false)
        txt.Size = UDim2.new(1, -46, 1, 0)
        txt.Position = UDim2.fromOffset(38, 0)
        return card, txt
    end

    _, UI.Refs.StylesPillLabel = makeItemPill(28, "sword")
    _, UI.Refs.SecretsPillLabel = makeItemPill(72, "secrets")
    _, UI.Refs.VaultPillLabel = makeItemPill(116, "vault")

    local boneCard, boneLbl = makeItemPill(160, "bone")
    boneLbl.Text = "Bone 2x EXP"
    boneLbl.Size = UDim2.new(1, -94, 1, 0)

    local switchTrack = Instance.new("Frame")
    switchTrack.Name = "BoneSwitchTrack"
    switchTrack.Size = UDim2.fromOffset(44, 22)
    switchTrack.AnchorPoint = Vector2.new(1, 0.5)
    switchTrack.Position = UDim2.new(1, -10, 0.5, 0)
    switchTrack.BorderSizePixel = 0
    switchTrack.Parent = boneCard
    makeCorner(switchTrack, 11)

    local switchKnob = Instance.new("Frame")
    switchKnob.Size = UDim2.fromOffset(16, 16)
    switchKnob.AnchorPoint = Vector2.new(0, 0.5)
    switchKnob.Position = UDim2.new(0, 25, 0.5, 0)
    switchKnob.BackgroundColor3 = Color3.new(1, 1, 1)
    switchKnob.BorderSizePixel = 0
    switchKnob.Parent = switchTrack
    makeCorner(switchKnob, 8)

    -- Scaled hit target over the 44x22 visual toggle guarantees >=44x44 screen pixels across UIScales
    local switchBtn = Instance.new("TextButton")
    switchBtn.Name = "BoneToggleSwitch"
    switchBtn.Size = UDim2.fromOffset(54, 46)
    switchBtn.AnchorPoint = Vector2.new(1, 0.5)
    switchBtn.Position = UDim2.new(1, -6, 0.5, 0)
    switchBtn.BackgroundTransparency = 1
    switchBtn.Text = ""
    switchBtn.AutoButtonColor = false
    switchBtn.ZIndex = 15
    switchBtn.Parent = boneCard
    table.insert(touchHitboxes, { Btn = switchBtn, W = 54, H = 46 })
    UI.Refs.BoneSwitchBtn = switchBtn

    local function refreshBoneSwitch(instant)
        local isOn = Cfg.ExpBoosters.AutoBone2xExp == true
        local col = isOn and COLORS.Success or COLORS.ToggleOff
        local pos = isOn and UDim2.new(0, 25, 0.5, 0) or UDim2.new(0, 3, 0.5, 0)
        if instant then
            switchTrack.BackgroundColor3 = col
            switchKnob.Position = pos
        else
            TweenService:Create(switchTrack, TweenInfo.new(0.18, Enum.EasingStyle.Quad), { BackgroundColor3 = col }):Play()
            TweenService:Create(switchKnob, TweenInfo.new(0.18, Enum.EasingStyle.Quad), { Position = pos }):Play()
        end
    end
    refreshBoneSwitch(true)
    UI.Refs.RefreshBoneSwitch = refreshBoneSwitch

    trackConn(switchBtn.MouseButton1Click:Connect(function()
        Cfg.ExpBoosters.AutoBone2xExp = not Cfg.ExpBoosters.AutoBone2xExp
        local sf = rawget(env, "SettingFarm") or rawget(_G, "SettingFarm")
        if typeof(sf) == "table" and typeof(sf["Settings"]) == "table" then
            sf["Settings"]["AutoBone2xExp"] = Cfg.ExpBoosters.AutoBone2xExp
        end
        if Cfg.UI.AutoSaveJSON and not rawget(env, "__GEMINI_KAITUN_TEST_MODE") then
            safeWriteJSON(CONFIG_PATH, Cfg)
        end
        refreshBoneSwitch(false)
    end))

    -- Lower 3-Column Status-Dot Checklist Grid
    local midDivider = Instance.new("Frame")
    midDivider.Size = UDim2.new(1, -44, 0, 1)
    midDivider.Position = UDim2.fromOffset(22, 222)
    midDivider.BackgroundColor3 = COLORS.Divider
    midDivider.BackgroundTransparency = 0.35
    midDivider.BorderSizePixel = 0
    midDivider.Parent = checkerView

    local gridArea = Instance.new("Frame")
    gridArea.Name = "ChecklistGrid"
    gridArea.Size = UDim2.new(1, -44, 0, 108)
    gridArea.Position = UDim2.fromOffset(22, 234)
    gridArea.BackgroundTransparency = 1
    gridArea.Parent = checkerView

    UI.Refs.ChecklistDots = {}
    local colOffsets = { 0.0, 0.345, 0.69 }
    for colIdx, items in ipairs(CHECKLIST_COLUMNS) do
        for rowIdx, itemName in ipairs(items) do
            local row = Instance.new("Frame")
            row.Size = UDim2.new(0.31, 0, 0, 28)
            row.Position = UDim2.new(colOffsets[colIdx], 0, 0, (rowIdx - 1) * 35)
            row.BackgroundTransparency = 1
            row.Parent = gridArea

            local dot = Instance.new("Frame")
            dot.Size = UDim2.fromOffset(12, 12)
            dot.AnchorPoint = Vector2.new(0, 0.5)
            dot.Position = UDim2.new(0, 2, 0.5, 0)
            dot.BackgroundColor3 = COLORS.StatusRed
            dot.BorderSizePixel = 0
            dot.Parent = row
            makeCorner(dot, 6)
            local dotGlow = Instance.new("UIStroke")
            dotGlow.Thickness = 1.5
            dotGlow.Color = COLORS.StatusRed
            dotGlow.Transparency = 0.5
            dotGlow.Parent = dot

            local itemLbl = makeLabel(row, itemName, 13, COLORS.TextPrimary, Enum.Font.GothamMedium, Enum.TextXAlignment.Left, true, false)
            itemLbl.Size = UDim2.new(1, -22, 1, 0)
            itemLbl.Position = UDim2.fromOffset(22, 0)

            UI.Refs.ChecklistDots[itemName] = { Dot = dot, Glow = dotGlow }
        end
    end

    -- ------------------------------------------------------------------------
    -- EXPANDABLE DRAWER VIEW: Vault, Quests/Pairing & Hop, Settings, Logs
    -- ------------------------------------------------------------------------
    local drawerView = Instance.new("Frame")
    drawerView.Name = "DrawerView"
    drawerView.Size = UDim2.new(1, -24, 1, -56)
    drawerView.Position = UDim2.fromOffset(12, 54)
    drawerView.BackgroundTransparency = 1
    drawerView.Visible = UI.DrawerOpen
    drawerView.Parent = main
    UI.Refs.DrawerView = drawerView

    local tabBar = Instance.new("ScrollingFrame")
    tabBar.Name = "DrawerTabBar"
    tabBar.Size = UDim2.new(1, 0, 0, 52)
    tabBar.BackgroundColor3 = COLORS.CardGlass
    tabBar.BackgroundTransparency = 0.25
    tabBar.BorderSizePixel = 0
    tabBar.ScrollBarThickness = 2
    tabBar.ScrollingDirection = Enum.ScrollingDirection.X
    tabBar.AutomaticCanvasSize = Enum.AutomaticSize.X
    tabBar.CanvasSize = UDim2.fromOffset(0, 0)
    tabBar.Parent = drawerView
    makeCorner(tabBar, 10)
    local tabLayout = Instance.new("UIListLayout")
    tabLayout.FillDirection = Enum.FillDirection.Horizontal
    tabLayout.Padding = UDim.new(0, 6)
    tabLayout.VerticalAlignment = Enum.VerticalAlignment.Center
    tabLayout.Parent = tabBar
    local tabPad = Instance.new("UIPadding")
    tabPad.PaddingLeft = UDim.new(0, 6)
    tabPad.PaddingRight = UDim.new(0, 6)
    tabPad.Parent = tabBar

    local drawerContent = Instance.new("ScrollingFrame")
    drawerContent.Name = "DrawerContent"
    drawerContent.Position = UDim2.fromOffset(0, 58)
    drawerContent.Size = UDim2.new(1, 0, 1, -62)
    drawerContent.BackgroundTransparency = 1
    drawerContent.BorderSizePixel = 0
    drawerContent.ScrollBarThickness = 4
    drawerContent.AutomaticCanvasSize = Enum.AutomaticSize.Y
    drawerContent.CanvasSize = UDim2.fromOffset(0, 0)
    drawerContent.Parent = drawerView
    local dLayout = Instance.new("UIListLayout")
    dLayout.Padding = UDim.new(0, 8)
    dLayout.SortOrder = Enum.SortOrder.LayoutOrder
    dLayout.Parent = drawerContent

    local vaultFilter = "Swords"
    local vaultSearch = ""
    local drawerButtons = {}

    local function clearDrawer()
        for _, child in ipairs(drawerContent:GetChildren()) do
            if not child:IsA("UIListLayout") and not child:IsA("UIPadding") then
                child:Destroy()
            end
        end
    end

    local function makeDrawerCard(titleText, bodyText, order)
        local card = Instance.new("Frame")
        card.LayoutOrder = order or 1
        card.Size = UDim2.new(1, -6, 0, 74)
        card.BackgroundColor3 = COLORS.CardGlass
        card.BorderSizePixel = 0
        card.Parent = drawerContent
        makeCorner(card, 10)
        makeGeminiStroke(card, 1, false)
        local t = makeLabel(card, titleText, 13, COLORS.GeminiCyan, Enum.Font.GothamBold, Enum.TextXAlignment.Left, true, false)
        t.Position = UDim2.fromOffset(10, 6)
        t.Size = UDim2.new(1, -20, 0, 22)
        local b = makeLabel(card, bodyText, 12, COLORS.TextPrimary, Enum.Font.Gotham, Enum.TextXAlignment.Left, false, false)
        b.Position = UDim2.fromOffset(10, 28)
        b.Size = UDim2.new(1, -20, 0, 42)
        b.TextYAlignment = Enum.TextYAlignment.Top
        return card
    end

    local function makeDrawerInput(placeholder, initialText, btnLabel, order, onSubmit)
        local row = Instance.new("Frame")
        row.LayoutOrder = order or 10
        row.Size = UDim2.new(1, -6, 0, 48)
        row.BackgroundTransparency = 1
        row.Parent = drawerContent
        local box = Instance.new("TextBox")
        box.Size = UDim2.new(1, -108, 0, 40)
        box.Position = UDim2.fromOffset(0, 4)
        box.BackgroundColor3 = COLORS.CardGlass
        box.BorderSizePixel = 0
        box.PlaceholderText = placeholder or ""
        box.PlaceholderColor3 = COLORS.TextMuted
        box.Text = initialText or ""
        box.TextColor3 = COLORS.TextPrimary
        box.Font = Enum.Font.Gotham
        box.TextSize = 12
        box.TextWrapped = false
        box.TextScaled = true
        box.ClearTextOnFocus = false
        local c = Instance.new("UITextSizeConstraint")
        c.MinTextSize = 8
        c.MaxTextSize = 13
        c.Parent = box
        makeCorner(box, 8)
        makeGeminiStroke(box, 1, false)
        box.Parent = row
        local btn, pill = makeTouchPill(row, btnLabel, COLORS.GeminiBlue, COLORS.TextPrimary, 100, 40, 8, touchHitboxes)
        pill.Position = UDim2.new(1, -100, 0, 4)
        btn.MouseButton1Click:Connect(function() onSubmit(box.Text) end)
        return box, btn
    end

    local function makeDrawerAction(btnText, order, callback)
        local row = Instance.new("Frame")
        row.LayoutOrder = order or 10
        row.Size = UDim2.new(1, -6, 0, 48)
        row.BackgroundTransparency = 1
        row.Parent = drawerContent
        local btn, pill = makeTouchPill(row, btnText, COLORS.CardElevated, COLORS.TextPrimary, nil, 40, 8, touchHitboxes)
        pill.Position = UDim2.fromOffset(0, 4)
        makeGeminiStroke(pill, 1, false)
        btn.MouseButton1Click:Connect(callback)
        return btn
    end

    local function renderDrawer()
        if not UI.DrawerOpen then return end
        clearDrawer()

        if UI.DrawerTab == "VAULT" then
            local filterRow = Instance.new("ScrollingFrame")
            filterRow.LayoutOrder = 1
            filterRow.Size = UDim2.new(1, -6, 0, 50)
            filterRow.BackgroundTransparency = 1
            filterRow.BorderSizePixel = 0
            filterRow.ScrollBarThickness = 2
            filterRow.ScrollingDirection = Enum.ScrollingDirection.X
            filterRow.AutomaticCanvasSize = Enum.AutomaticSize.X
            filterRow.CanvasSize = UDim2.fromOffset(0, 0)
            filterRow.Parent = drawerContent
            local fl = Instance.new("UIListLayout")
            fl.FillDirection = Enum.FillDirection.Horizontal
            fl.Padding = UDim.new(0, 6)
            fl.VerticalAlignment = Enum.VerticalAlignment.Center
            fl.Parent = filterRow

            for _, cat in ipairs({ "Swords", "Guns", "Accessories", "Trinkets", "Materials" }) do
                local fbtn = makeTouchPill(filterRow, cat == "Materials" and "Berries/Mat" or cat, vaultFilter == cat and COLORS.GeminiBlue or COLORS.CardElevated, COLORS.TextPrimary, 92, 36, 8, touchHitboxes)
                fbtn.MouseButton1Click:Connect(function()
                    vaultFilter = cat
                    renderDrawer()
                end)
            end

            makeDrawerInput("Search item...", vaultSearch, "Filter", 2, function(txt)
                vaultSearch = txt or ""
                renderDrawer()
            end)

            local catList = CATALOG[vaultFilter] or CATALOG.Swords
            local ownedLines, missingLines = {}, {}
            local q = string.lower(vaultSearch)
            for _, itemName in ipairs(catList) do
                if q == "" or string.find(string.lower(itemName), q, 1, true) then
                    if HasItem(itemName) then
                        table.insert(ownedLines, string.format("✓ %s (Mas.%d)", itemName, GetItemMastery(itemName)))
                    else
                        table.insert(missingLines, "o " .. itemName)
                    end
                end
            end
            makeDrawerCard(vaultFilter .. " — Owned (" .. #ownedLines .. ")", #ownedLines > 0 and table.concat(ownedLines, ", ") or "None yet", 3)
            makeDrawerCard(vaultFilter .. " — Missing (" .. #missingLines .. ")", #missingLines > 0 and table.concat({ table.unpack(missingLines, 1, math.min(20, #missingLines)) }, ", ") or "All collected!", 4)

        elseif UI.DrawerTab == "QUESTS" then
            makeDrawerCard("World Events & Social Alert", State.SocialAlert ~= "" and State.SocialAlert or "Factory / Pirate Raid / Mirage V4 / Dungeons U29 / Blacksmith / Fishing / TTK / CDK", 1)
            makeDrawerInput("AltUsername (Social Pairing)...", Cfg.SocialPairing.AltUsername, "Pair / Retry", 2, function(txt)
                Cfg.SocialPairing.AltUsername = (txt or ""):match("^%s*(.-)%s*$") or ""
                State.SocialAlert = ""
                task.spawn(function()
                    RaceManager.RunRaceV3Tick()
                    renderDrawer()
                end)
            end)
            for idx, ht in ipairs({
                { Label = "Hop: rip_indra (Tushita)", Tag = "RIP_INDRA", Place = 7449423635 },
                { Label = "Hop: Full Moon (Skull Guitar / V4)", Tag = "FULL_MOON", Place = 7449423635 },
                { Label = "Hop: Mirage Island (Blue Gear)", Tag = "MIRAGE_ISLAND", Place = 7449423635 },
                { Label = "Hop: Soul Reaper / Darkbeard", Tag = "SOUL_REAPER", Place = 7449423635 },
            }) do
                makeDrawerAction(ht.Label, idx + 2, function()
                    task.spawn(function() TargetedHop.HopForTarget(ht.Tag, ht.Place) end)
                end)
            end

        elseif UI.DrawerTab == "SETTINGS" then
            makeDrawerAction("Master Bot: " .. (Cfg.Master.Enabled and "ON" or "OFF"), 1, function()
                Cfg.Master.Enabled = not Cfg.Master.Enabled
                renderDrawer()
            end)
            makeDrawerAction("White-Screen: " .. (Cfg.Performance.Disable3DRender and "ON" or "OFF") .. " | FPS Boost: " .. (Cfg.Performance.FPSBoost and "ON" or "OFF"), 2, function()
                Cfg.Performance.Disable3DRender = not Cfg.Performance.Disable3DRender
                applyPerformanceSettings()
                renderDrawer()
            end)
            makeDrawerInput("RelayBaseUrl...", Cfg.TargetedServerHop.RelayBaseUrl, "Set Relay", 3, function(txt)
                if txt and txt ~= "" then
                    Cfg.TargetedServerHop.RelayBaseUrl = txt
                end
                task.spawn(function()
                    TargetedHop.CheckRelayHealth()
                    renderDrawer()
                end)
            end)
            makeDrawerAction("Test Relay /health & Resync Inventory", 4, function()
                TargetedHop.VisitedJobIds = {}
                SyncInventoryAndStats()
                task.spawn(function()
                    TargetedHop.CheckRelayHealth()
                    renderDrawer()
                end)
            end)
            makeDrawerAction("Save JSON Config & State", 5, function()
                safeWriteJSON(CONFIG_PATH, Cfg)
                savePersistentState()
                pushLog("Saved JSON config & state")
                renderDrawer()
            end)
            makeDrawerAction("Unload Gemini Kaitun", 6, function()
                if typeof(env.GeminiKaitun_Unload) == "function" then
                    env.GeminiKaitun_Unload()
                end
            end)

        elseif UI.DrawerTab == "LOGS" then
            local logText = #State.UILogs > 0 and table.concat({ table.unpack(State.UILogs, 1, math.min(6, #State.UILogs)) }, "\n") or "No events logged yet."
            makeDrawerCard("Recent Engine Logs", logText, 1)
            makeDrawerCard("Relay Status", string.format("Status: %s | Cached: %d | User: %s", State.RelayStatus.status, State.RelayStatus.cachedCount, State.RelayStatus.user ~= "" and State.RelayStatus.user or "N/A"), 2)
        end
        applyTouchTargetSizes(uiScale.Scale)
    end

    for _, def in ipairs({
        { Id = "VAULT", Label = "Items Vault" },
        { Id = "QUESTS", Label = "Quests & Hop" },
        { Id = "SETTINGS", Label = "Settings" },
        { Id = "LOGS", Label = "Logs" },
    }) do
        local tb, tpill = makeTouchPill(tabBar, def.Label, COLORS.CardElevated, COLORS.TextPrimary, 108, 36, 8, touchHitboxes)
        tb.Name = "DrawerTab_" .. def.Id
        tb.MouseButton1Click:Connect(function()
            UI.DrawerTab = def.Id
            for id, pillObj in pairs(drawerButtons) do
                pillObj.BackgroundColor3 = (id == UI.DrawerTab) and COLORS.GeminiBlue or COLORS.CardElevated
            end
            renderDrawer()
        end)
        drawerButtons[def.Id] = tpill
    end
    drawerButtons[UI.DrawerTab].BackgroundColor3 = COLORS.GeminiBlue

    local function setDrawerOpen(openFlag)
        UI.DrawerOpen = openFlag == true
        checkerView.Visible = not UI.DrawerOpen
        drawerView.Visible = UI.DrawerOpen
        drawerBtnLbl.Text = UI.DrawerOpen and "Stats" or "Vault"
        if UI.DrawerOpen then
            renderDrawer()
        end
    end

    drawerBtn.MouseButton1Click:Connect(function()
        setDrawerOpen(not UI.DrawerOpen)
    end)

    -- ------------------------------------------------------------------------
    -- RESPONSIVE LAYOUT & DRAG / HOTKEY HANDLERS
    -- ------------------------------------------------------------------------
    local function getViewport()
        if sg and sg.Parent and sg.AbsoluteSize.X > 10 and sg.AbsoluteSize.Y > 10 then
            return sg.AbsoluteSize
        end
        local cam = workspace.CurrentCamera
        local rawVp = cam and cam.ViewportSize or Vector2.new(1280, 720)
        return Vector2.new(rawVp.X, math.max(200, rawVp.Y - 64))
    end

    local function toggleDashboard()
        UI.Visible = not UI.Visible
        main.Visible = UI.Visible
        topBanner.Visible = UI.Visible
    end

    local function updateResponsiveLayout()
        if State.Unloaded or not main.Parent then return end
        local vp = getViewport()
        local isPortrait = vp.X < 560
        local isShortLandscape = (not isPortrait) and vp.Y < 480

        local mainW, mainH, mainScaleVal, bannerScaleVal, orbScaleVal
        if isPortrait then
            mainW, mainH = 640, 404
            mainScaleVal = math.clamp((vp.X - 16) / mainW, 0.48, 0.92)
            if Cfg.UI.UIScaleOverride ~= "Auto" and tonumber(Cfg.UI.UIScaleOverride) then
                mainScaleVal = tonumber(Cfg.UI.UIScaleOverride)
            end
            bannerScaleVal = math.clamp((vp.X - 16) / 520, 0.50, 0.92)
            orbScaleVal = math.max(0.80, math.ceil(46) / 58)
            orb.Position = UDim2.fromOffset(10, 10)
            topBanner.Position = UDim2.new(0.5, 0, 0, math.ceil(10 + 58 * orbScaleVal + 8))
            local bannerH = 76 * bannerScaleVal
            local renderedH = mainH * mainScaleVal
            local centerY = math.max(topBanner.Position.Y.Offset + bannerH + 10 + renderedH * 0.5, vp.Y * 0.56)
            centerY = math.min(centerY, vp.Y - renderedH * 0.5 - 8)
            main.Position = UDim2.fromOffset(math.floor(vp.X * 0.5), math.floor(centerY))
        elseif isShortLandscape then
            mainW, mainH = 640, 404
            mainScaleVal = math.clamp(math.min((vp.X - 32) / mainW, (vp.Y - 96) / mainH), 0.52, 0.92)
            bannerScaleVal = math.clamp(math.min((vp.X - 180) / 520, mainScaleVal + 0.06), 0.52, 0.92)
            orbScaleVal = math.max(0.80, math.ceil(46) / 58)
            orb.Position = UDim2.fromOffset(14, 10)
            topBanner.Position = UDim2.new(0.5, 0, 0, 8)
            local bannerBottom = 8 + 76 * bannerScaleVal
            local renderedH = mainH * mainScaleVal
            local centerY = math.clamp(bannerBottom + 8 + renderedH * 0.5, renderedH * 0.5 + 4, vp.Y - renderedH * 0.5 - 6)
            main.Position = UDim2.fromOffset(math.floor(vp.X * 0.5), math.floor(centerY))
        else
            mainW, mainH = 640, 404
            if Cfg.UI.UIScaleOverride ~= "Auto" and tonumber(Cfg.UI.UIScaleOverride) then
                mainScaleVal = tonumber(Cfg.UI.UIScaleOverride)
            else
                mainScaleVal = math.clamp(math.min(vp.X / 1180, vp.Y / 680), 0.96, 1.12)
            end
            bannerScaleVal = mainScaleVal
            orbScaleVal = mainScaleVal
            orb.Position = UDim2.fromOffset(22, 16)
            topBanner.Position = UDim2.new(0.5, 0, 0, 14)
            local bannerBottom = 14 + 76 * bannerScaleVal
            local renderedH = mainH * mainScaleVal
            local targetY = math.max(bannerBottom + 14 + renderedH * 0.5, vp.Y * 0.54)
            targetY = math.min(targetY, vp.Y - renderedH * 0.5 - 8)
            main.Position = UDim2.fromOffset(math.floor(vp.X * 0.5), math.floor(targetY))
        end

        main.Size = UDim2.fromOffset(mainW, mainH)
        uiScale.Scale = mainScaleVal
        bannerScale.Scale = bannerScaleVal
        orbScale.Scale = orbScaleVal
        applyTouchTargetSizes(mainScaleVal)
    end

    makeDraggable(orb, orb, getViewport, toggleDashboard)
    makeDraggable(headerBar, main, getViewport, nil)
    updateResponsiveLayout()
    task.defer(updateResponsiveLayout)

    trackConn(sg:GetPropertyChangedSignal("AbsoluteSize"):Connect(updateResponsiveLayout))
    if workspace.CurrentCamera then
        trackConn(workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(updateResponsiveLayout))
    end
    trackConn(workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
        updateResponsiveLayout()
        if workspace.CurrentCamera then
            trackConn(workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(updateResponsiveLayout))
        end
    end))
    pcall(function()
        trackConn(UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(updateResponsiveLayout))
    end)

    trackConn(UserInputService.InputBegan:Connect(function(input, gp)
        if gp then return end
        local keyName = tostring(Cfg.UI.ToggleKey or "Insert")
        if input.KeyCode == Enum.KeyCode.Insert or input.KeyCode == Enum.KeyCode.RightControl or input.KeyCode.Name == keyName then
            toggleDashboard()
        end
    end))

    local tAcc = 0
    local expSecAcc = 0
    trackConn(RunService.RenderStepped:Connect(function(dt)
        if State.Unloaded then return end
        tAcc = tAcc + dt
        local rot = (tAcc * 36) % 360
        for _, grad in ipairs(UI.AnimatedGradients) do
            if grad and grad.Parent then
                grad.Rotation = rot
            end
        end
        if orbSparkle and orbSparkle.Parent then
            orbSparkle.Rotation = math.sin(tAcc * 2.2) * 8
        end
        if State.DoubleExpSeconds > 0 then
            expSecAcc = expSecAcc + dt
            if expSecAcc >= 1 then
                local dec = math.floor(expSecAcc)
                expSecAcc = expSecAcc - dec
                State.DoubleExpSeconds = math.max(0, State.DoubleExpSeconds - dec)
                if UI.Refs.ExpTimerLabel and UI.Refs.ExpTimerLabel.Parent then
                    UI.Refs.ExpTimerLabel.Text = "2x EXP: " .. formatExpTimer(State.DoubleExpSeconds)
                end
            end
        end
    end))

    local lastRenderedKey = ""
    local function getRenderKey()
        local crit, critName = IsCriticalTaskActive()
        local stylesOwned = computeMeleeCount()
        local itemsOwned = computeVaultCounts()
        return table.concat({
            tostring(UI.DrawerOpen), UI.DrawerTab,
            tostring(State.Level), tostring(State.CurrentSea), tostring(State.Race),
            tostring(State.Beli), tostring(State.Fragments), tostring(State.DoubleExpSeconds),
            tostring(State.ActiveTask), tostring(State.ActiveItemTask),
            tostring(State.RelayStatus.status), tostring(State.RelayStatus.cachedCount),
            tostring(State.ProtectedItemHeld), tostring(crit), tostring(critName),
            tostring(Cfg.ExpBoosters.AutoBone2xExp), tostring(Cfg.Master.Enabled),
            tostring(Cfg.Performance.Disable3DRender), tostring(State.U30SecretsFound),
            tostring(stylesOwned), tostring(itemsOwned), tostring(State.SocialAlert),
        }, "|")
    end

    local function refreshTelemetry(force)
        if State.Unloaded or not sg.Parent then return end
        local ov = UI.Overrides or {}
        local r = UI.Refs

        -- Part 2: Banner Live Telemetry (Zero Fake Data)
        local crit, critName = IsCriticalTaskActive()
        local farmStr = ov.StatusFarm or State.ActiveTask
        if crit then
            farmStr = "[LOCK: " .. tostring(critName) .. "] " .. farmStr
        elseif State.ProtectedItemHeld then
            farmStr = "[RARE: " .. tostring(State.ProtectedItemReason) .. "] " .. farmStr
        end
        if r.FarmLine then
            r.FarmLine.Text = string.format("Status Farm : <font color='#C4B5FD'>%s</font>", tostring(farmStr))
        end

        local sseColor, sseText
        if not Cfg.TargetedServerHop.UseLocalRelay then
            sseColor, sseText = "#94A3B8", "SSE: OFF"
        elseif State.RelayStatus.status == "CF_EXPIRED" or State.RelayStatus.status == "SESSION_EXPIRED" or State.RelayStatus.status == "OFFLINE" then
            sseColor, sseText = "#F59E0B", "SSE: " .. tostring(State.RelayStatus.status) .. " - Tier 2"
        elseif State.RelayStatus.connected and State.RelayStatus.loggedIn then
            sseColor, sseText = "#4ADE80", string.format("SSE: %s (%d)", tostring(State.RelayStatus.status), State.RelayStatus.cachedCount)
        else
            sseColor, sseText = "#94A3B8", "SSE: " .. tostring(State.RelayStatus.status)
        end
        if ov.SseStatus then sseText = tostring(ov.SseStatus) end
        local itemStr = ov.StatusItem or State.ActiveItemTask
        if r.ItemLine then
            r.ItemLine.Text = string.format("Status Item : %s <font color='%s'>[%s]</font>", tostring(itemStr), sseColor, sseText)
        end

        -- Part 3 Left: Account Stats
        local maxLv = math.max(1, tonumber(ov.MaxLevel or Cfg.Master.TargetMaxLevel) or 3000)
        local curLv = math.clamp(tonumber(ov.Level or State.Level) or 1, 1, maxLv)
        local ratio = math.clamp(curLv / maxLv, 0, 1)
        if r.LevelLabel then r.LevelLabel.Text = string.format("Level: %d / %d", curLv, maxLv) end
        if r.PctLabel then r.PctLabel.Text = string.format("%.1f%%", ratio * 100) end
        if r.LevelBarFill then r.LevelBarFill.Size = UDim2.fromScale(ratio, 1) end

        local isSea3 = (State.CurrentSea == 3)
        if ov.ThirdSea ~= nil then
            isSea3 = (ov.ThirdSea == true)
        end
        if r.ThirdSeaLabel then
            r.ThirdSeaLabel.Text = isSea3 and "Third Sea : <font color='#4ADE80'>✓</font>" or "Third Sea : <font color='#F87171'>✗</font>"
        end
        if r.RaceLabel then r.RaceLabel.Text = ov.RaceText and ("Race: " .. tostring(ov.RaceText)) or computeRaceDisplay() end
        if r.BeliLabel then r.BeliLabel.Text = "Beli: " .. formatCommas(ov.Beli or State.Beli) end
        if r.FragmentsLabel then r.FragmentsLabel.Text = "Fragments: " .. formatCommas(ov.Fragments or State.Fragments) end
        if r.ExpTimerLabel then r.ExpTimerLabel.Text = "2x EXP: " .. (ov.ExpTimer and tostring(ov.ExpTimer) or formatExpTimer(State.DoubleExpSeconds)) end

        -- Part 3 Right: Account Items
        local stylesOwned, stylesTotal = computeMeleeCount()
        local itemsOwned, itemsTotal = computeVaultCounts()
        if ov.StylesOwned then stylesOwned = tonumber(ov.StylesOwned) or stylesOwned end
        if ov.StylesTotal then stylesTotal = tonumber(ov.StylesTotal) or stylesTotal end
        if ov.ItemsOwned then itemsOwned = tonumber(ov.ItemsOwned) or itemsOwned end
        if ov.ItemsTotal then itemsTotal = tonumber(ov.ItemsTotal) or itemsTotal end
        local secretsOwned = tonumber(ov.SecretsOwned or State.U30SecretsFound) or 0
        local secretsTotal = tonumber(ov.SecretsTotal) or 40

        if r.StylesPillLabel then r.StylesPillLabel.Text = string.format("Fighting Styles: %d/%d", stylesOwned, stylesTotal) end
        if r.SecretsPillLabel then r.SecretsPillLabel.Text = string.format("Sea 1 Secrets: %d/%d", secretsOwned, secretsTotal) end
        if r.VaultPillLabel then r.VaultPillLabel.Text = string.format("Items Vault: %d/%d", itemsOwned, itemsTotal) end
        if r.RefreshBoneSwitch then r.RefreshBoneSwitch(true) end

        -- Part 3 Bottom: 3-Column Checklist Grid
        local liveChecks = computeChecklistMap()
        if typeof(ov.Checklist) == "table" then
            for k, v in pairs(ov.Checklist) do
                liveChecks[k] = v == true
            end
        end
        for itemName, entry in pairs(r.ChecklistDots or {}) do
            local unlocked = liveChecks[itemName] == true
            local col = unlocked and COLORS.Success or COLORS.StatusRed
            entry.Dot.BackgroundColor3 = col
            entry.Glow.Color = col
        end

        local key = getRenderKey()
        if UI.DrawerOpen and (force or key ~= lastRenderedKey) then
            lastRenderedKey = key
            renderDrawer()
        elseif force or key ~= lastRenderedKey then
            lastRenderedKey = key
        end
    end

    UI.RefreshHooks.RefreshTelemetry = refreshTelemetry
    UI.RefreshHooks.UpdateResponsiveLayout = updateResponsiveLayout
    UI.RefreshHooks.SetDrawerOpen = setDrawerOpen
    UI.RefreshHooks.ToggleDashboard = toggleDashboard

    refreshTelemetry(true)
end

function UI.Toggle()
    if UI.RefreshHooks.ToggleDashboard then
        UI.RefreshHooks.ToggleDashboard()
    end
end

function UI.SetDrawer(openFlag, tabId)
    if typeof(tabId) == "string" then
        UI.DrawerTab = tabId
    end
    if UI.RefreshHooks.SetDrawerOpen then
        UI.RefreshHooks.SetDrawerOpen(openFlag)
    end
end

function UI.Update(patch)
    if typeof(patch) == "table" then
        for k, v in pairs(patch) do
            if k == "Checklist" and typeof(v) == "table" then
                UI.Overrides.Checklist = UI.Overrides.Checklist or {}
                for itemName, flag in pairs(v) do
                    UI.Overrides.Checklist[itemName] = flag == true
                end
            else
                UI.Overrides[k] = v
            end
        end
    end
    if UI.RefreshHooks.RefreshTelemetry then
        UI.RefreshHooks.RefreshTelemetry(true)
    end
end

env.GeminiKaitunUI = {
    Update = UI.Update,
    Toggle = UI.Toggle,
    SetDrawer = UI.SetDrawer,
}

-- ============================================================================
-- 11. LIFECYCLE, ANTI-AFK, CHARACTER HOOKS & TEARDOWN
-- ============================================================================
local function Start()
    if State.Running then return end
    State.Running = true
    State.Unloaded = false

    applyPerformanceSettings()
    SyncInventoryAndStats()
    if Cfg.UI.AutoSaveJSON and not rawget(env, "__GEMINI_KAITUN_TEST_MODE") then
        safeWriteJSON(CONFIG_PATH, Cfg)
    end
    UI.Build()

    if Cfg.Performance.AntiAFK then
        trackConn(LocalPlayer.Idled:Connect(function()
            pcall(function()
                VirtualUser:Button2Down(Vector2.new(0, 0), workspace.CurrentCamera and workspace.CurrentCamera.CFrame or CFrame.new())
                task.wait(0.2)
                VirtualUser:Button2Up(Vector2.new(0, 0), workspace.CurrentCamera and workspace.CurrentCamera.CFrame or CFrame.new())
            end)
        end))
    end

    if Cfg.Performance.AutoRejoinOnKick then
        local okErrConn, errConn = pcall(function()
            return GuiService.ErrorMessageChanged:Connect(function()
                local okMsg, msg = pcall(function() return GuiService:GetErrorMessage() end)
                if okMsg and msg and msg ~= "" then
                    WorldEvents.HandleKickOrError(msg)
                end
            end)
        end)
        if okErrConn and errConn then
            trackConn(errConn)
        end

        -- Executor-safe fallback when GuiService.ErrorMessageChanged lacks RobloxScript capability
        pcall(function()
            local promptGui = CoreGui:FindFirstChild("RobloxPromptGui")
            local overlay = promptGui and promptGui:FindFirstChild("promptOverlay")
            if overlay then
                trackConn(overlay.ChildAdded:Connect(function(child)
                    if child and child.Name == "ErrorPrompt" then
                        WorldEvents.HandleKickOrError("ErrorPrompt")
                    end
                end))
            end
        end)
    end

    trackConn(LocalPlayer.CharacterAdded:Connect(function(char)
        if State.Unloaded then return end
        task.defer(function()
            cleanupCharacterMovers(char)
        end)
    end))

    -- Post-join verifier on startup
    task.spawn(function()
        if not State.Unloaded then
            TargetedHop.RunPostJoinVerifier()
        end
    end)

    -- Main non-blocking scheduler loop
    task.spawn(function()
        while State.Running and not State.Unloaded do
            local ok, err = pcall(Scheduler.StepOnce)
            if not ok then
                pushLog("Scheduler error recovered: " .. tostring(err))
            end
            if UI.RefreshHooks.RefreshTelemetry then
                pcall(UI.RefreshHooks.RefreshTelemetry)
            end
            task.wait(math.max(0.25, Cfg.Combat.AttackDelay or 0.25))
        end
    end)
end

Unload = function()
    State.Running = false
    State.Unloaded = true
    cancelTweens()
    cleanupCharacterMovers(LocalPlayer.Character)

    pcall(function()
        RunService:Set3dRenderingEnabled(true)
    end)

    for i = #Connections, 1, -1 do
        local c = Connections[i]
        pcall(function() c:Disconnect() end)
        table.remove(Connections, i)
    end

    for i = #CreatedInstances, 1, -1 do
        local inst = CreatedInstances[i]
        pcall(function() inst:Destroy() end)
        table.remove(CreatedInstances, i)
    end

    UI.ScreenGui = nil
    UI.MainFrame = nil
    UI.TopBanner = nil
    UI.FloatingBtn = nil
    UI.Refs = {}
    table.clear(UI.AnimatedGradients)
    env.GeminiKaitunUI = nil
    env.GeminiKaitunUI_Unload = nil
    env.GeminiKaitun_Unload = nil
end

env.GeminiKaitun_Unload = Unload
env.GeminiKaitunUI_Unload = Unload

local API = {
    Config = Cfg,
    DEFAULT_CONFIG = DEFAULT_CONFIG,
    SanitizeConfig = SanitizeConfig,
    ExtractSettingFarm = extractSettingFarmOverrides,
    State = State,
    Catalog = CATALOG,
    Races6 = RACES_6,
    FightingStyles12 = FIGHTING_STYLES_12,
    ExpCodes17 = EXP_CODES_17,
    NormalizeAlias = normalizeAlias,
    SyncInventoryAndStats = SyncInventoryAndStats,
    HasItem = HasItem,
    GetItemMastery = GetItemMastery,
    HasProtectedRareItem = HasProtectedRareItem,
    CanResetOrHop = CanResetOrHop,
    SetCriticalTask = SetCriticalTask,
    IsCriticalTaskActive = IsCriticalTaskActive,
    SafeResetTeleport = SafeResetTeleport,
    TargetedHop = TargetedHop,
    ExpManager = ExpManager,
    FruitManager = FruitManager,
    Collector = Collector,
    HakiManager = HakiManager,
    TTKManager = TTKManager,
    RaceManager = RaceManager,
    MeleeManager = MeleeManager,
    WorldEvents = WorldEvents,
    Scheduler = Scheduler,
    UI = UI,
    Start = Start,
    Unload = Unload,
    Connections = Connections,
}

env.GeminiKaitunAPI = API

if not rawget(env, "__GEMINI_KAITUN_TEST_MODE") then
    Start()
end

return API
