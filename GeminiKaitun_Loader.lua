repeat task.wait() until game:IsLoaded() and game.Players.LocalPlayer
getgenv().Team = "Pirates" -- "Pirates" or "Marines"
getgenv().SettingFarm = {
    ["Fruits"] = {
        ["Fruit"] = {
            ["EatFruitFromStorage"] = false, -- Bật true để tự lấy trái từ rương ăn theo ưu tiên
            ["FruitEat"] = {
                [1] = { "Light-Light", "Magma-Magma" },
                [2] = { "Buddha-Buddha" }, -- Nhóm số cao hơn được ưu tiên hơn
            },
        },
    },
    ["White Screen"] = false,
    ["Boost FPS"] = {
        ["FpsBoost"] = true,
    },
    ["Lock Fps"] = {
        ["Enabled"] = false,
        ["FpsCap"] = 60,
    },
    ["Settings"] = {
        ["TweenSpeed"] = 180, -- Tốc độ tween (150-310)
        ["TripleQuest"] = true,
        ["AutoAddStats"] = true,
        ["RedeemCode"] = true,
        ["Sea2KeyHop"] = true,
        ["HopIfFoundNearExploiter"] = true,
        ["Mastery"] = false, -- Bật true để farm mastery khi đạt Max Level
        ["KeepRace"] = "Shark", -- Tộc V3 giữ lại cuối (loại trừ Draco)
        ["AltUsername"] = "", -- Tên acc phụ nếu pair Hybrid/AltOnly
        ["RelayBaseUrl"] = "http://127.0.0.1:8765",
    },
    ["Farm"] = {
        ["Get Items"] = {
            ["FarmPole"] = false,
            ["FarmItems"] = false,
            ["CDK"] = true,
            ["Saber"] = true,
            ["SoulGuita"] = true,
            ["SoulGuitaHop"] = true, -- Săn Darkbeard / hop kiếm nguyên liệu Skull Guitar
            ["SwanFruitHop"] = true, -- Hop kiếm trái mở cửa Don Swan (Sea 2)
        },
    },
}
loadstring(game:HttpGet("https://raw.githubusercontent.com/cubintv115-lang/GeminiKaitun/main/core.luau"))()
