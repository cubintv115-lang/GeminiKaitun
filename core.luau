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

local env = (typeof(getgenv) == "function" and getgenv()) or _G

-- Clean re-execution: tear down any prior instance before booting
if typeof(env.GeminiKaitun_Unload) == "function" then
    pcall(env.GeminiKaitun_Unload)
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
        if typeof(fTbl["EatFruitFromStorage"]) == "boolean" then
            ov.FruitStrategy.EatFruitFromStorage = fTbl["EatFruitFromStorage"]
        end
        if typeof(fTbl["AutoRollGacha"]) == "boolean" then
            ov.FruitStrategy.AutoRollGacha = fTbl["AutoRollGacha"]
        end
        if typeof(fTbl["AutoStoreFruits"]) == "boolean" then
            ov.FruitStrategy.AutoStoreFruits = fTbl["AutoStoreFruits"]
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
        if tonumber(s["TweenSpeed"]) then
            ov.Combat = ov.Combat or {}
            ov.Combat.TweenSpeed = tonumber(s["TweenSpeed"])
        end
        if typeof(s["TripleQuest"]) == "boolean" then
            ov.SmartKaitun = ov.SmartKaitun or {}
            ov.SmartKaitun.SmartQuestSkip = s["TripleQuest"]
        end
        if typeof(s["AutoAddStats"]) == "boolean" then
            ov.Stats = ov.Stats or {}
            ov.Stats.AutoAddStats = s["AutoAddStats"]
        end
        if typeof(s["StatStrategy"]) == "string" then
            ov.Stats = ov.Stats or {}
            ov.Stats.Strategy = s["StatStrategy"]
        end
        if typeof(s["RedeemCode"]) == "boolean" then
            ov.ExpBoosters = ov.ExpBoosters or {}
            ov.ExpBoosters.AutoRedeem2xExpCodes = s["RedeemCode"]
        end
        if typeof(s["AutoBone2xExp"]) == "boolean" then
            ov.ExpBoosters = ov.ExpBoosters or {}
            ov.ExpBoosters.AutoBone2xExp = s["AutoBone2xExp"]
        end
        if typeof(s["Sea2KeyHop"]) == "boolean" then
            ov.TargetedServerHop = ov.TargetedServerHop or {}
            ov.TargetedServerHop.Enabled = s["Sea2KeyHop"]
        end
        if typeof(s["RelayBaseUrl"]) == "string" and s["RelayBaseUrl"] ~= "" then
            ov.TargetedServerHop = ov.TargetedServerHop or {}
            ov.TargetedServerHop.RelayBaseUrl = s["RelayBaseUrl"]
        end
        if typeof(s["HopIfFoundNearExploiter"]) == "boolean" then
            ov.SafetyGuards = ov.SafetyGuards or {}
            ov.SafetyGuards.HopIfPlayerNear = s["HopIfFoundNearExploiter"]
        end
        if typeof(s["Mastery"]) == "boolean" then
            ov.SmartKaitun = ov.SmartKaitun or {}
            ov.SmartKaitun.AutoEndgameMastery = s["Mastery"]
        end
        if typeof(s["KeepRace"]) == "string" then
            ov.RacesV3 = ov.RacesV3 or {}
            ov.RacesV3.FinalKeepRace = s["KeepRace"]
        end
        if typeof(s["PvpV3Mode"]) == "string" then
            ov.RacesV3 = ov.RacesV3 or {}
            ov.RacesV3.PvpV3Mode = s["PvpV3Mode"]
        end
        if typeof(s["AltUsername"]) == "string" then
            ov.SocialPairing = ov.SocialPairing or {}
            ov.SocialPairing.AltUsername = s["AltUsername"]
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

local function doHttpGet(url)
    if State.ExpansionHooks and typeof(State.ExpansionHooks.HttpRequestOverride) == "function" then
        return State.ExpansionHooks.HttpRequestOverride({ Url = url, Method = "GET" })
    end
    if Caps.request then
        local ok, resp = pcall(Caps.request, { Url = url, Method = "GET" })
        if ok and typeof(resp) == "table" then
            return resp
        end
    end
    local okHs, body = pcall(function()
        return HttpService:GetAsync(url)
    end)
    if okHs then
        return { StatusCode = 200, Body = body }
    end
    return nil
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
            return true, "DoughKingLive"
        end
    end

    if TargetedHop.VerifyTargetLive("MIRAGE_ISLAND") then
        SetCriticalTask("MirageBlueGear", true)
        State.ActiveTask = "Mirage Island V4 (Stock + Moon + Blue Gear)"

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
    ExpManager.RedeemCodesTick()
    if Cfg.ExpBoosters.AutoBone2xExp and State.CurrentSea == 3 and State.Level < 2800 and State.DoubleExpSeconds <= 0 then
        ExpManager.ProcessBone2xExp()
    end

    -- Priority 3: Mirage V4, Dungeons U29, Haki, TTK, Fruits
    WorldEvents.RunMirageAndV4Story()
    WorldEvents.RunDungeonsU29()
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
-- 10. GEMINI NEBULA NATIVE SCREENGUI (100% RESPONSIVE PC & MOBILE)
-- ============================================================================
local UI = {
    ScreenGui = nil,
    MainFrame = nil,
    FloatingBtn = nil,
    UIScale = nil,
    WhiteScreenOverlay = nil,
    ActiveTab = "OVERVIEW",
    Visible = true,
    RefreshHooks = {},
}

local COLORS = {
    BgDeep = Color3.fromHex("#0B0E17"),
    CardGlass = Color3.fromHex("#131829"),
    CardElevated = Color3.fromHex("#1A2238"),
    TextPrimary = Color3.fromHex("#F1F5FF"),
    TextMuted = Color3.fromHex("#94A3B8"),
    GeminiBlue = Color3.fromHex("#4285F4"),
    GeminiPurple = Color3.fromHex("#9B72CB"),
    GeminiPink = Color3.fromHex("#D96570"),
    GeminiCyan = Color3.fromHex("#4CC9F0"),
    Success = Color3.fromHex("#22C55E"),
    Warning = Color3.fromHex("#F59E0B"),
    Danger = Color3.fromHex("#EF4444"),
}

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

local function makeGeminiStroke(parent, thickness)
    local stroke = Instance.new("UIStroke")
    stroke.Thickness = thickness or 1.4
    stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
    stroke.Color = Color3.new(1, 1, 1)
    local grad = Instance.new("UIGradient")
    grad.Color = ColorSequence.new({
        ColorSequenceKeypoint.new(0.0, COLORS.GeminiBlue),
        ColorSequenceKeypoint.new(0.35, COLORS.GeminiPurple),
        ColorSequenceKeypoint.new(0.7, COLORS.GeminiPink),
        ColorSequenceKeypoint.new(1.0, COLORS.GeminiCyan),
    })
    grad.Parent = stroke
    stroke.Parent = parent
    return stroke, grad
end

local function makeLabel(parent, text, size, color, font, alignX, singleLine)
    local lbl = Instance.new("TextLabel")
    lbl.BackgroundTransparency = 1
    lbl.Text = text or ""
    lbl.TextColor3 = color or COLORS.TextPrimary
    lbl.Font = font or Enum.Font.GothamMedium
    lbl.TextSize = size or 13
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

local function makeButton(parent, text, bg, textColor)
    local btn = Instance.new("TextButton")
    btn.BackgroundColor3 = bg or COLORS.CardElevated
    btn.BorderSizePixel = 0
    btn.AutoButtonColor = true
    btn.Text = text or ""
    btn.TextColor3 = textColor or COLORS.TextPrimary
    btn.Font = Enum.Font.GothamBold
    btn.TextSize = 13
    btn.TextWrapped = false
    btn.TextScaled = true
    local constraint = Instance.new("UITextSizeConstraint")
    constraint.MinTextSize = 8
    constraint.MaxTextSize = 13
    constraint.Parent = btn
    makeCorner(btn, 8)
    btn.Parent = parent
    return btn
end

local function makeDraggable(dragHandle, moveTarget, getViewportFn)
    local dragging = false
    local dragStart, startOffsetX, startOffsetY
    trackConn(dragHandle.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            dragging = true
            dragStart = input.Position
            local vp = getViewportFn()
            startOffsetX = moveTarget.Position.X.Scale * vp.X + moveTarget.Position.X.Offset
            startOffsetY = moveTarget.Position.Y.Scale * vp.Y + moveTarget.Position.Y.Offset
        end
    end))
    trackConn(UserInputService.InputChanged:Connect(function(input)
        if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
            local delta = input.Position - dragStart
            local vp = getViewportFn()
            local ap = moveTarget.AnchorPoint
            local w, h = moveTarget.AbsoluteSize.X, moveTarget.AbsoluteSize.Y
            local minX = math.ceil(w * ap.X) + 4
            local maxX = math.max(minX, vp.X - math.ceil(w * (1 - ap.X)) - 4)
            local minY = math.ceil(h * ap.Y) + 4
            local maxY = math.max(minY, vp.Y - math.ceil(h * (1 - ap.Y)) - 4)
            local nx = math.clamp(startOffsetX + delta.X, minX, maxX)
            local ny = math.clamp(startOffsetY + delta.Y, minY, maxY)
            moveTarget.Position = UDim2.fromOffset(nx, ny)
        end
    end))
    trackConn(UserInputService.InputEnded:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            dragging = false
        end
    end))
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

function UI.Build()
    local parent = getSafeGuiParent()
    if not parent then return end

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

    -- White-screen / Low-GFX render overlay below main UI
    local overlay = Instance.new("Frame")
    overlay.Name = "WhiteScreenOverlay"
    overlay.Size = UDim2.fromScale(1, 1)
    overlay.BackgroundColor3 = COLORS.BgDeep
    overlay.BorderSizePixel = 0
    overlay.ZIndex = 1
    overlay.Visible = Cfg.Performance.Disable3DRender
    overlay.Parent = sg
    UI.WhiteScreenOverlay = overlay

    local main = Instance.new("Frame")
    main.Name = "MainWindow"
    main.BackgroundColor3 = COLORS.BgDeep
    main.BackgroundTransparency = 0.05
    main.BorderSizePixel = 0
    main.ClipsDescendants = true
    main.ZIndex = 10
    main.Parent = sg
    makeCorner(main, 14)
    local _, mainGrad = makeGeminiStroke(main, 1.8)
    UI.MainFrame = main

    local uiScale = Instance.new("UIScale")
    uiScale.Scale = 1
    uiScale.Parent = main
    UI.UIScale = uiScale

    -- Header Bar (46px tall -> toggle button >= 44x44)
    local header = Instance.new("Frame")
    header.Name = "Header"
    header.Size = UDim2.new(1, 0, 0, 48)
    header.BackgroundColor3 = COLORS.CardGlass
    header.BorderSizePixel = 0
    header.Parent = main
    makeCorner(header, 14)

    local sparkleLbl = makeLabel(header, "❖", 22, COLORS.GeminiCyan, Enum.Font.GothamBold, Enum.TextXAlignment.Center, true)
    sparkleLbl.Name = "SparkleIcon"
    sparkleLbl.Position = UDim2.fromOffset(8, 2)
    sparkleLbl.Size = UDim2.fromOffset(40, 44)

    local titleLbl = makeLabel(header, "Gemini Kaitun U30+", 15, COLORS.TextPrimary, Enum.Font.GothamBold, Enum.TextXAlignment.Left, true)
    titleLbl.Name = "Title"
    titleLbl.Position = UDim2.fromOffset(50, 4)
    titleLbl.Size = UDim2.new(1, -110, 0, 22)

    local telemetryLbl = makeLabel(header, "Lv 1 | S1 | 0B | 0F", 11, COLORS.TextMuted, Enum.Font.Gotham, Enum.TextXAlignment.Left, true)
    telemetryLbl.Name = "Telemetry"
    telemetryLbl.Position = UDim2.fromOffset(50, 25)
    telemetryLbl.Size = UDim2.new(1, -110, 0, 20)

    local minBtn = makeButton(header, "—", COLORS.CardElevated, COLORS.TextPrimary)
    minBtn.Name = "MinimizeBtn"
    minBtn.AnchorPoint = Vector2.new(1, 0.5)
    minBtn.Position = UDim2.new(1, -2, 0.5, 0)
    minBtn.Size = UDim2.fromOffset(46, 46)
    minBtn.MouseButton1Click:Connect(function()
        UI.Visible = not UI.Visible
        main.Visible = UI.Visible
    end)

    -- Tab Bar (48px tall; horizontal ScrollingFrame guarantees 0 off-screen overflow in Portrait)
    local tabBar = Instance.new("ScrollingFrame")
    tabBar.Name = "TabBar"
    tabBar.Position = UDim2.fromOffset(8, 52)
    tabBar.Size = UDim2.new(1, -16, 0, 48)
    tabBar.BackgroundColor3 = COLORS.CardGlass
    tabBar.BackgroundTransparency = 0.25
    tabBar.BorderSizePixel = 0
    tabBar.ScrollBarThickness = 2
    tabBar.ScrollingDirection = Enum.ScrollingDirection.X
    tabBar.AutomaticCanvasSize = Enum.AutomaticSize.X
    tabBar.CanvasSize = UDim2.fromOffset(0, 0)
    tabBar.Parent = main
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

    local tabDefs = {
        { Id = "OVERVIEW", Label = "Overview" },
        { Id = "PROGRESSION", Label = "Progress" },
        { Id = "ITEMS VAULT", Label = "Vault" },
        { Id = "QUESTS & EVENTS", Label = "Quests" },
        { Id = "SETTINGS", Label = "Settings" },
    }
    local tabButtons = {}

    -- Content Scrolling Area
    local content = Instance.new("ScrollingFrame")
    content.Name = "Content"
    content.Position = UDim2.fromOffset(8, 106)
    content.Size = UDim2.new(1, -16, 1, -114)
    content.BackgroundTransparency = 1
    content.BorderSizePixel = 0
    content.ScrollBarThickness = 4
    content.AutomaticCanvasSize = Enum.AutomaticSize.Y
    content.CanvasSize = UDim2.fromOffset(0, 0)
    content.Parent = main

    local contentLayout = Instance.new("UIListLayout")
    contentLayout.Padding = UDim.new(0, 8)
    contentLayout.SortOrder = Enum.SortOrder.LayoutOrder
    contentLayout.Parent = content

    local function clearContent()
        for _, child in ipairs(content:GetChildren()) do
            if not child:IsA("UIListLayout") and not child:IsA("UIPadding") then
                child:Destroy()
            end
        end
    end

    local vaultFilter = "Swords"
    local vaultSearch = ""

    local function makeCard(titleText, bodyText, order)
        local card = Instance.new("Frame")
        card.Name = "Card_" .. tostring(order or 1)
        card.LayoutOrder = order or 1
        card.Size = UDim2.new(1, -6, 0, 74)
        card.BackgroundColor3 = COLORS.CardGlass
        card.BorderSizePixel = 0
        card.Parent = content
        makeCorner(card, 10)
        makeGeminiStroke(card, 1)

        local t = makeLabel(card, titleText, 13, COLORS.GeminiCyan, Enum.Font.GothamBold, Enum.TextXAlignment.Left, true)
        t.Position = UDim2.fromOffset(10, 6)
        t.Size = UDim2.new(1, -20, 0, 22)

        local b = makeLabel(card, bodyText, 12, COLORS.TextPrimary, Enum.Font.Gotham, Enum.TextXAlignment.Left, false)
        b.Position = UDim2.fromOffset(10, 28)
        b.Size = UDim2.new(1, -20, 0, 42)
        b.TextYAlignment = Enum.TextYAlignment.Top
        return card, t, b
    end

    local function makeInputRow(placeholder, initialText, btnLabel, order, onSubmit)
        local row = Instance.new("Frame")
        row.LayoutOrder = order or 10
        row.Size = UDim2.new(1, -6, 0, 48)
        row.BackgroundTransparency = 1
        row.Parent = content

        local box = Instance.new("TextBox")
        box.Size = UDim2.new(1, -106, 0, 46)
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
        makeGeminiStroke(box, 1)
        box.Parent = row

        local btn = makeButton(row, btnLabel, COLORS.GeminiBlue, COLORS.TextPrimary)
        btn.Position = UDim2.new(1, -98, 0, 0)
        btn.Size = UDim2.fromOffset(98, 46)
        btn.MouseButton1Click:Connect(function()
            onSubmit(box.Text)
        end)
        return box, btn
    end

    local function makeActionRow(btnText, order, callback)
        local row = Instance.new("Frame")
        row.LayoutOrder = order or 10
        row.Size = UDim2.new(1, -6, 0, 48)
        row.BackgroundTransparency = 1
        row.Parent = content
        local btn = makeButton(row, btnText, COLORS.CardElevated, COLORS.TextPrimary)
        btn.Size = UDim2.new(1, 0, 0, 46)
        makeGeminiStroke(btn, 1)
        btn.MouseButton1Click:Connect(callback)
        return btn
    end

    local function renderTab()
        clearContent()
        local racesDone = 0
        for _, r in ipairs(RACES_6) do if State.RacesV3Done[r] then racesDone = racesDone + 1 end end
        local meleesDone = 0
        for _, m in ipairs(FIGHTING_STYLES_12) do if HasItem(m.Name) then meleesDone = meleesDone + 1 end end
        local codesUsed = 0
        for _, c in ipairs(EXP_CODES_17) do if State.CodesRedeemed[c] then codesUsed = codesUsed + 1 end end

        if UI.ActiveTab == "OVERVIEW" then
            local locks = {}
            local crit, critName = IsCriticalTaskActive()
            if crit then table.insert(locks, "[CRITICAL LOCK: " .. tostring(critName) .. "]") end
            if State.ProtectedItemHeld then table.insert(locks, "[RARE ITEM GUARD: " .. State.ProtectedItemReason .. "]") end
            local lockBadge = #locks > 0 and (" " .. table.concat(locks, " ")) or ""
            makeCard("Live Task" .. lockBadge, State.ActiveTask .. "\nOverall Completion: " .. tostring(Scheduler.ComputeOverallPercent()) .. "%", 1)

            local hopBody = string.format(
                "Status: %s | Cached: %d | User: %s\n%s",
                State.RelayStatus.status, State.RelayStatus.cachedCount,
                State.RelayStatus.user ~= "" and State.RelayStatus.user or "N/A",
                State.RelayStatus.warning ~= "" and State.RelayStatus.warning or "SSE Relay Ready"
            )
            makeCard("BananaHub SSE Hop", hopBody, 2)

            local expBody = string.format(
                "2x EXP: %ds | Codes: %d/17 | Bones: %d (Rolls %d/10)",
                State.DoubleExpSeconds, codesUsed, State.Bones, State.BoneRollsLeft
            )
            makeCard("2x EXP & Death King", expBody, 3)

            if State.SocialAlert ~= "" then
                makeCard("Social Pairing Alert", State.SocialAlert, 4)
            end

            makeActionRow(
                "Toggle AutoBone 2x EXP: " .. (Cfg.ExpBoosters.AutoBone2xExp and "ON" or "OFF"),
                5,
                function()
                    Cfg.ExpBoosters.AutoBone2xExp = not Cfg.ExpBoosters.AutoBone2xExp
                    renderTab()
                end
            )

        elseif UI.ActiveTab == "PROGRESSION" then
            makeCard("Sea & U30 Secrets", string.format("Sea %d | Lv %d/%d | U30 Secrets: %d/40 (★★★)", State.CurrentSea, State.Level, Cfg.Master.TargetMaxLevel, State.U30SecretsFound), 1)
            makeCard("Races V3 & Melees", string.format("Races V3: %d/6 (Draco: Excluded) | Melees: %d/12 (Sanguine Art: Excluded)", racesDone, meleesDone), 2)
            makeCard("Haki, TTK & Mirage V4", string.format(
                "Buso:%s Ken:%s Citizen:%s V2:%s Rainbow:%s\nTTK Swords: Oroshi=%s Saishi=%s Shizu=%s | BlueGear=%s",
                tostring(State.Haki.Buso), tostring(State.Haki.Ken), tostring(State.Haki.CitizenQuest),
                tostring(State.Haki.InstinctV2), tostring(State.Haki.RainbowHaki),
                tostring(HasItem("Oroshi")), tostring(HasItem("Saishi")), tostring(HasItem("Shizu")), tostring(HasItem("Blue Gear"))
            ), 3)
            makeCard("Belts, Headbands & Dungeons", string.format(
                "Dojo Belts: %d/8 | Submerged Headbands: %d/6 | Fishing Trophy: %s",
                State.DojoBeltsCount, State.SubmergedHeadbandsCount, tostring(HasItem("Fishing Trophy"))
            ), 4)

        elseif UI.ActiveTab == "ITEMS VAULT" then
            local filterRow = Instance.new("ScrollingFrame")
            filterRow.LayoutOrder = 1
            filterRow.Size = UDim2.new(1, -6, 0, 48)
            filterRow.BackgroundTransparency = 1
            filterRow.BorderSizePixel = 0
            filterRow.ScrollBarThickness = 2
            filterRow.ScrollingDirection = Enum.ScrollingDirection.X
            filterRow.AutomaticCanvasSize = Enum.AutomaticSize.X
            filterRow.CanvasSize = UDim2.fromOffset(0, 0)
            filterRow.Parent = content
            local fl = Instance.new("UIListLayout")
            fl.FillDirection = Enum.FillDirection.Horizontal
            fl.Padding = UDim.new(0, 6)
            fl.Parent = filterRow

            for _, cat in ipairs({ "Swords", "Guns", "Accessories", "Trinkets", "Materials" }) do
                local fbtn = makeButton(filterRow, cat == "Materials" and "Berries/Mat" or cat, vaultFilter == cat and COLORS.GeminiBlue or COLORS.CardElevated, COLORS.TextPrimary)
                fbtn.Size = UDim2.fromOffset(88, 46)
                fbtn.MouseButton1Click:Connect(function()
                    vaultFilter = cat
                    renderTab()
                end)
            end

            makeInputRow("Search item...", vaultSearch, "Filter", 2, function(txt)
                vaultSearch = txt or ""
                renderTab()
            end)

            local catList = CATALOG[vaultFilter] or CATALOG.Swords
            local ownedLines, missingLines = {}, {}
            local q = string.lower(vaultSearch)
            for _, itemName in ipairs(catList) do
                if q == "" or string.find(string.lower(itemName), q, 1, true) then
                    if HasItem(itemName) then
                        table.insert(ownedLines, string.format("✓ %s (Mas.%d)", itemName, GetItemMastery(itemName)))
                    else
                        table.insert(missingLines, "○ " .. itemName)
                    end
                end
            end
            makeCard(vaultFilter .. " — Owned (" .. #ownedLines .. ")", #ownedLines > 0 and table.concat(ownedLines, ", ") or "None yet", 3)
            makeCard(vaultFilter .. " — Missing (" .. #missingLines .. ")", #missingLines > 0 and table.concat({ table.unpack(missingLines, 1, math.min(20, #missingLines)) }, ", ") or "All collected!", 4)

        elseif UI.ActiveTab == "QUESTS & EVENTS" then
            makeCard("World & Puzzle Trackers", "Factory / Pirate Raid / Mirage V4 / Dungeons U29 / Blacksmith / Fishing / Saber / TTK / CDK / Skull Guitar", 1)
            makeInputRow("AltUsername (Social Pairing)...", Cfg.SocialPairing.AltUsername, "Pair / Retry", 2, function(txt)
                Cfg.SocialPairing.AltUsername = (txt or ""):match("^%s*(.-)%s*$") or ""
                State.SocialAlert = ""
                task.spawn(function()
                    RaceManager.RunRaceV3Tick()
                    renderTab()
                end)
            end)
            local hopTargets = {
                { Label = "Hop: rip_indra (Tushita)", Tag = "RIP_INDRA", Place = 7449423635 },
                { Label = "Hop: Full Moon (Soul Guitar / V4)", Tag = "FULL_MOON", Place = 7449423635 },
                { Label = "Hop: Mirage Island (Blue Gear)", Tag = "MIRAGE_ISLAND", Place = 7449423635 },
                { Label = "Hop: Soul Reaper / Darkbeard", Tag = "SOUL_REAPER", Place = 7449423635 },
            }
            for idx, ht in ipairs(hopTargets) do
                makeActionRow(ht.Label, idx + 2, function()
                    task.spawn(function() TargetedHop.HopForTarget(ht.Tag, ht.Place) end)
                end)
            end

        elseif UI.ActiveTab == "SETTINGS" then
            makeActionRow("Master Bot: " .. (Cfg.Master.Enabled and "ON" or "OFF"), 1, function()
                Cfg.Master.Enabled = not Cfg.Master.Enabled
                renderTab()
            end)
            makeActionRow("FPS Boost: " .. (Cfg.Performance.FPSBoost and "ON" or "OFF") .. " | White-Screen: " .. (Cfg.Performance.Disable3DRender and "ON" or "OFF"), 2, function()
                Cfg.Performance.Disable3DRender = not Cfg.Performance.Disable3DRender
                applyPerformanceSettings()
                renderTab()
            end)
            makeInputRow("RelayBaseUrl...", Cfg.TargetedServerHop.RelayBaseUrl, "Set Relay", 3, function(txt)
                if txt and txt ~= "" then
                    Cfg.TargetedServerHop.RelayBaseUrl = txt
                end
                task.spawn(function()
                    TargetedHop.CheckRelayHealth()
                    renderTab()
                end)
            end)
            makeActionRow("Test Relay /health | Clear Visited | Resync", 4, function()
                TargetedHop.VisitedJobIds = {}
                SyncInventoryAndStats()
                task.spawn(function()
                    TargetedHop.CheckRelayHealth()
                    renderTab()
                end)
            end)
            makeActionRow("Save JSON Config & State", 5, function()
                safeWriteJSON(CONFIG_PATH, Cfg)
                savePersistentState()
                pushLog("Saved JSON config & state")
                renderTab()
            end)
            makeActionRow("Unload Gemini Kaitun", 6, function()
                if typeof(env.GeminiKaitun_Unload) == "function" then
                    env.GeminiKaitun_Unload()
                end
            end)
        end
    end

    for _, def in ipairs(tabDefs) do
        local tb = makeButton(tabBar, def.Label, COLORS.CardElevated, COLORS.TextPrimary)
        tb.Name = "Tab_" .. def.Id
        tb.Size = UDim2.fromOffset(94, 46)
        tb.MouseButton1Click:Connect(function()
            UI.ActiveTab = def.Id
            for id, b in pairs(tabButtons) do
                b.BackgroundColor3 = (id == UI.ActiveTab) and COLORS.GeminiBlue or COLORS.CardElevated
            end
            renderTab()
        end)
        tabButtons[def.Id] = tb
    end
    tabButtons[UI.ActiveTab].BackgroundColor3 = COLORS.GeminiBlue

    -- Floating Sparkle Toggle Button (always >= 48x48 and anchored safely inside ScreenGui)
    local fab = makeButton(sg, "❖", COLORS.CardGlass, COLORS.GeminiCyan)
    fab.Name = "FloatingSparkle"
    fab.AnchorPoint = Vector2.new(0, 1)
    fab.Position = UDim2.new(0, 14, 1, -14)
    fab.Size = UDim2.fromOffset(48, 48)
    fab.ZIndex = 20
    fab.Visible = Cfg.UI.ShowFloatingSparkle
    makeCorner(fab, 24)
    local _, fabGrad = makeGeminiStroke(fab, 1.6)
    UI.FloatingBtn = fab

    fab.MouseButton1Click:Connect(function()
        UI.Visible = not UI.Visible
        main.Visible = UI.Visible
    end)

    local function getViewport()
        if sg and sg.Parent and sg.AbsoluteSize.X > 10 and sg.AbsoluteSize.Y > 10 then
            return sg.AbsoluteSize
        end
        local cam = workspace.CurrentCamera
        local rawVp = cam and cam.ViewportSize or Vector2.new(1280, 720)
        return Vector2.new(rawVp.X, math.max(200, rawVp.Y - 64))
    end

    main.AnchorPoint = Vector2.new(0.5, 0.5)
    main.Position = UDim2.fromScale(0.5, 0.5)

    local function updateResponsiveLayout()
        if State.Unloaded or not main.Parent then return end
        local vp = getViewport()
        local isPortrait = vp.X < 540
        local isShortLandscape = (not isPortrait) and vp.Y < 460

        local w, h, scale
        if isPortrait then
            w = math.max(280, math.min(368, vp.X - 16))
            h = math.max(280, math.min(540, vp.Y - 24))
            scale = 1
        elseif isShortLandscape then
            w = math.max(460, math.min(680, vp.X - 32))
            h = math.max(230, math.min(312, vp.Y - 20))
            scale = 1
        else
            w = math.min(760, vp.X - 24)
            h = math.min(470, vp.Y - 24)
            if Cfg.UI.UIScaleOverride ~= "Auto" and tonumber(Cfg.UI.UIScaleOverride) then
                scale = tonumber(Cfg.UI.UIScaleOverride)
            else
                scale = (vp.X >= 1200 and vp.Y >= 700) and math.clamp(math.min((vp.X - 40) / w, (vp.Y - 40) / h), 1.0, 1.15) or 1.0
            end
        end

        uiScale.Scale = scale
        main.Size = UDim2.fromOffset(w, h)
        local renderedW = w * scale
        local renderedH = h * scale
        local cx = math.floor(vp.X * 0.5)
        local cy = math.floor(vp.Y * 0.5)
        main.Position = UDim2.fromOffset(
            math.clamp(cx, math.ceil(renderedW * 0.5) + 4, math.max(math.ceil(renderedW * 0.5) + 4, vp.X - math.ceil(renderedW * 0.5) - 4)),
            math.clamp(cy, math.ceil(renderedH * 0.5) + 4, math.max(math.ceil(renderedH * 0.5) + 4, vp.Y - math.ceil(renderedH * 0.5) - 4))
        )

        local fx = math.clamp(14, 6, math.max(6, vp.X - 54))
        local fy = math.clamp(vp.Y - 14, 54, math.max(54, vp.Y - 6))
        fab.Position = UDim2.fromOffset(fx, fy)
    end

    makeDraggable(header, main, getViewport)
    makeDraggable(fab, fab, getViewport)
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

    -- Toggle hotkey (Insert / RightControl)
    trackConn(UserInputService.InputBegan:Connect(function(input, gp)
        if gp then return end
        local keyName = tostring(Cfg.UI.ToggleKey or "Insert")
        if input.KeyCode == Enum.KeyCode.Insert or input.KeyCode == Enum.KeyCode.RightControl or input.KeyCode.Name == keyName then
            UI.Visible = not UI.Visible
            main.Visible = UI.Visible
        end
    end))

    -- Smooth Gemini gradient rotation & sparkle pulse
    local tAcc = 0
    trackConn(RunService.Heartbeat:Connect(function(dt)
        if State.Unloaded then return end
        tAcc = tAcc + dt
        mainGrad.Rotation = (tAcc * 32) % 360
        fabGrad.Rotation = (360 - (tAcc * 45) % 360)
    end))

    local lastRenderedKey = ""
    local function getRenderKey()
        local crit, critName = IsCriticalTaskActive()
        return table.concat({
            UI.ActiveTab,
            tostring(State.Level),
            tostring(State.CurrentSea),
            tostring(State.ActiveTask),
            tostring(State.DoubleExpSeconds),
            tostring(State.Bones),
            tostring(State.BoneRollsLeft),
            tostring(State.RelayStatus.status),
            tostring(State.RelayStatus.cachedCount),
            tostring(State.ProtectedItemHeld),
            tostring(crit),
            tostring(critName),
            tostring(Cfg.ExpBoosters.AutoBone2xExp),
            tostring(Cfg.Master.Enabled),
            tostring(Cfg.Performance.Disable3DRender),
            tostring(State.U30SecretsFound),
            tostring(State.SocialAlert),
        }, "|")
    end

    UI.RefreshHooks.RefreshTelemetry = function(force)
        if telemetryLbl and telemetryLbl.Parent then
            telemetryLbl.Text = string.format(
                "Lv %d | S%d | %dB | %dF | %s",
                State.Level, State.CurrentSea, State.Beli, State.Fragments, State.Race
            )
        end
        local key = getRenderKey()
        if force or key ~= lastRenderedKey then
            lastRenderedKey = key
            renderTab()
        end
    end

    UI.RefreshHooks.UpdateResponsiveLayout = updateResponsiveLayout
    lastRenderedKey = getRenderKey()
    renderTab()
end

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

local function Unload()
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
    UI.FloatingBtn = nil
    env.GeminiKaitun_Unload = nil
end

env.GeminiKaitun_Unload = Unload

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
