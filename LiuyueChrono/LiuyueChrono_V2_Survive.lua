-- ============================================================
-- LiuyueChrono V2 · 生存组
--
-- 三件事（都是"平台级、全专精共用"，不需要改 30 个循环文件）：
--   1) 停手条件：进食 / 饮水 / 假死 / 影遁 / 上马 → 返回空宏席位，
--      不再平砍、不再喝药（旧行为会退回 /startattack，喝水时按一下就开始平砍）。
--   2) 自动治疗石：血量 ≤ 阈值且背包有治疗石、不在 CD 时，优先于循环施放
--      （走 RotationButton 公共席位 -231）。
--   3) OT 判定：供专精查询"我是不是 OT 了"（保命技能选择仍按专精实现）。
--
-- 所有阈值都在 LiuyueChronoCommunityDB.v2.survive 里，默认保守（治疗石关闭）。
-- ============================================================
local _, LiuyueChrono = ...

local V2 = LiuyueChrono.V2
if not V2 then return end

local Survive = {}
V2.Survive = Survive

-- 公共席位：治疗石（/use 多档串联，先命中的一档生效）
Survive.HealthstoneActionID = -231
Survive.IdleActionID = -761       -- RotationButton 的"空宏"席位（#showtooltip 无动作）

-- 停手类 buff/形态（名字 + ID 双轨，中文客户端按名字，其他客户端按 ID 兜底）
-- 注意 ids 必须是"集合"（[spellID]=true），不能写成数组——hasBuffNameOrID 按 ID 直接查表
local REST_BUFFS = {
    {
        names = { "进食", "Food" },
        ids = { [433] = true, [2639] = true, [29703] = true, [33255] = true },
    },
    {
        names = { "饮水", "Drink" },
        ids = { [430] = true, [431] = true, [432] = true, [1137] = true, [22734] = true, [27094] = true },
    },
}
local FAKE_DEATH_IDS = { [5384] = true }        -- 假死
local SHADOWMELD_IDS = { [58984] = true }       -- 影遁

-- 背包扫描缓存（治疗石档位多，按名字扫一次缓存 2s）
local HS_CACHE = { at = 0, ready = false, itemID = nil }
local HS_SCAN_INTERVAL = 2.0
local BAG_SLOTS = 23 * 4 -- 0..4 号背包，每包最多 23 格

local function now() return GetTime() end

-- ============================================================
-- 停手条件
-- ============================================================
local function hasBuffNameOrID(nameList, idList)
    -- 注意（2026-10-28 实测）：本客户端 UnitBuff 第二参**只接受数字索引**，
    -- 传名字会崩在 C_UnitAuras.GetBuffDataByIndex 的参数范围检查上。
    -- 统一改成索引扫描（最多 40 个），名字和 ID 在同一轮里比对。
    for i = 1, 40 do
        local nm, _, _, _, _, _, _, _, _, spellID = UnitBuff("player", i)
        if not nm then break end
        if idList and spellID and idList[spellID] then return true end
        if nameList then
            for k = 1, #nameList do
                if nm == nameList[k] then return true end
            end
        end
    end
    return false
end

-- 返回停手原因（字符串）或 nil
-- 0.2s 缓存：GetNextSpell 每次评估都会问一次，避免重复扫 32 个 buff
Survive._stopAt = 0
Survive._stopReason = nil
Survive._stopCached = false

function Survive:StopReason()
    local t = now()
    if self._stopCached and (t - self._stopAt) < 0.2 then
        return self._stopReason
    end
    self._stopCached = true
    self._stopAt = t
    self._stopReason = nil
    -- 【11-18】把停手原因交给按钮显示（原来只显示「宏动作(-761)」看不出在停什么）
    if LiuyueChrono then LiuyueChrono._idleStopReason = nil end
    local cfg = V2:Config()
    if not (cfg.survive and cfg.survive.stopOnRest ~= false) then
        return nil
    end
    if IsMounted and IsMounted() then self._stopReason = "上马" if LiuyueChrono then LiuyueChrono._idleStopReason = "上马" end return self._stopReason end
    -- 假死 / 影遁：按索引扫（ID 判定最稳）
    for i = 1, 32 do
        local nm, _, _, _, _, _, _, _, _, spellID = UnitBuff("player", i)
        if not nm then break end
        if spellID and (FAKE_DEATH_IDS[spellID] or SHADOWMELD_IDS[spellID]) then
            self._stopReason = (spellID == 5384) and "假死" or "影遁"
            if LiuyueChrono then LiuyueChrono._idleStopReason = self._stopReason end
            return self._stopReason
        end
        if nm == "假死" or nm == "影遁" then
            self._stopReason = nm
            if LiuyueChrono then LiuyueChrono._idleStopReason = nm end
            return self._stopReason
        end
    end
    -- 进食 / 饮水
    for _, group in ipairs(REST_BUFFS) do
        if hasBuffNameOrID(group.names, group.ids) then
            self._stopReason = group.names[1]
            if LiuyueChrono then LiuyueChrono._idleStopReason = group.names[1] end
            return self._stopReason
        end
    end
    return nil
end

function Survive:ShouldIdle()
    return self:StopReason() ~= nil
end

-- ============================================================
-- 自动治疗石
-- ============================================================
local function scanHealthstone()
    local t = now()
    if t - HS_CACHE.at < HS_SCAN_INTERVAL then return HS_CACHE end
    HS_CACHE.at = t
    HS_CACHE.ready = false
    HS_CACHE.itemID = nil
    for bag = 0, 4 do
        for slot = 1, 23 do
            local itemID = GetContainerItemID and GetContainerItemID(bag, slot)
            if itemID then
                local nm = GetItemInfo(itemID)
                if nm and (nm:find("治疗石") or nm:lower():find("healthstone")) then
                    HS_CACHE.ready = true
                    HS_CACHE.itemID = itemID
                    return HS_CACHE
                end
            end
        end
    end
    return HS_CACHE
end
Survive.scanHealthstone = scanHealthstone

function Survive:HealthstoneReady()
    local hs = scanHealthstone()
    if not hs.ready then return false end
    if hs.itemID then
        local start, duration = GetItemCooldown(hs.itemID)
        if start and duration and duration > 0 and (start + duration) > now() then
            return false
        end
    end
    return true
end

-- 需要立刻交的"救命动作"：目前只有治疗石；返回 actionID 或 nil
function Survive:GetUrgentAction()
    local cfg = V2:Config()
    local sv = cfg.survive
    if not (sv and sv.enable ~= false) then return nil end
    local pct = tonumber(sv.healthstonePct) or 0
    if pct <= 0 then return nil end
    if not UnitAffectingCombat("player") then return nil end
    local hp = UnitHealth("player") / math.max(1, UnitHealthMax("player")) * 100
    if hp > pct then return nil end
    if not self:HealthstoneReady() then return nil end
    return self.HealthstoneActionID
end

-- ============================================================
-- OT 判定（供专精查询）
-- ============================================================
-- 3 = 当前目标正在攻击我（坦克正常；非坦克即 OT）
function Survive:IsOT()
    if not UnitExists("target") then return false end
    local sit = UnitThreatSituation and UnitThreatSituation("player", "target")
    return sit == 3
end

function Survive:OtMode()
    local cfg = V2:Config()
    return (cfg.survive and cfg.survive.otMode) or "none"
end

-- OT 停手：抢到仇恨就停输出（DPS 保命最通用的一招，全职业共用）。
--   none   = 不处理（默认，行为不变）
--   target = 我对当前目标 OT 时停手
--   any    = 猎人、法师额外检查周围交战敌人，其余沿用 target
-- 坦克专精请保持 none，否则会被自己的仇恨判定卡死。

-- ============================================================
-- OT 技能回退链（2026-11-02，源自圣光之花猎人「OT技能1/2」设计）
--   判定 OT 后优先用降仇恨技能，不可用才真正停手
-- ============================================================
local OT_FALLBACK = {
    HUNTER      = { 5384, 19263 },   -- 假死 → 威慑
    ROGUE       = { 1856 },          -- 消失
    WARLOCK     = { 29858 },         -- 灵魂碎裂
    PRIEST      = { 586 },           -- 渐隐
    DRUID       = { 8998 },          -- 畏缩
    PALADIN     = { 1022 },          -- 保护之手（给自己/队友减伤，顺带降威胁）
}

-- 返回当前可用的第一个降仇恨法术 ID（都没 CD 好就返回 nil → 调用方回落到停手）
function Survive:OtFallbackSpells()
    local _, cls = UnitClass("player")
    return cls and OT_FALLBACK[cls] or nil
end

function Survive:OtFallbackSpell(readyFn)
    local list = self:OtFallbackSpells()
    if not list then return nil end
    for i = 1, #list do
        local sid = list[i]
        if not readyFn or readyFn(sid) then return sid end
    end
    return nil
end

function Survive:ShouldIdleForOT()
    local cfg = V2:Config()
    local sv = cfg.survive
    if not (sv and sv.enable ~= false) then return false end
    local mode = sv.otMode or "none"
    if mode ~= "target" and mode ~= "any" then return false end
    if not UnitAffectingCombat("player") then return false end
    local H=LiuyueChrono.Hunter
    if H and H.Threat and select(2,UnitClass("player"))=="HUNTER"
        and not (LiuyueChrono.WAHost and LiuyueChrono.WAHost:IsWA()) then return H.Threat(mode) end
    return self:IsOT()
end

-- ============================================================
-- 诊断
-- ============================================================
function Survive:Diagnose()
    local cfg = V2:Config()
    local sv = cfg.survive or {}
    local lines = {}
    lines[#lines + 1] = string.format("停手：%s　当前停手原因：%s",
        sv.stopOnRest ~= false and "开" or "关", self:StopReason() or "无")
    -- OT 回退链（本职业有哪些降仇恨技能）
    local otList = self:OtFallbackSpells()
    if otList then
        local names = {}
        for _, sid in ipairs(otList) do
            local nm = GetSpellInfo(sid)
            if nm then names[#names + 1] = nm end
        end
        lines[#lines + 1] = "OT 回退：" .. (#names > 0 and table.concat(names, " → ") or "本职业无")
    end
    lines[#lines + 1] = string.format("治疗石：阈值 %s%%　背包：%s　可交：%s",
        tostring(sv.healthstonePct or 0), scanHealthstone().ready and "有" or "无",
        self:HealthstoneReady() and "是" or "否")
    lines[#lines + 1] = string.format("OT：%s（模式 %s）",
        self:IsOT() and "是" or "否", tostring(sv.otMode or "none"))
    return lines
end
