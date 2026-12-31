-- ============================================================
-- LiuyueChrono V2 · 敌人收集器（三源合一 + 分级 + AOE 黑名单）
--
-- 解决的问题：
--   1) "左右手（科隆加恩）这类多部件 BOSS 不 AOE"：部件常不占 boss1-5 令牌、
--      名字也不在 BOSS 名单里，只靠姓名板会漏 → 这里把 boss 框架部件与
--      队友/团队目标并入同一份快照，按 GUID 去重。
--   2) 各专精各写一套遍历（20+ 份），口径不一致 → 统一成一个 Count。
--   3) AOE 忽略名单只有静态表 → 支持"条件黑名单"（按 buff/血量/阶段）。
--
-- 口径（与 APL 旧实现保持兼容）：
--   * 存活 + UnitCanAttack("player", u) + 非 AOE 忽略名；
--   * 距离：CheckInteractDistance(u,3) ≈8码 或 IsItemInRange(9606,u) ≤10码；
--   * boss 分级：worldboss / UnitLevel==-1（骷髅级）/ 在 BossStrats 名单里；
--   * 结果按 GetTime 分桶缓存（默认 0.15s），事件（进战/换目标）可即时失效。
-- ============================================================
local _, LiuyueChrono = ...

local V2 = LiuyueChrono.V2
if not V2 then return end

local Enemies = {}
V2.Enemies = Enemies

-- 10 码射程物品（LibRangeCheck HarmItems[10]，本服唯一可靠的 8 码以上档）
local RANGE_ITEM_10 = 9606
local MAX_NAMEPLATE_INDEX = 40
local DEFAULT_CACHE = 0.15

-- 性能模式对快照 TTL 的加成（2026-11-02）：低配放宽、高配收紧
local function PerfTtlAdjust(ttl)
    local p = LiuyueChrono.GetConfig and LiuyueChrono:GetConfig("perfPreset")
    if p == "low" then
        if ttl < 0.25 then ttl = 0.25 end
    elseif p == "high" then
        if ttl > 0.10 then ttl = 0.10 end
    end
    return ttl
end

Enemies.SOURCE_NAMEPLATE = "nameplate"
Enemies.SOURCE_BOSS = "boss"
Enemies.SOURCE_PARTY = "party"
Enemies.SOURCE_DIRECT = "direct"

local frame = nil

-- ============================================================
-- 小工具
-- ============================================================
local function now()
    return GetTime()
end

local function inRange(unit)
    if CheckInteractDistance(unit, 3) then return true end
    -- 【11-11】IsItemInRange 在本服受保护：战斗中调用会 ADDON_ACTION_BLOCKED 并污染安全按钮
    if IsItemInRange and not (InCombatLockdown and InCombatLockdown())
        and (select(2, pcall(IsItemInRange, RANGE_ITEM_10, unit)) == true) then return true end
    return false
end

-- boss 名单（中文名）：BossStrats 的 name + aliases，惰性构建
local bossNameSet = nil
local function GetBossNameSet()
    if bossNameSet then return bossNameSet end
    bossNameSet = {}
    local BS = LiuyueChrono.BossStrats
    local all = BS and BS.Strategies
    if type(all) == "table" then
        for _, st in pairs(all) do
            if type(st) == "table" then
                if st.name then bossNameSet[st.name] = true end
                if type(st.aliases) == "table" then
                    for _, nm in ipairs(st.aliases) do
                        if nm then bossNameSet[nm] = true end
                    end
                end
            end
        end
    end
    return bossNameSet
end
Enemies.GetBossNameSet = GetBossNameSet

-- boss 级判定。
-- ⚠️ 绝不能用 UnitLevel == -1：本服（时光服）小怪 UnitLevel 也返回 -1，
--    旧代码 APL 注释里已明确踩过这个坑（会把小怪误判成 BOSS，导致爆发拦不住）。
-- 口径（与 APL:IsTargetBossUnit 对齐，且不依赖目标 token）：
--   ① UnitIsBossMob ② 与 boss1-5 同 GUID ③ 分类 worldboss/rareelite
--   ④ BossStrats 名单（name/aliases） ⑤ 血量地板 200 万（高于特殊小怪上限 100 万）
function Enemies:IsBossClass(unit)
    if not unit or not UnitExists(unit) then return false end
    local policy=LiuyueChrono.TargetPolicy
    if policy and policy.BossIdentity then
        local answer=policy:BossIdentity(unit)
        if answer~=nil then return answer end
    end
    if UnitIsBossMob and UnitIsBossMob(unit) then return true end
    local guid = UnitGUID(unit)
    if guid then
        for i = 1, 5 do
            local b = "boss" .. i
            if UnitExists(b) and UnitGUID(b) == guid then return true end
        end
    end
    local cls = UnitClassification(unit)
    if cls == "worldboss" or cls == "rareelite" then return true end
    local nm = UnitName(unit)
    if nm and GetBossNameSet()[nm] then return true end
    if (UnitHealthMax(unit) or 0) >= 2000000 then return true end
    return false
end

-- AOE 忽略判定：旧 APL.AOE_IGNORE_NAMES + 数据表默认名单 + 用户额外名单 + 条件规则
function Enemies:IsBlacklisted(unit)
    local policy=LiuyueChrono.TargetPolicy
    if policy and policy.IgnoreActor and policy:IgnoreActor(unit,"aoe") then return true end
    local nm = UnitName(unit)
    if not nm then return false end
    local APL = LiuyueChrono.APL
    if APL and APL.AOE_IGNORE_NAMES and APL.AOE_IGNORE_NAMES[nm] then return true end
-- 旧版曾从圣光之花的表中读取，此版本不分发该数据。
    local BL = LiuyueChrono.Blacklists
    if BL and BL.aoeIgnore and BL.aoeIgnore[nm] then return true end
    local cfg = V2:Config()
    local extra = cfg.enemies and cfg.enemies.aoeIgnoreExtra
    if type(extra) == "table" then
        for i = 1, #extra do
            if extra[i] == nm then return true end
        end
    end
    -- 条件黑名单：规则表由专精/数据层注册（rule.test(unit, name) → true 表示忽略）
    local rules = Enemies.conditionalRules
    if type(rules) == "table" then
        for i = 1, #rules do
            local rule = rules[i]
            if type(rule) == "table" and type(rule.test) == "function" then
                local ok, res = pcall(rule.test, unit, nm)
                if ok and res then return true end
            end
        end
    end
    return false
end

-- ============================================================
-- 统一黑名单入口（2026-11-02）
--   各专精一律调这里，不再各自维护名单副本。
--   数据源：LiuyueChrono.Blacklists（圣光之花 1.03 明文）
--           LiuyueChrono.BossStrats（消失/背刺/多目标 名单）
-- ============================================================
local countMode       -- 前置声明：SkipAoeCount 要用，真正的定义在下方

local function BS(key)
    local t = LiuyueChrono.BossStrats
    return (t and t[key]) or {}
end

--- AOE 计数是否忽略该单位（PUG 口径 / WCL 口径由 countMode 决定）
function Enemies:SkipAoeCount(name)
    if not name then return false end
    local BL = LiuyueChrono.Blacklists or {}
    local mode = countMode()
    if mode == "all" then return false end
    if mode == "bossonly" then return false end      -- 由 CountsAsTarget 另行判定
    local list = (BL.aoeIgnoreWCL and mode == "wclstrict") and BL.aoeIgnoreWCL or BL.aoeIgnore
    if list and list[name] then return true end
    local APL = LiuyueChrono.APL
    if APL and APL.AOE_IGNORE_NAMES and APL.AOE_IGNORE_NAMES[name] then return true end
    return false
end

--- 是否值得挂 DOT（圣光之花 dotIgnore）
function Enemies:SkipDot(name)
    if not name then return false end
    local BL = LiuyueChrono.Blacklists or {}
    if BL.dotIgnore and BL.dotIgnore[name] then return true end
    local APL = LiuyueChrono.APL
    if APL and APL.AOE_IGNORE_NAMES and APL.AOE_IGNORE_NAMES[name] then return true end
    return false
end

--- 是否禁止消失/隐身类（圣光之花 VanishBlacklist）
function Enemies:SkipVanish(name)
    return name ~= nil and BS("VanishBlacklist")[name] == true
end

--- 是否禁止打背面/背刺（圣光之花 NoBackList）
function Enemies:SkipBackstab(name)
    return name ~= nil and BS("NoBackList")[name] == true
end

--- 是否多目标战（encounterID）
function Enemies:IsMultiTargetEncounter(encID)
    if not encID then return false end
    return BS("MutiTargetEncounterIDlist")[encID] == true
end

-- ============================================================
-- 计数口径（吸纳圣光之花 WCL 规则，2026-11-02）
--   countMode = "all"      所有单位都算（等于旧行为）
--             = "wcl"      按 Warcraft Logs 口径：排除 WCL 不计入的召唤物/小怪
--             = "bossonly" 只算 BOSS 名单/首领级单位
-- 数据：LiuyueChrono.Blacklists.wcl（81 条）+ BossStrats/BossAbilities 名单
-- ============================================================
countMode = function()
    -- 以 APL 的既有口径为准（APL.aoeFilterMode，默认 wcl）；
    -- V2 配置项与 UI 下拉都会同步这个值，两套口径保持一致。
    local APL = LiuyueChrono.APL
    if APL and APL.aoeFilterMode then return APL.aoeFilterMode end
    local cfg = V2:Config()
    local m = cfg.enemies and cfg.enemies.countMode
    return m or "wcl"
end

-- 该单位是否计入目标数
local function CountsAsTarget(token, name, boss)
    local mode = countMode()
    if mode == "all" then return true end
    if mode == "bossonly" then return boss == true end
    -- "wcl"：WCL 不计入的单位跳过
    local BL = LiuyueChrono.Blacklists
    local list = BL and (BL.aoeIgnoreWCL or BL.wcl)
    if list and name and list[name] then return false end
    return true
end

-- ============================================================
-- 快照：把全部来源扫一遍，GUID 去重
-- ============================================================
local snap = {
    time = -1,
    units = {},        -- array of {token=, guid=, name=, boss=bool, close=bool, src=}
    byGuid = {},
    count = 0,
    closeCount = 0,    -- 近距离数（Count 直接返回，避免每次调用再遍历一遍）
    bossCount = 0,
    sources = {},
}

local function resetSnap()
    snap.time = -1
    snap.units = {}
    snap.byGuid = {}
    snap.count = 0
    snap.closeCount = 0
    snap.bossCount = 0
    snap.sources = {}
end

local function addUnit(token, source)
    if not token or not UnitExists(token) then return end
    -- 性能（2026-10-28）：GUID 去重提到最前。团队里十几个队友往往都盯着同一个 BOSS，
    -- 旧顺序先做 IsDead/CanAttack/Name 再判重，每次重复单位多花 3~4 次 API；
    -- 现在重复单位只花 2 次（Exists + GUID）就返回。
    local guid = UnitGUID(token)
    if not guid or snap.byGuid[guid] then return end
    if UnitIsDead(token) then return end
    if not UnitCanAttack("player", token) then return end
    local name = UnitName(token)
    if name and Enemies:IsBlacklisted(token) then return end
    local rec = {
        token = token,
        guid = guid,
        name = name,
        boss = Enemies:IsBossClass(token),
        close = inRange(token),
        src = source,
    }
    snap.byGuid[guid] = rec
    snap.units[#snap.units + 1] = rec
    snap.count = snap.count + 1
    -- 战术计数按口径过滤（WCL 口径默认开）：只影响 closeCount / bossCount，
    -- 不影响 units 快照本身（其它模块仍能看到全部单位）
    local counted = CountsAsTarget(token, name, rec.boss)
    if counted then
        if rec.close then snap.closeCount = snap.closeCount + 1 end
        if rec.boss then snap.bossCount = snap.bossCount + 1 end
    end
    snap.sources[source] = (snap.sources[source] or 0) + 1
end

local function scanNamePlates()
    local plateFrame = _G.C_NamePlate
    if plateFrame and type(plateFrame.GetNamePlates) == "function" then
        local ok, plates = pcall(plateFrame.GetNamePlates)
        if ok and type(plates) == "table" then
            for _, plate in pairs(plates) do
                local owner = plate and (plate.unitFrame or plate.UnitFrame)
                local token = plate and (plate.namePlateUnitToken or (owner and owner.unit))
                if token and type(token) == "string" and token:find("^nameplate") then
                    addUnit(token, Enemies.SOURCE_NAMEPLATE)
                end
            end
            return
        end
    end
    for i = 1, MAX_NAMEPLATE_INDEX do
        local token = "nameplate" .. i
        if UnitExists(token) then addUnit(token, Enemies.SOURCE_NAMEPLATE) end
    end
end

local function scanBossFrames(cfg)
    if not (cfg.enemies and cfg.enemies.includeBossParts) then return end
    for i = 1, 5 do
        addUnit("boss" .. i, Enemies.SOURCE_BOSS)
    end
    addUnit("target", Enemies.SOURCE_DIRECT)
    addUnit("focus", Enemies.SOURCE_DIRECT)
    if UnitExists("pet") then addUnit("pettarget", Enemies.SOURCE_DIRECT) end
end

local function scanPartyTargets(cfg)
    if not (cfg.enemies and cfg.enemies.includePartyTargets) then return end
    -- 脱战不并入队友目标：避免开怪前/城里有人瞄着怪就把目标数抬高导致误开 AOE
    if UnitAffectingCombat and not UnitAffectingCombat("player") then return end
    local members = GetNumGroupMembers and GetNumGroupMembers() or 0
    if members <= 1 then return end
    local prefix = IsInRaid() and "raid" or "party"
    for i = 1, members - 1 do
        addUnit(prefix .. i .. "target", Enemies.SOURCE_PARTY)
    end
end

-- 收集器是否启用（关闭时调用方必须回落旧口径，不能当成 0）
function Enemies:IsActive()
    local cfg = V2:Config()
    return V2:Enabled() and cfg.enemies ~= nil and cfg.enemies.enable ~= false
end

-- 取快照（带缓存）；force=true 立即重建（换目标/进战等事件用）
function Enemies:Snapshot(force)
    local cfg = V2:Config()
    if not self:IsActive() then
        return snap
    end
    local ttl = PerfTtlAdjust(cfg.enemies.cacheSeconds or DEFAULT_CACHE)
    -- 性能（2026-10-28）：团队里队友目标一多，一次快照要遍历 20+ 个 raidNtarget
    -- （每个单位 2~6 次 API）。团队规模 >10 时放宽缓存到 0.3s，把快照频率压掉一半，
    -- AOE 判定对这种量级的延迟不敏感（0.1s 级差异），但能省下每帧几百次 API。
    local members = GetNumGroupMembers and GetNumGroupMembers() or 0
    if members > 10 and ttl < 0.3 then ttl = 0.3 end
    local t = now()
    if not force and snap.time > 0 and (t - snap.time) < ttl then
        return snap
    end
    resetSnap()
    scanNamePlates()
    scanBossFrames(cfg)
    scanPartyTargets(cfg)
    snap.time = t
    return snap
end

-- ============================================================
-- 对外 API
-- ============================================================

-- 距离内敌对单位数（默认 8/10 码；dist 仅为兼容旧调用，实际档位固定）
-- 直接返回快照里预算好的值：热路径（每次评估都可能问一次）不再遍历
function Enemies:Count(dist)
    self:Snapshot()
    return snap.closeCount
end

-- boss 级单位数（含部件），不看距离：供"场景机制/部件判定"用
-- 当前计数口径（供诊断/面板显示）

-- ============================================================
-- 多线防 ADD（2026-11-02，源自圣光之花 LR_DXFADD）
--   开：只对「已进入战斗」的单位上多线 DOT（防拉怪）
--   关：忽略战斗状态（BOSS 战抢伤害）
-- ============================================================
function Enemies:IsSafeSecondary(unit)
    if not unit or not UnitExists(unit) or UnitIsDead(unit) then return false end
    local policy=LiuyueChrono.TargetPolicy
    if policy and policy.IgnoreActor and policy:IgnoreActor(unit,"dot") then return false end
    local cfg = V2:Config()
    local antiAdd = (cfg.enemies and cfg.enemies.antiAdd) ~= false
    if not antiAdd then return true end
    -- UnitAffectingCombat 对姓名板单位有效；取不到时按"不安全"处理（保守）
    if type(UnitAffectingCombat) ~= "function" then return true end
    return UnitAffectingCombat(unit) and true or false
end

function Enemies:CountMode()
    return countMode()
end

function Enemies:BossClassCount()
    local s = self:Snapshot()
    return s.bossCount
end

-- 遍历：cb(token, rec)
function Enemies:Each(cb)
    local s = self:Snapshot()
    for i = 1, #s.units do
        local rec = s.units[i]
        if cb then cb(rec.token, rec) end
    end
end

-- 当前目标是否 boss 级（含左右手这类部件）
function Enemies:TargetIsBossClass()
    return self:IsBossClass("target")
end

-- 首领识别与练习场景共用。玩家名字、工程诱饵和普通怪物不作为训练木桩。
function Enemies:IsTrainingDummy(unit, name)
    name = name or UnitName(unit)
    if not name or not (name:find("训练假人", 1, true) or name:find("训练木桩", 1, true)
        or name:find("Training Dummy", 1, true) or name == "Raids Dummy"
        or name == "首领木桩" or name == "木桩" or name == "假人"
        or name == "首领假人" or name == "英雄假人" or name == "团队假人") then return false end
    return not (UnitIsPlayer and UnitIsPlayer(unit)) and not (UnitPlayerControlled and UnitPlayerControlled(unit))
end

-- 爆发门控专用的"目标是 BOSS 级"判据。
-- 与 IsBossClass 的区别：**不用 UnitIsBossMob**（本服可能对小怪也返回 true，误差代价太大）、
-- 不用 UnitLevel==-1（本服小怪同样返回 -1）。只信：boss 帧 GUID / worldboss·rareelite /
-- BossStrats 名单 / 血量地板 200 万。宁可偶有漏判（少开一次爆发），也不能小怪误开。
function Enemies:IsBossTarget(unit, strict)
    if not unit or not UnitExists(unit) then return false end
    local policy=LiuyueChrono.TargetPolicy
    if policy and policy.BossIdentity then
        local answer=policy:BossIdentity(unit)
        if answer~=nil then return answer end
    end
    local guid = UnitGUID(unit)
    if guid then
        for i = 1, 5 do
            local b = "boss" .. i
            if UnitExists(b) and UnitGUID(b) == guid then return true end
        end
    end
    local cls = UnitClassification(unit)
    if cls == "worldboss" or (not strict and cls == "rareelite") then return true end
    local nm = UnitName(unit)
    if strict then
        if not nm then return false end
        -- 时光服周年活动，遭遇 ID 由实战存档确认。只认王子本体。
        if LiuyueChrono.currentEncounterID == 3762
            and (nm == "特里斯·黯血王子" or nm == "Prince Tenris Mirkblood") then return true end
        if nm == "拆解者之心" or nm == "Heart of the Deconstructor"
            or self:IsTrainingDummy(unit, nm) then return true end
        local liveBosses = LiuyueChrono.BossAbilities
        local boss = liveBosses and liveBosses.GetBoss and liveBosses:GetBoss(nm)
        if boss then
            local npcID = guid and tonumber(guid:match("^%a+%-%d+%-%d+%-%d+%-%d+%-(%d+)%-"))
            return not boss.npcID or not npcID or boss.npcID == npcID
        end
        return GetBossNameSet()[nm] == true
    end
    if nm and GetBossNameSet()[nm] then return true end
    if (UnitHealthMax(unit) or 0) >= 2000000 then return true end
    return false
end

-- 是否有"值得开爆发"的目标：BOSS 级 / 团本在战中 / 遭遇激活
-- 优先级：APL:IsBossFight（既有权威口径）> 遭遇状态 > boss 帧 > IsBossTarget
function Enemies:HasBossContext()
    local APL = LiuyueChrono.APL
    if APL and APL.IsBossFight then
        local ok, res = pcall(APL.IsBossFight, APL)
        if ok and res then return true end
        -- 注意：APL 说"不是"时不能直接返回 false——它只判当前目标，
        -- 而多部件 BOSS 场景（左右手）当前目标可能是普通部件。
    end
    if V2.state and V2.state.inEncounter then return true end
    if IsEncounterInProgress and IsEncounterInProgress() then return true end
    for i = 1, 5 do
        if UnitExists("boss" .. i) and not UnitIsDead("boss" .. i) then return true end
    end
    return self:IsBossTarget("target")
end

function Enemies:Invalidate()
    snap.time = -1
end

function Enemies:OnEvent(event)
    if event == "PLAYER_ENTERING_WORLD" or event == "PLAYER_REGEN_DISABLED"
        or event == "ENCOUNTER_START" or event == "PLAYER_TARGET_CHANGED" then
        self:Invalidate()
    end
end

-- ============================================================
-- 诊断：/lyc v2 enemies
-- ============================================================
function Enemies:Diagnose()
    local s = self:Snapshot(true)
    local lines = {}
    lines[#lines + 1] = string.format("快照 %d 个单位（近距离 %d，BOSS级 %d）",
        s.count, self:Count(), s.bossCount)
    local srcOrder = { self.SOURCE_NAMEPLATE, self.SOURCE_BOSS, self.SOURCE_PARTY, self.SOURCE_DIRECT }
    local srcLabel = {
        nameplate = "姓名板", boss = "BOSS框架", party = "队友目标", direct = "直接目标",
    }
    local parts = {}
    for _, key in ipairs(srcOrder) do
        parts[#parts + 1] = string.format("%s=%d", srcLabel[key] or key, s.sources[key] or 0)
    end
    lines[#lines + 1] = "来源：" .. table.concat(parts, "  ")
    for i = 1, #s.units do
        local r = s.units[i]
        if r.boss or i <= 12 then
            lines[#lines + 1] = string.format("  %s%s%s", tostring(r.name),
                r.boss and " [BOSS]" or "", r.close and " [近]" or " [远]")
        end
    end
    return lines
end

-- 每 2 秒预热一次（只在有目标时），让计数始终新鲜，避免爆发/取舍瞬间读旧值
frame = CreateFrame("Frame")
frame:RegisterEvent("PLAYER_TARGET_CHANGED")
frame:RegisterEvent("PLAYER_REGEN_DISABLED")
frame:SetScript("OnEvent", function(_, event)
    Enemies:OnEvent(event)
end)

local ticker = 0
function Enemies:OnUpdate(elapsed)
    -- 由 V2_Perf 的统一 tick 驱动；没有驱动时不做事
    ticker = ticker + elapsed
    if ticker < 0.5 then return end
    ticker = 0
    if V2:Enabled() and UnitExists("target") then
        self:Snapshot()
    end
end
