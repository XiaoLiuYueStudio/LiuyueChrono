-- ============================================================
-- 射击猎输出循环
-- 奇美拉/瞄准/多重三层射击优先级、按可用技能冷却安排准备就绪、
-- 爆炸陷阱AOE状态侦测(CLEU)、毒蛇钉刺飞行防重、回蓝守护、
-- 战前预铺陷阱/预读稳固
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
    DragonHawk   = 61847,    -- 龙鹰守护
    Viper        = 34074,    -- 蝰蛇守护
    MultiShot    = 49048,    -- 多重射击
    ArcaneShot   = 49045,
    Misdirection = 34477,
    FocusKill    = 9061006,
    SteadyShot   = 49052,    -- 稳固射击
    AimedShot    = 49050,    -- 瞄准射击
    ChimeraShot  = 53209,    -- 奇美拉射击
    SilencingShot = 34490,   -- 沉默射击
    KillShot     = 61006,    -- 杀戮射击
    KillCommand  = 34026,    -- 杀戮命令
    SerpentSting = 49001,    -- 毒蛇钉刺
    Readiness    = 23989,    -- 准备就绪
    RapidFire    = 3045,     -- 急速射击（爆发宏席位）
    CallOfWild   = 53434,    -- 野性呼唤
    HuntersMark  = 53338,    -- 猎人印记
    AutoShot     = 75,       -- 自动射击
    TrapLauncher = 425777,   -- 陷阱发射器：爆炸陷阱（宏席位）
    PetMacro     = 883,      -- 宠物宏（召唤）
    BurstMacro   = -100,     -- 种族+饰品+野性呼唤宏
    GCD          = 61304,
}

local D = {
    TrapEffect   = 49065, -- 爆炸陷阱效果 debuff
    SerpentSting = 49001, -- 毒蛇钉刺 debuff
}

-- ============================================================
-- CLEU 侦测：毒蛇钉刺飞行防重 + 爆炸陷阱AOE状态
-- （陷阱伤害命中非当前目标 → AOE状态；
--   短期有效，并绑定当前目标）
-- ============================================================
local LastSerpentStingTime = 0
local lastStingTarget
local trapCleaveUntil = 0
local trapCleaveTarget
local playerGUID

-- 野性呼唤闩锁（兽王猎同款规避，2026-09-09）：时光服 GetSpellCooldown(53434) 追踪异常
-- 恒读 0，而 CS:GetSpellCD 对未习得/读不到的法术同样返 0 → 直接读 CD 会让爆发块每帧命中，
-- 宏内组件全在CD时静默失败不进CD → 推荐永久卡在 -100 爆发宏（连毒蛇钉刺都挂不上）。
-- 改用「CLEU 成功事件 + 推荐即置时」双通道闩锁，跨战斗保留。
local wildcallTime = 0
local burstMacroAt = -10
local WILDCALL_LATCH = 210       -- 略长于真实CD，绝不早于CD推荐

local cleuFrame = CreateFrame("Frame")
cleuFrame:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")
cleuFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
cleuFrame:SetScript("OnEvent", function(_, event)
    -- 清掉陷阱群攻信号，保留跨战斗的宠物爆发冷却。
    if event == "PLAYER_REGEN_ENABLED" then
        trapCleaveUntil, trapCleaveTarget = 0, nil
        return
    end
    if not LiuyueChrono:IsSpecListening("marksmanship") then return end   -- 关闭态/非射击猎：静默短路（CLEU 高频；IsSpecListening 已内含 enabled 判断，一个门覆盖§二第1+2层）
    if not CombatLogGetCurrentEventInfo then return end
    local _, subEvent, _, srcGUID, _, _, _, destGUID, _, _, _, spellID = CombatLogGetCurrentEventInfo()
    if subEvent == "SPELL_CAST_SUCCESS" then
        if playerGUID == nil then playerGUID = UnitGUID("player") end
        if srcGUID ~= playerGUID then return end
        if spellID == S.SerpentSting then
            LastSerpentStingTime, lastStingTarget = GetTime(), destGUID
        elseif spellID == S.CallOfWild then
            wildcallTime = GetTime()   -- 施放成功→闩锁计时（CD API 不可靠，以成功事件时间戳为准）
        end
    elseif spellID == D.TrapEffect and (subEvent == "SPELL_DAMAGE" or subEvent == "SPELL_PERIODIC_DAMAGE") then
        playerGUID = playerGUID or UnitGUID("player")
        local target = UnitGUID("target")
        if srcGUID == playerGUID and target and destGUID ~= target then
            trapCleaveTarget, trapCleaveUntil = target, GetTime() + 2.5
        end
    end
end)

-- 主动饰品就绪（槽位有可用法术且CD就绪；触发型/被动型无使用法术直接跳过，
-- 与冰法 IsUseTrinketReady 同款：被动饰品冷却API恒返0，不探针会误判就绪）
local function IsUseTrinketReady()
    for _, slot in ipairs({ 13, 14 }) do
        local itemID = GetInventoryItemID("player", slot)
        if itemID and GetItemSpell(itemID) then
            local start, duration = GetInventoryItemCooldown("player", slot)
            if start and (start == 0 or (duration and start + duration <= GetTime())) then
                return true
            end
        end
    end
    return false
end

-- 种族爆发就绪（石像形态/狂暴/血性狂怒，已学且CD转好）
local RACIAL_IDS = { 20594, 26297, 20572 }
local function RacialBurstReady()
    for _, id in ipairs(RACIAL_IDS) do
        if IsSpellKnown(id) and (CS:GetSpellCD(id) or 999) <= 0 then
            return true
        end
    end
    return false
end

-- ============================================================
-- 输出循环（通用判定见 Util 公共工具层）
-- ============================================================
local function GetNextSpell()
    if Hunter.VolleyChannel() or (SpellIsTargeting and SpellIsTargeting()) then return Hunter.Wait end
    local switch = Hunter.TargetAction()
    if switch then return switch end
    local inCombat = Util.InCombat()
    local hasTarget = Hunter.Hostile("target")
    local win, gcd = Util.CastWindow(), Util.GCDCover(CS:GetSpellCD(S.GCD) or 0)
    local moving = GetUnitSpeed("player") > 0
    local cfg = function(key) return LiuyueChrono:GetSpecConfig(key) end
    local function shot(id)
        return LiuyueChrono.RotationSkills.Allowed("marksmanship", id) and Hunter.Ready(id, gcd, win, "target")
    end

    local aspect=Hunter.Aspect(inCombat,gcd,win)
    if aspect then return aspect end
    if Hunter.PetCare then
        local pet=Hunter.PetCare(inCombat,moving,"marksmanship")
        if pet then return pet end
    elseif not inCombat and not UnitExists("pet") and Hunter.Ready(S.PetMacro,gcd,win) then return S.PetMacro end
    if not hasTarget then return Hunter.Wait end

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
            local md = cfg("enableMisdirection") ~= false and Hunter.PullWithin(prepull, "hunterPullMisdir", 5)
                and Hunter.MisdirectionAction(gcd, win)
            if md then return md end
            local castWindow = Hunter.PullWithin(prepull, "hunterPullSteady", 2)
            if not control and mode ~= "single" and Hunter.PullWithin(prepull, "hunterPullTrap", 4) and not castWindow and cfg("enablePreTrap")
                and Hunter.OfferTrap("marksmanship", gcd, win, scene, pack) then return Hunter.TrapAction and Hunter.TrapAction() or S.TrapLauncher end
            if castWindow and Hunter.CanSteady(danger, gcd) and not moving and not UnitCastingInfo("player") and shot(S.SteadyShot) then
                return S.SteadyShot
            end
            return Hunter.Wait
        end
        if not moving and shot(S.SteadyShot) then return S.SteadyShot end
        return Hunter.Wait
    end

    -- 斩杀优先。短命目标不补耗时才回本的印记、钉刺与陷阱。
    if hp <= 20 and shot(S.KillShot) then return S.KillShot end
    local tranq = Hunter.Tranquilize(gcd, win)
    if tranq then return tranq end
    local execute = LiuyueChrono.RotationSkills.Allowed("marksmanship", S.KillShot) and Hunter.SecondaryKill(gcd, win)
    if execute then return execute end
    local md = cfg("enableMisdirection") ~= false and (Hunter.MisdirectNow or Hunter.MisdirectionAction)(gcd,win,true)
    if md then return md end
    if markMode == 1 and isBoss and mark == 0 and Hunter.Worth(ttd, 20) and shot(S.HuntersMark) then return S.HuntersMark end

    local dotAllowed = Hunter.DotAllowed("target")
    local targetGUID = UnitGUID("target")
    local stingPending = targetGUID and targetGUID == lastStingTarget and GetTime() - LastSerpentStingTime <= 2
    local chimeraKnown = Hunter.Learned(S.ChimeraShot)
    local minLife = Hunter.StingTime and Hunter.StingTime(chimeraKnown and 5 or 8) or (chimeraKnown and 5 or 8)
    local needSting = dotAllowed and sting == 0 and Hunter.Worth(ttd, minLife)
    if needSting and not stingPending and shot(S.SerpentSting) then return S.SerpentSting end

    local multiRank = Hunter.MultiRank("marksmanship")
    local multiCD = multiRank and Util.CD(multiRank, gcd) or 999
    local aimedCD = Hunter.Cooldown(S.AimedShot, gcd)
    local chimeraCD = LiuyueChrono.RotationSkills.Allowed("marksmanship", S.ChimeraShot)
        and Hunter.Cooldown(S.ChimeraShot, gcd) or 999
    local multiEligible = multiRank and mode ~= "single" and not moving and Hunter.CleaveSafe()
        and Hunter.Usable(multiRank, "多重射击", "target")
    local useMulti = multiEligible and (mode == "aoe"
        or (trapCleaveTarget == targetGUID and GetTime() < trapCleaveUntil)
        or Hunter.Count(scene, 2, pack) >= 2)
    local aimedAllowed = Hunter.AimedMode(moving, "always")
        and LiuyueChrono.RotationSkills.Allowed("marksmanship", S.AimedShot)
    local multiFallback = multiEligible and (not aimedAllowed or aimedCD == 999)
        and not Hunter.HasLegendaryBow()
    -- -1 是无法读取到期时间，不能无限挡住已冷却的发射器。
    local useTrap = not control and cfg("enableAutoTrap") and trap <= gcd and GetUnitSpeed("target") == 0
        and not Hunter.CleaveBlocked("target") and Hunter.Worth(ttd, 7)
        and (isBoss or mode == "aoe" or (mode == "smart" and Hunter.Count(scene, 2, pack) >= 2))

    local burst = cfg("enableAutoBurst") and Hunter.BurstAllowed(isBoss, cfg("autoBurstNonBoss"), ttd, 7)
    -- 最后一次杀戮射击单独算时间，不能被普通爆发的七秒下限吞掉。
    if not burst and ttd and ttd >= 2.5 and ttd < 7 and hp <= 20 and cfg("enableAutoBurst")
        and Hunter.BurstAllowed(isBoss, false, ttd, 2.5)
        and LiuyueChrono.RotationSkills.Allowed("marksmanship", S.Readiness)
        and Hunter.Ready(S.Readiness, gcd, win) then
        local remaining = Hunter.WaitCD("marksmanship", S.KillShot, gcd)
        if remaining < 999 and remaining + gcd + 0.5 >= ttd then return S.Readiness end
    end
    local rapidCD = Hunter.Cooldown(S.RapidFire)
    local rapidBuff = CS:GetBuff("player", S.RapidFire, "HELPFUL")
    local petAlive = UnitExists("pet") and not UnitIsDead("pet")
    if burst then
        if not (needSting and stingPending) and rapidCD <= win
            and rapidBuff == 0 and LiuyueChrono.RotationSkills.Allowed("marksmanship", S.RapidFire)
            and Hunter.Ready(S.RapidFire, gcd, win) then return S.RapidFire end
        local knowsWildcall = IsSpellKnown and IsSpellKnown(S.CallOfWild, true)
        local wildcallReady = petAlive and knowsWildcall
            and (wildcallTime == 0 or GetTime() - wildcallTime >= WILDCALL_LATCH)
        if wildcallReady or (GetTime() - burstMacroAt > 1.5
            and (RacialBurstReady() or (LiuyueChrono:IsTrinketEnabled() and IsUseTrinketReady()))) then
            burstMacroAt = GetTime()
            if wildcallReady then wildcallTime = burstMacroAt end
            return S.BurstMacro
        end
        local canReset = Hunter.Worth(ttd, 2) and LiuyueChrono.RotationSkills.Allowed("marksmanship", S.Readiness)
            and Hunter.Ready(S.Readiness, gcd, win)
        if canReset and hp <= 20 and LiuyueChrono.RotationSkills.Allowed("marksmanship", S.KillShot) then
            local killCD = Hunter.WaitCD("marksmanship", S.KillShot, gcd)
            if killCD > math.max(1.5, win) and killCD < 999 then return S.Readiness end
        end
        -- 斩杀重置优先。普通重置先兑现可打的杀戮命令，不等死亡宠物或手动保留的打断。
        if petAlive and LiuyueChrono.RotationSkills.Allowed("marksmanship", S.KillCommand)
            and CS:GetBuff("pet", 34027, "HELPFUL") == 0
            and CS:GetBuff("player", 34027, "HELPFUL") == 0 and Hunter.Ready(S.KillCommand, gcd, win) then
            return S.KillCommand
        end
        if canReset and isBoss and rapidCD > math.max(1.5, win) and rapidCD < 999
            and LiuyueChrono.RotationSkills.Allowed("marksmanship", S.RapidFire) then
            local fillerCD = (useMulti or multiFallback) and multiCD or (aimedAllowed and aimedCD or 999)
            -- 999 是禁用或未学。至少一个实际输出技能已经进入冷却才值得重置。
            local spent = (chimeraCD > win and chimeraCD < 999) or (fillerCD > win and fillerCD < 999)
            local canFill = (useMulti or multiFallback) and Hunter.MultiReady(multiRank, multiCD, win, moving)
                or (aimedAllowed and shot(S.AimedShot))
            if spent and not canFill and (chimeraCD > win or not shot(S.ChimeraShot)) then
                if useTrap and Hunter.OfferTrap("marksmanship", gcd, win, scene, pack) then return Hunter.TrapAction and Hunter.TrapAction() or S.TrapLauncher end
                return S.Readiness
            end
        end
    end
    if isBoss and (cfg("hunterSilence") or 1)==1 and LiuyueChrono.RotationSkills.Allowed("marksmanship", S.SilencingShot)
        and Hunter.Ready(S.SilencingShot, gcd, win, "target") then return S.SilencingShot end
    if useMulti and Hunter.MultiReady(multiRank, multiCD, win, moving) then return S.MultiShot end
    if shot(S.ChimeraShot) then return S.ChimeraShot end
    if useTrap and Hunter.OfferTrap("marksmanship", gcd, win, scene, pack) then return Hunter.TrapAction and Hunter.TrapAction() or S.TrapLauncher end
    if aimedAllowed and shot(S.AimedShot) then return S.AimedShot end
    if multiFallback and Hunter.MultiReady(multiRank, multiCD, win, moving) then return S.MultiShot end
    if burst and LiuyueChrono.AuxManager and LiuyueChrono.AuxManager:GlovesOK(win) then return -112 end
    local volley = Hunter.VolleyAction(gcd, win, moving, mode, scene, pack, control, danger)
    if volley then return volley end
    if Hunter.Worth(ttd, 7) then
        local secondary = Hunter.SecondarySting(gcd, win)
        if secondary then return secondary end
    end

    local nextCD = math.min(Hunter.WaitCD("marksmanship", S.ChimeraShot, gcd), (useMulti or multiFallback) and multiCD or 999,
        aimedAllowed and Hunter.WaitCD("marksmanship", S.AimedShot, gcd) or 999, hp <= 20 and Hunter.WaitCD("marksmanship", S.KillShot, gcd) or 999)
    if (moving or not Hunter.HasLegendaryBow()) and shot(S.ArcaneShot) and nextCD > win then return S.ArcaneShot end
    if not moving and shot(S.SteadyShot) and nextCD > math.max(win, Util.CastTime(S.SteadyShot) - 0.25) then
        if not Hunter.CanSteady(danger, gcd) then return Hunter.Wait end
        return S.SteadyShot
    end
    return Hunter.MeleeFallback(gcd, win) or S.AutoShot
end

-- ============================================================
-- 射击猎专精动作席位表
-- ============================================================
local MARKSMANSHIP_ACTIONS = {
    {S.FocusKill, "macro", "/cast [@focus,harm,nodead] 杀戮射击"},
    {49045, "macro", "/startattack\n/cast 奥术射击"},
    {34477, "macro", "/cast [@focus,help,nodead][@targettarget,help,nodead] 误导"},
    {Hunter.Volley, "macro", "/cast [@cursor] 乱射"},
    {-8916, "macro", "/cast 乱射"},
    {61847, "macro", "/startattack [combat]\n/cast 龙鹰守护"},
    {34074, "macro", "/startattack [combat]\n/cast 蝰蛇守护"},
    {49048, "macro", "/startattack\n/cast 多重射击"},
    {49052, "macro", "/startattack\n/cast 稳固射击"},
    {49050, "macro", "/startattack\n/cast 瞄准射击"},
    {53209, "macro", "/startattack\n/cast 奇美拉射击"},
    {34490, "macro", "/startattack\n/cast 沉默射击"},
    {61006, "macro", "/startattack\n/cast 杀戮射击"},
    {34026, "macro", "/startattack\n/cast 杀戮命令"},
    {49001, "macro", "/startattack\n/cast 毒蛇钉刺"},
    {23989, "macro", "/startattack\n/cast 准备就绪"},
    {53338, "macro", "/startattack [combat]\n/cast 猎人印记"},
    {75, "macro", "/startattack\n/cast !自动射击\n/petattack [combat]"},
    {425777, "macro", "/startattack\n/cast [@cursor] 陷阱发射器：爆炸陷阱\n/use [@cursor,combat,group:raid] 萨隆邪铁炸弹"},
    {3045, "macro", "/startattack\n/use 10\n/cast 急速射击"},
    {-100, "macro", "/startattack\n/cast 狮心(种族特长)\n/cast 石像形态(种族特长)\n/cast 血性狂怒(种族特长)\n/cast 狂暴(种族特长)\n/cast 野性呼唤\n/use 13\n/use 14"},
    {-112,    "item",  10},
    {883, "macro", "/cast [nopet] 召唤宠物"},
}

-- ============================================================
-- 宠物技能链注入：让宠物释放特有技能而非仅普攻
-- 给含 /petattack 的伤害宏追加 /petautocaston，开启常见输出宠物技能自动施放：
-- 爪击(猫科等)/脊刺(野猪)/狂怒之嚎(狼)（撕咬由
-- 专门的「撕咬自动管理」围绕巨兽撕咬动态开关，此处不强制开启以免干扰该机制）；宠物没有的技能静默无效、无害。
-- petStance=被动/跟随时中央已将 /petattack 改写为 /petpassive|/petfollow，宠物不攻击，
-- 自动施放因无目标自然失效，不影响「只停自动攻击」语义。
-- ============================================================
local PRIMARY_PET_COMMANDS = {[49045]=true,[49048]=true,[49052]=true,[49050]=true,[53209]=true,[61006]=true}
local HUNTER_PET_ABILITY = "\n/petautocaston 爪击\n/petautocaston 脊刺\n/petautocaston 狂怒之嚎"
for _, a in ipairs(MARKSMANSHIP_ACTIONS) do
    if PRIMARY_PET_COMMANDS[a[1]] then a[3] = a[3] .. "\n/petattack [combat,harm,nodead]" end
    if a[2] == "macro" and type(a[3]) == "string" and a[3]:find("/petattack", 1, true) then
        a[3] = a[3] .. HUNTER_PET_ABILITY
    end
end

-- ============================================================
-- 注册
-- ============================================================
Hunter.AddActions(MARKSMANSHIP_ACTIONS)
LiuyueChrono:RegisterRotation("marksmanship", {
    meta = {
        class = "HUNTER", tab = 2, order = 3, label = "射击猎",
        sqw = 250, sqwLabel = "猎人250",
        keyTalents = {
            -- 奇美拉射击(51点天赋)、沉默射击(深层天赋解锁技能)
            { tab = 2, spellID = 53209, name = "奇美拉射击" },
            { tab = 2, spellID = 34490, name = "沉默射击" },
        },
    },
    ActionEntries = MARKSMANSHIP_ACTIONS,
    name = "小六月（猎人-射击）",

    GetDefaultConfig = function()
        return {
            enableAutoViper = true,
            enablePreTrap = true,
            enableMisdirection = true,
            enableAutoBurst = true,
            enableAutoTrap = true,
            autoBurstNonBoss = false,
            autoMultiShot = true,   -- 多重射击（AOE 群体）
            petStance = "smart",   -- 宠物姿态：智能(默认)/主动/被动/跟随/手动
        }
    end,

    GetOptions = function()
        return Hunter.AddOptions({
            autoFocusKillShot = {
                type = "toggle", name = "焦点杀戮射击", order = 88,
                get = function() return LiuyueChrono:GetSpecConfig("autoFocusKillShot") == true end,
                set = function(_, value) LiuyueChrono:SetSpecConfig("autoFocusKillShot", value) end,
            },
            mmHeader = {
                type = "header",
                name = "【射击猎专精设置】",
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
                desc = "Boss战自动急速射击宏（手套）+种族/饰品/野性呼唤宏+杀戮命令+准备就绪",
                order = 4,
                get = function() return LiuyueChrono:GetSpecConfig("enableAutoBurst") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("enableAutoBurst", v) end,
            },
            enableAutoTrap = {
                type = "toggle",
                name = "自动陷阱",
                desc = "战斗中目标不动时施放爆炸陷阱（陷阱效果在身不重铺）",
                order = 5,
                get = function() return LiuyueChrono:GetSpecConfig("enableAutoTrap") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("enableAutoTrap", v) end,
            },
            autoBurstNonBoss = {
                type = "toggle",
                name = "非Boss战也爆发",
                desc = "默认爆发宏仅Boss战使用；勾选后小怪战也自动爆发",
                order = 6,
                get = function() return LiuyueChrono:GetSpecConfigRaw("autoBurstNonBoss") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoBurstNonBoss", v) end,
            },
            enableMisdirection = {
                type = "toggle", name = "误导", order = 89,
                get = function() return LiuyueChrono:GetSpecConfig("enableMisdirection") ~= false end,
                set = function(_, value) LiuyueChrono:SetSpecConfig("enableMisdirection", value) end,
            },
            autoMultiShot = {
                type = "toggle",
                name = "多重射击",
                desc = "自动档按远程有效目标使用多重。单目标优先瞄准，未学瞄准时多重可补位。",
                order = 7,
                get = function() return LiuyueChrono:GetSpecConfig("autoMultiShot") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoMultiShot", v) end,
            },
            hPet = { type = "header", name = "— 宠物 —", order = 8 },
            petStance = {
                type = "select",
                name = "宠物姿态",
                desc = "智能（默认）：完全不改写输出宏，宠物指令按循环原样执行（宝宝随猎人正常攻击、自动放技能），即宠物控制器加入前的原始行为，最省心也最安全；主动：宠物随猎人攻击而攻击（点击不立即扑目标）；被动：宠物不主动攻击（姿态设为被动，宏内 /petattack 改写为 /petpassive）；跟随：宠物跟随你不攻击；手动：插件完全不干预宠物（输出宏剥离全部 /petattack、/petautocast 等宠物指令），姿态与攻击全由你自己控制。被动/跟随只停自动攻击，杀戮命令等玩家技能照常。战斗中可点独立「宠物姿态」面板的智/主/被/跟/手按钮即时切换（面板可拖拽）；此处下拉修改脱战后生效",
                order = 9,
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
