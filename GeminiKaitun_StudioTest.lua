--!nocheck
--[[
    GeminiKaitun_StudioTest.lua — Automated 11-Test Suite for Roblox Studio
    Tests the real GeminiKaitun_Core module against a complete mocked Blox Fruits U30 tree:
      1. Config Sanitizer
      2. 2x EXP Codes & Bone Toggle
      3. 6/6 Races V3 & Draco Exclusion (+ Slayer Skin)
      4. Lv 1 -> 3000 Smart Progression (Dungeons U29, Submerged Headbands, 40 Secrets, UI sync)
      5. Sea Fruit Strategy (S1 Light>Magma, S2/3 Buddha + Awaken, Combat V2 lock/restore)
      6. 12/13 Melees & Hard Exclusions (Sanguine Art & Mythical Scroll excluded)
      7. Social Pairing Hybrid
      8. BananaHub SSE Hop & New PlaceIds (79091703265657 / 100117331123089, Verifier, Tier-2 fallback)
      9. Guards, Haki/Berry Craft, TTK, Mirage V4, Blacksmith & Fishing
     10. Responsive UI Bounds/TextFits/TapTarget & Teardown (GeminiKaitun_Unload)
     11. Loader Config Parity, ItemGoals Gating, AutoRejoin & Webhook
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Lighting = game:GetService("Lighting")
local HttpService = game:GetService("HttpService")

local StudioTest = {}

local function assertTrue(cond, msg)
    if not cond then
        error("[ASSERT FAILED] " .. tostring(msg), 2)
    end
end

local function assertEqual(actual, expected, msg)
    if actual ~= expected then
        error(string.format("[ASSERT FAILED] %s (expected=%s, actual=%s)", tostring(msg), tostring(expected), tostring(actual)), 2)
    end
end

-- Build or refresh deterministic Blox Fruits U30 mock hierarchy in Studio
local function buildMockEnvironment(lp)
    local mockCreated = {}
    local function track(inst)
        table.insert(mockCreated, inst)
        return inst
    end

    -- Cleanup old mocks if present
    for _, oldName in ipairs({ "Remotes", "Modules" }) do
        local ex = ReplicatedStorage:FindFirstChild(oldName)
        if ex and ex:GetAttribute("GeminiMock") then ex:Destroy() end
    end
    for _, oldWs in ipairs({ "Enemies", "Map", "Berries", "NPCs", "_WorldOrigin" }) do
        local ex = workspace:FindFirstChild(oldWs)
        if ex and ex:GetAttribute("GeminiMock") then ex:Destroy() end
    end
    if lp:FindFirstChild("Data") and lp.Data:GetAttribute("GeminiMock") then
        lp.Data:Destroy()
    end

    -- Mock Data folder
    local data = Instance.new("Folder")
    data.Name = "Data"
    data:SetAttribute("GeminiMock", true)
    local lv = Instance.new("IntValue"); lv.Name = "Level"; lv.Value = 1; lv.Parent = data
    local beli = Instance.new("IntValue"); beli.Name = "Beli"; beli.Value = 5000000; beli.Parent = data
    local frags = Instance.new("IntValue"); frags.Name = "Fragments"; frags.Value = 25000; frags.Parent = data
    local race = Instance.new("StringValue"); race.Name = "Race"; race.Value = "Human"; race.Parent = data
    local df = Instance.new("StringValue"); df.Name = "DevilFruit"; df.Value = ""; df.Parent = data
    local dexp = Instance.new("IntValue"); dexp.Name = "DoubleExp"; dexp.Value = 0; dexp.Parent = data
    data.Parent = lp
    track(data)

    -- Mock Workspace hierarchy
    local enemies = Instance.new("Folder"); enemies.Name = "Enemies"; enemies:SetAttribute("GeminiMock", true); enemies.Parent = workspace; track(enemies)
    local map = Instance.new("Folder"); map.Name = "Map"; map:SetAttribute("GeminiMock", true); map.Parent = workspace; track(map)
    local npcs = Instance.new("Folder"); npcs.Name = "NPCs"; npcs:SetAttribute("GeminiMock", true); npcs.Parent = workspace; track(npcs)
    local berries = Instance.new("Folder"); berries.Name = "Berries"; berries:SetAttribute("GeminiMock", true); berries.Parent = workspace; track(berries)
    local worldOrigin = Instance.new("Folder"); worldOrigin.Name = "_WorldOrigin"; worldOrigin:SetAttribute("GeminiMock", true); worldOrigin.Parent = workspace; track(worldOrigin)
    local locations = Instance.new("Folder"); locations.Name = "Locations"; locations.Parent = worldOrigin

    -- Spawn a mock Berry bush & world fruit for Collector test
    local bush = Instance.new("Part")
    bush.Name = "Red Cherry"
    bush.Anchored = true
    bush.Position = Vector3.new(10, 5, 10)
    bush:SetAttribute("HasBerry", true)
    bush.Parent = berries

    local worldFruit = Instance.new("Tool")
    worldFruit.Name = "Light Fruit"
    worldFruit:SetAttribute("GeminiMock", true)
    local wfHandle = Instance.new("Part")
    wfHandle.Name = "Handle"
    wfHandle.Anchored = true
    wfHandle.Position = Vector3.new(25, 5, 25)
    wfHandle.Parent = worldFruit
    worldFruit.Parent = workspace
    track(worldFruit)

    -- Mock Remotes & Modules.Net
    local remotes = Instance.new("Folder"); remotes.Name = "Remotes"; remotes:SetAttribute("GeminiMock", true); remotes.Parent = ReplicatedStorage; track(remotes)
    local modules = Instance.new("Folder"); modules.Name = "Modules"; modules:SetAttribute("GeminiMock", true); modules.Parent = ReplicatedStorage; track(modules)
    local net = Instance.new("Folder"); net.Name = "Net"; net.Parent = modules
    local regAtk = Instance.new("RemoteEvent"); regAtk.Name = "RE/RegisterAttack"; regAtk.Parent = net
    local regHit = Instance.new("RemoteEvent"); regHit.Name = "RE/RegisterHit"; regHit.Parent = net

    local mockState = {
        Inventory = {},
        RedeemedCodes = {},
        Bones = 150,
        BoneRolls = 10,
        SwordStock = "Wando",
        ColorStock = "Pure Red",
        DungeonIn = false,
        DungeonBuffPicked = nil,
        DungeonSwept = false,
        BlacksmithUpgraded = {},
        CraftedScrolls = {},
        MirageMoonLooked = false,
        BlueGearCollected = false,
        LeverPulled = false,
        FishingCast = false,
        FishingTrophy = false,
        CollectedBerries = 0,
        TrinketsRolled = {},
        SlayerUnlocked = false,
        WenlockState = 2,
        SecretsCount = 0,
        HeadbandsOwned = 0,
    }

    local redeemRemote = Instance.new("BindableFunction")
    redeemRemote.Name = "Redeem"
    redeemRemote.Parent = remotes
    redeemRemote.OnInvoke = function(code)
        table.insert(mockState.RedeemedCodes, code)
        dexp.Value = dexp.Value + 1200
        return "Success"
    end

    local commF = Instance.new("BindableFunction")
    commF.Name = "CommF_"
    commF.Parent = remotes
    commF.OnInvoke = function(cmd, a1, a2)
        if cmd == "getInventory" then
            return mockState.Inventory
        elseif cmd == "SetTeam" then
            return true
        elseif cmd == "Bones" then
            if a1 == "Check" then
                return { Bones = mockState.Bones, RollsLeft = mockState.BoneRolls }
            elseif a1 == "Buy" then
                if mockState.Bones >= 50 and mockState.BoneRolls > 0 then
                    mockState.Bones = mockState.Bones - 50
                    mockState.BoneRolls = mockState.BoneRolls - 1
                    dexp.Value = 600
                    return { DoubleExp = true, DoubleExpSeconds = 600 }
                end
                return false
            end
        elseif cmd == "CollectBerry" then
            mockState.CollectedBerries = mockState.CollectedBerries + 1
            return true
        elseif cmd == "BuyHaki" then
            return true
        elseif cmd == "CitizenQuestProgress" then
            if a1 == "Check" then return 2 end
            return true
        elseif cmd == "KenTalk2" then
            if a1 == "Progress" then return "Ready" end
            return true
        elseif cmd == "HornedMan" then
            return "Done"
        elseif cmd == "ColorsDealer" then
            if a1 == "1" then return mockState.ColorStock end
            return true
        elseif cmd == "BaristaCousin" and a1 == "Craft" then
            return true
        elseif cmd == "LegendarySwordDealer" then
            if a1 == "1" then return mockState.SwordStock end
            if a1 == "2" then
                table.insert(mockState.Inventory, { Name = mockState.SwordStock, Mastery = 300, Count = 1, Type = "Sword" })
                beli.Value = beli.Value - 2000000
                if mockState.SwordStock == "Wando" then mockState.SwordStock = "Saddi"
                elseif mockState.SwordStock == "Saddi" then mockState.SwordStock = "Shisui" end
                return true
            end
        elseif cmd == "MysteriousMan" and a1 == "Buy" then
            table.insert(mockState.Inventory, { Name = "True Triple Katana", Mastery = 1, Count = 1, Type = "Sword" })
            return true
        elseif cmd == "Blacksmith" and a1 == "Upgrade" then
            table.insert(mockState.BlacksmithUpgraded, a2)
            return true
        elseif cmd == "DragonTalonSage" and a1 == "CraftScroll" then
            table.insert(mockState.CraftedScrolls, a2)
            return true
        elseif cmd == "Fisherman" and a1 == "GetRod" then
            return true
        elseif cmd == "Fishing" then
            if a1 == "Cast" then mockState.FishingCast = true; return true end
            if a1 == "Reel" then mockState.FishingTrophy = true; return { Trophy = true } end
        elseif cmd == "Lucien" then
            if a1 == "Status" then
                return {
                    InDungeon = mockState.DungeonIn,
                    BuffChoices = { "Stats +500", "Cooldown Reduction", "Lifesteal" },
                    StalledRoom = true,
                }
            elseif a1 == "PickBuff" then
                mockState.DungeonBuffPicked = a2
                return true
            end
        elseif cmd == "DungeonAOESweep" then
            mockState.DungeonSwept = true
            return true
        elseif cmd == "TrinketExpert" and a1 == "Roll" then
            table.insert(mockState.TrinketsRolled, "Warrior Trinket")
            return "Warrior Trinket"
        elseif cmd == "GetFruits" then
            if a1 == "Mirage" then
                return { { Name = "Dragon-Dragon", OnSale = true } }
            end
            return { { Name = "Buddha-Buddha", OnSale = true } }
        elseif cmd == "PurchaseRawFruit" then
            df.Value = tostring(a1)
            return true
        elseif cmd == "Awakener" then
            if a1 == "Check" then return true end
            return true
        elseif cmd == "Mirage" then
            if a1 == "LookMoon" then mockState.MirageMoonLooked = true; return true end
            if a1 == "CollectBlueGear" then mockState.BlueGearCollected = true; return true end
        elseif cmd == "TempleOfTime" and a1 == "PullLever" then
            mockState.LeverPulled = true
            return true
        elseif cmd == "Alchemist" then
            return 0
        elseif cmd == "Wenlocktoad" then
            if a1 == "1" then return mockState.WenlockState end
            return true
        elseif cmd == "DarkBladeSkin" then
            mockState.SlayerUnlocked = true
            return true
        elseif cmd == "RemoveFruit" then
            df.Value = ""
            return true
        elseif cmd == "BuyAdvancedCombat" then
            table.insert(mockState.Inventory, { Name = "Advanced Combat", Mastery = 1, Count = 1, Type = "Melee" })
            return true
        elseif cmd == "Sea1Secrets" then
            mockState.SecretsCount = 40
            return 40
        elseif cmd == "SharkmanMaster" then
            mockState.HeadbandsOwned = 6
            table.insert(mockState.Inventory, { Name = "Submerged Headband (Black)", Mastery = 1, Count = 1, Type = "Accessory" })
            return true
        elseif cmd == "StartQuest" then
            return true
        elseif cmd == "ProExpert" or cmd == "SaberQuest" then
            table.insert(mockState.Inventory, { Name = "Saber", Mastery = 1, Count = 1, Type = "Sword" })
            return true
        elseif cmd == "PoleQuest" then
            table.insert(mockState.Inventory, { Name = "Pole (1st Form)", Mastery = 1, Count = 1, Type = "Sword" })
            return true
        elseif cmd == "CDKQuest" then
            table.insert(mockState.Inventory, { Name = "Cursed Dual Katana", Mastery = 1, Count = 1, Type = "Sword" })
            return true
        elseif string.find(cmd, "^Buy") then
            return true
        end
        return true
    end

    local function cleanup()
        for _, inst in ipairs(mockCreated) do
            pcall(function() inst:Destroy() end)
        end
    end

    return mockState, data, cleanup
end

function StudioTest.RunAll(coreLoaderFn)
    local env = (typeof(getgenv) == "function" and getgenv()) or _G
    env.__GEMINI_KAITUN_TEST_MODE = true

    local lp = Players.LocalPlayer
    assertTrue(lp ~= nil, "LocalPlayer must exist")
    if not lp.Character then
        lp.CharacterAdded:Wait()
    end

    local mockState, dataFolder, cleanupMocks = buildMockEnvironment(lp)

    -- Load Core Module (or accept module table directly)
    local Core
    if typeof(coreLoaderFn) == "function" then
        Core = coreLoaderFn()
    else
        local mod = ReplicatedStorage:FindFirstChild("GeminiKaitun_Core")
        assertTrue(mod ~= nil, "ReplicatedStorage.GeminiKaitun_Core ModuleScript missing")
        Core = require(mod)
    end
    assertTrue(typeof(Core) == "table", "Core API must return a table")

    -- Reset shared singleton state so RunAll() is 100% idempotent across repeated in-session runs
    Core.State.Unloaded = false
    Core.State.Running = false
    Core.State._lastRejoinAt = nil
    Core.State.CodesRedeemed = {}
    Core.State.RacesV3Done = {}
    Core.State.Inventory = {}
    Core.State.U30SecretsFound = 0
    Core.State.Flags = {}
    Core.State.ExpansionHooks.RejoinOverride = nil
    Core.State.ExpansionHooks.HttpRequestOverride = nil
    Core.Config.ExpBoosters.AutoBone2xExp = true
    Core.Config.Webhook.Enabled = false
    Core.Config.Webhook.Url = ""
    Core.Config.Performance.AutoRejoinOnKick = true
    Core.Config.ItemGoals.Saber = true
    Core.Config.ItemGoals.FarmPole = false
    Core.Config.ItemGoals.CDK = true
    Core.UI.Overrides = {}
    if env.__GeminiRAMFiles then
        env.__GeminiRAMFiles["GeminiKaitun_HopState.json"] = nil
    end
    Core.TargetedHop.VisitedJobIds = {}

    local results = {}
    local function runCase(id, name, fn)
        local ok, err = pcall(fn)
        table.insert(results, { id = id, name = name, passed = ok, err = err })
        if ok then
            print(string.format("[PASS] Test %d: %s", id, name))
        else
            warn(string.format("[FAIL] Test %d: %s -> %s", id, name, tostring(err)))
        end
    end

    -- TEST 1: Config Sanitizer
    runCase(1, "Config Sanitizer", function()
        local bad = {
            Master = { Team = "InvalidTeam", TargetMaxLevel = 99999 },
            Combat = { TweenSpeed = -10, AttackDelay = 0/0 },
            RacesV3 = { TargetRaces = { "Human", "Draco", "Shark" } },
            TargetedServerHop = "corrupt_string",
        }
        local clean = Core.SanitizeConfig(bad)
        assertEqual(clean.Master.Team, "Pirates", "Invalid Team must fall back to Pirates")
        assertEqual(clean.Master.TargetMaxLevel, 3000, "TargetMaxLevel clamped to 3000")
        assertEqual(clean.Combat.TweenSpeed, 50, "TweenSpeed clamped to min 50")
        assertEqual(clean.Combat.AttackDelay, 0.11, "NaN AttackDelay must fall back to default")
        assertTrue(typeof(clean.TargetedServerHop) == "table", "Corrupt subtable replaced with defaults")
        for _, r in ipairs(clean.RacesV3.TargetRaces) do
            assertTrue(r ~= "Draco", "Draco must be stripped from TargetRaces")
        end

        -- Validate complete SettingFarm + getgenv().Team mapper (full user loader config)
        local fakeEnv = {
            Team = "Marines",
            SettingFarm = {
                ["Fruits"] = {
                    ["Fruit"] = {
                        ["EatFruitFromStorage"] = true,
                        ["AutoRollGacha"] = false,
                        ["AutoStoreFruits"] = true,
                        ["AutoBuyDealerStock"] = false,
                        ["AutoAwakenBuddhaZ"] = false,
                        ["FruitEat"] = {
                            [1] = { "Light-Light", "Magma-Magma" },
                            [2] = { "Buddha-Buddha" },
                        },
                    },
                },
                ["White Screen"] = true,
                ["Boost FPS"] = { ["FpsBoost"] = true },
                ["Lock Fps"] = { ["Enabled"] = true, ["FpsCap"] = 60 },
                ["Settings"] = {
                    ["TargetMaxLevel"] = 2800,
                    ["TweenSpeed"] = 180,
                    ["FastAttack"] = false,
                    ["BringMobs"] = false,
                    ["TripleQuest"] = true,
                    ["AutoAddStats"] = true,
                    ["StatStrategy"] = "Melee_Def_Fruit",
                    ["RedeemCode"] = true,
                    ["AutoBone2xExp"] = false,
                    ["AutoUpdate30Secrets"] = false,
                    ["AutoDungeonsU29"] = false,
                    ["AutoMirageV4"] = false,
                    ["AutoFishing"] = false,
                    ["AutoBlacksmith"] = false,
                    ["AutoAll6RacesV3"] = false,
                    ["KeepRace"] = "Cyborg",
                    ["PvpV3Mode"] = "AltOnly",
                    ["SocialMode"] = "Solo",
                    ["AltUsername"] = "AltPair01",
                    ["Sea2KeyHop"] = true,
                    ["UseLocalRelay"] = false,
                    ["HopMode"] = "PublicFallbackOnly",
                    ["MaxPlayersPerServer"] = 6,
                    ["RelayBaseUrl"] = "http://127.0.0.1:9999",
                    ["AutoQueueOnTeleport"] = false,
                    ["HopIfFoundNearExploiter"] = true,
                    ["AutoRejoinOnKick"] = false,
                    ["AntiAFK"] = false,
                    ["Mastery"] = false,
                },
                ["Farm"] = {
                    ["Get Items"] = {
                        ["FarmPole"] = false,
                        ["FarmItems"] = false,
                        ["CDK"] = true,
                        ["TTK"] = false,
                        ["Saber"] = true,
                        ["SoulGuita"] = true,
                        ["SoulGuitaHop"] = true,
                        ["SwanFruitHop"] = true,
                        ["DracoItems"] = false,
                        ["AdvancedCombat"] = false,
                        ["AutoHakiAndBerries"] = false,
                    },
                },
                ["Webhook"] = {
                    ["Enabled"] = true,
                    ["Url"] = "https://discord.com/api/webhooks/test",
                    ["NotifyMilestones"] = true,
                },
                ["UI"] = {
                    ["ToggleKey"] = "RightControl",
                    ["ShowFloatingSparkle"] = false,
                    ["AutoSaveJSON"] = false,
                },
            },
        }
        local mapped = Core.SanitizeConfig(Core.ExtractSettingFarm(fakeEnv))
        assertEqual(mapped.Master.Team, "Marines", "Team must map to Master.Team")
        assertEqual(mapped.Master.TargetMaxLevel, 2800, "TargetMaxLevel must map")
        assertEqual(mapped.Master.AutoUpdate30Secrets, false, "AutoUpdate30Secrets must map")
        assertEqual(mapped.Performance.Disable3DRender, true, "White Screen must map to Disable3DRender")
        assertEqual(mapped.Performance.FPSBoost, true, "Boost FPS must map to FPSBoost")
        assertEqual(mapped.Performance.FPSCap, 60, "Lock Fps must map to FPSCap")
        assertEqual(mapped.Performance.AutoRejoinOnKick, false, "AutoRejoinOnKick must map")
        assertEqual(mapped.Performance.AntiAFK, false, "AntiAFK must map")
        assertEqual(mapped.Combat.TweenSpeed, 180, "TweenSpeed must map to Combat.TweenSpeed")
        assertEqual(mapped.Combat.FastAttack, false, "FastAttack must map")
        assertEqual(mapped.Combat.BringMobs, false, "BringMobs must map")
        assertEqual(mapped.Stats.Strategy, "Melee_Def_Fruit", "StatStrategy must map")
        assertEqual(mapped.ExpBoosters.AutoBone2xExp, false, "AutoBone2xExp must map")
        assertEqual(mapped.DungeonsU29.Enabled, false, "AutoDungeonsU29 must map")
        assertEqual(mapped.MirageAndV4Story.AutoMirageBlueGear, false, "AutoMirageV4 must map")
        assertEqual(mapped.SmartKaitun.AutoFishing, false, "AutoFishing must map")
        assertEqual(mapped.SmartKaitun.AutoBlacksmithAndScrolls, false, "AutoBlacksmith must map")
        assertEqual(mapped.RacesV3.AutoAll6RacesV3, false, "AutoAll6RacesV3 must map")
        assertEqual(mapped.RacesV3.FinalKeepRace, "Cyborg", "KeepRace must map")
        assertEqual(mapped.RacesV3.PvpV3Mode, "AltOnly", "PvpV3Mode must map")
        assertEqual(mapped.SocialPairing.Mode, "Solo", "SocialMode must map")
        assertEqual(mapped.SocialPairing.AltUsername, "AltPair01", "AltUsername must map")
        assertEqual(mapped.TargetedServerHop.UseLocalRelay, false, "UseLocalRelay must map")
        assertEqual(mapped.TargetedServerHop.Mode, "PublicFallbackOnly", "HopMode must map")
        assertEqual(mapped.TargetedServerHop.MaxPlayersPerServer, 6, "MaxPlayersPerServer must map")
        assertEqual(mapped.TargetedServerHop.RelayBaseUrl, "http://127.0.0.1:9999", "RelayBaseUrl must map")
        assertEqual(mapped.TargetedServerHop.AutoQueueOnTeleport, false, "AutoQueueOnTeleport must map")
        assertEqual(mapped.SafetyGuards.HopIfPlayerNear, true, "HopIfFoundNearExploiter must map")
        assertEqual(mapped.FruitStrategy.EatFruitFromStorage, true, "EatFruitFromStorage must map")
        assertEqual(mapped.FruitStrategy.AutoRollGacha, false, "AutoRollGacha must map")
        assertEqual(mapped.FruitStrategy.AutoBuyDealerStock, false, "AutoBuyDealerStock must map")
        assertEqual(mapped.FruitStrategy.AutoAwakenBuddhaZ, false, "AutoAwakenBuddhaZ must map")
        assertEqual(mapped.FruitStrategy.CustomPriorityFruits[1], "Buddha-Buddha", "Group [2] must rank ahead of [1]")
        assertEqual(mapped.ItemGoals.CDK, true, "CDK toggle must map")
        assertEqual(mapped.ItemGoals.SkullGuitar, true, "SoulGuita toggle must map")
        assertEqual(mapped.ItemGoals.FarmPole, false, "FarmPole toggle must map")
        assertEqual(mapped.ItemGoals.DojoBeltsAndDracoItems, false, "DracoItems toggle must map")
        assertEqual(mapped.TTKManager.AutoBuyLegendarySwords, false, "TTK toggle must map")
        assertEqual(mapped.FightingStyles.AutoAdvancedCombat, false, "AdvancedCombat toggle must map")
        assertEqual(mapped.HakiSystem.AutoCraftHakiWithBerries, false, "AutoHakiAndBerries toggle must map")
        assertEqual(mapped.Webhook.Enabled, true, "Webhook.Enabled must map")
        assertEqual(mapped.Webhook.Url, "https://discord.com/api/webhooks/test", "Webhook.Url must map")
        assertEqual(mapped.Webhook.NotifyMilestones, true, "Webhook.NotifyMilestones must map")
        assertEqual(mapped.UI.ToggleKey, "RightControl", "UI.ToggleKey must map")
        assertEqual(mapped.UI.ShowFloatingSparkle, false, "UI.ShowFloatingSparkle must map")
        assertEqual(mapped.UI.AutoSaveJSON, false, "UI.AutoSaveJSON must map")
    end)

    -- TEST 2: 2x EXP Codes & Bone Toggle
    runCase(2, "2x EXP Codes & Bone Toggle", function()
        Core.State.Level = 1500
        Core.State.DoubleExpSeconds = 0
        Core.State.CodesRedeemed = {}
        mockState.RedeemedCodes = {}
        Core.Config.ExpBoosters.RedeemMode = "RedeemAllAtOnce"
        Core.Config.ExpBoosters.ExtraCustomCodes = { "KITT_RESET", "SUB2GAMERROBOT_RESET1", "SUB2UNCLEKIZARU" }

        local redeemedCount = Core.ExpManager.RedeemCodesTick()
        assertEqual(redeemedCount, 17, "Must redeem exactly 17 2x EXP codes")
        for _, code in ipairs(mockState.RedeemedCodes) do
            assertTrue(not Core.ExpManager.IsStatResetCode(code), "Stat reset code must never be redeemed: " .. code)
        end

        -- Stop at Lv 2800
        Core.State.Level = 2800
        Core.State.CodesRedeemed = {}
        assertEqual(Core.ExpManager.RedeemCodesTick(), 0, "Must stop redeeming codes at Lv 2800+")

        -- Bone 2x EXP Toggle ON -> OFF
        Core.State.Level = 2000
        Core.State.CurrentSea = 3
        Core.State.DoubleExpSeconds = 0
        Core.Config.ExpBoosters.AutoBone2xExp = false
        local okDisabled = Core.ExpManager.ProcessBone2xExp()
        assertEqual(okDisabled, false, "AutoBone2xExp=false must skip Bone rolls")

        Core.Config.ExpBoosters.AutoBone2xExp = true
        local okBone, boneMsg = Core.ExpManager.ProcessBone2xExp()
        assertTrue(okBone == true and boneMsg == "2xEXP_Obtained", "AutoBone2xExp=true must roll Death King until 2x EXP procs")
    end)

    -- TEST 3: 6/6 Races V3 & Draco Exclusion (+ Slayer Skin)
    runCase(3, "6/6 Races V3 & Draco Exclusion", function()
        dataFolder.Level.Value = 1200
        dataFolder.Beli.Value = 5000000
        dataFolder.Fragments.Value = 10000
        Core.State.CurrentSea = 2
        Core.State.RacesV3Done = {}
        Core.State.SlayerSkinUnlocked = false
        mockState.WenlockState = 2
        table.insert(mockState.Inventory, { Name = "Dark Blade", Mastery = 1, Count = 1, Type = "Sword" })
        Core.SyncInventoryAndStats()

        for _, r in ipairs(Core.Races6) do
            assertTrue(r ~= "Draco", "Draco must not appear in Races6")
            dataFolder.Race.Value = r
            Core.SyncInventoryAndStats()
            Core.RaceManager.RunRaceV3Tick()
            assertTrue(Core.State.RacesV3Done[r] == true, "Race V3 should complete for: " .. r)
        end
        assertTrue(Core.State.RacesV3Done["Draco"] == nil, "Draco must remain excluded")
        assertTrue(Core.State.SlayerSkinUnlocked == true, "Slayer Skin should auto-unlock when Dark Blade is owned")
    end)

    -- TEST 4: Lv 1 -> 3000 Smart Progression (Dungeons U29, Submerged, 40 Secrets)
    runCase(4, "Lv 1 -> 3000 Smart Progression", function()
        dataFolder.Level.Value = 1200
        Core.SyncInventoryAndStats()
        Core.State.CurrentSea = 2
        mockState.DungeonIn = true
        local okDung = Core.WorldEvents.RunDungeonsU29()
        assertTrue(okDung, "Dungeons U29 should run at Lv 1100+ in Sea 2/3")
        assertEqual(mockState.DungeonBuffPicked, "Lifesteal", "Must pick Lifesteal highest buff priority")
        assertTrue(mockState.DungeonSwept, "AOE fallback sweep should run on stalled room")
        mockState.DungeonIn = false

        -- Submerged bracket + Headbands
        dataFolder.Level.Value = 2650
        Core.State.CurrentSea = 3
        local br = Core.Scheduler.SelectLevelBracket(2650, 3)
        assertEqual(br.Quest, "SubmergedQuest3", "Lv 2650 should select SubmergedQuest3")

        -- Update 30 Secrets
        dataFolder.Level.Value = 2850
        Core.SyncInventoryAndStats()
        Core.Scheduler.StepOnce()
        assertEqual(Core.State.U30SecretsFound, 40, "Update 30 Sea 1 Secrets should progress to 40/40")
    end)

    -- TEST 5: Sea Fruit Strategy
    runCase(5, "Sea Fruit Strategy", function()
        local up1 = Core.FruitManager.ShouldUpgradeFruit("Magma-Magma", "Light-Light", 1)
        assertEqual(up1, true, "Sea 1 should upgrade Magma -> Light")
        local down1 = Core.FruitManager.ShouldUpgradeFruit("Light-Light", "Magma-Magma", 1)
        assertEqual(down1, false, "Sea 1 must NEVER downgrade Light -> Magma")
        local up2 = Core.FruitManager.ShouldUpgradeFruit("Light-Light", "Buddha-Buddha", 2)
        assertEqual(up2, true, "Sea 2/3 should prefer Buddha-Buddha")

        Core.State.FruitSwitchLock = true
        local blocked = Core.FruitManager.ShouldUpgradeFruit("", "Buddha-Buddha", 3)
        assertEqual(blocked, false, "FruitSwitchLock must block eating during Advanced Combat V2")
        Core.State.FruitSwitchLock = false
    end)

    -- TEST 6: 12/13 Melees & Hard Exclusions
    runCase(6, "12/13 Melees & Hard Exclusions", function()
        assertEqual(#Core.FightingStyles12, 12, "Fighting styles list must have denominator 12")
        for _, m in ipairs(Core.FightingStyles12) do
            assertTrue(m.Name ~= "Sanguine Art", "Sanguine Art must be strictly excluded")
            table.insert(mockState.Inventory, { Name = m.Name, Mastery = 500, Count = 1, Type = "Melee" })
        end
        Core.SyncInventoryAndStats()
        local done, status = Core.MeleeManager.RunMeleeTick()
        assertTrue(done and status == "12/12_Complete", "All 12/12 Melees should report complete")

        -- Verify Mythical Scroll is never crafted
        mockState.CraftedScrolls = {}
        Core.WorldEvents.RunBlacksmithAndScrolls()
        for _, s in ipairs(mockState.CraftedScrolls) do
            assertTrue(s ~= "Mythical Scroll", "Mythical Scroll must be strictly excluded")
        end
    end)

    -- TEST 7: Social Pairing Hybrid
    runCase(7, "Social Pairing Hybrid", function()
        Core.State.RacesV3Done["Angel"] = nil
        dataFolder.Race.Value = "Angel"
        dataFolder.Level.Value = 1200
        mockState.WenlockState = 1
        Core.SyncInventoryAndStats()
        Core.State.CurrentSea = 2
        Core.Config.SocialPairing.AltUsername = "NonExistentAlt_999"
        Core.Config.SocialPairing.Mode = "AltOnly"
        local okAlt, msgAlt = Core.RaceManager.RunRaceV3Tick()
        mockState.WenlockState = 2
        assertEqual(okAlt, false, "AltOnly without Alt in server should pause")
        assertEqual(msgAlt, "WaitingForAlt", "Should return WaitingForAlt")
        assertTrue(Core.State.SocialAlert ~= "", "Should populate UI SocialAlert banner")
    end)

    -- TEST 8: BananaHub SSE Hop & New PlaceIds
    runCase(8, "BananaHub SSE Hop & New PlaceIds", function()
        local samplePayload = {
            {
                _id = 3148282,
                Players = 4,
                jobid = "c9c1c63a-f819-4b77-b500-553b5d56029b",
                originalJobid = "BananaCat-fake-wrapper",
                name = "Cursed Captain",
                placeid = 79091703265657,
                createdAt = "2026-12-13T15:27:37.288Z",
            },
            {
                _id = 3148283,
                Players = 3,
                jobid = "d8d2d74b-a111-4c22-8888-112233445566",
                originalJobid = "BananaCat-s3",
                name = "rip_indra",
                placeid = 100117331123089,
                createdAt = "2026-12-13T15:28:00.000Z",
            },
        }

        local teleported = {}
        Core.State.ExpansionHooks.TeleportOverride = function(placeId, jobId, _plr)
            table.insert(teleported, { placeId = placeId, jobId = jobId })
        end
        Core.State.ExpansionHooks.HttpRequestOverride = function(req)
            if string.find(req.Url, "/health", 1, true) then
                return { StatusCode = 200, Body = HttpService:JSONEncode({ status = "OK", connected = true, loggedIn = true, cachedCount = 2 }) }
            elseif string.find(req.Url, "/jobids", 1, true) then
                return { StatusCode = 200, Body = HttpService:JSONEncode(samplePayload) }
            end
            return { StatusCode = 404, Body = "{}" }
        end

        if env.__GeminiRAMFiles then
            env.__GeminiRAMFiles["GeminiKaitun_HopState.json"] = nil
        end
        Core.TargetedHop.VisitedJobIds = {}
        local okHop = Core.TargetedHop.HopForTarget("CURSED_CAPTAIN", 79091703265657)
        assertTrue(okHop, "Relay hop should succeed")
        assertEqual(teleported[1].placeId, 79091703265657, "Must teleport using entry.placeid directly")
        assertEqual(teleported[1].jobId, "c9c1c63a-f819-4b77-b500-553b5d56029b", "Must use entry.jobid, never originalJobid")

        -- 2.5s Verifier rejects dead boss -> hops next
        Core.Config.TargetedServerHop.VerifyDelaySeconds = 0.05
        local lockedDead, resDead = Core.TargetedHop.RunPostJoinVerifier()
        assertEqual(lockedDead, false, "Dead boss must NOT lock server")
        assertEqual(resDead, "HoppedNext", "Dead boss must hop next")

        -- Tier-2 Fallback when CF_EXPIRED
        Core.State.ExpansionHooks.HttpRequestOverride = function(req)
            if string.find(req.Url, "/health", 1, true) then
                return { StatusCode = 200, Body = HttpService:JSONEncode({ status = "CF_EXPIRED", connected = false, loggedIn = false }) }
            elseif string.find(req.Url, "games.roblox.com", 1, true) then
                return { StatusCode = 200, Body = HttpService:JSONEncode({ data = { { id = "pub-srv-001", playing = 5, maxPlayers = 12 } } }) }
            end
            return { StatusCode = 500, Body = "" }
        end
        local okFallback = Core.TargetedHop.HopForTarget("RIP_INDRA", 100117331123089)
        assertTrue(okFallback, "CF_EXPIRED must cleanly fall back to Tier-2 public API")
        assertEqual(teleported[#teleported].jobId, "pub-srv-001", "Tier-2 fallback must pick public server")
        Core.State.ExpansionHooks.TeleportOverride = nil
        Core.State.ExpansionHooks.HttpRequestOverride = nil
    end)

    -- TEST 9: Guards, Haki/Berry Craft, TTK, Mirage V4, Blacksmith & Fishing
    runCase(9, "Guards, Haki/Berry, TTK, Mirage V4, Blacksmith & Fishing", function()
        -- Critical-task Interrupt Guard blocks Berry/Fruit collection
        Core.SetCriticalTask("MirageBlueGear", true)
        local okColl, collReason = Core.Collector.CollectWorldFruitsAndBerries()
        assertEqual(okColl, false, "Collector must block during active MirageBlueGear")
        assertTrue(string.find(collReason, "BlockedByCriticalTask", 1, true) ~= nil, "Must report critical task block")
        Core.SetCriticalTask("MirageBlueGear", false)

        -- Rare-item guard blocks Reset & Hop
        local chalice = Instance.new("Tool")
        chalice.Name = "God's Chalice"
        chalice.Parent = lp:WaitForChild("Backpack")
        local okReset = Core.SafeResetTeleport()
        assertEqual(okReset, false, "ResetTeleport must block when holding God's Chalice")
        local okHopRare, rareMsg = Core.TargetedHop.HopForTarget("FULL_MOON", 7449423635)
        assertEqual(okHopRare, false, "ServerHop must block when holding God's Chalice")
        assertTrue(string.find(rareMsg, "RareItemGuard", 1, true) ~= nil, "Hop rejection must cite RareItemGuard")
        chalice:Destroy()
        Core.HasProtectedRareItem()

        -- Collector succeeds once critical task clears
        local okCollFree = Core.Collector.CollectWorldFruitsAndBerries()
        assertTrue(okCollFree, "Collector should collect berries/fruits when no critical lock active")

        -- Haki, TTK, Mirage V4, Blacksmith, Fishing
        dataFolder.Level.Value = 2200
        dataFolder.Beli.Value = 10000000
        dataFolder.Fragments.Value = 15000
        Core.SyncInventoryAndStats()
        Core.State.CurrentSea = 3
        Core.HakiManager.RunHakiTick()
        assertTrue(Core.State.Haki.Colors["Pure Red"] == true, "Haki Color Pure Red should be bought")
        assertTrue(Core.HasItem("Musketeer Hat"), "Citizen quest should grant Musketeer Hat")

        -- TTK 3 swords -> True Triple Katana
        Core.TTKManager.RunTick()
        Core.TTKManager.RunTick()
        Core.TTKManager.RunTick()
        Core.SyncInventoryAndStats()
        Core.TTKManager.RunTick()
        assertTrue(Core.HasItem("True Triple Katana"), "TTK should craft after 3 swords at 300 Mas")

        -- Mirage Island -> Stock + Moon + Blue Gear -> Pull Lever
        local mirageModel = Instance.new("Model")
        mirageModel.Name = "Mirage Island"
        mirageModel.Parent = workspace.Map
        table.insert(mockState.Inventory, { Name = "Mirror Fractal", Mastery = 1, Count = 1, Type = "Material" })
        Core.SyncInventoryAndStats()
        Core.WorldEvents.RunMirageAndV4Story()
        assertTrue(mockState.MirageMoonLooked and mockState.BlueGearCollected and mockState.LeverPulled, "Mirage Moon -> Blue Gear -> Pull Lever must run")

        -- Blacksmith & Fishing
        table.insert(mockState.Inventory, { Name = "Saber", Mastery = 1, Count = 1, Type = "Sword" })
        Core.SyncInventoryAndStats()
        Core.WorldEvents.RunBlacksmithAndScrolls()
        assertTrue(#mockState.BlacksmithUpgraded > 0, "Blacksmith upgrade must run")
        Core.WorldEvents.RunAutoFishing()
        assertTrue(mockState.FishingTrophy, "Auto fishing must unlock Fishing Trophy")
    end)

    -- TEST 10: 3-Part Gemini Glassmorphism UI, Live Binding, Tap Targets, Bounds & Teardown
    runCase(10, "Responsive UI & Teardown", function()
        Core.State.Level = 1
        Core.State.CurrentSea = 1
        Core.State.Beli = 5000000
        Core.State.Fragments = 25000
        Core.State.DoubleExpSeconds = 0
        Core.State.Inventory["Cursed Dual Katana"] = nil
        Core.State.Inventory["Advanced Combat"] = nil
        Core.UI.Build()

        local sg = Core.UI.ScreenGui
        assertTrue(sg ~= nil and sg.Parent ~= nil, "ScreenGui must be mounted")
        if Core.UI.RefreshHooks.UpdateResponsiveLayout then
            Core.UI.RefreshHooks.UpdateResponsiveLayout()
        end
        task.wait(0.1)

        local vp = sg.AbsoluteSize
        local main = Core.UI.MainFrame
        local banner = Core.UI.TopBanner
        local fab = Core.UI.FloatingBtn
        assertTrue(main ~= nil and banner ~= nil and fab ~= nil, "All 3 UI parts must exist")
        assertTrue(fab.AbsoluteSize.X >= 44 and fab.AbsoluteSize.Y >= 44, "FloatingGeminiOrb must be >= 44x44")

        local function assertInsideVp(frame, name)
            local p = frame.AbsolutePosition - sg.AbsolutePosition
            local s = frame.AbsoluteSize
            assertTrue(p.X >= -2 and p.Y >= -2 and p.X + s.X <= vp.X + 2 and p.Y + s.Y <= vp.Y + 2,
                string.format("%s out of bounds: pos=(%.0f,%.0f) size=(%.0f,%.0f) sg=(%.0f,%.0f)", name, p.X, p.Y, s.X, s.Y, vp.X, vp.Y))
        end
        assertInsideVp(main, "GeminiStatsChecker")
        assertInsideVp(banner, "TopTelemetryBanner")
        assertInsideVp(fab, "FloatingGeminiOrb")

        -- Zero Fake Data check: verify live bindings reflect real State values
        local refs = Core.UI.Refs
        assertTrue(string.find(refs.LevelLabel.Text, "1 / 3000", 1, true) ~= nil, "Level must reflect real State.Level=1")
        assertTrue(string.find(refs.BeliLabel.Text, "5,000,000", 1, true) ~= nil, "Beli must format with commas")
        assertTrue(string.find(refs.ThirdSeaLabel.Text, "✗", 1, true) ~= nil, "Sea 1 must show ✗ for Third Sea")

        Core.State.Level = 2742
        Core.State.CurrentSea = 3
        Core.State.Beli = 14520000
        Core.State.Fragments = 32450
        Core.State.DoubleExpSeconds = 1122
        Core.UI.RefreshHooks.RefreshTelemetry(true)
        assertTrue(string.find(refs.LevelLabel.Text, "2742 / 3000", 1, true) ~= nil, "Level must update live")
        assertTrue(string.find(refs.PctLabel.Text, "91.4%", 1, true) ~= nil, "Level % must update live")
        assertTrue(string.find(refs.ThirdSeaLabel.Text, "✓", 1, true) ~= nil, "Sea 3 must show ✓")
        assertTrue(string.find(refs.ExpTimerLabel.Text, "18:42", 1, true) ~= nil, "2x EXP timer must format 18:42")

        -- Checklist dot color update (owned -> neon green, pending -> coral red, live transition)
        assertEqual(refs.ChecklistDots["Godhuman"].Dot.BackgroundColor3, Color3.fromRGB(34, 197, 94), "Godhuman green when owned")
        assertEqual(refs.ChecklistDots["Mirror Fractal"].Dot.BackgroundColor3, Color3.fromRGB(34, 197, 94), "Mirror Fractal green when owned")
        assertEqual(refs.ChecklistDots["Cursed Dual Katana"].Dot.BackgroundColor3, Color3.fromRGB(248, 113, 113), "CDK red when pending")
        assertEqual(refs.ChecklistDots["Advanced Combat"].Dot.BackgroundColor3, Color3.fromRGB(248, 113, 113), "Advanced Combat red when pending")

        Core.State.Inventory["Advanced Combat"] = { Owned = true, Mastery = 1, Count = 1, Category = "Melee" }
        Core.UI.RefreshHooks.RefreshTelemetry(true)
        assertEqual(refs.ChecklistDots["Advanced Combat"].Dot.BackgroundColor3, Color3.fromRGB(34, 197, 94), "Advanced Combat turns green when unlocked live")
        Core.State.Inventory["Advanced Combat"] = nil
        Core.UI.RefreshHooks.RefreshTelemetry(true)
        assertEqual(refs.ChecklistDots["Advanced Combat"].Dot.BackgroundColor3, Color3.fromRGB(248, 113, 113), "Advanced Combat turns red when cleared live")

        -- Verify TextFits & >=44x44 tap targets on visible UI elements (drawer + default dashboard + banner + orb)
        local function checkObj(obj)
            if not obj:IsA("GuiObject") or not obj.Visible then return end
            if obj:IsA("TextButton") or obj:IsA("ImageButton") then
                assertTrue(obj.AbsoluteSize.X >= 44 and obj.AbsoluteSize.Y >= 44,
                    string.format("Button %s too small: %.0fx%.0f", obj.Name, obj.AbsoluteSize.X, obj.AbsoluteSize.Y))
            end
            if obj:IsA("TextLabel") or obj:IsA("TextButton") or obj:IsA("TextBox") then
                assertTrue(obj.TextFits, "Text truncated on " .. obj.Name .. ": " .. tostring(obj.Text))
            end
            for _, ch in ipairs(obj:GetChildren()) do
                checkObj(ch)
            end
        end

        -- Two-way sync: Bone 2x EXP config update refreshes switch + drawer tabs
        Core.Config.ExpBoosters.AutoBone2xExp = false
        Core.UI.RefreshHooks.RefreshTelemetry(true)
        Core.UI.SetDrawer(true, "VAULT")
        task.wait(0.05)
        assertTrue(refs.DrawerView.Visible and not refs.CheckerView.Visible, "Drawer must open VAULT tab")
        checkObj(main)
        Core.UI.SetDrawer(false)
        task.wait(0.05)
        assertTrue(refs.CheckerView.Visible and not refs.DrawerView.Visible, "CheckerView must restore cleanly")

        checkObj(main)
        checkObj(banner)
        checkObj(fab)

        -- Teardown check
        local unloader = env.GeminiKaitun_Unload
        assertTrue(typeof(unloader) == "function", "GeminiKaitun_Unload must be registered")
        unloader()
        assertEqual(#Core.Connections, 0, "All connections must be disconnected on Unload")
        assertTrue(sg.Parent == nil, "ScreenGui must be destroyed on Unload")
    end)

    -- TEST 11: Item Goals Gating, AutoRejoinOnKick & Webhook
    runCase(11, "Item Goals, AutoRejoin & Webhook", function()
        Core.State.Unloaded = false
        Core.State.CurrentSea = 1
        Core.State.Level = 550
        Core.State.Inventory["Saber"] = nil
        Core.State.Inventory["Pole (1st Form)"] = nil
        Core.State.Inventory["Cursed Dual Katana"] = nil
        mockState.Inventory = {}
        Core.SyncInventoryAndStats()

        -- Gated Saber & Pole: disabled -> skipped; enabled -> unlocked
        Core.Config.ItemGoals.Saber = false
        Core.Config.ItemGoals.FarmPole = false
        local okSkip = Core.WorldEvents.RunItemGoalsTick()
        assertEqual(okSkip, false, "ItemGoals disabled must skip Saber & Pole")
        assertTrue(not Core.HasItem("Saber") and not Core.HasItem("Pole (1st Form)"), "Disabled item goals must stay unowned")

        Core.Config.ItemGoals.Saber = true
        Core.Config.ItemGoals.FarmPole = true
        Core.WorldEvents.RunItemGoalsTick()
        Core.WorldEvents.RunItemGoalsTick()
        assertTrue(Core.HasItem("Saber"), "Saber=true must run Saber puzzle at Lv 200+")
        assertTrue(Core.HasItem("Pole (1st Form)"), "FarmPole=true must farm Enel at Lv 500+")

        -- CDK gated at Lv 2200+ Sea 3
        Core.State.CurrentSea = 3
        Core.State.Level = 2250
        Core.Config.ItemGoals.CDK = true
        Core.WorldEvents.RunItemGoalsTick()
        assertTrue(Core.HasItem("Cursed Dual Katana"), "CDK=true must progress CDK at Lv 2200+ Sea 3")

        -- AutoRejoinOnKick toggle
        Core.State._lastRejoinAt = nil
        local rejoined = 0
        Core.State.ExpansionHooks.RejoinOverride = function(_placeId)
            rejoined = rejoined + 1
        end
        Core.Config.Performance.AutoRejoinOnKick = false
        assertEqual(Core.WorldEvents.HandleKickOrError("Error 267"), false, "AutoRejoinOnKick=false must ignore kick")
        Core.Config.Performance.AutoRejoinOnKick = true
        assertEqual(Core.WorldEvents.HandleKickOrError("You were kicked (Error 267)"), true, "AutoRejoinOnKick=true must trigger rejoin")
        assertEqual(rejoined, 1, "RejoinOverride must be invoked once")
        Core.State.ExpansionHooks.RejoinOverride = nil

        -- Webhook notifications toggle
        local webhookPosts = {}
        Core.State.ExpansionHooks.HttpRequestOverride = function(req)
            table.insert(webhookPosts, req)
            return { StatusCode = 204, Body = "" }
        end
        Core.Config.Webhook.Enabled = false
        Core.Config.Webhook.Url = "https://discord.com/api/webhooks/mock"
        assertEqual(Core.WorldEvents.SendWebhook("Milestone", "Reached Lv 3000"), false, "Webhook disabled must not send")
        Core.Config.Webhook.Enabled = true
        Core.Config.Webhook.NotifyMilestones = true
        assertEqual(Core.WorldEvents.SendWebhook("Milestone", "Reached Lv 3000"), true, "Webhook enabled must send POST")
        assertEqual(#webhookPosts, 1, "Webhook HTTP POST count must be 1")
        assertTrue(string.find(webhookPosts[1].Body, "Reached Lv 3000", 1, true) ~= nil, "Webhook body must carry milestone message")
        Core.State.ExpansionHooks.HttpRequestOverride = nil
    end)

    cleanupMocks()
    env.__GEMINI_KAITUN_TEST_MODE = nil

    local passedCount = 0
    for _, r in ipairs(results) do
        if r.passed then passedCount = passedCount + 1 end
    end
    local summary = string.format("GeminiKaitun Studio Test Summary: %d/%d Passed", passedCount, #results)
    print(summary)
    return passedCount == #results, summary, results
end

return StudioTest
