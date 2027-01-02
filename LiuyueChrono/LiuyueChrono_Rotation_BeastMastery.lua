-- ============================================================
-- 兽王猎输出循环 · 全量重写
-- ------------------------------------------------------------
-- 本文件为完整实现（主逻辑约 1932 行）
-- 涵盖所有子系统（雄鹰快照计时、饰品分类、爆发源错峰、蝰蛇舞
-- 5 态状态机、蝰蛇钉刺吸蓝、野性呼唤四模式、宠物召唤/复活/治疗、TTD 分级门控、
-- 目标丢失重取）都保留内部命名（v07~v38 状态表、f05~f89 辅助函数），
-- 便于统一维护与排查。
--
-- 【框架适配（旧框架 → 本插件）】：
--   · aura_env / VF_registerAPL / 世代令牌 / C_Timer 重注册 → 由本插件
--     RegisterRotation + GetNextSpell 框架接管，全部移除。
--   · 旧框架 GetUnitBuff/GetUnitDebuff 包装 → 走标准 UnitAura 枚举（兜底分支）。
--   · f06 法术CD → 保留GetSpellCooldown 口径（enabled==0 返 999），不走 CS 缓存，
--     以免雄鹰计时被缓存粘滞。
--   · f14/f15/f16 血量/蓝量/攻强快照 → 保留实现（f14 无单位返 0，与 Util.HPPercent
--     的返 100 语义不同，宠物治疗判定依赖 0，故不能替换）。
--
-- 【唯一无法 1:1：运行时宏合成】 f2f/f30 每帧把「爆发源/守护」并进伤害宏
--   （≤245 字节，一键同时放）；本插件 ActionEntries 是静态席位、GetNextSpell 只返席位ID。
--   适配：① 爆发源按 f61 选出的 source 映射到**独立爆发席位**（种族/饰品13/饰品14/手套10/
--   急速各一席）——这些均 off-GCD，单独推荐几乎不占输出节奏，且**保留 f61 的错峰/TTD 门控**；
--   ② 守护切换（f7e/f81 的 aspectWrapMode）改为**优先返回守护席位**（龙鹰/蝰蛇），
--   切好后下一 tick 恢复伤害推荐。
--
-- 【保留本服特有机制】：疯乱(9063004，31.5 秒手动闩锁)、误导(34477，焦点/目标
--   的目标合法性校验)、撕咬自动动态开关(BiteOpen/BiteClose，巨兽之力 54681 续层)、
--   萨隆邪铁炸弹(陷阱宏内 /use)、橙弓 P5 分支(orangeBowManual：站桩单体不打奥术)、
--   smartAOE 三键并联 + isAOETiming 爆炸陷阱命中探针（远程站桩 enemyCount 恒 0 的既有修复）。
--   注：宠物宏链沿用本服 PET_CHAIN（不强制 /petautocastoff 撕咬），与撕咬自动动态开关兼容。
-- ============================================================
local _, LiuyueChrono = ...
LiuyueChrono.Rotations = LiuyueChrono.Rotations or {}

local CS = LiuyueChrono.CombatState
local Util = LiuyueChrono.Util
local Hunter = LiuyueChrono.Hunter

-- ============================================================
-- 施法队列窗口（v06）：每 tick 由 RefreshConfig 刷新
-- ============================================================
local v06 = 0.4

-- ============================================================
-- 法术 ID 表 v08（decoded L115-138，已核对本服自定义ID一致）
-- ============================================================
local v08 = {
    AutoShot = 75,
    Dragonhawk = 61847,   -- 龙鹰守护
    Viper = 34074,        -- 蝰蛇守护
    MendPet = 48990,
    RevivePet = 982,
    CallPet = 883,
    Misdirection = 34477, -- 误导的不同目标宏共享同一个成功/失败事件
    KillCommand = 34026,
    SerpentSting = 49001, -- 毒蛇钉刺
    ViperSting = 3034,    -- 蝰蛇钉刺（吸蓝）
    HunterMark = 53338,
    KillShot = 61006,     -- 杀戮射击
    HawkShot = 1284199,   -- 雄鹰射击（自定义）
    HawkBuff = 1284379,   -- 雄鹰射击 buff
    ExplosiveTrapLauncher = 425777, -- 陷阱发射器：爆炸陷阱
    Porcupine = 1284198,  -- 豪猪诱饵（自定义）
    ArcaneShot = 49045,
    MultiShot = 49048,
    SteadyShot = 49052,
    BestialWrath = 19574, -- 狂野怒火
    RapidFire = 3045,     -- 急速射击
    WildCall = 53434,     -- 野性呼唤
    GCD = 61304,
}

-- 顺发/弹道类法术（蝰蛇舞命中追踪用，v09）
local v09 = {
    [v08.MultiShot] = true,
    [v08.HawkShot] = true,
    [v08.ArcaneShot] = true,
    [v08.SteadyShot] = true,
    [v08.KillShot] = true,
    [1272882] = true,
}

-- 自定义席位 ID（v0a）
local v0a = {
    FocusKillShot = 9061006,
    FocusSerpent = 9049001,
    ViperDanceMulti = 9248201,
    WildCallMulti = 9053431,
    WildCallArcane = 9053432,
    WildCallAuto = 9053433,
    WildCallSteady = 9053434,
}

-- 本服特有席位（本服无）
local SEAT = {
    Fengluan = 9063004,   -- 疯乱（自定义宠物爆发，CD 不可查→31.5 秒手动闩锁）
    PetAttack = -8910, WildOn = -8911, WildOff = -8912, PetFood = -8913,
    ManualBait = -8914, ManualTrap = -8915, ManualVolley = -8916,
    BiteOpen = 9999998,   -- 开撕咬自动
    BiteClose = 9999997,  -- 关撕咬自动
    RacialBurst = 9300001,-- 种族爆发（f61 "racial"）
    Trinket13 = 9300002,  -- 13 号饰品（f61 "slot13"）
    Trinket14 = 9300003,  -- 14 号饰品（f61 "slot14"）
    Glove10 = 9300004,    -- 10 号工程手套（f61 "slot10"）
}

-- 已知 Boss  CreatureID 表（v0b，f1c 判定用）
local v0b = {
    [31144]=true,[32546]=true,
    [12142]=true,[11661]=true,[11662]=true,[11664]=true,[11663]=true,
    [21873]=true,[21806]=true,[21966]=true,[21964]=true,[21965]=true,[22120]=true,
    [18806]=true,[20064]=true,[20063]=true,[20062]=true,[20060]=true,
    [21362]=true,[21364]=true,[21268]=true,[21269]=true,[21270]=true,
    [21271]=true,[21272]=true,[21273]=true,[21274]=true,
    [30249]=true,[30084]=true,[30245]=true,[31218]=true,[30643]=true,[31214]=true,
    [16573]=true,[16505]=true,[15930]=true,[15929]=true,
    [34780]=true,[34826]=true,[34825]=true,[34815]=true,[34607]=true,
    [14965]=true,[11373]=true,[11388]=true,[15041]=true,[14988]=true,
    [11348]=true,[11347]=true,[166359]=true,[14826]=true,[14986]=true,[11357]=true,
}

-- 魔暴龙按技能书识别不同等级，续层以宠物实际增益为准。
local GIANT_STRENGTH = 54681
local PET_BOOK = BOOKTYPE_PET or "pet"

-- ============================================================
-- 配置读取（f01~f04 + v07，改为每 tick 从 GetSpecConfig 刷新）
-- ============================================================
local function f01(key)
    return LiuyueChrono:GetSpecConfig(key)
end

local function f02(value, defaultValue)
    if value == nil then return defaultValue end
    if type(value) == "boolean" then return value end
    if type(value) == "number" then return value ~= 0 end
    if type(value) == "string" then
        local text = strtrim(value):lower()
        if text=="true" or text=="1" or text=="on" or text=="yes" or text=="开" or text=="真" then return true end
        if text=="false" or text=="0" or text=="off" or text=="no" or text=="关" or text=="假" or text=="" then return false end
    end
    return defaultValue
end

local function f03(key, defaultValue)
    return f02(f01(key), defaultValue)
end

local function f04(key, defaultValue, minValue, maxValue)
    local value = tonumber(f01(key)) or defaultValue or 0
    if minValue and value < minValue then value = minValue end
    if maxValue and value > maxValue then value = maxValue end
    return value
end

-- 运行期配置表（v07）；RefreshConfig 每 tick 就地重建，全部 f 函数读同一张表
local v07 = {}

local function RefreshConfig()
    v06 = (tonumber(GetCVar("SpellQueueWindow")) or 400) / 1000

    v07.BaitMode = f01("bmBaitMode") or "cursor"
    v07.TrapMode = f01("bmTrapMode") or "cursor"
    v07.VolleyMode = Hunter.VolleyMode()
    v07.SmartWait = f03("bmSmartWait", true)
    v07.Finish = f03("bmFinish", true)
    v07.Danger = f03("bmDanger", true)
    v07.AutoHunterMark = f03("autoHunterMark", true)
    v07.AutoMultiShot = f03("autoMultiShot", true)
    v07.AutoArcaneShot = f03("autoArcaneShot", true)
    v07.AutoTrap = f03("autoTrap", true) and v07.TrapMode ~= "off"
    v07.AutoPorcupine = f03("autoHaozhu", true) and v07.BaitMode ~= "off"
    v07.AutoBestialWrath = f03("autoKuangyenuhuo", true)
    v07.AutoRapidFire = f03("autoRapidFire", true)
    v07.RapidFireFirstOnly = f03("rapidFireFirstOnly", false)
    v07.AllowHasteOverlap = f03("allowHasteOverlapBloodlust", false)
    v07.HasteFinalWindow = f04("hasteFinalWindow", 25, 10, 60)
    v07.SmartHawkSnapshot = f03("smartHawkSnapshot", true)
    v07.HawkLead = f04("bmHawkLead", 0, 0, 5)
    v07.HawkUpgradePct = f04("hawkSnapshotUpgradePct", 8, 2, 30)
    v07.AutoTrinkets = f03("autoFirstBurst", true)
    v07.AutoEngineeringGlove = f03("autoEngineeringGlove", true)
    v07.AutoRacialBurst = f03("autoRacialBurst", true)
    v07.Trinket13Type = f04("trinket13Type", 1, 1, 4)
    v07.Trinket14Type = f04("trinket14Type", 1, 1, 4)
    v07.WildCallMode = f04("wildCallMode", 2, 1, 4)
    v07.WildCallMinTTD = f04("wildCallMinTTD", 20, 5, 60)
    v07.AutoBossBurst = f03("autoBossBurst", true)
    v07.BossBurstDelay = f04("bossBurstDelay", 4, 0, 10)
    v07.P7Snapshot = f03("p7SnapshotBurst", true)
    v07.FirstBurstMode = f04("firstBurstMode", 2, 1, 2)
    v07.FirstBloodlustWait = f04("firstBloodlustWait", 10, 0, 15)
    v07.SmartAspect = f03("enableSmartAspect", true)
    v07.AutoViperDance = f03("autoDragonhawk", true)
    v07.AutoViperSting = f03("autoViperSting", true)
    v07.ViperStingMana = f04("viperStingManaThreshold", 55, 30, 80)
    v07.ViperStingMinTTD = f04("viperStingMinTTD", 15, 8, 60)
    v07.EmergencyMana = f04("viperManaThreshold", 10, 5, 20)
    v07.EmergencyRecovery = f04("viperRecoveryAmount", 10, 5, 50)
    v07.ViperDanceMana = f04("dragonhawkManaThreshold", 40, 20, 60)
    v07.ManualViperTarget = f04("manualViperTarget", 80, 20, 100)
    v07.SerpentRefresh = f04("serpentStingRefreshRemain", 3, 1, 6)
    v07.FocusSerpentRefresh = f04("focusSerpentStingRefreshRemain", 3, 1, 6)
    v07.AutoFocusSerpent = f03("autoFocusDushedingci", false)
    v07.SummonPetInCombat = f03("summonPetInCombat", true)
    v07.RevivePetInCombat = f03("revivePetInCombat", true)
    v07.MendPetHP = f04("mendPetHP", 35, 10, 80)
    v07.UseTargetDeadTime = f03("useTargetDeadTime", true)
    v07.SerpentMinTTD = f04("serpentMinTTD", 10, 3, 30)
    v07.MarkMinTTD = f04("markMinTTD", 25, 5, 60)
    v07.TrapMinTTD = f04("trapMinTTD", 6, 0, 30)
    v07.PorcupineMinTTD = f04("porcupineMinTTD", 6, 0, 30)
    v07.PorcupineBossRecastTTD = f04("porcupineBossRecastTTD", 2, 0, 30)
    v07.BestialWrathMinTTD = f04("bestialWrathMinTTD", 10, 3, 30)
    v07.RapidFireMinTTD = f04("rapidFireMinTTD", 12, 3, 40)
    v07.BurstItemsMinTTD = f04("burstItemsMinTTD", 15, 3, 60)

    -- 互锁校准（decoded L102-114）
    v07.EmergencyExitMana = math.min(100, v07.EmergencyMana + v07.EmergencyRecovery)
    if v07.SmartAspect and v07.AutoViperDance then
        local minimumDanceMana = math.min(60, v07.EmergencyMana + 5)
        if v07.ViperDanceMana < minimumDanceMana then v07.ViperDanceMana = minimumDanceMana end
    end
    if v07.AutoViperSting and v07.AutoViperDance then
        local minimumStingMana = math.min(80, v07.ViperDanceMana + 5)
        if v07.ViperStingMana < minimumStingMana then v07.ViperStingMana = minimumStingMana end
    end
end

-- ============================================================
-- 核心辅助（f05~f23）
-- ============================================================
local function f05(id, fallback)
    return Util.SpellName(id) or fallback
end

local function f06(id)
    -- 斩杀的独立冷却可能先于公共缓存更新。发射器统一走 Hunter.TrapCooldown。
    if id == v08.KillShot then
        local start, duration, enabled = GetSpellCooldown(id)
        if enabled == 0 then return 999 end
        if start and start > 0 and duration and duration > 2 then
            return math.max(0, start + duration - GetTime())
        end
    end
    if type(VF_getSpellCD) == "function" then
        local value = tonumber(VF_getSpellCD(id))
        if value then return math.max(0, value) end
    end
    local startTime, duration, enabled = GetSpellCooldown(id)
    if enabled == 0 then return 999 end
    startTime = tonumber(startTime) or 0
    duration = tonumber(duration) or 0
    if startTime == 0 or duration == 0 then return 0 end
    return math.max(0, startTime + duration - GetTime())
end

local function f07(id, gcd)
    return math.max(0, f06(id) - (gcd or 0))
end

-- 施法失败重试抑制（v0c/v0d/v0e/f08~f0c）
local v0c = { lastSpellID = 0, lastReason = "", lastAt = 0, count = 0, retryAfter = 0, targetGUID = "" }
local v0d = { [v08.Misdirection] = true, [v08.ExplosiveTrapLauncher] = true, [v08.Porcupine] = true }
local v0e = {}

local function f08(id)
    local state = v0e[id]
    if not state then state = { offeredAt = 0, retryAfter = 0 }; v0e[id] = state end
    return state
end

local function f09(id, delay)
    if not v0d[id] then return end
    local state = f08(id)
    state.offeredAt = 0
    if id == v08.Porcupine then
        -- 首次落点失败快速重试，连续失败让出完整的一轮输出。重复事件不能推迟重试。
        local now = GetTime()
        if state.retryAfter > now then return end
        state.failures = (state.failures or 0) + 1
        delay = state.failures == 1 and 0.25 or 1
    end
    state.retryAfter = GetTime() + delay
end

-- 地面技能实际能按的时间取决于公冷和当前读条，不能把扣掉公冷后的零当成现在可放。
local function groundLock(gcd)
    local base = gcd or f06(v08.GCD)
    if base > 2 then base = 0 end -- 未知公共冷却的兼容返回值
    return Util.GCDCover(base)
end

local function f0a(id, reason)
    if not id then return end
    local now = GetTime()
    if id == v08.HawkShot then
        -- 提前按键和同一次施法的两种事件不累计。连续三次失败才让出一轮。
        local state, guid = f08(id), UnitGUID("target")
        if not guid or f06(v08.GCD) > v06 then return end
        if state.guid ~= guid or not state.last or now - state.last > 1.5 then
            state.guid, state.failures, state.retryAfter = guid, 0, 0
        elseif state.retryAfter > now or now - state.last < 0.10 then return end
        state.failures, state.last = state.failures + 1, now
        if state.failures >= 3 then
            state.retryAfter, state.failures = now + 1.2, 0
        end
        return
    end
    if id == v08.ExplosiveTrapLauncher or id == v08.Porcupine then
        local state = f08(id)
        -- 同一次拒绝可能同时收到 UNIT 与战斗日志。提前按键不应让出下一次可用的 GCD。
        if state.retryAfter > now or (state.lastFail and now - state.lastFail < 0.12) then return end
        state.lastFail = now
        if groundLock() > 0.01 then return end
        if id == v08.ExplosiveTrapLauncher then
            local cd = Hunter.TrapCooldown(0)
            if cd > 0.01 then return end
            if not state.lastMiss or now - state.lastMiss > 1.5 then state.failures = 0 end
            state.lastMiss, state.failures = now, (state.failures or 0) + 1
            f09(id, state.failures == 1 and 0.20 or 1.25)
            return
        end
        f09(id, 0.65)
    elseif id == v08.Misdirection then
        f09(id, 6)
    end
    local guid = UnitGUID("target") or ""
    if v0c.lastSpellID == id and v0c.targetGUID == guid and now - v0c.lastAt < 0.08 then
        v0c.lastReason = reason or v0c.lastReason
        return
    end
    if v0c.lastSpellID == id and v0c.targetGUID == guid and now - v0c.lastAt <= 1.2 then
        v0c.count = v0c.count + 1
    else
        v0c.count = 1
        v0c.retryAfter = 0
    end
    v0c.lastSpellID = id
    v0c.lastReason = reason or "failed"
    v0c.lastAt = now
    v0c.targetGUID = guid
    if v0c.count >= 3 then v0c.retryAfter = now + 0.4 end
end

local function f0b(id)
    if not id then return end
    if id == v08.HawkShot then v0e[id] = nil end
    if v0d[id] then
        local state = f08(id)
        state.offeredAt = 0
        state.retryAfter = id == v08.Misdirection and GetTime() + 2 or 0
        state.failures, state.reserveUntil = nil, nil
        state.lastFail, state.lastMiss, state.holdAt = nil, nil, nil
    end
    if v0c.lastSpellID == id then
        v0c.lastSpellID = 0; v0c.lastReason = ""; v0c.lastAt = 0
        v0c.count = 0; v0c.retryAfter = 0; v0c.targetGUID = ""
    end
end

local function f0c(id)
    if id == v08.HawkShot then
        local state = v0e[id]
        return state and state.guid == UnitGUID("target") and state.retryAfter > GetTime()
    end
    return v0c.lastSpellID == id and v0c.retryAfter > GetTime()
end

local function f0d(id)
    if type(IsUsableSpell) ~= "function" then return true end
    local usable, noMana = IsUsableSpell(id)
    if usable then return true end
    if noMana then return false end
    if type(IsSpellKnown) == "function" and IsSpellKnown(id) then return false end
    return Util.SpellName(id) ~= nil
end

local function f0e(id, cd)
    return (cd or f06(id)) <= v06 and f0d(id) and not f0c(id)
end

local function OfferWindow(id, ready)
    local state = f08(id)
    if not ready then state.offeredAt = 0; return false end
    local now = GetTime()
    if state.retryAfter > now then return false end
    if state.offeredAt <= 0 or (id ~= v08.Misdirection and now - state.offeredAt > 2.5) then
        state.offeredAt = now + math.min(1.5, f06(v08.GCD))
        return true
    end
    if now - state.offeredAt >= 1.15 then
        f09(id, id == v08.Misdirection and 6 or 0.65)
        return false
    end
    return true
end

local function f0f(id, cd)
    return OfferWindow(id, f0e(id, cd))
end

-- 光环读取（f10~f13，走标准 UnitAura 枚举）
-- 2026-10-11 根因修复（用户反馈「一直切守护平射然后又切守护、不出伤害技能」）：
-- 本魔改客户端 UnitAura 砍掉 rank 列整体前移一位（CS:GetBuff 2026-08-12 正义5层实测同口径：
-- 层数第3位、驱散类型第4位、到期时间戳第6位、spellId 第10位）；旧代码按原生 3.3.5
-- 布局从第11位读 spellID → 恒 nil → 匹配永远失败 → f10 恒返 0 → 龙鹰/蝰蛇守护 buff、
-- 雄鹰射击快照、毒蛇钉刺 debuff 全部失明 → 蝰蛇舞状态机在「切蝰蛇→guard窗平射→
-- 切龙鹰→检测仍为0永不回 normal」之间打转，f7e 把伤害席位持续包裹成守护席位。
-- 判定口径确定性：r11 为数字→原生布局；否则 r10 为数字→错位布局；名称匹配兜底
-- （自定义法术ID 1284199/1284379 的 GetSpellInfo 映射可能不可靠，三通道全上）。
local function f10(unit, id, filter)
    if type(UnitAura) == "function" then
        local spellName = Util.SpellName(id)
        for index = 1, 40 do
            local name, r2, r3, r4, r5, r6, r7, r8, r9, r10, r11 = UnitAura(unit, index, filter)
            if not name then break end
            local count, duration, expirationTime, source, matched
            if type(r11) == "number" and r11 == id then
                -- 原生 3.3.5 布局（含 rank 列）：count=4/duration=6/expiration=7/source=8
                count, duration, expirationTime, source, matched = r4, r6, r7, r8, true
            elseif type(r10) == "number" and r10 == id then
                -- 魔改客户端错位布局（砍 rank 列）：count=3/duration=5/expiration=6/source=7
                count, duration, expirationTime, source, matched = r3, r5, r6, r7, true
            elseif spellName and name == spellName then
                -- 名称兜底：按错位布局取列，层数非小整数时回退第4位（同 CS:GetBuff 口径）
                count, duration, expirationTime, source, matched = r3, r5, r6, r7, true
                if type(count) ~= "number" or count > 100 then count = r4 end
            end
            if matched then
                local remaining = (not duration or duration == 0) and 999 or math.max(0, (expirationTime or 0) - GetTime())
                return remaining, tonumber(count) or 0, source
            end
        end
    end
    return 0, 0, nil
end

local function f11(unit, id)
    return f10(unit, id, "HELPFUL")
end

local function f12(unit, id)
    local remaining, stacks, source = f10(unit, id, "HARMFUL|PLAYER")
    if source and source ~= "player" then return 0, 0 end
    return remaining, stacks
end

local function f13(unit, id)
    return f10(unit, id, "HARMFUL")
end

local function f14(unit)
    local maximum = UnitHealthMax(unit) or 0
    if maximum <= 0 then return 0 end
    return math.max(0, math.min(100, (UnitHealth(unit) or 0) / maximum * 100))
end

local function f15()
    local maximum = UnitPowerMax("player", 0) or 0
    if maximum <= 0 then return 100 end
    return math.max(0, math.min(100, (UnitPower("player", 0) or 0) / maximum * 100))
end

local function f16()
    local attackPower = 0
    if type(UnitRangedAttackPower) == "function" then
        local base, positive, negative = UnitRangedAttackPower("player")
        attackPower = (tonumber(base) or 0) + (tonumber(positive) or 0) + (tonumber(negative) or 0)
    elseif type(UnitAttackPower) == "function" then
        local base, positive, negative = UnitAttackPower("player")
        attackPower = (tonumber(base) or 0) + (tonumber(positive) or 0) + (tonumber(negative) or 0)
    end
    attackPower = math.max(0, attackPower)
    local crit = type(GetRangedCritChance) == "function" and (tonumber(GetRangedCritChance()) or 0)
        or (type(GetCritChance) == "function" and (tonumber(GetCritChance()) or 0) or 0)
    local score = attackPower * (1 + math.max(0, crit) / 100)
    return score, attackPower, crit
end

local function f17(unit)
    unit = unit or "target"
    if not UnitExists(unit) or not UnitCanAttack("player", unit) then return false end
    if type(UnitIsDeadOrGhost) == "function" then return not UnitIsDeadOrGhost(unit) end
    return not UnitIsDead(unit)
end

local function f18(value)
    if value == true or value == 1 then return true end
    if value == false or value == 0 then return false end
    return nil
end

local function f19(id, unit)
    if not UnitExists(unit) then return false end
    local name = Util.SpellName(id)
    if name and type(IsSpellInRange) == "function" then
        local value = f18(IsSpellInRange(name, unit))
        if value ~= nil then return value end
    end
    return nil
end

local function f1a(unit)
    local sawUnknown = false
    for _, id in ipairs({ v08.SerpentSting, v08.MultiShot, v08.SteadyShot }) do
        local value = f19(id, unit)
        if value == true then return true end
        if value == nil then sawUnknown = true end
    end
    if not sawUnknown then return false end
    return nil
end

local function f1b(unit)
    local guid = UnitGUID(unit)
    if not guid then return nil end
    local id = guid:match("%-(%d+)%-%x+$")
    if not id then
        local fields = {}
        for part in guid:gmatch("[^%-]+") do fields[#fields + 1] = part end
        id = fields[6]
    end
    return tonumber(id)
end

local function f1c(unit)
    if not UnitExists(unit) then return false end
    if unit == "target" and LiuyueChrono.APL:IsTargetBossUnit() then return true end
    local classification = type(UnitClassification) == "function" and UnitClassification(unit)
    if classification == "worldboss" then return true end
    local id = f1b(unit)
    if id and v0b[id] then return true end
    for index = 1, 5 do
        local bossUnit = "boss" .. index
        if UnitExists(bossUnit) and UnitIsUnit(unit, bossUnit) then return true end
    end
    return false
end

local function f1d()
    if type(IsEncounterInProgress) == "function" and IsEncounterInProgress() then return true end
    if f1c("target") or f1c("focus") then return true end
    for index = 1, 5 do if UnitExists("boss" .. index) then return true end end
    return false
end

-- Boss 战状态（v0f/f1e）
local v0f = { locked = false, startedAt = 0, bossGUID = "", openerReleased = false }
local function f1e(inCombat)
    if not inCombat then
        v0f.locked = false; v0f.startedAt = 0; v0f.bossGUID = ""; v0f.openerReleased = false
        return false
    end
    if f1d() then
        if not v0f.locked then v0f.startedAt = GetTime(); v0f.openerReleased = false end
        v0f.locked = true
        if f1c("target") then v0f.bossGUID = UnitGUID("target") or v0f.bossGUID end
        if v0f.bossGUID == "" and f1c("focus") then v0f.bossGUID = UnitGUID("focus") or "" end
        if v0f.bossGUID == "" then
            for index = 1, 5 do
                local unit = "boss" .. index
                if UnitExists(unit) then v0f.bossGUID = UnitGUID(unit) or "" break end
            end
        end
    end
    return v0f.locked
end

-- TTD 预测（v10/f1f/f20：5 秒窗口掉血速率外推，返回 值,置信度）
local v10 = { target = { guid = "", samples = {} }, focus = { guid = "", samples = {} } }
local function f1f(unit, allowCore)
    if not v07.UseTargetDeadTime or not f17(unit) then return 999, false end
    if allowCore and unit == "target" and type(VF_getTargetDeadTime) == "function" then
        local value = tonumber(VF_getTargetDeadTime())
        if value and value > 0 and value < 900 then return value, true end
    end
    local state = v10[unit]
    if not state then state = { guid = "", samples = {} }; v10[unit] = state end
    local guid = UnitGUID(unit) or ""
    local now = GetTime()
    if guid ~= state.guid then state.guid = guid; state.samples = {} end
    local samples = state.samples
    local currentHealth = UnitHealth(unit) or 0
    local last = samples[#samples]
    if not last or now - last.time >= 0.20 then
        samples[#samples + 1] = { time = now, health = currentHealth }
    end
    while #samples > 0 and now - samples[1].time > 5 do table.remove(samples, 1) end
    if #samples < 2 then return 999, false end
    local first = samples[1]
    local elapsed = now - first.time
    local lost = first.health - currentHealth
    local maximum = UnitHealthMax(unit) or 0
    if elapsed >= 2.5 and lost > math.max(1, maximum * 0.01) then
        local rate = lost / elapsed
        if rate > 0 then return math.min(999, currentHealth / rate), true end
    end
    return 999, false
end

local function f20()
    return f1f("target", true)
end

local function f21()
    local _, class = UnitClass("player")
    if class ~= "HUNTER" then return false end
    if type(IsSpellKnown) == "function" and IsSpellKnown(v08.BestialWrath) then return true end
    if type(GetTalentTabInfo) == "function" then
        local points = tonumber(select(3, GetTalentTabInfo(1))) or 0
        if points >= 31 then return true end
    end
    return false
end

local function f22()
    for _, id in ipairs({ 2825, 32182, 80353, 90355 }) do
        if f11("player", id) > 0 then return true end
    end
    return false
end

local function f23()
    if UnitExists("pet") then
        if UnitIsDead("pet") then return "dead" end
        return "alive"
    end
    local hasUI, isHunterPet = HasPetUI()
    if hasUI and isHunterPet then return "dead" end
    return "missing"
end

-- ============================================================
-- 宠物子系统（v11：召唤/复活/治疗调度 + 连续死亡抑制）
-- ============================================================
local v11 = { state = "", lastDeath = 0, deaths = 0, retryAt = 0, suppressUntil = 0 }
function v11.Update(state, inCombat)
    local now = GetTime()
    if state ~= v11.state or not inCombat then v11.offeredAt = nil end
    if state ~= v11.state then
        if state == "alive" then
            v11.retryAt = 0
        elseif state == "dead" and v11.state == "alive" then
            v11.deaths = now - v11.lastDeath <= 30 and v11.deaths + 1 or 1
            v11.lastDeath = now
            if inCombat and v11.deaths >= 2 then v11.suppressUntil = now + 30 end
        end
        v11.state = state
    end
    if not inCombat then v11.lastDeath, v11.deaths, v11.retryAt, v11.suppressUntil = 0, 0, 0, 0 end
    return now
end
function v11.Defer(delay)
    v11.offeredAt = nil
    v11.retryAt = GetTime() + (delay or 4)
end
function v11.Action(state, inCombat, moving, gcd)
    local now = v11.Update(state, inCombat)
    if state == "alive" or now < v11.retryAt
        or (inCombat and now < v11.suppressUntil) then return nil end
    local id
    if state == "missing" and (not inCombat or v07.SummonPetInCombat) then id = v08.CallPet end
    if state == "dead" and not moving and (not inCombat or v07.RevivePetInCombat) then id = v08.RevivePet end
    if not id or not Hunter.Learned(id) or not f0e(id, f07(id, gcd)) then
        v11.offeredAt = nil
        return nil
    end
    if inCombat then
        -- 宠物不在身边又收不到召唤/复活回执时，不能一直吞掉射击。
        v11.offeredAt = v11.offeredAt or (now + math.min(gcd, 1.5))
        if now - v11.offeredAt > 1.15 then v11.Defer(4); return nil end
    end
    return id
end

-- ============================================================
-- AOE 名称黑名单 / 射程（f31~f32；目标重取 f33~f38 已移除，插件不自动切目标）
-- 注：f24~f30 是「运行时动态拼宏 + 变体席位生成」，本插件用静态席位替代。
-- ============================================================
local function f31(text)
    text = tostring(text or "")
    text = text:gsub("，", ","):gsub("；", ","):gsub(";", ","):gsub("\r", ","):gsub("\n", ",")
    local result = {}
    for part in text:gmatch("[^,]+") do
        local value = strtrim(part):lower()
        if value ~= "" then result[#result + 1] = value end
    end
    return result
end

local CleaveCache = { raw = false, names = {} }
local function f32()
    local raw, cache = f01("disableAllCleaveNames"), CleaveCache
    if raw ~= cache.raw then cache.raw, cache.names = raw, f31(raw) end
    local names = cache.names
    if #names == 0 then return false end
    for _, unit in ipairs({ "target", "focus" }) do
        local name = UnitExists(unit) and UnitName(unit)
        name = name and name:lower() or ""
        for _, blocked in ipairs(names) do
            if name == blocked or name:find(blocked, 1, true) then return true end
        end
    end
    return false
end

-- 射程外追踪状态：仅供主循环 confirmedOutOfRange「确认超距→回退自动射击」防卡按钮用。
-- 插件不再自动切目标（原 f33 无目标抓敌 / f34~f38 卡目标重取已按用户要求移除，交给玩家手动切）。
local v19 = { targetGUID = "", outOfRangeSince = 0 }

-- ============================================================
-- 雄鹰射击计时/快照系统（v1c~v23 / f39~f4d）
-- 双鹰独立存活 18 秒；效果延迟自估计 + 抖动 + 延迟补偿；快照评分攻强×(1+暴击/100)
-- ============================================================
local v1c = 18.0  -- 每只雄鹰存活时长
local v1d = 6.0   -- seeding 时最早一只的回推间隔
local v1e = 0.5   -- 过期清理宽限
local v1f = 0.75  -- 成功事件去重/追赶窗口
local v20 = { hawks = {}, lastSuccessAt = 0, lastCooldownStart = 0 }
local v21 = { usedThisCombat = false }
local BMPlan = { firstDirectShotDone = false }
local v23 = {
    steadyDuration = 0, steadyRangedSpeed = 0, gcdDuration = 1.5,
    hawkEffectDelay = 0.30, hawkEffectJitter = 0.08,
    auraStacks = 0, auraRemaining = 0, auraInitialized = false,
}
local HasteState = { baselineRangedSpeed = 0, expectedUntil = 0, pendingSlot = 0, pendingAt = 0 }

local function f39()
    if type(UnitRangedDamage) ~= "function" then return 0 end
    return tonumber((UnitRangedDamage("player"))) or 0
end

local function f3a()
    local _, duration = GetSpellCooldown(v08.GCD)
    duration = tonumber(duration) or 0
    if duration >= 0.75 and duration <= 2.0 then v23.gcdDuration = duration end
    return math.max(0.75, math.min(2.0, v23.gcdDuration or 1.5))
end

local function f3b()
    local speed = f39()
    local duration = v23.steadyDuration
    if duration > 0 and speed > 0 and v23.steadyRangedSpeed > 0 then
        duration = duration * speed / v23.steadyRangedSpeed
    end
    if duration <= 0 then
        local castMS = tonumber((select(4, GetSpellInfo(v08.SteadyShot)))) or 0
        duration = castMS > 0 and castMS / 1000 or 2.0
    end
    return math.max(0.75, math.min(3.0, duration))
end

local function f3c()
    if type(UnitCastingInfo) ~= "function" then return end
    -- 2026-10-10 签名修正：魔改客户端 UnitCastingInfo 为零售布局（startTime第4位/endTime第5位，
    -- 同 Subtlety GetBossCastElapsed 证据链）；旧解构第5/6位把 endTime 当 startMS、isTradeSkill(nil)
    -- 当 endMS → duration 恒负 → steadyDuration 从未更新过（静默降级）
    local _, _, _, startMS, endMS = UnitCastingInfo("player")
    startMS = tonumber(startMS) or 0
    endMS = tonumber(endMS) or 0
    local duration = (endMS - startMS) / 1000
    if duration >= 0.75 and duration <= 3.0 then
        v23.steadyDuration = duration
        local speed = f39()
        if speed > 0 then v23.steadyRangedSpeed = speed end
    end
end

local function f3d()
    if type(GetNetStats) ~= "function" then return 0.10 end
    local _, _, homeMS, worldMS = GetNetStats()
    local latency = math.max(tonumber(homeMS) or 0, tonumber(worldMS) or 0) / 1000
    return math.max(0.05, math.min(0.35, latency))
end

local function f3e()
    return math.max(0.12, v23.hawkEffectDelay or 0.30)
        + math.max(0.05, v23.hawkEffectJitter or 0.08)
        + f3d() + 0.08
end

local function f3f(hawk)
    return hawk.effectiveAt or (hawk.castAt + (v23.hawkEffectDelay or 0.30))
end

local function f40(now, inferred)
    now = tonumber(now) or GetTime()
    if v20.lastSuccessAt > 0 and math.abs(now - v20.lastSuccessAt) < v1f then return false end
    local score, attackPower, crit = 0, 0, 0
    if not inferred then score, attackPower, crit = f16() end
    local hawks = v20.hawks
    hawks[#hawks + 1] = {
        castAt = now,
        effectiveAt = now + (v23.hawkEffectDelay or 0.30),
        confirmed = false,
        inferred = inferred and true or false,
        score = score, attackPower = attackPower, crit = crit,
    }
    table.sort(hawks, function(left, right) return left.castAt < right.castAt end)
    v20.lastSuccessAt = math.max(v20.lastSuccessAt or 0, now)
    while #hawks > 2 do table.remove(hawks, 1) end
    return true
end

local function f41(now)
    now = now or GetTime()
    local hawk = v20.hawks[#v20.hawks]
    if not hawk or not hawk.inferred or math.abs(now - hawk.castAt) >= v1f then return end
    hawk.score, hawk.attackPower, hawk.crit = f16()
    hawk.inferred = false
end

local function f42(now)
    now = now or GetTime()
    local hawks = v20.hawks
    for index = #hawks, 1, -1 do
        local hawk = hawks[index]
        if not hawk.confirmed and now - hawk.castAt >= 0 and now - hawk.castAt <= 3.0 then
            local observed = math.max(0.02, math.min(1.50, now - hawk.castAt))
            local oldDelay = v23.hawkEffectDelay or observed
            local delta = math.abs(observed - oldDelay)
            v23.hawkEffectDelay = oldDelay * 0.70 + observed * 0.30
            v23.hawkEffectJitter = (v23.hawkEffectJitter or delta) * 0.75 + delta * 0.25
            hawk.effectiveAt = now
            hawk.confirmed = true
            return true
        end
    end
    return false
end

local function f43(remaining, stacks, now)
    remaining = math.max(0, math.min(v1c, tonumber(remaining) or 0))
    stacks = tonumber(stacks) or 0
    if remaining <= 0 or #v20.hawks > 0 then return end
    local latestEffectiveAt = now - (v1c - remaining)
    local delay = v23.hawkEffectDelay or 0.30
    local knownLayers = stacks >= 2 and 2 or 1
    if knownLayers == 2 then
        f40(latestEffectiveAt - v1d - delay, true)
        local oldest = v20.hawks[#v20.hawks]
        if oldest then oldest.effectiveAt, oldest.confirmed = latestEffectiveAt - v1d, true end
    end
    f40(latestEffectiveAt - delay, true)
    local latest = v20.hawks[#v20.hawks]
    if latest then latest.effectiveAt, latest.confirmed = latestEffectiveAt, true end
end

local function f44()
    local remaining, stacks = f11("player", v08.HawkBuff)
    remaining = tonumber(remaining) or 0
    stacks = tonumber(stacks) or 0
    local now = GetTime()
    if stacks >= 2 then v23.seenDouble = true end
    if not v23.auraInitialized then
        v23.auraInitialized = true
        v23.auraStacks = stacks
        v23.auraRemaining = remaining
        f43(remaining, stacks, now)
        return
    end
    local increased = stacks > (v23.auraStacks or 0)
    local reset = remaining > (v23.auraRemaining or 0) + 0.40
    if increased or reset then
        if not f42(now) then
            local cooldownStart, cooldownDuration, cooldownEnabled = GetSpellCooldown(v08.HawkShot)
            cooldownStart = tonumber(cooldownStart) or 0
            cooldownDuration = tonumber(cooldownDuration) or 0
            local castAt = cooldownEnabled ~= 0 and cooldownDuration > 2.0 and cooldownStart > 0
                and cooldownStart or (now - (v23.hawkEffectDelay or 0.30))
            f40(castAt, true)
            f42(now)
        end
    end
    v23.auraStacks = stacks
    v23.auraRemaining = remaining
end

local function f45()
    if type(GetSpellCooldown) ~= "function" then return end
    local start, duration, enabled = GetSpellCooldown(v08.HawkShot)
    start = tonumber(start) or 0
    duration = tonumber(duration) or 0
    if enabled == 0 then return 999 end
    if start <= 0 or duration <= 2.0 then return end
    if v20.lastCooldownStart <= 0 or math.abs(start - v20.lastCooldownStart) >= 0.10 then
        v20.lastCooldownStart = start
        f40(start, true)
        f0b(v08.HawkShot)
    end
    return math.max(0, start + duration - GetTime())
end

local function f46(now)
    now = now or GetTime()
    local hawks = v20.hawks
    while hawks[1] and now - f3f(hawks[1]) >= v1c + v1e do
        table.remove(hawks, 1)
    end
end

local function f47(now)
    now = now or GetTime()
    local oldest = v20.hawks[1]
    if not oldest then return 0 end
    return math.max(0, f3f(oldest) + v1c - now)
end

local function f48(now)
    now = now or GetTime()
    local window = math.max(v1f, f3e() + 0.20)
    return v20.lastSuccessAt > 0 and now - v20.lastSuccessAt <= window
end

local function f49()
    -- 给下一次按键和客户端反馈留出余量，避免旧鹰在下一发落地前消失。
    return math.max(f3e() + 0.12 + math.min(0.4, math.max(0.25, v06)), (v07.HawkLead or 0) - f3a())
end

local function f4a()
    return math.max(0.30, math.min(0.65, v06 + 0.10))
end

-- f4b：雄鹰维护判定（主循环置顶用）——1 层立即补、最早一只到期硬续
local function f4b(hawkReady, gcdRemaining)
    if not hawkReady then return false end
    local now = GetTime()
    if #v20.hawks < 2 then return true end
    if v23.seenDouble and v23.auraStacks < 2 and not f48(now) then return true end
    gcdRemaining = math.max(0, tonumber(gcdRemaining) or 0)
    local reserve = f49()
    local oldestRemaining = f47(now)
    local oneMoreInstantBudget = gcdRemaining + f3a() + reserve
    if oldestRemaining > oneMoreInstantBudget then return false end
    if gcdRemaining > f4a() and oldestRemaining > gcdRemaining + reserve then return false end
    return true
end

-- f4c：稳固守卫——稳固读条段若雄鹰需续则改推雄鹰
local function f4c(hawkRawCD, hawkReady, gcdRemaining)
    if not hawkReady or #v20.hawks < 2 then return false end
    local now = GetTime()
    if v23.seenDouble and v23.auraStacks < 2 and not f48(now) then return true end
    hawkRawCD = math.max(0, tonumber(hawkRawCD) or 999)
    gcdRemaining = math.max(0, tonumber(gcdRemaining) or 0)
    local reserve = f49()
    local steadyDuration = math.max(f3b(), f3a())
    local earliestWithoutSteady = math.max(gcdRemaining, hawkRawCD) + reserve
    local earliestWithSteady = math.max(gcdRemaining + steadyDuration, hawkRawCD) + reserve
    local oldestRemaining = f47(now)
    if oldestRemaining <= earliestWithoutSteady then return true end
    if oldestRemaining > earliestWithSteady then return false end
    if gcdRemaining > f4a() then return false end
    return true
end

-- f4d：快照升级换鹰（SmartHawkSnapshot 默认开）
local function f4d(hawkReady)
    if not hawkReady or not v07.SmartHawkSnapshot or #v20.hawks < 2 then return false end
    local oldest = v20.hawks[1]
    if not oldest or oldest.inferred or oldest.score <= 0 then return false end
    -- 第三只替换最早一只。只比较该只的实测快照，急速动态生效，不参与评分。
    local currentScore, ap = f16()
    if ap < oldest.attackPower then return false end
    return currentScore * 100 >= oldest.score * (100 + v07.HawkUpgradePct)
end

-- ============================================================
-- 野性呼唤四模式（f4e~f52 + v24 CLEU 闩锁）
-- 时光服 53434 CD API 不可靠：同样靠 205 秒成功时间戳闩锁（v24.lastSuccessAt），与本服一致
-- ============================================================
local function f4e(spellID, fallback)
    if type(GetPetActionInfo) ~= "function" then return nil end
    local wanted = f05(spellID, fallback)
    for slot = 1, 10 do
        local name, isToken = LiuyueChrono.PetActionState(slot)
        if isToken and name and _G and _G[name] then name = _G[name] end
        if name == wanted or name == fallback then return slot end
    end
    return nil
end

-- 宠物换栏时，客户端可能暂时拒绝槽位或法术 ID。只把这次宠物冷却视为未知。
local function PetCooldown(...)
    local ok, start, duration, enabled = pcall(GetSpellCooldown, ...)
    if ok and type(start) == "number" and type(duration) == "number" then
        return start, duration, enabled
    end
end

local function f4f(spellID, fallback)
    if spellID == v08.WildCall and BMPlan.wildSlot and GetSpellCooldown then
        local start, duration, enabled = PetCooldown(BMPlan.wildSlot, PET_BOOK)
        if enabled == 0 then return 999 end
        if start and start > 0 and duration and duration > 1.5 then
            return math.max(0, start + duration - GetTime())
        end
    end
    local slot = f4e(spellID, fallback)
    if slot and type(GetPetActionCooldown) == "function" then
        local startTime, duration, enabled = GetPetActionCooldown(slot)
        if enabled == 0 then return 999 end
        startTime = tonumber(startTime) or 0
        duration = tonumber(duration) or 0
        if startTime == 0 or duration == 0 then return 0 end
        return math.max(0, startTime + duration - GetTime())
    end
    -- 未学野性呼唤的宠物也可能返回零冷却，不能反复插入野性呼唤+稳固。
    if not slot and not BMPlan.wildSlot and IsSpellKnown and not IsSpellKnown(spellID, true) then return 999 end
    local name = f05(spellID, fallback)
    local startTime, duration, enabled = GetSpellCooldown(name or spellID)
    if enabled == 0 then return 999 end
    startTime = tonumber(startTime) or 0
    duration = tonumber(duration) or 0
    if startTime == 0 or duration == 0 then return 0 end
    return math.max(0, startTime + duration - GetTime())
end

local v24 = { pending = false, deadline = 0, retryAfter = 0, lastSuccessAt = 0 }

local function f50()
    return f11("player", v08.WildCall) > 0 or f11("pet", v08.WildCall) > 0
end

local function f51()
    local now = GetTime()
    if f50() then
        if v24.lastSuccessAt <= 0 or now - v24.lastSuccessAt > 205 then v24.lastSuccessAt = now end
        return false
    end
    if v24.lastSuccessAt > 0 and now - v24.lastSuccessAt < 205 then return false end
    return f4f(v08.WildCall, "野性呼唤") <= v06
end

local function f52(gcd, multiReady, moving)
    if v07.WildCallMode ~= 2 or f23() ~= "alive" then
        v24.pending = false
        return nil
    end
    local now = GetTime()
    if f50() or f4f(v08.WildCall, "野性呼唤") > v06 then
        if f50() and (v24.lastSuccessAt <= 0 or now - v24.lastSuccessAt > 205) then
            v24.lastSuccessAt = now
        end
        v24.pending = false
        return nil
    end
    if now < v24.retryAfter then return nil end
    if not v24.pending then
        if not f51() then return nil end
        v24.pending = true
        v24.deadline = now + 2.25
    elseif now > v24.deadline then
        v24.pending = false
        v24.retryAfter = now + 1.0
        return nil
    end
    if multiReady then
        return v0a.WildCallMulti
    end
    if v07.AutoArcaneShot and BMPlan.Ready(v08.ArcaneShot, gcd, "target") then
        return v0a.WildCallArcane
    end
    if not moving and f0e(v08.SteadyShot, f07(v08.SteadyShot, gcd)) then
        return v0a.WildCallSteady
    end
    return v0a.WildCallAuto
end

-- ============================================================
-- 饰品分类系统（f54~f5f）：tooltip 识别急速/普通，自动识别可手动覆盖
-- ============================================================
local EquipmentCache = {}
local ItemTooltip
local v26 = { "急速", "攻击速度", "施法速度", "haste", "attack speed", "casting speed" }

local function f54(slot)
    if not CreateFrame then return "" end
    if not ItemTooltip then
        ItemTooltip = _G["LiuyueBMHunterItemTooltip"]
            -- parent 必须 nil（照 LyCdScanTip/LyAffSetTip 惯例）：私有 tooltip 含
            -- GameTooltipTemplate 自带的 money 子帧，挂 UIParent 会让该子帧战内沾到
            -- secret 污名时沿帧树传进 UIParent，牵连全局 UI（2026-10-24 污名审计）；
            -- 显示归属走 SetOwner，与 parent 无关
            or CreateFrame("GameTooltip", "LiuyueBMHunterItemTooltip", nil, "GameTooltipTemplate")
        ItemTooltip:SetOwner(UIParent, "ANCHOR_NONE")
    end
    ItemTooltip:ClearLines()
    local hasItem = ItemTooltip:SetInventoryItem("player", slot)
    if not hasItem then ItemTooltip:Hide() return "" end
    local useLines = {}
    for index = 2, ItemTooltip:NumLines() do
        for _, side in ipairs({ "Left", "Right" }) do
            local line = _G["LiuyueBMHunterItemTooltipText" .. side .. index]
            local text = line and line:GetText()
            local lowered = text and text:lower() or ""
            if lowered:find("使用：", 1, true) or lowered:find("使用:", 1, true) or lowered:find("use:", 1, true) then
                useLines[#useLines + 1] = lowered
            end
        end
    end
    ItemTooltip:Hide()
    return table.concat(useLines, " ")
end

local function f55(text)
    text = tostring(text or ""):lower()
    for _, word in ipairs(v26) do
        if text:find(word, 1, true) then return true end
    end
    return false
end

local function f56(slot)
    return slot == 13 and v07.Trinket13Type or v07.Trinket14Type
end

local function f57(slot)
    local link = GetInventoryItemLink and GetInventoryItemLink("player", slot)
    if not link then return nil end
    local cache = EquipmentCache[slot]
    local override = (slot == 13 or slot == 14) and f56(slot) or 1
    local cacheKey = link .. ":" .. tostring(override)
    if cache and cache.key == cacheKey and (not cache.retry or GetTime()<cache.retry) then return cache.kind end
    local kind
    if slot == 10 then
        kind = "haste"
    else
        if override == 4 then
            kind = nil
        else
            local itemID
            if type(GetInventoryItemID) == "function" then itemID = GetInventoryItemID("player", slot) end
            if not itemID then itemID = tonumber(link:match("item:(%-?%d+)")) end
            local spellName, spellID
            if (LiuyueChrono.Trinkets and LiuyueChrono.Trinkets.IsPassive and LiuyueChrono.Trinkets:IsPassive(itemID)) then
                EquipmentCache[slot] = { key = cacheKey }
                return nil
            end
            if itemID and type(GetItemSpell) == "function" then spellName, spellID = GetItemSpell(itemID) end
            local useText = f54(slot)
            if spellName or spellID or useText ~= "" then
                if override == 2 then kind = "normal"
                elseif override == 3 then kind = "haste"
                else kind = f55(useText) and "haste" or "normal" end
            end
        end
    end
    EquipmentCache[slot] = { key = cacheKey, kind = kind, retry = not kind and override~=4 and GetTime()+2 or nil }
    return kind
end

local function f58()
    EquipmentCache = {}
    HasteState.baselineRangedSpeed = 0
    HasteState.expectedUntil = 0
    HasteState.pendingSlot = 0
    HasteState.pendingAt = 0
end

local function f59(slot, wantedKind)
    if slot==10 and LiuyueChrono.IsGlovesEnabled and not LiuyueChrono:IsGlovesEnabled() then return false end
    if slot~=10 and LiuyueChrono.IsTrinketEnabled and not LiuyueChrono:IsTrinketEnabled(slot) then return false end
    local kind = f57(slot)
    if not kind then return false end
    if wantedKind == "haste" and kind ~= "haste" then return false end
    if wantedKind == "normal" and kind == "haste" then return false end
    local startTime, duration, enabled = GetInventoryItemCooldown("player", slot)
    if enabled == 0 then return false end
    startTime = tonumber(startTime) or 0
    duration = tonumber(duration) or 0
    return startTime == 0 or duration == 0 or startTime + duration - GetTime() <= v06
end

local function f5b()
    local slot = HasteState.pendingSlot or 0
    if slot <= 0 then return end
    local now = GetTime()
    local startTime, duration = GetInventoryItemCooldown("player", slot)
    startTime = tonumber(startTime) or 0
    duration = tonumber(duration) or 0
    local remaining = startTime > 0 and duration > 0 and startTime + duration - now or 0
    if remaining > v06 + 0.10 then
        HasteState.expectedUntil = math.max(HasteState.expectedUntil or 0, now + 12.0)
        HasteState.pendingSlot = 0
        HasteState.pendingAt = 0
    elseif now - (HasteState.pendingAt or 0) > 1.75 then
        HasteState.pendingSlot = 0
        HasteState.pendingAt = 0
    end
end

local function f5c()
    local speed = f39()
    if speed <= 0 then return 0 end
    local known = f22()
        or f11("player", v08.RapidFire) > 0
        or f11("player", 26297) > 0
        or (HasteState.expectedUntil or 0) > GetTime()
    if not known then
        if HasteState.baselineRangedSpeed <= 0 then
            HasteState.baselineRangedSpeed = speed
        else
            HasteState.baselineRangedSpeed = math.max(HasteState.baselineRangedSpeed, speed)
        end
    end
    return speed
end

local function f89()
    f5b()
    local remaining = 0
    for _, id in ipairs({ 2825, 32182, 80353, 90355 }) do
        remaining = math.max(remaining, tonumber((f11("player", id))) or 0)
    end
    remaining = math.max(remaining, tonumber((f11("player", v08.RapidFire))) or 0)
    remaining = math.max(remaining, tonumber((f11("player", 26297))) or 0)
    remaining = math.max(remaining, math.max(0, (HasteState.expectedUntil or 0) - GetTime()))
    return remaining
end

local function f5d()
    return f89() > 0
end

local v38 = 60
local function f8a(ttd, confident, holdRemaining)
    if not confident then return false end
    ttd = math.max(0, tonumber(ttd) or 0)
    holdRemaining = math.max(0, tonumber(holdRemaining) or 0)
    if ttd <= 1 or holdRemaining <= 0 then return false end
    local usesNow = 1 + math.floor(math.max(0, ttd - 1) / v38)
    local afterHold = ttd - holdRemaining
    local usesAfterHold = afterHold > 1 and (1 + math.floor(math.max(0, afterHold - 1) / v38)) or 0
    return usesNow > usesAfterHold
end

local function f5e(ttd, confident, minimum)
    return not confident or ttd >= minimum
end

local function f5f(kind)
    for _, slot in ipairs({ 13, 14 }) do
        if f59(slot, kind) then return slot end
    end
    return nil
end

local function f60(slot)
    if slot == 13 then return "slot13" end
    if slot == 14 then return "slot14" end
    if slot == 10 then return "slot10" end
    return nil
end

-- ============================================================
-- 爆发决策 f61（种族/饰品13/14/手套10/急速 错峰，带急速重叠与末轮强制）
-- 返回 sourceKey, hasteSlot；Rotation 把 sourceKey 映射到独立爆发席位
-- ============================================================
local function SnapshotSource(burstWorth)
    if not burstWorth then return end
    if v07.AutoTrinkets and LiuyueChrono:IsTrinketEnabled() then
        local slot = f5f("normal")
        if slot then return f60(slot) end
    end
end

local function f61(gcd, allowCooldowns, ttd, confident, snapshotOnly, finishing)
    f5b()
    if not allowCooldowns then return nil, 0 end
    local burstWorth = finishing or f5e(ttd, confident, v07.BurstItemsMinTTD)
    local gloveWorth = finishing or f5e(ttd, confident, 6)
    local source = SnapshotSource(burstWorth)
    if source or snapshotOnly then return source, 0 end
    local finalWindow = confident and ttd <= v07.HasteFinalWindow
    local hasteRemaining = f89()
    local hasteBlocked = hasteRemaining > 0 and not v07.AllowHasteOverlap and not finalWindow
    local gloveReady = v07.AutoEngineeringGlove and gloveWorth and f59(10, "haste")
    if gloveReady and (not hasteBlocked or f8a(ttd, confident, hasteRemaining)) then
        return "slot10", 10
    end
    if hasteBlocked then return nil, 0 end
    local rapidAllowed = not v07.RapidFireFirstOnly or not v21.usedThisCombat
    if v07.AutoRapidFire and rapidAllowed
        and (finishing or f5e(ttd, confident, v07.RapidFireMinTTD))
        and BMPlan.Ready(v08.RapidFire, gcd) and BMPlan.RapidWindow(finishing) then
        return "rapid", 0
    end
    -- 巨魔随爆发保留急速错峰，优先手套和急速射击。卡 CD 已由前面的独立窗口处理。
    if burstWorth and v07.AutoBossBurst and v07.AutoRacialBurst and select(2, UnitRace("player")) == "Troll" then
        local mode = Hunter.RacialMode()
        if mode and mode ~= "cd" and Hunter.RacialReady(SEAT.RacialBurst) then return "racial", 0 end
    end
    if burstWorth and v07.AutoTrinkets and LiuyueChrono:IsTrinketEnabled() then
        local slot = f5f("haste")
        if slot then return f60(slot), slot end
    end
    return nil, 0
end

-- f62：TTD 分级门控（不置信时不拦）
local function f62(ttd, confident, minimum)
    return not confident or ttd >= minimum
end

-- f63：Boss 爆发就绪（autoBossBurst + bossBurstDelay + firstBurstMode + firstBloodlustWait）
local function f63(inCombat, bossFight)
    if not v07.AutoBossBurst or not inCombat or not bossFight or v0f.startedAt <= 0 then
        return false
    end
    local elapsed = GetTime() - v0f.startedAt
    if elapsed < v07.BossBurstDelay then return false end
    if v0f.openerReleased then return true end
    if v07.FirstBurstMode == 1 or f22() or elapsed >= v07.FirstBloodlustWait then
        v0f.openerReleased = true
        return true
    end
    return false
end

-- ============================================================
-- 蝰蛇舞 5 态状态机（v27~v2d / f83~f88 / f64~f7d）
-- mode：normal / viper / dance / drain / returning；含蓝量流失率追踪与蝰蛇钉刺吸蓝
-- ============================================================
local v27 = 2.0
local v28 = 1.25
local v29 = 2.0
local v2a = 3.0
local v2b = 0.06
local v2c = 0.03
local v2d = {
    mode = "normal", reason = "", pendingDance = false, pendingDanceAt = 0,
    multiCastAt = 0, deadline = 0, targetGUID = "", hitEvent = "", flights = {},
    resolveAt = 0, castSpellID = 0, castDeadline = 0, castTargetGUID = "", guardUntil = 0,
}
local v36 = { lastPct = 0, lastAt = 0, drainRate = 0, samples = 0 }
local v37 = { pendingUntil = 0, lastTargetGUID = "", blockedGUID = "", blockedUntil = 0 }

local function f83(mana, now)
    v36.lastPct = tonumber(mana) or 0
    v36.lastAt = tonumber(now) or GetTime()
    v36.drainRate = 0
    v36.samples = 0
end

local function f84(mana, now, inCombat)
    mana = tonumber(mana) or 0
    now = tonumber(now) or GetTime()
    if not inCombat then f83(mana, now) return end
    if v36.lastAt <= 0 then v36.lastPct = mana; v36.lastAt = now return end
    local elapsed = now - v36.lastAt
    if elapsed < 0.75 then return end
    local raw = (v36.lastPct - mana) / elapsed
    if raw > 0.02 then
        if v36.samples <= 0 then v36.drainRate = raw
        else v36.drainRate = v36.drainRate * 0.65 + raw * 0.35 end
        v36.samples = math.min(8, v36.samples + 1)
    elseif raw < -0.05 then
        v36.drainRate = v36.drainRate * 0.55
    else
        v36.drainRate = v36.drainRate * 0.90
    end
    v36.lastPct = mana
    v36.lastAt = now
end

local function f85(mana)
    local rate = tonumber(v36.drainRate) or 0
    if v36.samples < 2 or rate < 0.03 then return 999, false end
    return math.max(0, (tonumber(mana) or 0) / rate), true
end

local function f86()
    if type(UnitPowerMax) ~= "function" or type(UnitPower) ~= "function" then return 0 end
    local playerMax = tonumber(UnitPowerMax("player", 0)) or 0
    local targetMax = tonumber(UnitPowerMax("target", 0)) or 0
    local targetCurrent = tonumber(UnitPower("target", 0)) or 0
    if playerMax <= 0 or targetMax <= 0 or targetCurrent <= 0 then return 0 end
    local drain = math.min(targetCurrent, targetMax * 0.04, playerMax * 0.08)
    return math.max(0, drain * 3 / playerMax * 100)
end

local function f87(now)
    now = tonumber(now) or GetTime()
    local guid = UnitGUID("target") or ""
    return guid ~= "" and v37.blockedGUID == guid and now < (v37.blockedUntil or 0)
end

local function f88(mana, targetTTD, ttdConfident, currentIsBoss, gcd, serpentRemaining, viperStingBusy, now)
    if not v07.AutoViperSting or not currentIsBoss or not f17("target") then return false end
    if v2d.mode ~= "normal" or mana <= v07.EmergencyMana or mana > v07.ViperStingMana then return false end
    if viperStingBusy or f87(now) then return false end
    if f19(v08.ViperSting, "target") == false then return false end
    if not BMPlan.Ready(v08.ViperSting, gcd, "target") then return false end
    if f86() < 8 then return false end
    if ttdConfident and targetTTD < v07.ViperStingMinTTD then return false end
    local oomETA, oomKnown = f85(mana)
    if ttdConfident and oomKnown and oomETA >= targetTTD - 1.5 then return false end
    if (not ttdConfident or not oomKnown) and mana > math.min(v07.ViperStingMana, v07.ViperDanceMana + 5) then
        return false
    end
    local urgent = mana <= v07.ViperDanceMana or (oomKnown and oomETA <= 18)
    if not urgent then
        if f22() or f11("player", v08.RapidFire) > 0 then return false end
        local preserve = math.max(6, v07.SerpentRefresh + 2)
        if serpentRemaining > preserve then return false end
    end
    return true
end

local v2e = { ["火焰射击"] = true }
for spellID in pairs(v09) do
    local name = Util.SpellName(spellID)
    if name then v2e[name] = true end
end

local function f64()
    for index = #v2d.flights, 1, -1 do table.remove(v2d.flights, index) end
    v2d.resolveAt = 0
end
local function f65()
    v2d.castSpellID, v2d.castDeadline, v2d.castTargetGUID = 0, 0, ""
end
local function f66()
    v2d.mode, v2d.reason = "normal", ""
    v2d.pendingDance, v2d.pendingDanceAt = false, 0
    v2d.multiCastAt, v2d.deadline = 0, 0
    v2d.targetGUID, v2d.hitEvent, v2d.guardUntil = "", "", 0
    f65(); f64()
end
local function f67()
    return v07.SmartAspect and v07.EmergencyMana > 0
end
local function f68(mana)
    return f67() and mana <= v07.EmergencyMana
end
local function f69()
    return f67() and v07.EmergencyMana or 0
end
local function f6a()
    return v07.SmartAspect and v07.ManualViperTarget > 0
end
local function f6b(reason, now)
    v2d.mode, v2d.reason = "viper", reason
    v2d.deadline, v2d.resolveAt = 0, 0
    v2d.guardUntil = math.max(v2d.guardUntil or 0, (now or GetTime()) + v2b)
end
local function f6c(now)
    if not f6a() then return end
    v2d.pendingDance, v2d.pendingDanceAt, v2d.multiCastAt = false, 0, 0
    v2d.targetGUID, v2d.hitEvent = UnitGUID("target") or "", "manual"
    f6b("manual", now)
end
local function f6d(spellID)
    return f06(spellID) <= v2c and f0d(spellID) and not f0c(spellID)
end
local function f6e(gcd, multiReady)
    return gcd <= v2c and multiReady
end
local function f6f()
    v2d.pendingDance, v2d.pendingDanceAt = true, GetTime()
end
local function f70(eventType)
    if v2d.mode ~= "dance" then return end
    local now = GetTime()
    if v2d.multiCastAt > 0 and now + 0.05 >= v2d.multiCastAt then
        v2d.hitEvent = eventType or "SPELL_DAMAGE"
    end
end
local function f71()
    if type(UnitCastingInfo) ~= "function" then return false end
    local name, _, _, _, _, _, _, _, spellID = UnitCastingInfo("player")
    spellID = tonumber(spellID)
    return (spellID and v09[spellID]) or (name and v2e[name]) or false
end
local function f72(now)
    if (v2d.castSpellID or 0) <= 0 then return false end
    if (now or GetTime()) >= (v2d.castDeadline or 0) then f65() return false end
    return true
end
local function f73(now)
    now = now or GetTime()
    for index = #v2d.flights, 1, -1 do
        if now >= (v2d.flights[index].deadline or 0) then table.remove(v2d.flights, index) end
    end
end
local function f74(now)
    f73(now)
    return #v2d.flights > 0
end
local function f75(now)
    now = now or GetTime()
    return f71() or f72(now) or f74(now)
        or now < (v2d.resolveAt or 0) or now < (v2d.guardUntil or 0)
end
local function f76(now)
    v2d.mode = "drain"
    v2d.deadline = math.max(v2d.deadline or 0, (now or GetTime()) + v29)
    v2d.resolveAt = 0
end
local function f77(spellID, now)
    if not v09[spellID] or f11("player", v08.Viper) <= 0 then return end
    if v2d.mode ~= "viper" and v2d.mode ~= "drain" and v2d.mode ~= "returning" then return end
    now = now or GetTime()
    v2d.castSpellID, v2d.castDeadline = spellID, now + v2a
    v2d.castTargetGUID = UnitGUID("target") or ""
    v2d.guardUntil = math.max(v2d.guardUntil or 0, now + 0.10)
    if v2d.mode == "returning" then f76(now) end
end
local function f78(spellID, now)
    now = now or GetTime()
    if v2d.castSpellID ~= spellID or now > (v2d.castDeadline or 0) then
        if v2d.castSpellID == spellID then f65() end
        return false, ""
    end
    local targetGUID = v2d.castTargetGUID or ""
    f65()
    v2d.guardUntil = math.max(v2d.guardUntil or 0, now + v2b)
    return true, targetGUID
end
local function f79(spellID)
    if (v2d.castSpellID or 0) <= 0 or (spellID and v2d.castSpellID ~= spellID) then return end
    f65()
    v2d.guardUntil = math.max(v2d.guardUntil or 0, GetTime() + v2b)
end
local function f7a(spellID, now, forced, targetOverride)
    if not v09[spellID] then return end
    local context = v2d.mode == "viper" or v2d.mode == "drain" or v2d.mode == "returning"
    if not context and not forced then return end
    if not forced and f11("player", v08.Viper) <= 0 then return end
    now = now or GetTime()
    local flights, latest = v2d.flights, v2d.flights[#v2d.flights]
    if latest and latest.spellID == spellID and now - latest.castAt < 0.20 then return end
    flights[#flights + 1] = { spellID = spellID, castAt = now,
        targetGUID = targetOverride or UnitGUID("target") or "", deadline = now + v29 }
    while #flights > 4 do table.remove(flights, 1) end
    if v2d.mode == "returning" then f76(now) end
    if v2d.mode == "drain" then v2d.deadline = math.max(v2d.deadline, now + v29) end
    v2d.guardUntil = math.max(v2d.guardUntil or 0, now + v2b)
end
local function f7b(spellID, destGUID)
    if not v09[spellID] then return end
    for index, flight in ipairs(v2d.flights) do
        if flight.spellID == spellID and (flight.targetGUID == "" or not destGUID or flight.targetGUID == destGUID) then
            table.remove(v2d.flights, index)
            local now = GetTime()
            v2d.resolveAt = now + v2b
            v2d.guardUntil = math.max(v2d.guardUntil or 0, now + v2b)
            return
        end
    end
end
local function f7c(destGUID)
    if not destGUID then return end
    for index = #v2d.flights, 1, -1 do
        if v2d.flights[index].targetGUID == destGUID then table.remove(v2d.flights, index) end
    end
end
local function f7d(spellID)
    if spellID == v08.MultiShot and v2d.pendingDance then
        v2d.pendingDance, v2d.pendingDanceAt = false, 0
    end
    f79(spellID)
end

-- ============================================================
-- 本服特有：撕咬自动动态开关 / 误导合法性 / 疯乱闩锁 / AOE 探针
-- ============================================================
local BMState = { isAOETiming = false }
local fengluanTime = 0

-- 缓存当前宠物的技能位置、法术 ID 和消耗，不缓存自动施法状态。
local bite = {}
local function PetSpellID(slot)
    if not GetSpellBookItemInfo then return end
    local ok, _, actionID, spellID = pcall(GetSpellBookItemInfo, slot, PET_BOOK)
    if not ok then return end
    -- 时光服第二项可能带动作标记。11 级撕咬 0xC100CCFA 对应 52474，6 级巨兽撕咬对应 55499。
    -- 优先取独立的法术 ID。只还原已知标记，其他异常值不得传给消耗或冷却接口。
    if type(spellID) == "number" and spellID > 0 and spellID < 0x1000000 and spellID % 1 == 0 then
        return spellID
    end
    if type(actionID) ~= "number" or actionID % 1 ~= 0 then return end
    if actionID >= 0xC1000000 and actionID < 0xC2000000 then actionID = actionID - 0xC1000000 end
    if actionID > 0 and actionID < 0x1000000 then return actionID end
end

local function FocusCost(id, fallback)
    if not id or not GetSpellPowerCost then return fallback end
    local ok, costs = pcall(GetSpellPowerCost, id)
    if ok and type(costs) == "table" then
        for _, info in ipairs(costs) do
            if type(info) == "table" and info.type == 2 and type(info.cost) == "number" and info.cost > 0 then
                return info.cost
            end
        end
    end
    return fallback
end

local function ReadPetBook(now)
    if not HasPetSpells or not GetSpellBookItemName or not GetSpellAutocast then return false end
    local guid = UnitGUID("pet")
    if not guid then return false end
    if guid ~= bite.guid then
        wipe(bite)
        bite.guid = guid
    end
    if not bite.nextScan or now >= bite.nextScan then
        bite.normal, bite.giant, bite.wild = nil, nil, nil
        bite.reserve, bite.giantID = nil, nil
        local count = HasPetSpells()
        for slot = 1, tonumber(count) or 0 do
            local name = GetSpellBookItemName(slot, PET_BOOK)
            if name == "撕咬" then bite.normal = slot end
            if name == "野性呼唤" then bite.wild = slot end
            if name == "巨兽撕咬" then bite.giant = slot end
        end
        bite.nextScan = now + (bite.normal and bite.giant and 5 or 1)
    end
    BMPlan.wildSlot = bite.wild
    return bite.normal and bite.giant
end

-- 纯宠物指令不占玩家 GCD，但会用掉一次按键。未生效时隔开重试，不能卡住猎人。
local function BiteCommand(action, now)
    if action == bite.last and now < bite.retryAt then
        if now < bite.offerUntil then return action end
        return
    end
    bite.last, bite.offerUntil, bite.retryAt = action, now + 0.20, now + 1
    return action
end

-- 只在必要时使用一次独立按键。没有回执也会及时恢复猎人输出。
do
    local offers = {}
    function BMPlan.Offer(id, now, retry, key, duration)
        local o = offers[id]
        if not o then o = {}; offers[id] = o end
        if o.key ~= key or not o.next or now >= o.next then
            o.key, o.untilAt, o.next = key, now + (duration or 0.2), now + retry
        end
        if now < o.untilAt then return id end
    end

    local excluded = {["碎石"]=true, ["萨隆邪铁蒸汽"]=true, ["重压触须"]=true, ["灵魂戒卫"]=true}
    function BMPlan.PetTargetOK(engagedGUID)
        if not f17("target") or (not UnitAffectingCombat("target") and not engagedGUID) or excluded[UnitName("target")]
            or Hunter.CleaveBlocked("target") or Hunter.InRange("稳固射击","target") == false then return false end
        local policy = LiuyueChrono.TargetPolicy
        if policy and policy.HunterPetAllowed then return policy:HunterPetAllowed("target", engagedGUID) end
        return CS:GetDebuff("target", 118, "HARMFUL") == 0
    end
    function BMPlan.PetAction(now, combat, mode)
        local guid = UnitGUID("pet")
        if BMPlan.wildSlot and v07.WildCallMode ~= 4 then
            local can, enabled = GetSpellAutocast(bite.wild, PET_BOOK)
            local allow = v07.WildCallMode == 1 and v07.AutoBossBurst and combat
                and LiuyueChrono.RotationSkills.Allowed("beast_mastery", v08.WildCall)
                and mode ~= "passive" and mode ~= "follow" and BMPlan.PetTargetOK()
                and Hunter.BurstAllowed(LiuyueChrono.APL:IsTargetBossUnit(), false)
                and not BMPlan.ControlWindow(BMPlan.Scene())
            if f18(can) and (f18(enabled) == true) ~= (allow == true) then
                local seat = BMPlan.Offer(allow and SEAT.WildOn or SEAT.WildOff, now, 1.4, guid)
                if seat then return seat end
            end
        end
        if not combat then
            if f03("bmPetFood", false) and IsInRaid and IsInRaid() and IsInInstance and select(2,IsInInstance()) == "raid"
                and not (LiuyueChrono.Prepull and LiuyueChrono.Prepull:Active())
                and GetItemCount and GetItemCount(43005) > 0 and IsItemInRange and f18(IsItemInRange(43005, "pet"))
                and f11("pet",43771) == 0 and GetItemCooldown then
                local start, duration, usable = GetItemCooldown(43005)
                if usable ~= 0 and start and duration and start + duration <= now then
                    return BMPlan.Offer(SEAT.PetFood, now, 5, guid)
                end
            end
            return
        end
        if not GetPetActionInfo or not f03("bmPetAssist", true)
            or mode == "passive" or mode == "follow" then return end
        local same = UnitIsUnit("pettarget","target") and f17("pettarget")
        if same and Hunter.PetAttacking() ~= false then
            offers[SEAT.PetAttack] = nil
            return
        end
        if not BMPlan.PetTargetOK() then return end
        local react = LiuyueChrono.BossReact
        if react and react.InWindow and react:InWindow() then return end
        return BMPlan.Offer(SEAT.PetAttack, now, 1.25, UnitGUID("target"))
    end
    function BMPlan.ResetOffers()
        wipe(offers)
        BMPlan.wildSlot, BMPlan.dangerAt = nil, nil
    end
end

local function ManageBites(now, channel, hasBites)
    bite.active = false
    if not hasBites or LiuyueChrono:GetSpecConfig("autoBite") == false then return end
    local attacking = f17("pettarget")
    if not attacking and (UnitExists("pettarget") or not f17("target")) then return end
    local canNormal, normal = GetSpellAutocast(bite.normal, PET_BOOK)
    local canGiant, giant = GetSpellAutocast(bite.giant, PET_BOOK)
    if not f18(canNormal) or not f18(canGiant) then return end
    -- 野性呼唤也会扫描技能书。仅在战斗中确实管理双撕咬时读取消耗。
    if not bite.reserve then
        bite.normalID = PetSpellID(bite.normal)
        bite.giantID = PetSpellID(bite.giant)
        bite.reserve = FocusCost(bite.normalID, 25) + FocusCost(bite.giantID, 20)
    end
    normal, giant = f18(normal), f18(giant)
    if (bite.last == SEAT.BiteClose and not normal and giant) or (bite.last == SEAT.BiteOpen and normal) then
        bite.last = nil
    end
    bite.active = normal
    local start, duration, enabled = PetCooldown(bite.giant, PET_BOOK)
    -- 有些客户端只按宠物技能实际等级的法术 ID 返回独立冷却。
    if (not start or start == 0 or not duration or duration <= 1.5) and type(bite.giantID) == "number" then
        start, duration, enabled = PetCooldown(bite.giantID)
    end
    -- 冷却和光环都取整到毫秒，避免相减后的浮点误差让普通撕咬越过保护边界。
    local cdMS = enabled ~= 0 and start and start > 0 and duration
        and math.floor((start + duration - now) * 1000 + 0.5) or 0
    local focus = UnitPower and UnitPower("pet", 2) or 0
    -- 留一轮宠物公共冷却和按键余量。新开普通撕咬时多留 5 集中值，避免临界点反复切换。
    -- 满层且本轮实打了三次普通撕咬，才允许把已开启的撕咬多保留一个宠物 GCD。
    -- 缺回执、换宠、叠层期仍用 1.8 秒保护，巨兽撕咬即将就绪时不重新开撕咬。
    local extra = normal and bite.count == 3 and bite.giantAt and now - bite.giantAt < 7
        and cdMS > 400 and cdMS <= 1800 and focus >= bite.reserve + 5
    local safe = attacking and not channel and giant and (cdMS > 1800 or extra)
        and focus >= bite.reserve + (normal and 0 or 5)
    if safe then
        local left, stacks = f11("pet", GIANT_STRENGTH)
        if extra then
            safe = stacks >= 3 and left < 999 and left * 1000 > cdMS + 2500
        else
            safe = stacks > 0 and math.floor(left * 1000 + 0.5) > cdMS + 500
        end
    end
    if not giant or (normal and not safe) then return SEAT.BiteClose end
    if not normal and safe then return SEAT.BiteOpen end
end

-- 爆发源 sourceKey → 独立爆发席位（框架适配：不运行时拼宏）
local function BurstSeat(sourceKey)
    if sourceKey == "racial" then return SEAT.RacialBurst end
    if sourceKey == "slot13" then return SEAT.Trinket13 end
    if sourceKey == "slot14" then return SEAT.Trinket14 end
    if sourceKey == "slot10" then return SEAT.Glove10 end
    if sourceKey == "rapid" then return v08.RapidFire end
    return nil
end

-- ============================================================
-- 守护/蝰蛇舞 5 态状态机（从 Rotation 抽出，规避 60 upvalue 上限）
-- 返回：earlyAction（需短路的席位）, aspectWrapMode（守护包裹态）
-- ============================================================
local function AspectStateMachine(now, inCombat, mana, dragonhawkRemaining, viperRemaining, deferAspect)
    if not inCombat then
        v21.usedThisCombat = false
        BMPlan.firstDirectShotDone = false
        if v2d.mode == "dance" then v2d.mode = "returning" end
    end
    f84(mana, now, inCombat)
    local aspectWrapMode
    if v2d.pendingDance and now - v2d.pendingDanceAt > v28 then
        v2d.pendingDance, v2d.pendingDanceAt = false, 0
        if viperRemaining > 0 and not f68(mana) then v2d.mode = "returning" end
    end
    local aspectAutomationActive = v07.SmartAspect or v07.AutoViperDance
        or v2d.mode ~= "normal" or v2d.pendingDance
    if not aspectAutomationActive then
        f66()
    else
        if v2d.mode == "dance" then
            if v2d.hitEvent ~= "" or now >= v2d.deadline then
                if f68(mana) and viperRemaining > 0 then f6b("emergency", now)
                else v2d.mode, v2d.reason = "returning", "dance" end
            elseif viperRemaining <= 0 and f6d(v08.Viper) then
                return v08.Viper
            else
                return v08.AutoShot
            end
        end
        if v2d.mode == "viper" then
            local reason = v2d.reason
            if (reason == "manual" and not f6a()) or (reason == "emergency" and not f67()) then
                v2d.mode = "returning"
            elseif viperRemaining <= 0 then
                if now < (v2d.guardUntil or 0) then return v08.AutoShot end
                if reason == "manual" then f66()
                elseif not f68(mana) then v2d.mode = "returning"
                elseif f6d(v08.Viper) then aspectWrapMode = "viper"
                else return v08.AutoShot end
            else
                local target = reason == "manual" and v07.ManualViperTarget or v07.EmergencyExitMana
                if mana >= target then
                    if f75(now) then f76(now) else v2d.mode = "returning" end
                end
            end
        end
        if v2d.mode == "drain" then
            local reason = v2d.reason
            if (reason == "manual" and not f6a()) or (reason == "emergency" and not f67()) or viperRemaining <= 0 then
                f66()
            elseif (reason == "manual" and mana < v07.ManualViperTarget) or (reason == "emergency" and f68(mana)) then
                v2d.mode = "viper"
            elseif now >= v2d.deadline then
                v2d.mode = "returning"
            elseif f75(now) then
                return v08.AutoShot
            else
                v2d.mode = "returning"
            end
        end
        if v2d.mode == "normal" and v07.SmartAspect and not deferAspect then
            if f68(mana) then
                f6b("emergency", now)
                if viperRemaining <= 0 then
                    if f6d(v08.Viper) then aspectWrapMode = "viper" else return v08.AutoShot end
                end
            elseif viperRemaining > 0 then f6c(now)
            elseif dragonhawkRemaining <= 0 then v2d.mode, v2d.reason = "returning", "normal" end
        end
        if v2d.mode == "returning" then
            if viperRemaining > 0 and f75(now) then
                f76(now)
                return v08.AutoShot
            elseif dragonhawkRemaining > 0 then
                f66()
            elseif f6d(v08.Dragonhawk) then
                aspectWrapMode = "dragonhawk"
            else
                return v08.AutoShot
            end
        end
    end
    return nil, aspectWrapMode
end

-- 首轮只看玩家远程攻强。用实战触发值代替装备白名单，换目标不重开等待。
function BMPlan.Reset()
    BMPlan.firstDirectShotDone = false
    BMPlan.rapidWait = nil
    BMPlan.petHitGUID, BMPlan.petSource, BMPlan.petHitAt = nil, nil, nil
    BMPlan.commandAt, BMPlan.commandReason, BMPlan.commandLogAt = nil, nil, nil
    BMPlan.stoneAt, BMPlan.stoneHold = nil, nil
    BMPlan.trapCastAt, BMPlan.trapHitGUID = nil, nil
    BMPlan.baitCastAt = nil
    BMPlan.killPeriod, BMPlan.killAt, BMPlan.killTarget, BMPlan.flight = nil, nil, nil, nil
    BMPlan.porcupineUsed, BMPlan.pullAt, BMPlan.pullAP, BMPlan.sampleAt = false, nil, nil, nil
    BMPlan.nextPartScan, BMPlan.misdirMiss = nil, nil
    BMPlan.volleyAt, BMPlan.stingAt, BMPlan.stingGUID = nil, nil, nil
    v0e[v08.Misdirection], v0e[v08.HawkShot] = nil, nil
    v0e[v08.Porcupine], v0e[v08.ExplosiveTrapLauncher], v0e[v08.KillShot] = nil, nil, nil
end

function BMPlan.Begin(now)
    if BMPlan.pullAt then return end
    BMPlan.pullAt = now
    if not BMPlan.pullAP then BMPlan.pullAP = select(2, f16()) end
end

function BMPlan.NoHawk()
    return #v20.hawks == 0
end

-- 发射成功和命中王子是两个事件。落地前不重复推荐，落空也不绕过实际冷却。
function BMPlan.TrapReady(now, gcd, ttd, confident)
    local id = v08.ExplosiveTrapLauncher
    if BMPlan.trapCastAt and now - BMPlan.trapCastAt < 3 then return false end
    local window = math.min(0.4, math.max(0, v06))
    if groundLock(gcd) > window then return false end
    return OfferWindow(id, not f0c(id) and f62(ttd, confident, v07.TrapMinTTD)
        and Hunter.TrapReady("beast_mastery", 0, window))
end

function BMPlan.Known(id, name)
    return Hunter.Learned(id, name) and LiuyueChrono.RotationSkills.Allowed("beast_mastery", id)
end

-- 保持宏席位不变，用实际学到的等级查冷却和可用性。不可用时继续选下一项。
function BMPlan.Ready(id, gcd, unit)
    local name = Util.SpellName(id)
    local rank = Hunter.Learned(id, name)
    return rank and not f0c(id) and not f0c(rank) and f07(rank, gcd) <= v06
        and LiuyueChrono.RotationSkills.Allowed("beast_mastery", id)
        and Hunter.Usable(rank, name, unit)
end

-- 冷却与接敌独立检查。没有按钮回执时短暂重试，成功后等真实冷却刷新。
function BMPlan.Command(now, guid)
    local id = v08.KillCommand
    if BMPlan.commandAt and now - BMPlan.commandAt < 1 then return end
    if guid == "" or not f17("pettarget") or (not UnitIsUnit("target","pettarget")
        and UnitGUID("pettarget") ~= guid) then
        return nil, "宠物未与玩家同目标"
    end
    local engaged
    if not UnitAffectingCombat("target") then
        local recent = BMPlan.petHitAt and now - BMPlan.petHitAt <= 2.5
            and BMPlan.petSource == UnitGUID("pet") and BMPlan.petHitGUID == guid
        local enemies = LiuyueChrono.V2 and LiuyueChrono.V2.Enemies
        local dummy = enemies and enemies.IsTrainingDummy and enemies:IsTrainingDummy("target")
        if recent or (dummy and UnitAffectingCombat("pet") and Hunter.PetAttacking() == true) then
            engaged = guid
        else
            return nil, "目标未进战且无宠物攻击记录"
        end
    end
    if not BMPlan.PetTargetOK(engaged) then return nil, "目标保护或射程限制" end
    local rank = Hunter.Learned(id, "杀戮命令")
    if not rank then return nil, "未识别已学技能" end
    if not LiuyueChrono.RotationSkills.Allowed("beast_mastery", id) then return nil, "技能已关闭或暂不可用" end
    if f06(rank) > v06 then return end
    if f0c(id) or not Hunter.Usable(rank, "杀戮命令") then return nil, "技能不可用" end
    local history = LiuyueChrono.ActionHistory
    local presses = history and history.presses
    local last = presses and presses[presses.head]
    if last and last.recommend == id and last.guid == guid and now - last.time < 0.7 then return end
    return BMPlan.Offer(id, now, 0.9, guid, 0.32)
end

function BMPlan.CommandLog(now, reason)
    if not reason or not LiuyueChrono.IsDebugLogEnabled or not LiuyueChrono:IsDebugLogEnabled() then return end
    if BMPlan.commandReason == reason or (BMPlan.commandLogAt and now - BMPlan.commandLogAt < 3) then return end
    BMPlan.commandReason, BMPlan.commandLogAt = reason, now
    LiuyueChrono:DebugLog("BM", "杀戮命令暂缓 %s", reason)
end

-- 非急速种族技跟首轮豪猪快照。巨魔随爆发时由 f61 处理错峰。
function BMPlan.Racial(now, allowed, finishing, verifiedBoss, ttd, confident)
    if not v07.AutoBossBurst or not v07.AutoRacialBurst then return end
    local mode = Hunter.RacialMode()
    if not mode or (mode ~= "cd" and select(2, UnitRace("player")) == "Troll") then return end
    if mode == "cd" then
        if not Hunter.BurstAllowed(verifiedBoss, false, confident and ttd, 2) then return end
    elseif not allowed or (not finishing and not f62(ttd, confident, v07.BurstItemsMinTTD)) then
        return
    end
    local id = Hunter.RacialReady(SEAT.RacialBurst)
    if not id then return end
    if id ~= 20594 then return BMPlan.Offer(SEAT.RacialBurst, now, 1.5, nil, 0.4) end
    if BMPlan.stoneAt and now - BMPlan.stoneAt < 1 then return end
    if mode == "burst" and BMPlan.stoneAt and not finishing and f11("player",34471) <= 0
        and not (v07.AutoBestialWrath and BMPlan.Ready(v08.BestialWrath,0)) then return end
    -- 首次随首波爆发。后续手套只差一两次按键时短等，绝不为此丢掉末轮或延后豪猪。
    if BMPlan.stoneAt and mode == "smart" and not finishing and v07.AutoEngineeringGlove
        and (not LiuyueChrono.IsGlovesEnabled or LiuyueChrono:IsGlovesEnabled())
        and (v07.AllowHasteOverlap or not f5d()) and f57(10) and GetInventoryItemCooldown then
        local start, duration, enabled = GetInventoryItemCooldown("player", 10)
        local left = (start or 0) + (duration or 0) - now
        if enabled ~= 0 and duration and duration > 2 and left > 0.05 and left <= 1.5
            and not f8a(ttd, confident, left) then
            BMPlan.stoneHold = BMPlan.stoneHold or now + left
            if now < BMPlan.stoneHold then return end
        end
    end
    return BMPlan.Offer(SEAT.RacialBurst, now, 1.5, nil, 0.4)
end

-- 不干预低蓝应急和手动回蓝。普通多重只在有余蓝时避开爆发期的蝰蛇舞。
function BMPlan.CanDance(mana)
    if mana <= v07.EmergencyExitMana then return true end
    return f11("player", v08.RapidFire) <= 0 and f11("player",34471) <= 0
        and f11("player",65116) <= 0 and not f22()
end

function BMPlan.RapidWindow(finishing)
    if finishing or not v07.SmartAspect or f11("player", v08.Viper) <= 0 then
        BMPlan.rapidWait = nil
        return true
    end
    local now = GetTime()
    BMPlan.rapidWait = BMPlan.rapidWait or now + 2.5
    return now >= BMPlan.rapidWait
end

function BMPlan.BaitCooldown(gcd)
    -- 时光服的自定义技能以客户端冷却为准。没有有效冷却记录才用兼容接口。
    local rank=Hunter.Learned(v08.Porcupine,"豪猪诱饵")
    BMPlan.baitRank=rank
    if not rank then return 999 end
    local start, duration, enabled = GetSpellCooldown(rank)
    if enabled == 0 then return 999 end
    if start and start > 0 and duration and duration > 2 then
        if start + duration > GetTime() then BMPlan.porcupineUsed = true end
        return math.max(0, start + duration - GetTime() - gcd)
    end
    -- 成功事件到客户端刷新冷却之间，不重复放置。失败事件不会启动此保护。
    if BMPlan.baitCastAt and GetTime() - BMPlan.baitCastAt < 1 then return 25 end
    return f07(rank, gcd)
end

function BMPlan.Porcupine(now, gcd, bossFight, ttd, confident, blocked, allowCooldowns)
    if blocked or not v07.AutoPorcupine or not BMPlan.Known(v08.Porcupine, "豪猪诱饵") then return false end
    local cd = BMPlan.BaitCooldown(gcd)
    local offer = f08(v08.Porcupine)
    -- 实际冷却也能确认首发，避免丢施法事件、切目标或重载后再次等攻强。
    if cd > v06 then
        offer.offeredAt = 0
        if cd > 2 and cd <= 25.5 then
            BMPlan.porcupineUsed = true
            offer.failures, offer.retryAfter = nil, 0
        end
        if cd > 1 then offer.reserveUntil = nil; return false end
    end
    local minimum = bossFight and BMPlan.porcupineUsed and v07.PorcupineBossRecastTTD or v07.PorcupineMinTTD
    if not f62(ttd, confident, minimum + gcd + cd) then return false end
    if cd > v06 then
        -- 最后 1 秒不再开新读条或占用 GCD。冷却读数卡住时仍要放行正常循环。
        if BMPlan.porcupineUsed and Hunter.GroundUsable(BMPlan.baitRank,"豪猪诱饵")
            and not f0c(v08.Porcupine) and Hunter.CleaveSafe() then
            offer.reserveUntil = offer.reserveUntil or now + gcd + cd + 0.15
            if now < offer.reserveUntil then return Hunter.Wait end
        end
        return false
    end
    offer.reserveUntil = nil
    if bossFight and not BMPlan.porcupineUsed and BMPlan.pullAP and BMPlan.pullAP > 0 then
        local elapsed = now - BMPlan.pullAt + gcd
        -- 等待若会挤掉尾段的一次有效豪猪，直接出手。
        local spare = ttd - v07.PorcupineMinTTD
        local short = confident and (ttd < 12 or (spare >= 25 and spare % 25 < 6 - elapsed))
        if not short and elapsed < 6 then
            local _, ap = f16()
            -- 给直射和第一轮饰品留空间，明显大触发可提早出手。等待期间继续其他输出。
            if ap > 0 and (ap < BMPlan.pullAP * 1.08
                or (elapsed < 4 and ap < BMPlan.pullAP * 1.15)) then return false end
            -- 开关、嗜血等待和场景策略允许时，让已经就绪的非急速爆发先落地。
            -- 只在首轮窗口内让位，避免饰品状态异常时卡住后续豪猪。
            if allowCooldowns and Hunter.CleaveSafe() then
                local source = SnapshotSource(f5e(ttd, confident, v07.BurstItemsMinTTD))
                if source then return BurstSeat(source) end
            end
        end
    end
    if Hunter.CleaveSafe() then
        if OfferWindow(v08.Porcupine, not f0c(v08.Porcupine) and not f0c(BMPlan.baitRank)
            and Hunter.GroundUsable(BMPlan.baitRank,"豪猪诱饵")) then return v08.Porcupine end
        -- 短重试期间仍允许紧急续鹰，其余填充等下一次落点。
        if offer.failures == 1 and offer.retryAfter > now then return Hunter.Wait, true end
    end
end

BMPlan.Scene = Hunter.Scene
BMPlan.ControlWindow = Hunter.ControlWindow

function BMPlan.SnapshotWindow(now)
    if not v07.AutoBossBurst or not v07.P7Snapshot or v07.FirstBurstMode ~= 2
        or v0f.startedAt <= 0 or now - v0f.startedAt < v07.BossBurstDelay
        or not BMPlan.pullAP or BMPlan.pullAP <= 0 then return false end
    local _, ap = f16()
    return ap >= BMPlan.pullAP * 1.08
end

-- 地面技能、读条保护和稳固让位。
do
    BMPlan.GroundOK = Hunter.GroundOK

    function BMPlan.GroundSeat(id)
        if id == v08.Porcupine and v07.BaitMode == "manual" then return SEAT.ManualBait end
        if id == v08.ExplosiveTrapLauncher and v07.TrapMode == "manual" then return SEAT.ManualTrap end
        if id == Hunter.Volley and v07.VolleyMode == "manual" then return SEAT.ManualVolley end
        return id
    end

    local function due(now, gcd, cast, ttd, confident, id, cap, threshold)
        local cd
        if id == v08.ExplosiveTrapLauncher then
            local ready
            ready, cd = Hunter.TrapReady("beast_mastery", gcd, cap)
            if not ready or (BMPlan.trapCastAt and now - BMPlan.trapCastAt < 3) then return false end
        else
            local rank = Hunter.Learned(id, Util.SpellName(id))
            if not rank or not LiuyueChrono.RotationSkills.Allowed("beast_mastery", id) then return false end
            cd = id == v08.Porcupine and BMPlan.BaitCooldown(gcd) or f07(rank, gcd)
            if cd <= v06 or (id == v08.Porcupine and cd <= 1) or cd > cap
                or not Hunter.Usable(rank, Util.SpellName(id), "target") then return false end
            if id ~= v08.KillShot and not Hunter.CleaveSafe() then return false end
        end
        if cd <= v06 or cd > cast - v06 * 0.5 or f0c(id)
            or not f62(ttd, confident, threshold + gcd + cd) then return false end
        local o = f08(id)
        if o.retryAfter > now then return false end
        if not o.holdAt or now - o.holdAt > 3 then
            o.holdAt, o.holdUntil = now, now + gcd + cd + 0.12
        end
        return now < o.holdUntil
    end

    -- 王子斩杀只在多用一个公共冷却将挤掉最后一发时抢先。用实测冷却兼容雕文。
    function BMPlan.PrinceExecute(now, gcd, ttd)
        local id = v08.KillShot
        local rank = Hunter.Learned(id, Util.SpellName(id))
        if not rank or not LiuyueChrono.RotationSkills.Allowed("beast_mastery", id) then return end
        local _, duration = GetSpellCooldown(rank)
        if duration and duration >= 5 and duration <= 20 then BMPlan.killPeriod = duration end
        local cd = f07(rank, gcd)
        if cd > math.max(v06, 0.5) then return end
        local period = BMPlan.killPeriod or 15
        local budget = ttd - gcd - cd - (BMPlan.flight or 0.9)
        if budget < period or budget % period >= f3a() then return end
        if BMPlan.Ready(id, gcd, "target") then return id end
        if due(now, gcd, f3a(), ttd, true, id, 0.5, 0) then return Hunter.Wait end
    end

    -- 高优先级瞬发仍可用，只阻止会挤掉下一次斩杀、陷阱、豪猪的稳固读条。
    function BMPlan.HoldSteady(now, gcd, hp, ttd, confident, baitOK, trapOK, danger)
        local cast = math.max(f3b(), v23.gcdDuration or 1.5)
        if danger <= gcd + cast + 0.4 then return true end
        if not v07.SmartWait then return false end
        return (hp <= 20 and due(now, gcd, cast, ttd, confident, v08.KillShot, 0.5, 0))
            or (trapOK and v07.AutoTrap and due(now, gcd, cast, ttd, confident, v08.ExplosiveTrapLauncher, 1, v07.TrapMinTTD))
            or (baitOK and v07.AutoPorcupine and BMPlan.porcupineUsed and due(now, gcd, cast, ttd, confident, v08.Porcupine, 1.3, v07.PorcupineBossRecastTTD))
    end

    -- 误导不切焦点。团员位置固定成宏，按当前队伍和射程选一个已登记的单位。
    local slots = {}
    BMPlan.groupActions = {}
    for i = 1, 44 do
        local u = i <= 40 and "raid"..i or "party"..(i-40)
        slots[i] = u
        BMPlan.groupActions[i] = {-9100-i, "macro", "/cast [@"..u..",help,nodead] 误导"}
    end
    local function friendly(u)
        return UnitExists(u) and UnitIsFriend("player", u) and not UnitIsUnit("player",u)
            and not UnitIsDead(u) and (not UnitIsConnected or UnitIsConnected(u))
            and Hunter.InRange("误导",u) == true
    end
    local function tank(u)
        return (UnitGroupRolesAssigned and UnitGroupRolesAssigned(u)=="TANK")
            or (GetPartyAssignment and GetPartyAssignment("MAINTANK",u))
    end
    local baseMisdirect=Hunter.MisdirectionAction
    function BMPlan.Misdirect(gcd,window)
        local mode = f01("hunterMisdirectionTarget")
        if mode ~= "tank" and mode ~= "named" then return baseMisdirect(gcd,window or v06) end
        if not Hunter.Ready(v08.Misdirection, gcd, window or v06, nil, "误导")
            or CS:GetBuff("player", v08.Misdirection, "HELPFUL") ~= 0 then return end
        local raid = IsInRaid and IsInRaid()
        local name = mode == "named" and strtrim(f01("bmMisdirName") or "") or ""
        if mode == "named" and name == "" then return end
        -- 仅缓存查找失败。成功时每次选用都重新确认队员、职责及射程。
        local miss, now = BMPlan.misdirMiss, GetTime()
        if miss and miss.mode == mode and miss.name == name and miss.raid == raid and now < miss.untilAt then return end
        local chosen
        for i = raid and 1 or 41, raid and 40 or 44 do
            local u = slots[i]
            if UnitExists(u) then
                if mode == "named" then
                    local n, realm = UnitName(u)
                    if (not realm or realm == "") and GetNormalizedRealmName then realm = GetNormalizedRealmName() end
                    if n == name or (n and realm and n.."-"..realm == name) then
                        if chosen then chosen = nil; break end
                        chosen = i
                    end
                elseif tank(u) and friendly(u) then
                    if UnitIsUnit(u, "targettarget") then return -9100-i end
                    chosen = chosen or i
                end
            end
        end
        if chosen and friendly(slots[chosen]) then return -9100-chosen end
        miss = miss or {}
        miss.mode, miss.name, miss.raid, miss.untilAt = mode, name, raid, now + 0.2
        BMPlan.misdirMiss = miss
    end
    Hunter.MisdirectionAction=BMPlan.Misdirect
end

BMPlan.Count = Hunter.Count

function BMPlan.ChannelMaintenance(scene, now, count, gcd, moving, aoMode, pack, serpentDue, hawkReady)
    -- 邪蹄、莫罗斯长时间密集波次。只在两次引导之间维护首领，不切目标、不打断引导。
    if (scene == 657 or scene == 653) and count and count >= Hunter.VolleyLimit()
        and BMPlan.volleyAt and now - BMPlan.volleyAt < 10
        and UnitName("target") == Hunter.SceneBoss[scene] then
        if serpentDue then return v08.SerpentSting end
        if hawkReady and #v20.hawks == 2 and f47(now) <= gcd + 6 + f49()
            and Hunter.CanVolley(gcd, v06, moving, aoMode, count, pack, v07.VolleyMode) then
            return v08.HawkShot
        end
    end
end

function BMPlan.Volley(gcd, moving, mode, count, pack, now, baitBlocked, hawkCD)
    if moving or mode == "single" or not count or count < Hunter.VolleyLimit() then return false end
    -- 不为一次新引导错过豪猪或双鹰续期。已经开始的乱射仍由入口保护。
    if not baitBlocked and v07.AutoPorcupine and BMPlan.Known(v08.Porcupine, "豪猪诱饵") then
        local cd = BMPlan.BaitCooldown(gcd)
        if cd > v06 and cd < 6 then return false end
        -- 落点失败刚进入短暂重试时，先用瞬发填充，不要用整段乱射压住下一次豪猪。
        local offer = v0e[v08.Porcupine]
        if cd <= v06 and offer and offer.retryAfter > now then return false end
        if cd <= v06 and not BMPlan.porcupineUsed and now - BMPlan.pullAt < 6 then return false end
    end
    -- 只有可维护的雄鹰才预留引导时间。关闭技能卡后立即释放预算。
    if hawkCD and hawkCD < 6 then
        if #v20.hawks == 2 and f47(now) <= gcd + 6 + f49() then return false end
        if #v20.hawks == 1 then return false end
    end
    return Hunter.CanVolley(gcd, v06, moving, mode, count, pack, v07.VolleyMode)
end



-- ============================================================
-- 主循环 Rotation（decoded L1654-1932，27 级优先链 + 本服融入）
-- ============================================================
function BMPlan.Aspect(now, inCombat, mana, dragonhawkRemaining, viperRemaining, gcd)
    local deferAspect = false
    if not inCombat and v07.SmartAspect then
        local hold,action=Hunter.RestAspect(mana,viperRemaining>0,gcd,v06)
        if hold then
            if v2d.mode~="normal" or v2d.pendingDance then f66() end
            return action
        end
    end
    if not inCombat and v07.SmartAspect and dragonhawkRemaining <= 0 and not f68(mana) then
        local pull = LiuyueChrono.Prepull
        if pull and pull:Active() then
            if Hunter.PullWithin(pull, "bmPullAspect", 5) and BMPlan.Ready(v08.Dragonhawk, gcd) then
                local order = BMPlan.Offer(v08.Dragonhawk, now, 1.5)
                if order then f66(); return order end
            end
            -- 正常回切不能覆盖倒数为 0、尚未到点或已尝试过的守护。低蓝应急仍走原流程。
            if v2d.mode == "returning" and v2d.reason == "normal" then f66() end
            if v2d.mode == "normal" then deferAspect = true end
        end
    end
    if not inCombat then
        v21.usedThisCombat=false
        BMPlan.firstDirectShotDone=false
        f84(mana,now,false)
        if v2d.mode~="normal" or v2d.pendingDance then f66() end
        return
    end
    return AspectStateMachine(now, inCombat, mana, dragonhawkRemaining, viperRemaining, deferAspect)
end

function BMPlan.Prepare(now)
    local inCombat = UnitAffectingCombat("player")
    if not inCombat and not f03("bmPrepull", true) and LiuyueChrono.Prepull
        and LiuyueChrono.Prepull:Active() then return Hunter.Wait end
    local channel = Hunter.VolleyChannel()
    if not f21() then return channel and Hunter.Wait or v08.AutoShot end
    if SpellIsTargeting and SpellIsTargeting() then return Hunter.Wait end
    RefreshConfig()
    local stance = Hunter.PetMode()
    local petState = f23()
    local managePet = stance ~= "manual" and petState == "alive"
    BMPlan.wildSlot = nil
    local hasBites = managePet and ReadPetBook(now)
    local biteAction = ManageBites(now, channel, inCombat and hasBites)
    if biteAction == SEAT.BiteClose then
        local close = BiteCommand(biteAction, now)
        if close then return close end
    end
    if not channel then
        local switch = Hunter.TargetAction()
        if switch then return switch end
    end
    local petOrder = managePet and BMPlan.PetAction(now, inCombat, stance)
    if petOrder then return petOrder end
    if channel then return Hunter.Wait end
    if not inCombat and not BMPlan.pullAt and (not BMPlan.sampleAt or now - BMPlan.sampleAt >= 0.5) then
        BMPlan.pullAP, BMPlan.sampleAt = select(2, f16()), now
    end
    return nil, inCombat, stance, biteAction, petState
end

local function Rotation()
    local now = GetTime()
    local early, inCombat, stance, biteAction, petState = BMPlan.Prepare(now)
    if early then return early end
    local gcd = f06(v08.GCD)
    local moving = GetUnitSpeed("player") > 0
    local bossFight = f1e(inCombat)
    local bossBurstReady = f63(inCombat, bossFight)
    f5c()
    local autoMisdirection = LiuyueChrono:GetSpecConfig("autoMisdirection") ~= false
    local hasOrangeBow = Hunter.HasLegendaryBow()
    local smartAOE = LiuyueChrono:GetSpecConfig("smartAOE") ~= false
    local aoeThreshold = LiuyueChrono:GetSpecConfig("aoeThreshold") or 2
    local aoMode = LiuyueChrono.GetAOEMode and LiuyueChrono:GetAOEMode() or "smart"

    local mana = f15()
    local dragonhawkRemaining = f11("player", v08.Dragonhawk)
    local viperRemaining = f11("player", v08.Viper)
    local earlyAction, aspectWrapMode = BMPlan.Aspect(now, inCombat, mana, dragonhawkRemaining, viperRemaining, gcd)
    if earlyAction then return earlyAction end

    -- 守护包裹适配：无运行时拼宏→需切守护时优先返回守护席位（切好后下一 tick 恢复伤害）
    local function f7e(actionID)
        if aspectWrapMode then
            return aspectWrapMode == "viper" and v08.Viper or v08.Dragonhawk
        end
        return actionID
    end

    local targetTTD, ttdConfident = f20()
    local petCost=inCombat and petState=="dead" and math.max(10,Util.CastTime(v08.RevivePet)+5) or 5
    if stance ~= "manual" and not aspectWrapMode and (not inCombat or not ttdConfident or targetTTD>=petCost) then
        local petAction = v11.Action(petState, inCombat, moving, gcd)
        if petAction then return petAction end
    end
    local mendLater
    if stance ~= "manual" and not aspectWrapMode and petState == "alive" then
        local petHP = f14("pet")
        local mendRemaining = f11("pet", v08.MendPet)
        local soft = f04("bmMendSpare", 65, 0, 90)
        if petHP > 0 and petHP <= math.max(soft, v07.MendPetHP) and mendRemaining <= 0
            and BMPlan.Ready(v08.MendPet, gcd, "pet") then
            if petHP <= v07.MendPetHP or not inCombat then
                local heal = BMPlan.Offer(v08.MendPet, now, 1.5, UnitGUID("pet"))
                if heal then return heal end
            else
                mendLater = true
            end
        end
    end
    if not f17("target") then
        if aspectWrapMode then return aspectWrapMode == "viper" and v08.Viper or v08.Dragonhawk end
        return v08.AutoShot
    end
    local shotRange = f1a("target")
    if shotRange==nil and Hunter.InRange("多重射击","target")==false
        and Hunter.InRange("稳固射击","target")==false then shotRange=false end
    -- 射程外追踪（仅供下方 confirmedOutOfRange 防卡按钮回退；插件不再自动切目标，交给玩家手动切）
    do
        local guid = UnitGUID("target") or ""
        if v19.targetGUID ~= guid then
            v19.targetGUID = guid
            v19.outOfRangeSince = 0
        end
        if shotRange == false then
            if v19.outOfRangeSince <= 0 then v19.outOfRangeSince = GetTime() end
        else
            v19.outOfRangeSince = 0
        end
    end
    local targetHP = f14("target")
    local currentGUID = UnitGUID("target") or ""
    local viperStingRemaining = f12("target", v08.ViperSting)
    local viperStingBusy = viperStingRemaining > 0
        or (now < (v37.pendingUntil or 0) and (v37.lastTargetGUID or "") == currentGUID)
    local currentIsBoss = f1c("target") or (v0f.bossGUID ~= "" and currentGUID == v0f.bossGUID)
    local cooldownTTDConfident = ttdConfident and (v0f.bossGUID == "" or currentGUID == v0f.bossGUID)
    local scene, pack = BMPlan.Scene()
    local cleaveBlocked = f32() or Hunter.CleaveBlocked("target")
        or (scene == 749 and UnitName("target") == "碎石")
    local multiRank = not cleaveBlocked and Hunter.MultiRank("beast_mastery")
    local count
    if inCombat and not cleaveBlocked and (aoMode == "aoe" or (aoMode == "smart" and smartAOE)) then
        local volley = v07.VolleyMode ~= "off"
        if multiRank or volley then
            count = BMPlan.Count(scene, math.max(aoeThreshold, volley and Hunter.VolleyLimit() or 3), pack)
        end
    end
    local inAOE = aoMode == "aoe" or (count and count >= aoeThreshold)
    local multiReady = v07.AutoMultiShot and multiRank and not f0c(multiRank)
        and Hunter.MultiReady(multiRank, f07(multiRank, gcd), v06, moving)
    local multiInLoop = multiReady and aoMode ~= "single" and (inAOE or not hasOrangeBow)

    local function f7f()
        return v07.AutoViperDance and v07.AutoMultiShot and inCombat
            and v2d.mode == "normal" and not aspectWrapMode and not viperStingBusy
            and mana > f69() and mana <= v07.ViperDanceMana
            and dragonhawkRemaining > 0 and viperRemaining <= 0
            and f6d(v08.Viper) and f6e(gcd, multiReady) and BMPlan.CanDance(mana)
    end
    local function f80(fallback)
        if f7f() then
            f6f()
            return v0a.ViperDanceMulti
        end
        return fallback(v08.MultiShot)
    end

    local markRemaining = f13("target", v08.HunterMark)
    if v07.AutoHunterMark and currentIsBoss and markRemaining <= 0
        and f62(targetTTD, ttdConfident, v07.MarkMinTTD)
        and f0e(v08.HunterMark, f07(v08.HunterMark, gcd)) and not inCombat
        and (not LiuyueChrono.Prepull or not LiuyueChrono.Prepull:Active()
            or Hunter.PullWithin(LiuyueChrono.Prepull, "hunterPullMark", 6.5)) then
        return f7e(v08.HunterMark)
    end
    local confirmedOutOfRange = shotRange == false and v19.outOfRangeSince > 0
        and GetTime() - v19.outOfRangeSince >= 0.6
    local meleeGround = inCombat and shotRange==false and Hunter.InMeleeRange()
    if confirmedOutOfRange and not meleeGround then return f7e(Hunter.MeleeFallback(gcd, v06) or v08.AutoShot) end

    -- 实际长冷却可能先于缓存刷新。起手、快照、稳固前续鹰和倒数共用同一判定。
    local hawkRawCD = math.max(f45() or 0, f06(v08.HawkShot))
    f46(now)
    local hawkCD = shotRange ~= false and BMPlan.Known(v08.HawkShot, "雄鹰射击")
        and Hunter.InRange("雄鹰射击", "target") ~= false and math.max(0, hawkRawCD - gcd)
    local hawkReady = hawkCD and f0e(v08.HawkShot, hawkCD)
    local danger = v07.Danger and Hunter.Danger(now) or 999
    if not inCombat then
        local pull = LiuyueChrono.Prepull
        if pull and pull:Active() then
            local md = autoMisdirection and Hunter.PullWithin(pull, "hunterPullMisdir", 5)
                and BMPlan.Misdirect(gcd)
            if md and f0f(v08.Misdirection, 0) then return md end
            local castWindow = Hunter.PullWithin(pull, "hunterPullSteady", 2)
            -- 先选起手，再判断倒数。短于稳固预读的雄鹰倒数也要留出读条。
            local reserveHawk = (tonumber(f01("bmPullHawk")) or 0) > 0 and hawkReady
                and BMPlan.NoHawk() and shotRange ~= false
            local pullHawk = reserveHawk and Hunter.PullWithin(pull, "bmPullHawk", 0)
            if pullHawk and not UnitCastingInfo("player") then
                return f7e(v08.HawkShot)
            end
            if v07.AutoTrap and not cleaveBlocked and aoMode ~= "single" and not castWindow and not pullHawk
                and BMPlan.GroundOK(v07.TrapMode, scene, pack) and Hunter.PullWithin(pull, "hunterPullTrap", 4)
                and BMPlan.TrapReady(now, gcd, 0, false) then
                return BMPlan.GroundSeat(v08.ExplosiveTrapLauncher)
            end
            if castWindow and not reserveHawk and danger > f3b() + 0.4 and not moving and not UnitCastingInfo("player")
                and Hunter.Ready(v08.SteadyShot, gcd, v06, "target") then return f7e(v08.SteadyShot) end
            return Hunter.Wait
        end
        return f7e(v08.AutoShot)
    end
    local verifiedBoss = LiuyueChrono.APL:IsTargetBossUnit()
    local prince = scene == 661 and verifiedBoss
    -- 从有可攻击目标时开始等待，避免开场对话耗尽快照窗口。
    BMPlan.Begin(now)
    local p7 = scene and (scene == 3762 or (scene >= 649 and scene <= 662))
    local control = p7 and BMPlan.ControlWindow(scene)
    local finishing = v07.Finish and v07.AutoBossBurst and verifiedBoss and cooldownTTDConfident
        and not control and targetTTD >= 2 and targetTTD <= 20 and shotRange ~= false
    local snapshotOnly = not finishing and p7 and verifiedBoss and not bossBurstReady and BMPlan.SnapshotWindow(now)
    local allowCooldowns = (bossBurstReady or snapshotOnly or finishing) and not control
        and Hunter.BurstAllowed(verifiedBoss, false, cooldownTTDConfident and targetTTD, finishing and 2 or 7)
    local groundBlocked = cleaveBlocked or aoMode == "single" or control
    local baitOK = not groundBlocked and v07.AutoPorcupine and BMPlan.GroundOK(v07.BaitMode, scene, pack)
    -- 只扩展到开启场景规则的 P7 本体。无法赶上首发脊刺时同时释放稳固和乱射的预留。
    if p7 and verifiedBoss and baitOK and ttdConfident and targetTTD < gcd + 10 then
        local cd=BMPlan.BaitCooldown(gcd)
        local minimum=prince and 4 or 0
        if BMPlan.porcupineUsed then
            minimum=math.max(minimum,v07.PorcupineBossRecastTTD,1+2*math.max(f3b(),f3a()))
        end
        baitOK=targetTTD>=gcd+cd+minimum
    end
    local trapOK = not groundBlocked and v07.AutoTrap and BMPlan.GroundOK(v07.TrapMode, scene, pack)
    local petBurst = allowCooldowns and petState == "alive" and stance ~= "manual"
        and stance ~= "follow" and stance ~= "passive" and shotRange ~= false
    local wildReady = petBurst and v07.WildCallMode == 2
        and LiuyueChrono.RotationSkills.Allowed("beast_mastery", v08.WildCall)
        and (finishing or f62(targetTTD, cooldownTTDConfident, v07.WildCallMinTTD))
    -- 后续豪猪不再等攻强、鹰或爆发席位。首发先起鹰，等触发时照常打别的技能。
    if meleeGround then
        -- 近身只补地面技，不在盲区反复推荐远程射击。
        local bait=BMPlan.Porcupine(now,gcd,bossFight,targetTTD,ttdConfident,not baitOK,false)
        if bait then return f7e(BMPlan.GroundSeat(bait)) end
        if trapOK and BMPlan.TrapReady(now,gcd,targetTTD,ttdConfident) then
            return f7e(BMPlan.GroundSeat(v08.ExplosiveTrapLauncher))
        end
        return f7e(Hunter.MeleeFallback(gcd,v06) or v08.AutoShot)
    end
    local tranq = Hunter.Tranquilize(gcd, v06)
    if tranq then return tranq end
    if prince and v07.SmartWait and targetHP <= 20 and ttdConfident then
        local urgent = BMPlan.PrinceExecute(now, gcd, targetTTD)
        if urgent then return f7e(urgent) end
    end
    -- 起手优先首鹰，但不能因层数或成功事件缺失而永久挡住两个地面技。
    local noHawkAck=hawkReady and BMPlan.NoHawk() and now-BMPlan.pullAt>=2
    if not noHawkAck and not BMPlan.porcupineUsed and hawkReady and BMPlan.NoHawk() and targetHP>20 then
        if v07.AutoPorcupine then BMPlan.BaitCooldown(gcd) end
        if not BMPlan.porcupineUsed then return f7e(v08.HawkShot) end
    end
    if not aspectWrapMode and shotRange ~= false and not BMPlan.porcupineUsed then
        local racial = BMPlan.Racial(now, allowCooldowns, finishing, verifiedBoss, targetTTD, cooldownTTDConfident)
        if racial then return racial end
    end
    -- 野性呼唤不绑稳固起手。只在首发快照前尝试一次，后续豪猪不让位。
    if wildReady and baitOK and not BMPlan.porcupineUsed and now - BMPlan.pullAt < (prince and 9 or 6)
        and BMPlan.wildSlot and BMPlan.Known(v08.Porcupine, "豪猪诱饵")
        and BMPlan.BaitCooldown(gcd) <= v06 and f51() then
        local wild = BMPlan.Offer(v08.WildCall, now, 6)
        if wild then return wild end
    end
    local bait, retryBait = BMPlan.Porcupine(now, gcd, bossFight, targetTTD, ttdConfident,
        not baitOK, allowCooldowns)
    if bait == Hunter.Wait then
        -- 豪猪还未就绪时，优先救下会在下一次公共冷却内消失的旧鹰。
        if hawkReady and #v20.hawks == 2
            and f47(now) <= gcd + BMPlan.BaitCooldown(gcd) + f3a() + f49() then
            return f7e(v08.HawkShot)
        end
        if retryBait and (f4b(hawkReady, gcd) or f4d(hawkReady)) then return f7e(v08.HawkShot) end
        return Hunter.Wait
    end
    if bait then return f7e(BMPlan.GroundSeat(bait)) end
    if targetHP <= 20 and BMPlan.Ready(v08.KillShot, gcd, "target") then
        return f7e(v08.KillShot)
    end
    -- 王子首轮优先让陷阱落地。首鹰和即将到期的旧鹰仍然优先，不等待陷阱回执。
    local firstTrap = trapOK and ((prince and BMPlan.trapHitGUID ~= currentGUID and now - BMPlan.pullAt >= 4
        and #v20.hawks > 0 and f47(now) > gcd + f3a() + f49())
        or (noHawkAck and now-BMPlan.pullAt>=4))
    if firstTrap and BMPlan.TrapReady(now, gcd, targetTTD, ttdConfident) then
        return f7e(BMPlan.GroundSeat(v08.ExplosiveTrapLauncher))
    end
    if f4b(hawkReady, gcd) or f4d(hawkReady) then return f7e(v08.HawkShot) end
    local execute = LiuyueChrono.RotationSkills.Allowed("beast_mastery", v08.KillShot) and Hunter.SecondaryKill(gcd, v06)
    if execute then return f7e(execute) end
    -- 目标选择已检查冷却和距离。没有施法回执（目标变更、视线等）时也要让出输出。
    local md = autoMisdirection and (f01("hunterMDTiming") or 2)==2 and BMPlan.Misdirect(gcd)
    if md and f0f(v08.Misdirection, 0) then return md end

    local serpentRemaining = f12("target", v08.SerpentSting)
    local serpentDue = not viperStingBusy and serpentRemaining <= v07.SerpentRefresh
        and not (BMPlan.stingGUID == currentGUID and BMPlan.stingAt and now - BMPlan.stingAt < 1.2)
        and f62(targetTTD, ttdConfident, v07.SerpentMinTTD) and Hunter.DotAllowed("target")
        and BMPlan.Ready(v08.SerpentSting, gcd, "target")
    -- 单体先挂一轮毒蛇。多目标仍优先处理聚怪窗口，不盖掉回蓝钉刺。
    if p7 and verifiedBoss and not inAOE and not control and now - BMPlan.pullAt < 4
        and targetHP > 20 and mana > v07.ViperStingMana and serpentRemaining <= 0 and serpentDue then
        return f7e(v08.SerpentSting)
    end
    -- 起手只给直射一个短窗口。缺少成功事件或实际打出低等级技能也不能锁死后续优先级。
    if bossFight and not BMPlan.firstDirectShotDone and now - BMPlan.pullAt < 4
        and (not count or count < 3) then
        if multiInLoop then
            return f80(f7e)
        end
        if v07.AutoArcaneShot and (not hasOrangeBow or moving)
            and BMPlan.Ready(v08.ArcaneShot, gcd, "target") then return f7e(v08.ArcaneShot) end
    end
    if trapOK and not firstTrap and BMPlan.TrapReady(now, gcd, targetTTD, ttdConfident) then
        return f7e(BMPlan.GroundSeat(v08.ExplosiveTrapLauncher))
    end

    if not aspectWrapMode and shotRange ~= false and BMPlan.porcupineUsed then
        local racial = BMPlan.Racial(now, allowCooldowns, finishing, verifiedBoss, targetTTD, cooldownTTDConfident)
        if racial then return racial end
    end

    local burstSource, burstHasteSlot = f61(gcd, allowCooldowns, targetTTD, cooldownTTDConfident, snapshotOnly, finishing)
    local function f81(actionID)
        if aspectWrapMode then return f7e(actionID) end
        if burstSource then
            local seat = BurstSeat(burstSource)
            if seat == SEAT.RacialBurst then
                return BMPlan.Offer(seat, now, 1.5, nil, 0.4) or actionID
            end
            if seat then
                if burstHasteSlot and burstHasteSlot > 0 then
                    HasteState.pendingSlot = burstHasteSlot
                    HasteState.pendingAt = GetTime()
                end
                return seat
            end
        end
        return actionID
    end

    local wrathReady = allowCooldowns and petState == "alive"
        and v07.AutoBestialWrath
        and (finishing or f62(targetTTD, cooldownTTDConfident, v07.BestialWrathMinTTD))
        and BMPlan.Ready(v08.BestialWrath, gcd)
    -- 优先把狂野怒火放进攻强窗口，别被野性呼唤组合宏或急速射击挤掉。
    if p7 and wrathReady and (not burstSource or burstSource == "rapid") then return f7e(v08.BestialWrath) end
    if petBurst and not aspectWrapMode then
        -- 已经通过首领、场景、首轮延迟和宠物姿态检查。独立席位不再被急速或装备替换。
        local command, reason = BMPlan.Command(now, currentGUID)
        if command then return command end
        BMPlan.CommandLog(now, reason)
    end
    if wildReady and not snapshotOnly then
        local reserveMultiForDance = v07.AutoViperDance and v07.AutoMultiShot
            and not viperStingBusy and mana > f69() and mana <= v07.ViperDanceMana
            and dragonhawkRemaining > 0 and viperRemaining <= 0 and BMPlan.CanDance(mana)
        local wildAction = f52(gcd, multiInLoop and not reserveMultiForDance, moving)
        if wildAction then
            if wildAction == v0a.WildCallSteady and f4c(hawkRawCD, hawkReady, gcd) then
                return f81(v08.HawkShot)
            end
            if wildAction == v0a.WildCallSteady and BMPlan.HoldSteady(now, gcd, targetHP,
                targetTTD, ttdConfident, baitOK, trapOK, danger) then
                wildAction = v08.WildCall
            end
            return f81(wildAction)
        end
    end
    if wrathReady then return f81(v08.BestialWrath) end
    -- 本服：疯乱（自定义宠物爆发，CD 不可查→31.5 秒手动闩锁）
    if allowCooldowns and not snapshotOnly and petState == "alive"
        and Util.SpellName(SEAT.Fengluan) and (fengluanTime == 0 or now - fengluanTime >= 31.5) then
        fengluanTime = now
        return SEAT.Fengluan
    end
    local volleyOK = inAOE and not groundBlocked and danger > gcd + 6.4
        and BMPlan.GroundOK(v07.VolleyMode, scene, pack)
    -- 不在陷阱转好前一秒新开长引导。已经开始的乱射照常完成。
    if volleyOK and trapOK and v07.SmartWait and f62(targetTTD, ttdConfident, v07.TrapMinTTD + 1)
        and (not BMPlan.trapCastAt or now - BMPlan.trapCastAt >= 3)
        and Hunter.TrapReady("beast_mastery", gcd, 1) then
        local state = f08(v08.ExplosiveTrapLauncher)
        if state.retryAfter <= now then volleyOK = false end
    end
    if verifiedBoss and volleyOK then
        local upkeep = BMPlan.ChannelMaintenance(scene, now, count, gcd, moving, aoMode, pack, serpentDue, hawkReady)
        if upkeep then return f81(upkeep) end
    end
    if volleyOK and BMPlan.Volley(gcd, moving, aoMode, count, pack, now, not baitOK, hawkCD) then
        -- 预先收起普通撕咬，避免玩家引导期间不再按键而让宠物耗尽集中值。
        if bite.active then
            local close = BiteCommand(SEAT.BiteClose, now)
            if close then return close end
        end
        return f81(BMPlan.GroundSeat(Hunter.Volley))
    end
    if biteAction == SEAT.BiteOpen then
        local open = BiteCommand(biteAction, now)
        if open then return open end
    end
    if inAOE and multiInLoop then return f80(f81) end
    if not viperStingBusy
        and f88(mana, targetTTD, ttdConfident, currentIsBoss, gcd, serpentRemaining, viperStingBusy, now) then
        return v08.ViperSting
    end
    if serpentDue then
        return f81(v08.SerpentSting)
    end
    if v07.AutoHunterMark and currentIsBoss and markRemaining <= 0 and targetHP > 20
        and f62(targetTTD, ttdConfident, v07.MarkMinTTD)
        and f0e(v08.HunterMark, f07(v08.HunterMark, gcd)) then
        return f81(v08.HunterMark)
    end
    -- 多重射击（本服 inAOE 门控叠加cleaveBlocked）
    if multiInLoop then
        return f80(f81)
    end
    if v07.AutoArcaneShot and (not hasOrangeBow or moving) and BMPlan.Ready(v08.ArcaneShot, gcd, "target") then
        return f81(v08.ArcaneShot)
    end
    if Hunter.AimedMode(moving, "moving") and LiuyueChrono.RotationSkills.Allowed("beast_mastery", 49050)
        and Hunter.Ready(49050, gcd, v06, "target", "瞄准射击") then return f81(49050) end
    local secondary = LiuyueChrono.RotationSkills.Allowed("beast_mastery", v08.SerpentSting)
        and Hunter.SecondarySting(gcd, v06, v07.AutoFocusSerpent, v07.FocusSerpentRefresh)
    if secondary then return f81(secondary) end
    if mendLater and not control then
        local heal = BMPlan.Offer(v08.MendPet, now, 2, UnitGUID("pet"))
        if heal then return f81(heal) end
    end
    if not moving and f0e(v08.SteadyShot, f07(v08.SteadyShot, gcd)) then
        if f4c(hawkRawCD, hawkReady, gcd) then return f81(v08.HawkShot) end
        if BMPlan.HoldSteady(now, gcd, targetHP, targetTTD, ttdConfident, baitOK, trapOK, danger) then
            return f81(Hunter.Wait)
        end
        return f81(v08.SteadyShot)
    end
    return f81(v08.AutoShot)
end

-- 已登记席位集（TitanBMRegisteredAction，非法席位回退防卡死）
local RegisteredAction = {}

local function ValidatedRotation()
    local action = Rotation()
    if action == Hunter.Wait or RegisteredAction[action] then return action end
    action = GetUnitSpeed("player") > 0 and v08.AutoShot or v08.SteadyShot
    return RegisteredAction[action] and action or v08.AutoShot
end

-- ============================================================
-- 事件处理（decoded L1958-2188）+ 本服探针融入
-- 整段（事件+席位表+注册）包进 BM_Register()：规避主 chunk 200 局部变量上限
-- （Lua 5.1 每函数 nactvar≤200；嵌套函数重置计数，chunk 局部降级为 upvalue）
-- ============================================================
local function BM_Register()
local TRAP_EFFECT = 49065  -- 爆炸陷阱效果 debuff（本服 AOE 探针，只读不推荐）

-- 施法成功去重态（v02.TitanBMSpellSuccessState）
local SpellSuccessState = { spellID = 0, at = 0 }
-- 玩家 GUID 登录内不变，惰性缓存，免每条 CLEU 重复调 UnitGUID("player")
local playerGUID

local function OnSpellSuccess(spellID, destGUID)
    local now = GetTime()
    if spellID == v08.KillCommand then BMPlan.commandAt, BMPlan.commandReason = now, nil end
    if spellID == 20594 then BMPlan.stoneAt, BMPlan.stoneHold = now, nil end
    local pendingProjectile, pendingTarget = f78(spellID, now)
    f7a(spellID, now, pendingProjectile, pendingTarget)
    if spellID == v08.Porcupine then BMPlan.porcupineUsed, BMPlan.baitCastAt = true, now end
    if spellID == v08.ExplosiveTrapLauncher then BMPlan.trapCastAt = now end
    if spellID == v08.KillShot then BMPlan.killAt, BMPlan.killTarget = now, UnitGUID("target") end
    if spellID == Hunter.Volley then BMPlan.volleyAt = now end
    -- 单位事件没有目标。用战斗日志的实际落点纠正预测，避免焦点钉刺占用主目标的防重时间。
    if spellID == v08.SerpentSting and (destGUID or not BMPlan.stingAt or now - BMPlan.stingAt >= 0.20) then
        BMPlan.stingAt, BMPlan.stingGUID = now, destGUID or UnitGUID("target")
    end
    if not BMPlan.pullAt and (spellID == v08.HawkShot or spellID == v08.SteadyShot
        or spellID == v08.ArcaneShot or spellID == v08.MultiShot) and UnitAffectingCombat("player") then
        BMPlan.Begin(now)
    end
    if spellID == v08.HawkShot and v20.lastSuccessAt > 0
        and math.abs(now - v20.lastSuccessAt) < v1f then
        f41(now)
        f0b(spellID)
        return
    end
    if SpellSuccessState.spellID == spellID and now - SpellSuccessState.at < 0.20 then return end
    SpellSuccessState.spellID, SpellSuccessState.at = spellID, now
    f0b(spellID)
    if spellID == v08.CallPet or spellID == v08.RevivePet then
        v11.retryAt = 0
    end
    if spellID == v08.HawkShot then
        f40(now, false)
    elseif spellID == v08.RapidFire then
        BMPlan.rapidWait = nil
        v21.usedThisCombat = true
    elseif spellID == v08.ViperSting then
        v37.pendingUntil = now + 1.0
        v37.lastTargetGUID = UnitGUID("target") or ""
    elseif spellID == v08.MultiShot then
        BMPlan.firstDirectShotDone = true
        if v2d.pendingDance and now - v2d.pendingDanceAt <= v28 then
            v2d.pendingDance, v2d.pendingDanceAt = false, 0
            v2d.mode, v2d.reason = "dance", "dance"
            v2d.multiCastAt, v2d.deadline = now, now + v27
            v2d.targetGUID, v2d.hitEvent = UnitGUID("target") or "", ""
        end
    elseif spellID == v08.ArcaneShot then
        BMPlan.firstDirectShotDone = true
    elseif spellID == v08.Viper then
        if v2d.mode == "viper" and v2d.reason == "emergency" then
            -- 紧急回蓝态：保持，不因成功切守护而退出
        elseif v2d.pendingDance or v2d.mode == "dance" then
            -- 蝰蛇舞态：交由命中/超时状态机推进
        elseif f6a() then
            f6c(now)
        end
    elseif spellID == v08.Dragonhawk then
        BMPlan.rapidWait = nil
        if v2d.mode ~= "normal" then f66() end
    end
end

local function OnCombatLog()
    if not CombatLogGetCurrentEventInfo then return end
    local _, eventType, _, sourceGUID, _, _, _, destGUID, _, _, _, spellID, spellName, _, missType = CombatLogGetCurrentEventInfo()
    playerGUID = playerGUID or UnitGUID("player")
    local myGUID = playerGUID
    if eventType == "UNIT_DIED" or eventType == "UNIT_DESTROYED" then
        f7c(destGUID)
        return
    end
    -- 记录宠物本人对当前目标的直接命中。普通攻击不带法术 ID，不能放在法术过滤之后。
    if sourceGUID and destGUID and (eventType == "SWING_DAMAGE" or eventType == "SPELL_DAMAGE")
        and sourceGUID == UnitGUID("pet") and destGUID == UnitGUID("target") then
        BMPlan.petHitAt, BMPlan.petSource, BMPlan.petHitGUID = GetTime(), sourceGUID, destGUID
        return
    end
    if not spellID then return end
    if destGUID == myGUID and spellID == 65116 and eventType == "SPELL_AURA_APPLIED"
        and select(2, UnitRace("player")) == "Dwarf" then
        BMPlan.stoneAt, BMPlan.stoneHold = GetTime(), nil
        return
    end
    if destGUID == myGUID and spellID == v08.HawkBuff
        and (eventType == "SPELL_AURA_APPLIED" or eventType == "SPELL_AURA_APPLIED_DOSE"
        or eventType == "SPELL_AURA_REFRESH") then
        f42(GetTime())
        return
    end
    if sourceGUID ~= myGUID then
        if eventType == "SPELL_CAST_SUCCESS" and sourceGUID and sourceGUID == bite.guid then
            if spellID == bite.giantID then
                bite.giantAt, bite.count = GetTime(), 0
            elseif spellID == bite.normalID and bite.giantAt then
                bite.count = bite.count + 1
            end
        end
        -- 巨兽之力以宠物光环为准，施法成功也可能未刷新。
        if eventType == "SPELL_CAST_SUCCESS" and spellID == v08.WildCall
            and sourceGUID and sourceGUID == UnitGUID("pet") then
            v24.lastSuccessAt, v24.pending, v24.retryAfter = GetTime(), false, 0
        end
        return
    end
    if spellID and spellID == Hunter.trapRank then spellID = v08.ExplosiveTrapLauncher end
    if spellID and spellID == BMPlan.baitRank then spellID = v08.Porcupine end
    if spellID == v08.KillShot and eventType == "SPELL_DAMAGE" and BMPlan.killAt and destGUID == BMPlan.killTarget then
        local elapsed = GetTime() - BMPlan.killAt
        if elapsed >= 0.1 and elapsed <= 2 then BMPlan.flight = elapsed end
        BMPlan.killAt = nil
    end
    if spellID == TRAP_EFFECT and (eventType == "SPELL_DAMAGE" or eventType == "SPELL_PERIODIC_DAMAGE")
        and destGUID and destGUID == UnitGUID("target") then
        BMPlan.trapHitGUID = destGUID
    end
    if spellID == v08.ViperSting then
        if eventType == "SPELL_AURA_APPLIED" or eventType == "SPELL_AURA_REFRESH" then
            v37.pendingUntil = 0
            v37.lastTargetGUID = destGUID or v37.lastTargetGUID
        elseif eventType == "SPELL_MISSED" then
            v37.pendingUntil = 0
            v37.blockedGUID = destGUID or ""
            v37.blockedUntil = missType == "IMMUNE" and math.huge or GetTime() + 15
            f0a(spellID, missType or eventType)
            return
        end
    end
    if eventType == "SPELL_DAMAGE" or eventType == "SPELL_MISSED" then
        f7b(spellID, destGUID)
        if spellID == v08.MultiShot then
            f70(eventType)
            BMState.isAOETiming = false   -- 本服：多重落地自清环，不卡在群体分支
        elseif spellID == TRAP_EFFECT and not BMState.isAOETiming then
            -- 本服：爆炸陷阱效果命中「非当前目标」→ 场上确有群体 → 置 AOE 态
            if destGUID ~= UnitGUID("target") then BMState.isAOETiming = true end
        end
        return
    end
    if eventType == "SPELL_CAST_SUCCESS" then
        if spellID == v08.ExplosiveTrapLauncher then BMState.isAOETiming = false end  -- 本服：重丢陷阱清零重测
        OnSpellSuccess(spellID, destGUID)
    elseif eventType == "SPELL_CAST_FAILED" then
        f0a(spellID, spellName or eventType)
        f7d(spellID)
    end
end

-- UNIT_SPELLCAST 参数解析（f82 + v2f/v30）：从尾部扫描已知法术ID/名称
local v2f = { [Hunter.Volley] = true }
v2f[20594] = true
local v30 = {}
for _, id in pairs(v08) do
    if type(id) == "number" then
        v2f[id] = true
        local nm = Util.SpellName(id)
        if nm then v30[nm] = id end
    end
end
local function f82(...)
    for index = select("#", ...), 1, -1 do
        local value = select(index, ...)
        if value and value == Hunter.trapRank then return v08.ExplosiveTrapLauncher end
        if value and value == BMPlan.baitRank then return v08.Porcupine end
        if type(value) == "number" and v2f[value] then return value end
        if type(value) == "string" and v30[value] then return v30[value] end
    end
    return nil
end

local function OnUnitSpellcast(event, unit, ...)
    if unit ~= "player" then return end
    local spellID = f82(...)
    if not spellID then return end
    if event == "UNIT_SPELLCAST_START" then
        f77(spellID, GetTime())
        if spellID == v08.SteadyShot then
            f3c()
        elseif spellID == v08.RevivePet then
            v11.Defer(4)
        end
        return
    end
    if event == "UNIT_SPELLCAST_SUCCEEDED" then
        OnSpellSuccess(spellID)
    elseif event == "UNIT_SPELLCAST_FAILED" or event == "UNIT_SPELLCAST_INTERRUPTED" then
        f79(spellID)
        if spellID == v08.CallPet or spellID == v08.RevivePet then v11.Defer(4) end
        f0a(spellID, event)
        f7d(spellID)
    end
end

local function ResetCombatState()
    v21.usedThisCombat = false
    BMPlan.Reset()
    v0f.locked, v0f.startedAt, v0f.bossGUID, v0f.openerReleased = false, 0, "", false
    v19.targetGUID, v19.outOfRangeSince = "", 0
    v24.pending, v24.deadline, v24.retryAfter = false, 0, 0
    v37.pendingUntil, v37.lastTargetGUID, v37.blockedGUID, v37.blockedUntil = 0, "", "", 0
    f83(f15(), GetTime())
    f66()
    v11.lastDeath, v11.deaths, v11.retryAt, v11.suppressUntil = 0, 0, 0, 0
    v11.offeredAt = nil
    -- 本服复位：撕咬自动管理、疯乱闩锁、AOE 探针
    wipe(bite)
    BMPlan.ResetOffers()
    fengluanTime, BMState.isAOETiming = 0, false
end

local Manager = CreateFrame("Frame")
local function EnableBMEvents()
    Manager:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")
    Manager:RegisterEvent("UNIT_SPELLCAST_START")
    Manager:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
    Manager:RegisterEvent("UNIT_SPELLCAST_FAILED")
    Manager:RegisterEvent("UNIT_SPELLCAST_INTERRUPTED")
    Manager:RegisterEvent("UNIT_AURA")
    Manager:RegisterEvent("PET_BAR_UPDATE")
    Manager:RegisterEvent("UNIT_PET")
    Manager:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
    Manager:RegisterEvent("PLAYER_REGEN_DISABLED")
    Manager:RegisterEvent("PLAYER_REGEN_ENABLED")
end
EnableBMEvents()
Manager:SetScript("OnEvent", function(_, event, ...)
    if not LiuyueChrono:IsSpecListening("beast_mastery") then return end  -- 关闭态/非兽王：静默短路（CLEU 高频）
    if event == "COMBAT_LOG_EVENT_UNFILTERED" then
        OnCombatLog()
    elseif event == "UNIT_SPELLCAST_START" or event == "UNIT_SPELLCAST_SUCCEEDED"
        or event == "UNIT_SPELLCAST_FAILED" or event == "UNIT_SPELLCAST_INTERRUPTED" then
        OnUnitSpellcast(event, ...)
    elseif event == "PET_BAR_UPDATE" or (event == "UNIT_PET" and (...) == "player") then
        bite.nextScan = nil
    elseif event == "UNIT_AURA" then
        local unit = ...
        if unit == "player" then f44() end
    elseif event == "PLAYER_EQUIPMENT_CHANGED" then
        f58()
    elseif event == "PLAYER_REGEN_DISABLED" then
        if not BMPlan.sampleAt or GetTime() - BMPlan.sampleAt > 2 then
            BMPlan.pullAP = select(2, f16())
        end
    elseif event == "PLAYER_REGEN_ENABLED" then
        ResetCombatState()
    end
end)
f44()  -- 初始雄鹰光环 seeding（decoded L2074）

-- ============================================================
-- 静态席位表 BM_ACTIONS（伤害宏统一带 PET_CHAIN；陷阱宏含萨隆邪铁炸弹）
-- ============================================================
local PET_CHAIN = "\n/cast [@pettarget,exists] 脊刺\n/petautocastoff 野蛮撕扯\n/petautocaston 爪击\n/petautocaston 脊刺\n/petautocaston 狂怒之嚎"

local BM_ACTIONS = {
    {49050, "macro", "/cast 瞄准射击" .. PET_CHAIN},
    {SEAT.PetAttack, "macro", "/petattack [combat,harm,nodead]", "Interface\\Icons\\Ability_Hunter_Pet_Bear", displayLabel="宠物补攻"},
    {SEAT.WildOn, "macro", "/petautocaston 野性呼唤", "Interface\\Icons\\Ability_Druid_KingoftheJungle", displayLabel="开启野性呼唤"},
    {SEAT.WildOff, "macro", "/petautocastoff 野性呼唤", "Interface\\Icons\\Ability_Druid_KingoftheJungle", displayLabel="关闭野性呼唤"},
    {SEAT.PetFood, "macro", "/use [@pet,exists,nodead,nocombat] item:43005", "Interface\\Icons\\INV_Misc_Food_65", displayLabel="宠物小吃"},
    {SEAT.ManualBait, "macro", "/cast 豪猪诱饵"},
    {SEAT.ManualTrap, "macro", "/cast 陷阱发射器：爆炸陷阱"},
    {SEAT.ManualVolley, "macro", "/cast 乱射"},
    {Hunter.Volley, "macro", "/cast [@cursor] 乱射"},
    -- 伤害（v08 真实法术）
    {v08.SteadyShot,             "macro", "/cast 稳固射击" .. PET_CHAIN},
    {v08.SerpentSting,           "macro", "/cast 毒蛇钉刺" .. PET_CHAIN},
    {v08.ViperSting,             "macro", "/cast 蝰蛇钉刺" .. PET_CHAIN},
    {v08.KillShot,               "macro", "/cast 杀戮射击" .. PET_CHAIN},
    {v08.HawkShot,               "macro", "/cast 雄鹰射击" .. PET_CHAIN},
    {v08.ExplosiveTrapLauncher, "macro", "/cast [@cursor] 陷阱发射器：爆炸陷阱\n/use [@cursor,combat,group:raid] 萨隆邪铁炸弹"},
    {v08.Porcupine, "macro", "/startattack\n/cast [@cursor,nochanneling:豪猪诱饵] 豪猪诱饵"},
    {v08.ArcaneShot,             "macro", "/cast 奥术射击" .. PET_CHAIN},
    {v08.MultiShot,              "macro", "/cast 多重射击" .. PET_CHAIN},
    {v08.KillCommand, "macro", "/startattack\n/cast 杀戮命令"},
    {v08.BestialWrath, "macro", "/startattack\n/cast 狂野怒火"},
    {v08.RapidFire, "macro", "/startattack\n/cast 急速射击"},
    {v08.WildCall, "macro", "/startattack\n/cast 野性呼唤"},
    {v08.AutoShot, "macro", "/startattack\n/cast !自动射击"},
    {v08.HunterMark, "macro", "/cast 猎人印记"},
    -- 守护
    {v08.Dragonhawk, "macro", "/cast 龙鹰守护"},
    {v08.Viper, "macro", "/startattack [combat]\n/cast 蝰蛇守护"},
    -- 宠物
    {v08.MendPet, "macro", "/cast 治疗宠物"},
    {v08.RevivePet, "macro", "/cast 复活宠物"},
    {v08.CallPet, "macro", "/cast 召唤宠物"},
    -- 自定义席位（v0a）
    {v0a.FocusKillShot, "macro", "/startattack\n/cast [@focus] 杀戮射击"},
    {v0a.FocusSerpent, "macro", "/startattack\n/cast [@focus] 毒蛇钉刺"},
    {v0a.ViperDanceMulti, "macro", "/startattack\n/cast 多重射击\n/cast 蝰蛇守护"},
    {v0a.WildCallMulti,          "macro", "/cast 野性呼唤\n/cast 多重射击" .. PET_CHAIN},
    {v0a.WildCallArcane,         "macro", "/cast 野性呼唤\n/cast 奥术射击" .. PET_CHAIN},
    {v0a.WildCallSteady,         "macro", "/cast 野性呼唤\n/cast 稳固射击" .. PET_CHAIN},
    {v0a.WildCallAuto, "macro", "/startattack\n/cast 野性呼唤\n/cast !自动射击"},
    -- 本服特有席位（SEAT）
    {SEAT.Fengluan, "macro", "/startattack\n/cast 疯乱"},
    {v08.Misdirection, "macro", "/cast [@focus,help,nodead][@targettarget,help,nodead] 误导"},
    {SEAT.BiteOpen,              "macro", "/petautocaston 撕咬", "Interface\\Icons\\Ability_Racial_Cannibalize", displayLabel = "开启普通撕咬"},
    {SEAT.BiteClose,             "macro", "/petautocastoff 撕咬\n/petautocaston 巨兽撕咬", "Interface\\Icons\\INV_Misc_Bone_09", displayLabel = "优先巨兽撕咬"},
    {SEAT.RacialBurst, "macro", "/startattack\n/cast 狮心(种族特长)\n/cast 石像形态(种族特长)\n/cast 血性狂怒(种族特长)\n/cast 狂暴(种族特长)"},
    {SEAT.Trinket13,             "macro", "/use 13"},
    {SEAT.Trinket14,             "macro", "/use 14"},
    {SEAT.Glove10,               "macro", "/use 10"},
}

-- 共用的误导、宁神、次目标和乱射宏也必须通过 ValidatedRotation。
Hunter.AddActions(BM_ACTIONS)
-- 填充已登记席位集（ValidatedRotation 非法席位回退依据）
for _, entry in ipairs(BMPlan.groupActions) do RegisteredAction[entry[1]] = true end
for _, entry in ipairs(BM_ACTIONS) do
    RegisteredAction[entry[1]] = true
end

-- ============================================================
-- 注册
-- ============================================================
local function cfgGet(key, defaultValue)
    return function()
        local value = LiuyueChrono:GetSpecConfig(key)
        if value == nil then return defaultValue end
        return value
    end
end
local function cfgSet(key)
    return function(_, value) LiuyueChrono:SetSpecConfig(key, value) end
end

local function GroundOption(key, label, order, default)
    return {
        type = "select", name = label, order = order,
        desc = "需同时打开对应技能。鼠标位置直接落地，指向模式要求鼠标悬停在同群交战敌人上，手动模式需再点地面。科隆加恩本体和双臂上不自动落地。",
        values = { cursor = "鼠标位置", hover = "指向交战目标", manual = "手动选落点", off = "停用" },
        sorting = {"cursor", "hover", "manual", "off"}, get = cfgGet(key, default), set = cfgSet(key),
    }
end

LiuyueChrono:RegisterRotation("beast_mastery", {
    meta = {
        class = "HUNTER", tab = 1, order = 1, label = "兽王猎",
        sqw = 250, sqwLabel = "猎人250",
        keyTalents = {
            { tab = 1, spellID = 34692, name = "野兽之心" },
            { tab = 1, spellID = 19574, name = "狂野怒火" },
        },
    },
    GroupActions = BMPlan.groupActions,
    ActionEntries = BM_ACTIONS,
    name = "小六月（猎人-兽王）",

    GetDefaultConfig = function()
        return {
            -- 输出开关
            autoHunterMark = true, autoMultiShot = true, autoArcaneShot = true,
            autoTrap = true, autoHaozhu = true, autoKuangyenuhuo = true,
            autoRapidFire = true, rapidFireFirstOnly = false,
            -- 急速
            allowHasteOverlapBloodlust = false, hasteFinalWindow = 25,
            -- 雄鹰快照（默认开）
            smartHawkSnapshot = true, hawkSnapshotUpgradePct = 8,
            -- 爆发
            autoFirstBurst = true, autoEngineeringGlove = true, autoRacialBurst = true,
            trinket13Type = 1, trinket14Type = 1,   -- 1自动识别/2普通/3急速/4不用
            -- 野性呼唤
            bmBaitMode = "cursor", bmTrapMode = "cursor", bmVolleyMode = "hover",
            bmFinish = true, bmSmartWait = true, bmDanger = true,
            bmMendSpare = 65, bmPetFood = false, bmMisdirName = "",
            bmPrepull = true, bmPullHawk = 0, bmPullAspect = 5,
            wildCallMode = 2, wildCallMinTTD = 20,
            -- Boss爆发
            autoBossBurst = true, bossBurstDelay = 4, firstBurstMode = 2, p7SnapshotBurst = true,
            firstBloodlustWait = 10, allowTrashCooldowns = false,
            -- 守护/回蓝
            enableSmartAspect = true, autoDragonhawk = true, autoViperSting = true,
            viperStingManaThreshold = 55, viperStingMinTTD = 15,
            viperManaThreshold = 10, viperRecoveryAmount = 10,
            dragonhawkManaThreshold = 40, manualViperTarget = 80,
            -- DOT/焦点
            serpentStingRefreshRemain = 3, focusSerpentStingRefreshRemain = 3,
            autoFocusDushedingci = false, autoFocusKillShot = true,
            -- 宠物
            petStance = "smart", bmPetAssist = true, bmPassiveOOC = false, summonPetInCombat = true, revivePetInCombat = true,
            mendPetHP = 35,
            -- AOE
            disableAllCleaveNames = "",
            -- TTD门控
            useTargetDeadTime = true, serpentMinTTD = 10, markMinTTD = 25,
            trapMinTTD = 6, porcupineMinTTD = 6, porcupineBossRecastTTD = 2, bestialWrathMinTTD = 10,
            rapidFireMinTTD = 12, burstItemsMinTTD = 15,
            -- 本服特有
            autoBite = true, autoMisdirection = true, orangeBowManual = false,
            smartAOE = true, aoeThreshold = 2, autoBurstNonBoss = false, autoVolley = true,
        }
    end,

    GetOptions = function()
        return Hunter.AddOptions({
            bmHeader = { type = "header", name = "【兽王猎专精设置】", order = 1 },

            hOutput = { type = "header", name = "— 输出开关 —", order = 10 },
            autoHunterMark = { type = "toggle", name = "自动猎人印记", desc = "Boss战自动补猎人印记（受 markMinTTD 门控）", order = 11, get = cfgGet("autoHunterMark", true), set = cfgSet("autoHunterMark") },

            autoMultiShot = { type = "toggle", name = "自动多重射击", desc = "按远程有效目标选择多重。橙弓单体和强制单体档不使用。", order = 12, get = cfgGet("autoMultiShot", true), set = cfgSet("autoMultiShot") },
            autoArcaneShot = { type = "toggle", name = "自动奥术射击", desc = "奥术射击填充（走位/无橙弓兜底）", order = 13, get = cfgGet("autoArcaneShot", true), set = cfgSet("autoArcaneShot") },
            autoTrap = { type = "toggle", name = "自动爆炸陷阱", desc = "小怪也可使用爆炸陷阱，萨隆邪铁炸弹仅在允许爆发时附带", order = 14, get = cfgGet("autoTrap", true), set = cfgSet("autoTrap") },
            autoHaozhu = { type = "toggle", name = "自动豪猪诱饵", desc = "首只等首轮远程攻强提升，最多等 6 秒，后续提前 1 秒为豪猪留出公共冷却。强制单体、控场和目标存活时间限制仍生效。", order = 15, get = cfgGet("autoHaozhu", true), set = cfgSet("autoHaozhu") },
            autoKuangyenuhuo = { type = "toggle", name = "自动狂野怒火", desc = "狂野怒火卡CD", order = 16, get = cfgGet("autoKuangyenuhuo", true), set = cfgSet("autoKuangyenuhuo") },
            autoRapidFire = { type = "toggle", name = "自动急速射击", desc = "急速射击作为爆发源之一", order = 17, get = cfgGet("autoRapidFire", true), set = cfgSet("autoRapidFire") },
            rapidFireFirstOnly = { type = "toggle", name = "急速仅首轮", desc = "急速射击只在首轮爆发用（避免与嗜血重叠浪费）", order = 18, get = cfgGet("rapidFireFirstOnly", false), set = cfgSet("rapidFireFirstOnly") },

            hHaste = { type = "header", name = "— 急速错峰 —", order = 20 },
            allowHasteOverlapBloodlust = { type = "toggle", name = "允许急速叠嗜血", desc = "关闭=嗜血期间错峰不叠急速；开启=允许重叠", order = 21, get = cfgGet("allowHasteOverlapBloodlust", false), set = cfgSet("allowHasteOverlapBloodlust") },
            hasteFinalWindow = { type = "range", name = "末轮强制爆发窗%", desc = "目标血量低于此%时解除急速错峰，把爆发打空", min = 10, max = 60, step = 1, order = 22, get = cfgGet("hasteFinalWindow", 25), set = cfgSet("hasteFinalWindow") },

            hHawk = { type = "header", name = "— 雄鹰快照 —", order = 30 },
            smartHawkSnapshot = { type = "toggle", name = "雄鹰智能快照", desc = "维持双鹰。攻强不降低且攻强与暴击综合评分达到提升阈值时提前替换最早一只。", order = 31, get = cfgGet("smartHawkSnapshot", true), set = cfgSet("smartHawkSnapshot") },
            hawkSnapshotUpgradePct = { type = "range", name = "雄鹰升级阈值%", desc = "新鹰评分高出最早一只该百分比才提前换", min = 2, max = 30, step = 1, order = 32, get = cfgGet("hawkSnapshotUpgradePct", 8), set = cfgSet("hawkSnapshotUpgradePct") },

            hBurst = { type = "header", name = "— 爆发源 —", order = 40 },
            autoFirstBurst = { type = "toggle", name = "自动饰品", desc = "自动开13/14号饰品（按分类错峰）", order = 41, get = cfgGet("autoFirstBurst", true), set = cfgSet("autoFirstBurst") },
            autoEngineeringGlove = { type = "toggle", name = "自动工程手套", desc = "自动开10号工程手套（急速类）", order = 42, get = cfgGet("autoEngineeringGlove", true), set = cfgSet("autoEngineeringGlove") },
            autoRacialBurst = { type = "toggle", name = "自动种族爆发", desc = "巨魔狂暴、兽人血性狂怒、矮人石像形态。智能模式下石像形态优先跟首轮爆发，后续冷却转好使用，手套即将就绪时最多等1.5秒。", order = 43, get = cfgGet("autoRacialBurst", true), set = cfgSet("autoRacialBurst") },
            trinket13Type = { type = "select", name = "13号饰品类型", desc = "1自动识别/2普通/3急速/4不用", order = 44, values = { [1]="自动识别", [2]="普通", [3]="急速", [4]="不用" }, get = cfgGet("trinket13Type", 1), set = cfgSet("trinket13Type") },
            trinket14Type = { type = "select", name = "14号饰品类型", desc = "1自动识别/2普通/3急速/4不用", order = 45, values = { [1]="自动识别", [2]="普通", [3]="急速", [4]="不用" }, get = cfgGet("trinket14Type", 1), set = cfgSet("trinket14Type") },

            hWild = { type = "header", name = "— 野性呼唤 —", order = 50 },
            wildCallMode = { type = "select", name = "野性呼唤模式", desc = "宠物自动仅在首领允许爆发时开启自动施放。智能爆发关闭自动施放并配合首轮快照。不用会关闭自动施放。手动保留宠物栏设置，插件不切换也不代放野性呼唤。", order = 51, values = { [1]="宠物自动", [2]="智能爆发", [3]="不用", [4]="手动" }, get = cfgGet("wildCallMode", 2), set = cfgSet("wildCallMode") },
            wildCallMinTTD = { type = "range", name = "野性呼唤最小TTD", desc = "目标剩余存活低于此秒数不放", min = 5, max = 60, step = 1, order = 52, get = cfgGet("wildCallMinTTD", 20), set = cfgSet("wildCallMinTTD") },

            hBoss = { type = "header", name = "— Boss爆发 —", order = 60 },
            autoBossBurst = { type = "toggle", name = "Boss自动爆发", desc = "Boss战自动开爆发", order = 61, get = cfgGet("autoBossBurst", true), set = cfgSet("autoBossBurst") },
            bossBurstDelay = { type = "range", name = "爆发延迟秒", desc = "进战后延迟该秒数再爆发", min = 0, max = 10, step = 1, order = 62, get = cfgGet("bossBurstDelay", 4), set = cfgSet("bossBurstDelay") },
            firstBurstMode = { type = "select", name = "首轮爆发模式", desc = "1积极/2观察嗜血", order = 63, values = { [1]="积极", [2]="观察嗜血" }, get = cfgGet("firstBurstMode", 2), set = cfgSet("firstBurstMode") },
            p7SnapshotBurst = { type = "toggle", name = "P7攻强触发爆发", desc = "观察嗜血期间，达到爆发延迟且攻强较开战前提升至少8%时，提前用非急速饰品、种族爆发和狂野怒火。急速仍遵循原设置。", order = 63.5, get = cfgGet("p7SnapshotBurst", true), set = cfgSet("p7SnapshotBurst") },
            firstBloodlustWait = { type = "range", name = "等嗜血秒数", desc = "观察嗜血模式下最多等该秒数", min = 0, max = 15, step = 1, order = 64, get = cfgGet("firstBloodlustWait", 10), set = cfgSet("firstBloodlustWait") },
            allowTrashCooldowns = { type = "toggle", name = "小怪也开CD", desc = "默认关：非Boss不开长CD爆发", order = 65, get = cfgGet("allowTrashCooldowns", false), set = cfgSet("allowTrashCooldowns") },

            hAspect = { type = "header", name = "— 守护/回蓝 —", order = 70 },
            enableSmartAspect = { type = "toggle", name = "智能守护", desc = "自动龙鹰/蝰蛇守护切换", order = 71, get = cfgGet("enableSmartAspect", true), set = cfgSet("enableSmartAspect") },
            autoDragonhawk = { type = "toggle", name = "多重蝰蛇舞", desc = "多重发射后短切蝰蛇回蓝再返龙鹰", order = 72, get = cfgGet("autoDragonhawk", true), set = cfgSet("autoDragonhawk") },
            autoViperSting = { type = "toggle", name = "蝰蛇钉刺吸蓝", desc = "对有蓝Boss施放蝰蛇钉刺吸蓝", order = 73, get = cfgGet("autoViperSting", true), set = cfgSet("autoViperSting") },
            viperStingManaThreshold = { type = "range", name = "蝰蛇钉刺蓝量%", desc = "蓝低于此值才考虑蝰蛇钉刺吸蓝", min = 30, max = 80, step = 5, order = 74, get = cfgGet("viperStingManaThreshold", 55), set = cfgSet("viperStingManaThreshold") },
            viperStingMinTTD = { type = "range", name = "蝰蛇钉刺最小TTD", desc = "目标存活低于此秒不吸蓝", min = 8, max = 60, step = 1, order = 75, get = cfgGet("viperStingMinTTD", 15), set = cfgSet("viperStingMinTTD") },
            viperManaThreshold = { type = "range", name = "紧急回蓝蓝量%", desc = "蓝≤此值最高优先切蝰蛇持续回蓝", min = 5, max = 20, step = 1, order = 76, get = cfgGet("viperManaThreshold", 10), set = cfgSet("viperManaThreshold") },
            viperRecoveryAmount = { type = "range", name = "紧急回蓝量%", desc = "紧急蝰蛇回蓝目标增量", min = 5, max = 50, step = 1, order = 77, get = cfgGet("viperRecoveryAmount", 10), set = cfgSet("viperRecoveryAmount") },
            dragonhawkManaThreshold = { type = "range", name = "蝰蛇舞蓝量%", desc = "多重蝰蛇舞触发的蓝量区间上限", min = 20, max = 60, step = 5, order = 78, get = cfgGet("dragonhawkManaThreshold", 40), set = cfgSet("dragonhawkManaThreshold") },
            manualViperTarget = { type = "range", name = "手动蝰蛇目标%", desc = "手动蝰蛇接管的蓝量目标", min = 20, max = 100, step = 5, order = 79, get = cfgGet("manualViperTarget", 80), set = cfgSet("manualViperTarget") },

            hDot = { type = "header", name = "— DOT/焦点 —", order = 80 },
            serpentStingRefreshRemain = { type = "range", name = "毒蛇刷新剩余秒", desc = "毒蛇钉刺剩余低于此秒刷新", min = 1, max = 6, step = 0.5, order = 81, get = cfgGet("serpentStingRefreshRemain", 3), set = cfgSet("serpentStingRefreshRemain") },
            focusSerpentStingRefreshRemain = { type = "range", name = "焦点毒蛇刷新秒", desc = "焦点毒蛇钉刺剩余低于此秒刷新", min = 1, max = 6, step = 0.5, order = 82, get = cfgGet("focusSerpentStingRefreshRemain", 3), set = cfgSet("focusSerpentStingRefreshRemain") },
            autoFocusDushedingci = { type = "toggle", name = "自动焦点毒蛇", desc = "默认关闭。开启后只需指定已交战的敌对焦点，按焦点刷新秒数提前续毒。强制单体时暂停。", order = 83, get = cfgGet("autoFocusDushedingci", false), set = cfgSet("autoFocusDushedingci") },
            autoFocusKillShot = { type = "toggle", name = "自动焦点杀戮", desc = "焦点目标<20%时打焦点杀戮射击", order = 84, get = cfgGet("autoFocusKillShot", true), set = cfgSet("autoFocusKillShot") },

            hPet = { type = "header", name = "— 宠物 —", order = 90 },
            petStance = { type = "select", name = "宠物姿态", desc = "智能沿用循环的宠物指令。主动优先指挥宠物攻击。手动保留玩家对宠物攻击、跟随和自动施法的控制。被动和跟随暂停补攻、野性呼唤和杀戮命令，仍可治疗宠物。战斗中修改将在脱战后生效。", order = 91, width = "normal", values = { smart = "智能", aggressive = "主动", passive = "被动", follow = "跟随", manual = "手动" }, sorting = { "smart", "aggressive", "passive", "follow", "manual" }, get = function() return LiuyueChrono:GetSpecConfig("petStance") or "smart" end, set = function(_, v) LiuyueChrono:SetSpecConfig("petStance", v) end },
            bmPetAssist = { type = "toggle", name = "宠物补攻提示", desc = "宠物停手或打错目标时，补发一次攻击当前交战目标的指令。被动、跟随和手动姿态不补攻。", order = 91.1, get = cfgGet("bmPetAssist", true), set = cfgSet("bmPetAssist") },
            bmPassiveOOC = { type = "toggle", name = "脱战被动提示", desc = "开启脱战准备巡检且姿态为智能时，脱战按键可将宠物切为被动，倒数期间跳过。进战后仍按补攻设置执行。", order = 91.2, get = cfgGet("bmPassiveOOC", false), set = cfgSet("bmPassiveOOC") },
            summonPetInCombat = { type = "toggle", name = "战斗中召唤宠物", desc = "无宠物时战斗中召唤", order = 92, get = cfgGet("summonPetInCombat", true), set = cfgSet("summonPetInCombat") },
            revivePetInCombat = { type = "toggle", name = "战斗中复活宠物", desc = "宠物死亡时战斗中复活", order = 93, get = cfgGet("revivePetInCombat", true), set = cfgSet("revivePetInCombat") },
            mendPetHP = { type = "range", name = "紧急治疗宠物血量%", desc = "宠物血量低于或等于该比例且没有治疗效果时优先治疗。", min = 10, max = 80, step = 5, order = 94, get = cfgGet("mendPetHP", 35), set = cfgSet("mendPetHP") },

            hTtd = { type = "header", name = "— TTD门控/收尾 —", order = 100 },
            useTargetDeadTime = { type = "toggle", name = "启用TTD门控", desc = "按各技能minTTD判目标活得够久才放；关闭则不门控", order = 101, get = cfgGet("useTargetDeadTime", true), set = cfgSet("useTargetDeadTime") },
            serpentMinTTD = { type = "range", name = "毒蛇最小TTD", desc = "", min = 3, max = 30, step = 1, order = 102, get = cfgGet("serpentMinTTD", 10), set = cfgSet("serpentMinTTD") },
            markMinTTD = { type = "range", name = "印记最小TTD", desc = "", min = 5, max = 60, step = 1, order = 103, get = cfgGet("markMinTTD", 25), set = cfgSet("markMinTTD") },
            trapMinTTD = { type = "range", name = "陷阱最小TTD", desc = "", min = 0, max = 30, step = 1, order = 104, get = cfgGet("trapMinTTD", 6), set = cfgSet("trapMinTTD") },
            porcupineMinTTD = { type = "range", name = "豪猪最小TTD", desc = "控制首只豪猪和小怪战斗的目标最短存活时间。", min = 0, max = 30, step = 1, order = 105, get = cfgGet("porcupineMinTTD", 6), set = cfgSet("porcupineMinTTD") },
            porcupineBossRecastTTD = { type = "range", name = "首领补豪猪最小TTD", desc = "从第二只豪猪开始，目标预计存活时间需达到设定值。开启 P7 首领规则且预估可靠时，续放还需留出落地和两次稳固的时间，王子至少 4 秒。", min = 0, max = 30, step = 1, order = 105.5, get = cfgGet("porcupineBossRecastTTD", 2), set = cfgSet("porcupineBossRecastTTD") },
            bestialWrathMinTTD = { type = "range", name = "狂野怒火最小TTD", desc = "", min = 3, max = 30, step = 1, order = 106, get = cfgGet("bestialWrathMinTTD", 10), set = cfgSet("bestialWrathMinTTD") },
            rapidFireMinTTD = { type = "range", name = "急速最小TTD", desc = "", min = 3, max = 40, step = 1, order = 107, get = cfgGet("rapidFireMinTTD", 12), set = cfgSet("rapidFireMinTTD") },
            burstItemsMinTTD = { type = "range", name = "爆发饰品最小TTD", desc = "", min = 3, max = 60, step = 1, order = 108, get = cfgGet("burstItemsMinTTD", 15), set = cfgSet("burstItemsMinTTD") },

            hAoe = { type = "header", name = "— AOE —", order = 110 },
            disableAllCleaveNames = { type = "input", name = "AOE排除名单", desc = "多重/豪猪排除的怪物名称，逗号分隔", order = 112, get = cfgGet("disableAllCleaveNames", ""), set = cfgSet("disableAllCleaveNames") },

            hLocal = { type = "header", name = "— 本服特有 —", order = 120 },
            autoBite = { type = "toggle", name = "撕咬自动管理", desc = "优先叠满巨兽之力。三层时若集中值和续层时间充足，允许多打一次普通撕咬。仅管理会两种撕咬的宠物，手动姿态不干预。", order = 121, get = cfgGet("autoBite", true), set = cfgSet("autoBite") },
            autoMisdirection = { type = "toggle", name = "自动误导", desc = "按误导目标设置施放。选坦克或指定队员时保留当前焦点。", order = 122, get = cfgGet("autoMisdirection", true), set = cfgSet("autoMisdirection") },
            orangeBowManual = { type = "toggle", name = "橙弓P5手动", desc = "有橙弓时站桩单体不打奥术（P5分支）", order = 123, get = cfgGet("orangeBowManual", false), set = cfgSet("orangeBowManual") },
            smartAOE = { type = "toggle", name = "智能AOE", desc = "根据同群交战目标和首领部件计数判断群攻。默认三目标优先多重，达到乱射最低目标数后考虑乱射。", order = 124, get = cfgGet("smartAOE", true), set = cfgSet("smartAOE") },
            aoeThreshold = { type = "range", name = "AOE敌人数阈值", desc = "智能群攻的最低有效目标数。调高会延后群攻，乱射还需达到独立设置的最低目标数。", min = 2, max = 10, step = 1, order = 125, get = cfgGet("aoeThreshold", 2), set = cfgSet("aoeThreshold") },
            bmTimingHeader = { type = "header", name = "— 循环时机与地面技能 —", order = 126 },
            bmSmartWait = { type = "toggle", name = "稳固让位", desc = "为即将就绪的杀戮射击、爆炸陷阱和豪猪留出时间。玛克扎尔王子进入斩杀期后，若能多命中一发杀戮射击则优先打出。关闭后仍保留豪猪基础续放保护。", order = 127, get = cfgGet("bmSmartWait", true), set = cfgSet("bmSmartWait") },
            bmDanger = { type = "toggle", name = "危险读条预判", desc = "首领策略开启时，预判烈焰喷射、大地震颤等机制，避免新读稳固或乱射。已开始的引导不中断。", order = 128, get = cfgGet("bmDanger", true), set = cfgSet("bmDanger") },
            bmFinish = { type = "toggle", name = "首领收尾爆发", desc = "可靠预计首领剩余 2 至 20 秒时，允许提前释放已开启的爆发和饰品。仍遵守总开关、技能开关和机制限制。", order = 129, get = cfgGet("bmFinish", true), set = cfgSet("bmFinish") },
            bmBaitMode = GroundOption("bmBaitMode", "豪猪诱饵落点", 130, "cursor"),
            bmTrapMode = GroundOption("bmTrapMode", "爆炸陷阱落点", 131, "cursor"),
            bmMendSpare = { type = "range", name = "空档治疗宠物血量%", desc = "宠物血量低于或等于该比例时，利用输出空档补治疗。0 关闭，紧急治疗独立生效。", min = 0, max = 90, step = 5, order = 133, get = cfgGet("bmMendSpare", 65), set = cfgSet("bmMendSpare") },
            bmPrepull = { type = "toggle", name = "兽王倒数准备", desc = "控制倒数期间的龙鹰、猎人印记、误导、预铺陷阱、雄鹰和稳固。关闭保留各项秒数，倒数药水仍由公共设置控制。", order = 151.9, get = cfgGet("bmPrepull", true), set = cfgSet("bmPrepull") },
            bmPetFood = { type = "toggle", name = "团本宠物小吃", desc = "仅在团队副本脱战且没有开怪倒数时，为缺少食物增益的存活宠物使用香辣猛犸小吃。会消耗背包物品。", order = 134, get = cfgGet("bmPetFood", false), set = cfgSet("bmPetFood") },
        }, "moving")
    end,

    GetNextSpell = ValidatedRotation,

    OnActivate = function() EnableBMEvents() end,
    OnDeactivate = function() Manager:UnregisterAllEvents() end,
})

end  -- BM_Register

BM_Register()
