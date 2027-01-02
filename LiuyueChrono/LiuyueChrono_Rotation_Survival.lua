-- ============================================================
-- 生存猎输出循环
-- 无读条锁（读条期间预排下一技能）、偷黑箭（陷阱共CD）、爆炸射击
-- 爆炸射击等级防覆盖、战前预铺陷阱、预读稳固和回蓝守护
-- ============================================================
local _, LiuyueChrono = ...
LiuyueChrono.Rotations = LiuyueChrono.Rotations or {}

local CS = LiuyueChrono.CombatState
local APL = LiuyueChrono.APL
local Util = LiuyueChrono.Util
local Hunter = LiuyueChrono.Hunter

-- ============================================================
-- 法术 ID 表
-- ============================================================
local S = {
    DragonHawk   = 61847,   -- 龙鹰守护
    Viper        = 34074,   -- 蝰蛇守护
    MultiShot    = 49048,   -- 多重射击
    ArcaneShot   = 49045,
    AimedShot    = 49050,
    FocusKill    = 9061006,
    SerpentSting = 49001,   -- 毒蛇钉刺
    KillCommand  = 34026,   -- 杀戮命令
    BlackArrow   = 63672,   -- 黑箭
    HuntersMark  = 53338,   -- 猎人印记
    SteadyShot   = 49052,   -- 稳固射击
    KillShot     = 61006,   -- 杀戮射击
    AutoShot     = 75,      -- 自动射击
    Explosive4   = 60053,   -- 爆炸射击（4级宏席位）
    Explosive3   = -60053,  -- 爆炸射击（3级宏席位，防顶掉4级debuff）
    RapidFire    = 3045,    -- 急速射击（爆发宏席位）
    TrapLauncher = 425777,  -- 陷阱发射器：爆炸陷阱（宏席位）
    Misdirection = 34477,   -- 误导（优先焦点，其次目标的目标）
    PetMacro     = 883,     -- 宠物宏（召唤）
    KillMacro    = 9999994, -- 杀戮宏（种族+饰品+杀戮命令+杀戮射击）
    GCD          = 61304,
}

local D = {
    TrapEffect   = 49065, -- 爆炸陷阱效果 debuff
    SerpentSting = 49001, -- 毒蛇钉刺 debuff
    Explosive4   = 60053, -- 爆炸射击4级 debuff
}

-- ============================================================
-- 输出循环（通用判定见 Util 公共工具层）
-- ============================================================
local recentExplosive = {}
local explosivePlayer
local movingTrapTarget, movingTrapSince
local listener = CreateFrame("Frame")
listener:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")
listener:RegisterEvent("PLAYER_REGEN_ENABLED")
listener:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_REGEN_ENABLED" then
        wipe(recentExplosive)
        movingTrapTarget, movingTrapSince = nil, nil
        return
    end
    if not LiuyueChrono:IsSpecListening("survival") or not CombatLogGetCurrentEventInfo then return end
    local _, subevent, _, source, _, _, _, target, _, _, _, id = CombatLogGetCurrentEventInfo()
    if subevent ~= "SPELL_CAST_SUCCESS" or (id ~= 60053 and id ~= 60052) or not target then return end
    explosivePlayer = explosivePlayer or UnitGUID("player")
    if source == explosivePlayer then
        local shots = recentExplosive[target]
        if not shots then shots = {}; recentExplosive[target] = shots end
        shots[id] = GetTime()
    end
end)

local function GetNextSpell()
    if Hunter.VolleyChannel() or (SpellIsTargeting and SpellIsTargeting()) then return Hunter.Wait end
    local switch = Hunter.TargetAction()
    if switch then return switch end
    local inCombat = Util.InCombat()
    local win, gcd = Util.CastWindow(), CS:GetSpellCD(S.GCD) or 0
    local moving = GetUnitSpeed("player") > 0
    local cfg = function(key) return LiuyueChrono:GetSpecConfig(key) end
    local function shot(id, name)
        return LiuyueChrono.RotationSkills.Allowed("survival", id)
            and Hunter.Ready(id, gcd, win, "target", name)
    end

    local aspect=Hunter.Aspect(inCombat,gcd,win)
    if aspect then return aspect end
    if Hunter.PetCare then
        local pet=Hunter.PetCare(inCombat,moving,"survival")
        if pet then return pet end
    elseif not inCombat and not UnitExists("pet") and Hunter.Ready(S.PetMacro,gcd,win) then return S.PetMacro end
    if not Hunter.Hostile("target") then return Hunter.Wait end

    local isBoss = APL:IsTargetBossUnit()
    local hp, ttd = Util.HPPercent("target"), Hunter.TargetLifetime()
    local mark = CS:GetDebuff("target", S.HuntersMark, "HARMFUL")
    local trap = CS:GetDebuff("target", D.TrapEffect, "HARMFUL|PLAYER")
    local sting = CS:GetDebuff("target", D.SerpentSting, "HARMFUL|PLAYER")
    local mode = LiuyueChrono:GetAOEMode()
    local prepull = LiuyueChrono.Prepull

    local scene, pack = Hunter.Scene()
    local control = Hunter.ControlWindow(scene)
    local danger = Hunter.Danger(GetTime())
    local markMode = cfg("hunterMarkMode") or 1
    if not inCombat then
        if markMode ~= 3 and (markMode ~= 2 or (prepull and prepull:Active())) and mark == 0 and shot(S.HuntersMark)
            and (not prepull or not prepull:Active() or Hunter.PullWithin(prepull, "hunterPullMark", 6.5)) then
            return S.HuntersMark
        end
        if prepull and prepull:Active() then
            local md = cfg("enableMisdirection") and Hunter.PullWithin(prepull, "hunterPullMisdir", 5)
                and Hunter.MisdirectionAction(gcd, win)
            if md then return md end
            local castWindow = Hunter.PullWithin(prepull, "hunterPullSteady", 2)
            if not control and mode ~= "single" and Hunter.PullWithin(prepull, "hunterPullTrap", 4) and not castWindow and cfg("enablePreTrap")
                and Hunter.OfferTrap("survival", gcd, win, scene, pack) then return Hunter.TrapAction and Hunter.TrapAction() or S.TrapLauncher end
            if castWindow and Hunter.CanSteady(danger, gcd) and not moving and not UnitCastingInfo("player") and shot(S.SteadyShot) then
                return S.SteadyShot
            end
            return Hunter.Wait
        end
        if not moving and shot(S.SteadyShot) then return S.SteadyShot end
        return Hunter.Wait
    end

    if hp <= 20 and shot(S.KillShot) then return S.KillShot end
    local tranq = Hunter.Tranquilize(gcd, win)
    if tranq then return tranq end
    local execute = LiuyueChrono.RotationSkills.Allowed("survival", S.KillShot) and Hunter.SecondaryKill(gcd, win)
    if execute then return execute end
    local md = cfg("enableMisdirection") and (Hunter.MisdirectNow or Hunter.MisdirectionAction)(gcd,win,true)
    if md then return md end

    local shots = recentExplosive[UnitGUID("target")]
    local now = GetTime()
    local expRecent = shots and shots[60053] and now - shots[60053] < 2.05
    local activeExplosive = Util.Remain(CS:GetDebuff("target", D.Explosive4, "HARMFUL|PLAYER"), 2)
    if shot(S.Explosive4, "爆炸射击") then
        if not expRecent and (shots or activeExplosive <= gcd + 0.45) then
            return S.Explosive4
        end
        -- 两档都在跳时交给下方填充，避免覆盖现有爆炸。
        local lowerRecent = shots and shots[60052] and now - shots[60052] < 2.05
        if not lowerRecent and Hunter.Learned(60052, "爆炸射击") == 60052
            and shot(60052, "爆炸射击") then return S.Explosive3 end
    end

    local burst = cfg("enableAutoBurst") and Hunter.BurstAllowed(isBoss, cfg("autoBurstNonBoss"), ttd, 7)
    if burst and LiuyueChrono.RotationSkills.Allowed("survival", S.RapidFire)
        and CS:GetBuff("player", S.RapidFire, "HELPFUL") == 0 and Hunter.Ready(S.RapidFire, gcd, win) then
        return S.RapidFire
    end
    if burst and LiuyueChrono.AuxManager and LiuyueChrono.AuxManager:GlovesOK(win) then return -112 end
    if markMode == 1 and isBoss and mark == 0 and Hunter.Worth(ttd, 20) and shot(S.HuntersMark) then return S.HuntersMark end
    if burst and UnitExists("pet") and not UnitIsDead("pet") and LiuyueChrono.RotationSkills.Allowed("survival", S.KillCommand)
        and CS:GetBuff("pet", 34027, "HELPFUL") == 0
        and CS:GetBuff("player", 34027, "HELPFUL") == 0 and Hunter.Ready(S.KillCommand, gcd, win) then
        return S.KillCommand
    end

    local rank = Hunter.MultiRank("survival")
    local multiCD = rank and Util.CD(rank, gcd) or 999
    local cleave = mode ~= "single" and not Hunter.CleaveBlocked("target")
        and (mode == "aoe" or Hunter.Count(scene, cfg("aoeThreshold") or 2, pack) >= (cfg("aoeThreshold") or 2))
    local aim=cfg("hunterAimedMode")
    local preferAim=aim=="prefer" and shot(S.AimedShot)
    local multiAllowed = not preferAim and rank and not moving and mode ~= "single" and Hunter.CleaveSafe() and Hunter.Usable(rank, "多重射击", "target")
        and (cleave or not Hunter.HasLegendaryBow())
    if multiAllowed and cleave and Hunter.MultiReady(rank, multiCD, win, moving) then return S.MultiShot end

    local dotAllowed = Hunter.DotAllowed("target")
    -- 陷阱与黑箭共享冷却。只为能放的陷阱等落点，不为未学、受控或不可用的陷阱空等。
    local canTrap = not control and cfg("enableAutoTrap") and mode ~= "single" and (isBoss or cleave)
        and not Hunter.CleaveBlocked("target") and Hunter.Worth(ttd, 7) and trap <= gcd
        and Hunter.TrapReady("survival", gcd, win)
    local reserveTrap = false
    if canTrap then
        local offered, reason
        if GetUnitSpeed("target") == 0 then
            offered, reason = Hunter.OfferTrap("survival", gcd, win, scene, pack)
        end
        if offered then
            movingTrapTarget, movingTrapSince = nil, nil
            return Hunter.TrapAction and Hunter.TrapAction() or S.TrapLauncher
        end
        local target = UnitGUID("target")
        if movingTrapTarget ~= target or not movingTrapSince then movingTrapTarget, movingTrapSince = target, now end
        reserveTrap = reason ~= "retry" and now - movingTrapSince < 1.25
    else
        movingTrapTarget, movingTrapSince = nil, nil
    end
    if not reserveTrap and not (control and cfg("enableAutoTrap") and mode~="single")
        and (trap <= gcd or trap > 15) and dotAllowed and Hunter.Worth(ttd, 8) and shot(S.BlackArrow) then
        return S.BlackArrow
    end

    if dotAllowed and sting == 0 and Hunter.Worth(ttd, Hunter.StingTime and Hunter.StingTime(8) or 8) and shot(S.SerpentSting) then return S.SerpentSting end
    if multiAllowed and Hunter.MultiReady(rank, multiCD, win, moving) then return S.MultiShot end
    local volley = Hunter.VolleyAction(gcd, win, moving, mode, scene, pack, control, danger)
    if volley then return volley end
    if Hunter.Worth(ttd, 7) then
        local secondary = Hunter.SecondarySting(gcd, win)
        if secondary then return secondary end
    end
    if (preferAim or Hunter.AimedMode(moving, "always")) and shot(S.AimedShot) then return S.AimedShot end

    local explosiveCD = Hunter.WaitCD("survival", S.Explosive4, gcd, "爆炸射击")
    if explosiveCD == 0 and expRecent then explosiveCD = math.max(0, 2.05 - (now - shots[60053]) - gcd) end
    local nextCD = math.min(explosiveCD, multiAllowed and multiCD or 999,
        hp <= 20 and Hunter.WaitCD("survival", S.KillShot, gcd) or 999)
    -- 奥术与爆炸可能共冷却，已学爆炸时不主动抢这组冷却。
    if not Hunter.Learned(S.Explosive4, "爆炸射击") and shot(S.ArcaneShot) then return S.ArcaneShot end
    if not moving and shot(S.SteadyShot) and nextCD > math.max(win, Util.CastTime(S.SteadyShot) - 0.25) then
        if not Hunter.CanSteady(danger, gcd) then return Hunter.Wait end
        return S.SteadyShot
    end
    return Hunter.MeleeFallback(gcd, win) or S.AutoShot
end

-- ============================================================
-- 生存猎专精动作席位表
-- ============================================================
local SURVIVAL_ACTIONS = {
    {49045, "macro", "/startattack\n/cast 奥术射击"},
    {49050, "macro", "/startattack\n/cast 瞄准射击"},
    {S.FocusKill, "macro", "/cast [@focus,harm,nodead] 杀戮射击"},
    {Hunter.Volley, "macro", "/cast [@cursor] 乱射"},
    {-8916, "macro", "/cast 乱射"},
    {61847, "macro", "/startattack [combat]\n/cast 龙鹰守护"},
    {34074, "macro", "/startattack [combat]\n/cast 蝰蛇守护"},
    {49048, "macro", "/startattack\n/cast 多重射击"},
    {49001, "macro", "/startattack\n/cast 毒蛇钉刺"},
    {34026, "macro", "/startattack\n/cast 杀戮命令"},
    {63672, "macro", "/startattack\n/cast 黑箭"},
    {53338, "macro", "/startattack [combat]\n/cast 猎人印记"},
    {49052, "macro", "/startattack\n/cast 稳固射击"},
    {61006, "macro", "/startattack\n/cast 杀戮射击"},
    {75, "macro", "/startattack\n/cast !自动射击"},
    {60053, "macro", "/startattack\n/cast 爆炸射击\n/petattack [combat]"},
    {-60053, "macro", "/startattack\n/cast 爆炸射击(等级 3)\n/cast 杀戮命令\n/petattack [combat]"},
    {3045,    "macro", "/cast 狮心(种族特长)\n/cast 石像形态(种族特长)\n/cast 血性狂怒(种族特长)\n/cast 狂暴(种族特长)\n/cast 野性呼唤\n/use 10\n/use 13\n/use 14\n/cast 急速射击"},
    {425777, "macro", "/startattack\n/cast [@cursor] 陷阱发射器：爆炸陷阱\n/use [@cursor,combat,group:raid] 萨隆邪铁炸弹"},
    {34477, "macro", "/cast [@focus,help,nodead][@targettarget,help,nodead] 误导"},
    {883, "macro", "/cast [nopet] 召唤宠物"},
    {9999994, "macro", "/startattack\n/cast 狮心(种族特长)\n/cast 石像形态(种族特长)\n/cast 血性狂怒(种族特长)\n/cast 狂暴(种族特长)\n/cast 杀戮命令\n/cast 野性呼唤\n/use 13\n/use 14\n/cast 杀戮射击"},
}

-- ============================================================
-- 宠物技能链注入：让宠物释放特有技能而非仅普攻
-- 给含 /petattack 的伤害宏追加 /petautocaston，开启常见输出宠物技能自动施放：
-- 爪击(猫科等)/脊刺(野猪)/狂怒之嚎(狼)（撕咬由
-- 专门的「撕咬自动管理」围绕巨兽撕咬动态开关，此处不强制开启以免干扰该机制）；宠物没有的技能静默无效、无害。
-- petStance=被动/跟随时中央已将 /petattack 改写为 /petpassive|/petfollow，宠物不攻击，
-- 自动施放因无目标自然失效，不影响「只停自动攻击」语义。
-- ============================================================
local HUNTER_PET_ABILITY = "\n/petautocaston 爪击\n/petautocaston 脊刺\n/petautocaston 狂怒之嚎"
for _, a in ipairs(SURVIVAL_ACTIONS) do
    if a[2] == "macro" and type(a[3]) == "string" and a[3]:find("/petattack", 1, true) then
        a[3] = a[3] .. HUNTER_PET_ABILITY
    end
end

-- ============================================================
-- 注册
-- ============================================================
Hunter.AddActions(SURVIVAL_ACTIONS)
LiuyueChrono:RegisterRotation("survival", {
    meta = {
        class = "HUNTER", tab = 3, order = 2, label = "生存猎",
        sqw = 250, sqwLabel = "猎人250",
        keyTalents = {
            -- 爆炸射击(51点天赋)、黑箭(31点天赋解锁技能)
            { tab = 3, spellID = 53301, name = "爆炸射击" },
            { tab = 3, spellID = 63672, name = "黑箭" },
        },
    },
    ActionEntries = SURVIVAL_ACTIONS,
    name = "小六月（猎人-生存）",

    GetDefaultConfig = function()
        return {
            enableAutoViper = true,
            enablePreTrap = true,
            enableAutoBurst = true,
            enableAutoTrap = true,
            enableMisdirection = true,
            aoeThreshold = 2,
            autoBurstNonBoss = false,
            autoMultiShot = true,   -- 多重射击（群体）
            petStance = "smart",   -- 宠物姿态：智能(默认)/主动/被动/跟随/手动
        }
    end,

    GetOptions = function()
        return Hunter.AddOptions({
            autoFocusKillShot = {
                type = "toggle", name = "焦点杀戮射击", order = 89,
                get = function() return LiuyueChrono:GetSpecConfig("autoFocusKillShot") == true end,
                set = function(_, value) LiuyueChrono:SetSpecConfig("autoFocusKillShot", value) end,
            },
            survHeader = {
                type = "header",
                name = "【生存猎专精设置】",
                order = 1,
            },
            enableAutoViper = {
                type = "toggle",
                name = "自动回蓝守护",
                desc = "按蓝量阈值切换守护，支持脱战回蓝和倒数恢复龙鹰。",
                order = 2,
                get = function() return LiuyueChrono:GetSpecConfig("enableAutoViper") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("enableAutoViper", v) end,
            },
            enablePreTrap = {
                type = "toggle",
                name = "战前预铺陷阱",
                desc = "脱战时提前施放爆炸陷阱",
                order = 3,
                get = function() return LiuyueChrono:GetSpecConfig("enablePreTrap") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("enablePreTrap", v) end,
            },
            enableAutoBurst = {
                type = "toggle",
                name = "自动爆发",
                desc = "Boss战自动急速射击宏（含种族+饰品）+手套",
                order = 4,
                get = function() return LiuyueChrono:GetSpecConfig("enableAutoBurst") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("enableAutoBurst", v) end,
            },
            enableAutoTrap = {
                type = "toggle",
                name = "自动陷阱",
                desc = "战斗中目标不动时施放爆炸陷阱（Boss战卡CD，小怪战受AOE阈值限制）",
                order = 5,
                get = function() return LiuyueChrono:GetSpecConfig("enableAutoTrap") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("enableAutoTrap", v) end,
            },
            enableMisdirection = {
                type = "toggle",
                name = "自动误导",
                desc = "战斗中自动施放误导（优先焦点，其次目标的目标）",
                order = 6,
                get = function() return LiuyueChrono:GetSpecConfig("enableMisdirection") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("enableMisdirection", v) end,
            },
            aoeThreshold = {
                type = "range",
                name = "远程群攻目标数阈值",
                desc = "小怪战≥该目标数才施放爆炸陷阱（Boss战不受限，默认2）",
                min = 2, max = 6, step = 1,
                order = 7,
                get = function() return LiuyueChrono:GetSpecConfig("aoeThreshold") or 2 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("aoeThreshold", v) end,
            },
            autoMultiShot = {
                type = "toggle",
                name = "多重射击",
                desc = "自动档可使用多重，橙弓单体和强制单体档不使用。",
                order = 7.5,
                get = function() return LiuyueChrono:GetSpecConfig("autoMultiShot") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoMultiShot", v) end,
            },
            autoBurstNonBoss = {
                type = "toggle",
                name = "非Boss战也爆发",
                desc = "默认把急速射击留给首领。开启后，满足全局爆发策略的普通敌人也可以用。",
                order = 8,
                get = function() return LiuyueChrono:GetSpecConfigRaw("autoBurstNonBoss") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoBurstNonBoss", v) end,
            },
            hPet = { type = "header", name = "— 宠物 —", order = 9 },
            petStance = {
                type = "select",
                name = "宠物姿态",
                desc = "智能（默认）：完全不改写输出宏，宠物指令按循环原样执行（宝宝随猎人正常攻击、自动放技能），即宠物控制器加入前的原始行为，最省心也最安全；主动：宠物随猎人攻击而攻击（点击不立即扑目标）；被动：宠物不主动攻击（姿态设为被动，宏内 /petattack 改写为 /petpassive）；跟随：宠物跟随你不攻击；手动：插件完全不干预宠物（输出宏剥离全部 /petattack、/petautocast 等宠物指令），姿态与攻击全由你自己控制。被动/跟随只停自动攻击，杀戮命令等玩家技能照常。战斗中可点独立「宠物姿态」面板的智/主/被/跟/手按钮即时切换（面板可拖拽）；此处下拉修改脱战后生效",
                order = 10,
                width = "normal",
                values = { smart = "智能", aggressive = "主动", passive = "被动", follow = "跟随", manual = "手动" },
                sorting = { "smart", "aggressive", "passive", "follow", "manual" },
                get = function() return LiuyueChrono:GetSpecConfig("petStance") or "smart" end,
                set = function(_, v)
                    LiuyueChrono:SetSpecConfig("petStance", v)
                    if LiuyueChrono.RotationButton and LiuyueChrono.RotationButton.RequestMacroReinject then
                        LiuyueChrono.RotationButton.RequestMacroReinject()
                    end
                end,
            },
        }, "always")
    end,

    GetNextSpell = GetNextSpell,
})
