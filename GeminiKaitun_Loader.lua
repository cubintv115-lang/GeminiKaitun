repeat task.wait() until game:IsLoaded() and game.Players.LocalPlayer
getgenv().Team = "Pirates" -- "Pirates" or "Marines"
getgenv().SettingFarm = {
    ["Fruits"] = {
        ["Fruit"] = {
            ["EatFruitFromStorage"] = false, -- Bật true để tự lấy trái từ rương ăn theo ưu tiên
            ["AutoRollGacha"] = true, -- Tự random trái ác quỷ khi đủ Level 50 & Beli
            ["AutoStoreFruits"] = true, -- Tự cất trái nhặt/random vào rương (tránh trái hiếm)
            ["AutoBuyDealerStock"] = true, -- Tự mua trái ưu tiên khi có bán ở Blox Fruit Dealer
            ["AutoAwakenBuddhaZ"] = true, -- Tự thức tỉnh chiêu Z trái Phật Tổ từ Lv 1100+
            ["FruitEat"] = {
                [1] = { "Light-Light", "Magma-Magma" },
                [2] = { "Buddha-Buddha" }, -- Nhóm số cao hơn được ưu tiên hơn
            },
        },
    },
    ["White Screen"] = false, -- Tắt render 3D để giảm tối đa CPU/GPU khi treo máy
    ["Boost FPS"] = {
        ["FpsBoost"] = true,
    },
    ["Lock Fps"] = {
        ["Enabled"] = false,
        ["FpsCap"] = 60,
    },
    ["Settings"] = {
        ["TargetMaxLevel"] = 3000, -- Mức cấp tối đa (U30: 3000)
        ["TweenSpeed"] = 180, -- Tốc độ tween (50-1000, khuyến nghị 150-310)
        ["FastAttack"] = true, -- Đánh nhanh không delay hoạt ảnh
        ["BringMobs"] = true, -- Tự gom quái lại gần khi farm
        ["AutoBuso"] = true, -- Tự bật Haki vũ trang
        ["AutoKen"] = true, -- Tự bật Haki quan sát
        ["TripleQuest"] = true, -- Tự bỏ qua/nhảy quest thông minh theo cấp
        ["AutoAddStats"] = true, -- Tự cộng điểm chỉ số
        ["StatStrategy"] = "Melee_Def_Sword", -- "Melee_Def_Sword" | "Melee_Def_Fruit" | "Hybrid"
        ["RedeemCode"] = true, -- Tự nhập tất cả 17 code 2x EXP (bỏ qua code reset chỉ số)
        ["AutoBone2xExp"] = true, -- Đổi xương (Sea 3 < Lv 2800) lấy 2x EXP khi hết buff
        ["AutoUpdate30Secrets"] = true, -- Tự cày 40 bí mật Sea 1 (Update 30+)
        ["AutoDungeonsU29"] = true, -- Tự đi Dungeon U29 & chọn buff Lifesteal ưu tiên
        ["AutoMirageV4"] = true, -- Tự săn Mirage, nhìn trăng lấy Blue Gear & Pull Lever V4
        ["AutoFishing"] = true, -- Tự câu cá lấy Fishing Trophy ở Endgame
        ["AutoBlacksmith"] = true, -- Tự nâng cấp vũ khí ở Blacksmith & chế Scroll (trừ Mythical)
        ["AutoAll6RacesV3"] = true, -- Tự cày 6 tộc V3 cổ điển (loại trừ Draco)
        ["KeepRace"] = "Shark", -- Tộc V3 giữ lại cuối: "Human" | "Rabbit" | "Shark" | "Angel" | "Ghoul" | "Cyborg"
        ["PvpV3Mode"] = "Hybrid", -- "Hybrid" | "AltOnly" | "AutoHunt"
        ["SocialMode"] = "Hybrid", -- "Hybrid" | "AltOnly" | "Solo"
        ["AltUsername"] = "", -- Tên acc phụ nếu pair Hybrid/AltOnly
        ["Sea2KeyHop"] = true, -- Cho phép hop server theo mục tiêu / Sea
        ["UseLocalRelay"] = true, -- Dùng BananaHub_Relay.py cục bộ ưu tiên trước Public API
        ["HopMode"] = "RelayFirst_ThenVerify", -- "RelayFirst_ThenVerify" | "PublicFallbackOnly" | "RelayOnly"
        ["MaxPlayersPerServer"] = 10, -- Lọc server tối đa bao nhiêu người khi hop
        ["RelayBaseUrl"] = "http://127.0.0.1:8765", -- URL của BananaHub_Relay.py
        ["AutoQueueOnTeleport"] = true, -- Tự xếp hàng nạp lại script khi dịch chuyển / hop server
        ["HopIfFoundNearExploiter"] = true, -- Tự hop nếu có người chơi lạ lại gần
        ["AutoRejoinOnKick"] = true, -- Tự động vào lại server nếu bị kick / mất kết nối
        ["AntiAFK"] = true, -- Chống AFK bị kick 20 phút
        ["Mastery"] = false, -- Bật true để farm mastery vũ khí khi đạt TargetMaxLevel
    },
    ["Farm"] = {
        ["Get Items"] = {
            ["FarmPole"] = false, -- Tự đánh Thunder God lấy Pole (1st Form)
            ["FarmItems"] = true, -- Tự thu thập vật phẩm phụ & phụ kiện shop
            ["CDK"] = true, -- Tự làm chuỗi nhiệm vụ Yama/Tushita -> Cursed Dual Katana
            ["TTK"] = true, -- Tự săn Thương nhân kiếm huyền thoại & ghép True Triple Katana
            ["Saber"] = true, -- Tự giải đố Saber Expert (Sea 1 Lv 200+)
            ["SoulGuita"] = true, -- Tự làm puzzle Skull Guitar (Lv 2300+ Trăng tròn)
            ["SoulGuitaHop"] = true, -- Hop kiếm Darkbeard / Full Moon cho Skull Guitar
            ["SwanFruitHop"] = true, -- Kiểm tra / hop kiếm trái mở cửa Don Swan (Sea 2)
            ["DracoItems"] = true, -- Cày Dojo Belts & vũ khí Dragonheart / Dragonstorm
            ["AdvancedCombat"] = true, -- Hoàn thành 12/13 Melee (loại trừ Sanguine Art)
            ["AutoHakiAndBerries"] = true, -- Tự nhặt Berries chế màu Haki & làm Quan Sát V2
        },
    },
    ["Webhook"] = {
        ["Enabled"] = false, -- Bật true và điền link Discord Webhook để nhận thông báo mốc lớn
        ["Url"] = "",
        ["NotifyMilestones"] = true,
    },
    ["UI"] = {
        ["ToggleKey"] = "Insert", -- Phím tắt đóng/mở giao diện trên PC (Insert / RightControl)
        ["ShowFloatingSparkle"] = true, -- Hiện nút tròn Gemini góc trên trái (PC & Mobile)
        ["AutoSaveJSON"] = true, -- Tự lưu cấu hình & tiến trình vào file JSON
    },
}
loadstring(game:HttpGet("https://raw.githubusercontent.com/cubintv115-lang/GeminiKaitun/main/core.luau"))()
