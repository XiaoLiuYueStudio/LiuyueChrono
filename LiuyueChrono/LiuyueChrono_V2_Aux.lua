-- ============================================================
-- LiuyueChrono V2 · 辅助组（多目标 DOT 排序 / 治疗权重 / 驱散优先级）
--
-- 这三个口径原来分散在各专精：每个 DOT 职业自己写一遍"先补哪个"，每个治疗
-- 自己写一遍"先加谁"，驱散则基本没有统一优先级。这里给出平台级实现，
-- 专精只要把候选单位列表传进来即可，规则可配置、行为可诊断。
--
-- 注意：本文件只提供判定与排序，不主动施法——是否施放仍由专精决定。
-- ============================================================
local _, LiuyueChrono = ...

local V2 = LiuyueChrono.V2
if not V2 then return end

local Aux = {}
V2.Aux = Aux

local function now() return GetTime() end

-- ============================================================
-- 1) 多目标 DOT 排序
-- ============================================================
-- 目标优先级打分（越高越先补 DOT）：
--   BOSS 级 +400，精英 +150，血量厚的 +0~100，存活时间越短越靠前
--   （快死的目标补 DOT 不划算，FOHL 也是类似口径）
function Aux:EnemyScore(unit)
    local E = V2.Enemies
    local score = 0
    local isBoss = E and E.IsBossClass and E:IsBossClass(unit)
    if isBoss then score = score + 400 end
    local cls = UnitClassification(unit)
    if cls == "elite" or cls == "rareelite" then score = score + 150 end
    local maxHP = UnitHealthMax(unit) or 0
    if maxHP > 0 then
        score = score + math.min(100, maxHP / 100000)
    end
    return score
end

-- 需要补哪个目标的 DOT：
--   units      候选单位数组（token 列表）
--   remainFn   function(unit) → 该目标当前 DOT 剩余秒数（0/nil=没有）
--   minRemain  剩余低于该秒数视为"该补"（默认 1.5s 的施法窗口）
-- 返回：unit, score（没有候选返回 nil）
function Aux:PickDotTarget(units, remainFn, minRemain)
    if type(units) ~= "table" or type(remainFn) ~= "function" then return nil end
    minRemain = minRemain or 1.5
    local bestUnit, bestScore = nil, -1
    local E = V2 and V2.Enemies
    for i = 1, #units do
        local u = units[i]
        -- 多线防 ADD（圣光之花 LR_DXFADD）：开启时只考虑已进入战斗的单位，
        -- 避免把中立怪/隔壁小怪拉进战斗；关闭则忽略战斗状态（BOSS 战抢伤害）
        -- 目标策略：不值得上 DOT 的单位（短命召唤物等）直接跳过
        local TPd = LiuyueChrono.TargetPolicy
        local dotOK = true
        if TPd and TPd.ShouldDot then
            local okD, resD = pcall(TPd.ShouldDot, TPd, UnitName(u))
            dotOK = (not okD) or (resD ~= false)
        end
        if UnitExists(u) and not UnitIsDead(u) and dotOK
            and not (E and E.IsSafeSecondary and not E:IsSafeSecondary(u)) then
            local remain = tonumber(remainFn(u)) or 0
            if remain < minRemain then
                local score = self:EnemyScore(u)
                -- 剩余越少越优先（缺 DOT 直接置顶）
                score = score + (remain <= 0 and 50 or (minRemain - remain) * 10)
                if score > bestScore then
                    bestScore = score
                    bestUnit = u
                end
            end
        end
    end
    return bestUnit, bestScore
end

-- ============================================================
-- 2) 治疗权重评分
-- ============================================================
-- 权重 = 缺失血量比例 × 角色系数 × 紧急系数：
--   * 坦克 ×1.35（倒坦比起量更重要）
--   * 正在被多目标攻击 ×1.15
--   * 低于 30% 额外 ×1.3（保命优先）
--   * 有"致死/重伤"类 debuff ×1.2（可注册）
-- 返回 0~1000 的分数。
Aux.healRoles = { [1] = 1.35, [2] = 1.0, [3] = 1.0, [4] = 1.0 } -- 1=坦克 2=治疗 3=输出

function Aux:HealWeight(unit)
    if not unit or not UnitExists(unit) or UnitIsDead(unit) then return 0 end
    local maxHP = UnitHealthMax(unit) or 0
    if maxHP <= 0 then return 0 end
    local cur = UnitHealth(unit) or 0
    local missing = (maxHP - cur) / maxHP      -- 0~1
    if missing <= 0.02 then return 0 end
    local score = missing * 1000

    -- 坦克加权：优先用团队角色，拿不到就按职业粗判
    local role = UnitGroupRolesAssigned and UnitGroupRolesAssigned(unit)
    local mult = 1.0
    if role == "TANK" then
        mult = Aux.healRoles[1]
    elseif role == "HEALER" then
        mult = 1.05
    elseif role == nil and V2.Enemies and V2.Enemies.IsBossClass then
        -- 拿不到角色时不做职业猜测（避免把输出当坦克）
        mult = 1.0
    end

    local hpPct = (cur / maxHP) * 100
    if hpPct < 30 then mult = mult * 1.3 end

    -- 正在被攻击（仇恨）加权
    if UnitThreatSituation and UnitThreatSituation(unit) == 3 then
        mult = mult * 1.15
    end
    return score * mult
end

-- 选治疗目标：units 候选列表，返回 unit, weight
function Aux:BestHealTarget(units)
    if type(units) ~= "table" then return nil end
    local bestUnit, bestW = nil, 0
    for i = 1, #units do
        local u = units[i]
        local w = self:HealWeight(u)
        if w > bestW then
            bestW = w
            bestUnit = u
        end
    end
    return bestUnit, bestW
end

-- 绝对缺口口径的加权（给"按 gap 选目标"的专精用：神圣骑 / 恢复德）
-- 与 HealWeight 的区别：保留 gap 的绝对量纲，只叠加角色/低血/被攻击系数，
-- 不把"缺口 4000"换算成百分比——这样它们调好的阈值（holyLightGap 等）继续有效。
function Aux:HealGapScore(unit, gap)
    gap = tonumber(gap) or 0
    if gap <= 0 then return 0 end
    if not unit or not UnitExists(unit) or UnitIsDead(unit) then return 0 end
    local maxHP = UnitHealthMax(unit) or 0
    local cur = UnitHealth(unit) or 0
    local hpPct = (maxHP > 0) and (cur / maxHP * 100) or 100

    local mult = 1.0
    local role = UnitGroupRolesAssigned and UnitGroupRolesAssigned(unit)
    if role == "TANK" then
        mult = mult * 1.35
    elseif role == "HEALER" then
        mult = mult * 1.05
    end
    if hpPct < 30 then mult = mult * 1.3 end
    if UnitThreatSituation and UnitThreatSituation(unit) == 3 then
        mult = mult * 1.15
    end
    return gap * mult
end

-- ============================================================
-- 3) 驱散优先级（四档）
-- ============================================================
-- 返回 0=无需驱散 1=自己普通 2=队友普通 3=自己危险 4=队友危险
-- 危险判定：魔法/诅咒/疾病/中毒中带"沉默/恐惧/变形/昏迷"类效果，
--           或读条被打断会致命的（这里只按 debuff 类型 + 名字名单）
Aux.dangerDebuffNames = {}   -- 可注册：Aux:AddDangerDebuff("妖术")

-- 内置"危险"关键词（控制类）：命中即按危险档处理。中文客户端口径，宁可少判不漏判。
local DANGER_KEYWORDS = { "沉默", "恐惧", "变形", "昏迷", "妖术", "魅惑", "催眠", "心灵尖啸", "冰霜之墓" }

function Aux:AddDangerDebuff(name)
    if name then Aux.dangerDebuffNames[tostring(name)] = true end
end

local function isDangerName(nm, spellID)
    if Aux.dangerDebuffNames[nm] then return true end
    -- 数据表精确命中（来自圣光之花驱散常量：53 个名字 + 11 个法术 ID）
    local DD = LiuyueChrono.DispelData
    if DD and DD.IsDanger and DD:IsDanger(nm, spellID) then return true end
    for i = 1, #DANGER_KEYWORDS do
        if nm:find(DANGER_KEYWORDS[i], 1, true) then return true end
    end
    return false
end

function Aux:DispelPriority(unit)
    if not unit or not UnitExists(unit) or UnitIsDead(unit) then return 0 end
    local isSelf = UnitIsUnit(unit, "player")
    local best = 0
    for i = 1, 32 do
        local nm, _, _, dtype, _, _, _, _, _, dspell = UnitDebuff(unit, i)
        if not nm then break end
        if dtype then -- 可驱散类型：Magic / Curse / Disease / Poison
            local danger = isDangerName(nm, dspell)
            local p = danger and (isSelf and 3 or 4) or (isSelf and 1 or 2)
            if p > best then best = p end
            if best == 4 then break end
        end
    end
    return best
end

-- 在候选列表里选最该驱散的目标
function Aux:BestDispelTarget(units)
    if type(units) ~= "table" then return nil end
    local bestUnit, bestP = nil, 0
    for i = 1, #units do
        local p = self:DispelPriority(units[i])
        if p > bestP then bestP, bestUnit = p, units[i] end
    end
    return bestUnit, bestP
end

-- ============================================================
-- 诊断
-- ============================================================
function Aux:Diagnose()
    local lines = {}
    local t = "target"
    if UnitExists(t) then
        lines[#lines + 1] = string.format("目标分：%d　DOT 待补：%s",
            self:EnemyScore(t), self:DispelPriority(t) > 0 and "是" or "否")
    end
    lines[#lines + 1] = string.format("自己治疗权重：%d　自己驱散优先级：%d",
        self:HealWeight("player"), self:DispelPriority("player"))
    return lines
end
