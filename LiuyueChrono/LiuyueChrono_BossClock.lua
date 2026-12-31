-- ============================================================
-- 小六月·时光 · 首领战斗计时（BossClock）
--
-- 为什么需要：战斗时间（combatTime）从「进战第一帧」算起，但有些首领会
--   · 开场动画/前置演出就已经进战（布鲁塔卢斯）
--   · 前期有一大段 WCL 不计分的杂兵阶段（锋鳞 P1 修炮台+小怪、托里姆 P1 通道）
-- 于是「进战第 N 秒」和「真正打首领第 N 秒」差出几十秒到两分钟，
-- 所有按战斗时间锚定的时间轴（消失窗口、爆发窗口）都会错位。
--
-- 本模块提供第二种计时：**首领首次受到伤害的时点**（boss first-damage time）
--   这就是 WCL 的有效战斗口径：boss 挨打才算开始，之前的演出/杂兵都不计。
--   · Time()      → 首领首次挨打以来秒数（未开始返回 0）
--   · IsEngaged() → 首领是否已经挨过打
--   · SinceCombat() → 进战以来秒数（原始口径，保留兼容）
--   · Offset()    → 首伤相对进战的偏移（= 前置阶段长度）
--
-- 判定「首领开始挨打」＝ 用 COMBAT_LOG_EVENT_UNFILTERED 抓「伤害事件目标 == 首领GUID」，
--   **且伤害来源必须属于玩家阵营（自己/队友/宠物/图腾）**——单纯 NPC 互殴（例如 SWP 前置
--   两个首领对打的剧情）不算，否则会在剧情阶段就误开始计时。
--   兜底：若首次识别到首领时其血量已不是满血（插件加载晚了），立即视为已开始。
-- 首领GUID识别：encounterID / BossStrats 别名表 → 目标即首领时记下 UnitGUID
-- ============================================================
local _, LiuyueChrono = ...

local BC = {}
LiuyueChrono.BossClock = BC

local MIN_BOSS_HP = 1.0e6      -- 首领血量下限（低于此视为杂兵）
local ENGAGE_GRACE = 2.0       -- 交战判定迟滞（秒），防目标切换抖动

BC.combatAt = nil              -- 进战时点（GetTime 口径）
BC.engageAt = nil              -- 首领交战时点
BC.encID = nil                 -- 交战首领的 encounterID
BC.bossName = nil              -- 交战首领名（用于日志）
BC.bossGUID = nil              -- 首领 GUID（抓伤害事件用）
BC.engageReason = nil          -- "damage" / "hp-missing"
BC._lastCheck = 0
BC._graceUntil = nil

local function InCombat()
    return UnitAffectingCombat("player") and true or false
end

--- 当前目标是否能识别为首领；返回 encID（识别不了返回 nil）
local function TargetEncID()
    local BS = LiuyueChrono.BossStrats
    if not BS then return nil end
    -- ① encounterID（最可靠，事件层会写）
    local enc = LiuyueChrono.currentEncounterID
    if enc and enc > 0 then return enc end
    -- ② 目标名 → 别名表
    if not UnitExists("target") then return nil end
    local name = UnitName("target")
    if not name then return nil end
    local idx = BS.AliasIndex and BS.AliasIndex[name]
    if idx then return idx end
    return nil
end

--- 目标是否“像首领”（可攻击 + 存活 + 血量量级够）
local function LooksLikeBoss()
    if not UnitExists("target") then return false end
    if not UnitCanAttack("player", "target") then return false end
    if UnitIsDead("target") then return false end
    local maxHp = UnitHealthMax("target") or 0
    if maxHp < MIN_BOSS_HP then return false end
    return true
end

--- 每帧轻量维护（由 Rotation 调 Update，或自带的 OnUpdate 节流）
function BC:Update()
    local now = GetTime()
    if now - (self._lastCheck or 0) < 0.2 then return end
    self._lastCheck = now

    if not InCombat() then
        -- 脱战：整体复位
        if self.combatAt or self.engageAt then
            if LiuyueChrono.DebugLog and self.engageAt then
                LiuyueChrono:DebugLog("BOSSCLOCK", "脱战复位 交战时点偏移=%.1fs boss=%s",
                    (self.engageAt - (self.combatAt or self.engageAt)), tostring(self.bossName))
            end
        end
        self.combatAt, self.engageAt, self.encID, self.bossName = nil, nil, nil, nil
        self.bossGUID, self.engageReason = nil, nil
        self._graceUntil = nil
        return
    end

    if not self.combatAt then
        self.combatAt = now
        if LiuyueChrono.DebugLog then
            LiuyueChrono:DebugLog("BOSSCLOCK", "进战，开始等首领交战")
        end
    end

    if self.engageAt then return end   -- 已开始计时，不再判定

    -- ① 目标能映射到首领时，记下它的 GUID（后面抓伤害事件用）
    local enc = TargetEncID()
    if enc and UnitExists("target") and UnitCanAttack("player", "target") then
        local guid = UnitGUID("target")
        if guid then
            self.bossGUID = guid
            self.encID = self.encID or enc
            self.bossName = self.bossName or UnitName("target")
        end
    end

    -- ② 兜底：插件加载晚了，首次看到首领就不是满血 → 直接认定已开始
    if self.bossGUID and UnitGUID("target") == self.bossGUID then
        local hp, maxHp = UnitHealth("target") or 0, UnitHealthMax("target") or 0
        -- 【11-09】还要求玩家已在首领仇恨表上：剧情阶段 NPC 对打把首领打掉血时，
        --   玩家没有仇恨，不会误判为开打。
        local hasThreat = (UnitThreatSituation and (UnitThreatSituation("player", "target") or 0) >= 1)
        if maxHp > MIN_BOSS_HP and hp > 0 and hp < maxHp - 1 and hasThreat then
            self.engageAt = now
            self.engageReason = "hp-missing"
            if LiuyueChrono.DebugLog then
                LiuyueChrono:DebugLog("BOSSCLOCK", "首次识别 %s 时已掉血(%d/%d) → 立即开始计时",
                    tostring(self.bossName), hp, maxHp)
            end
        end
    end
end

--- 首领交战以来秒数；未交战返回 0
function BC:Time()
    if not self.engageAt then return 0 end
    return GetTime() - self.engageAt
end

function BC:IsEngaged()
    return self.engageAt ~= nil
end

--- 进战以来秒数（原始口径）
function BC:SinceCombat()
    if not self.combatAt then return 0 end
    return GetTime() - self.combatAt
end

--- 前置阶段长度（交战 - 进战）；未交战返回 nil
function BC:Offset()
    if not (self.engageAt and self.combatAt) then return nil end
    return self.engageAt - self.combatAt
end

function BC:EncID()
    return self.encID
end

--- 给场景时间轴用：strategy 里配了 timelineAnchor = "boss" 就返回首领时间，否则返回原战斗时间
function BC:ClockFor(strategy, combatTime)
    if strategy and strategy.timelineAnchor == "boss" and self:IsEngaged() then
        return self:Time()
    end
    return combatTime
end

-- ============ 首伤检测：战斗日志伤害事件（目标 == 首领GUID） ============
local cleu = CreateFrame("Frame")
cleu:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")
cleu:SetScript("OnEvent", function(_, _, ...)
    if BC.engageAt or not BC.bossGUID then return end
    local subevent = select(2, ...)
    if not subevent then return end
    -- 只关心“对首领造成伤害”的事件
    if subevent ~= "SWING_DAMAGE" and subevent ~= "SPELL_DAMAGE" and subevent ~= "SPELL_PERIODIC_DAMAGE"
        and subevent ~= "RANGE_DAMAGE" and subevent ~= "DAMAGE_SPLIT" and subevent ~= "SPELL_BUILDING_DAMAGE"
        and subevent ~= "SWING_DAMAGE_LANDED" then
        return
    end
    -- CLEU 参数顺序：1时间 2子事件 3hideCaster 4源GUID 5源名 6源标记 7源团队标记
    --               8目标GUID 9目标名 10目标标记 11目标团队标记 12伤害量 …
    local destGUID = select(8, ...)
    if destGUID ~= BC.bossGUID then return end
    -- 【11-09】只认玩家阵营造成的伤害：排除剧情里 NPC 打 NPC（SWP 前置对打等）
    --   COMBATLOG_OBJECT_AFFILIATION_MINE=0x1 / PARTY=0x2 / RAID=0x4 / CONTROL_PLAYER=0x100
    local sourceFlags = select(6, ...) or 0
    local GROUP_MASK = 0x00000001 + 0x00000002 + 0x00000004 + 0x00000100
    local isGroup = false
    if bit and bit.band then
        isGroup = bit.band(sourceFlags, GROUP_MASK) ~= 0
    else
        isGroup = true   -- 兜底：没有 bit 库时退回旧行为
    end
    if not isGroup then return end
    local amount = select(12, ...) or 0
    if type(amount) ~= "number" or amount <= 0 then return end
    BC.engageAt = GetTime()
    BC.engageReason = "damage"
    if LiuyueChrono.DebugLog then
        LiuyueChrono:DebugLog("BOSSCLOCK", "首领首伤确认：%s 前置偏移=%.1fs",
            tostring(BC.bossName), BC.engageAt - (BC.combatAt or BC.engageAt))
    end
end)

--- 诊断输出
function BC:Status()
    return string.format("进战=%s 首伤=%s 偏移=%s 首领=%s(%s)",
        self.combatAt and string.format("%.1fs", self:SinceCombat()) or "—",
        self.engageAt and string.format("%.1fs", self:Time()) or "等待首伤",
        self:Offset() and string.format("%.1fs", self:Offset()) or "—",
        tostring(self.bossName or "—"), tostring(self.engageReason or "-"))
end

return BC
