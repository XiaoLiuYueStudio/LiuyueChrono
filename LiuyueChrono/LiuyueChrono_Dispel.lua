-- ============================================================
-- 驱散辅助（只读建议，2026-11-01）
--
-- 背景：四个治疗专精目前**没有**自动驱散逻辑（循环里没有该动作）。
-- 本模块不擅自改循环，只做"该驱散谁"的建议与诊断：
--   · 扫描 player / party1-4 / raid1-40（在团队时）
--   · 用 V2.Aux 的 DispelPriority 打分（危险关键词加权：沉默/恐惧/变形/昏迷/妖术…）
--   · 输出最优目标 + 具体 debuff 名 + 优先级
--
-- 命令：/lyc dispel     打印当前建议
-- 面板：系统 → 诊断 → 「驱散建议」
--
-- 后续若要在循环里真正驱散，按这个建议接一个 opt-in 开关即可（默认关）。
-- ============================================================
local _, LiuyueChrono = ...

local D = {}
LiuyueChrono.Dispel = D

local function Aux()
    local V2 = LiuyueChrono.V2
    return V2 and V2.Aux or nil
end

-- 候选单位：自己在最前，然后队伍/团队
function D:Candidates()
    local list = {}
    if UnitExists("player") then list[#list + 1] = "player" end
    local inRaid = IsInRaid and IsInRaid()
    if inRaid then
        local n = (GetNumGroupMembers and GetNumGroupMembers()) or 0
        for i = 1, n do
            local u = "raid" .. i
            if UnitExists(u) then list[#list + 1] = u end
        end
    else
        for i = 1, 4 do
            local u = "party" .. i
            if UnitExists(u) then list[#list + 1] = u end
        end
    end
    return list
end

-- 该单位身上最值得驱散的 debuff（名字 + 是否危险）
function D:TopDebuff(unit)
    local A = Aux()
    local bestName, bestP = nil, 0
    for i = 1, 32 do
        local nm, _, _, dtype = UnitDebuff(unit, i)
        if not nm then break end
        if dtype then
            local p = 1
            if A and A.DispelPriority then
                p = A:DispelPriority(unit) or 1
            end
            if p > bestP then bestP, bestName = p, nm end
        end
    end
    return bestName, bestP
end

-- 最优建议：返回 unit, debuff, priority, 说明
function D:Best()
    local bestUnit, bestDebuff, bestP = nil, nil, 0
    for _, u in ipairs(self:Candidates()) do
        if UnitExists(u) and not UnitIsDead(u) then
            local nm, p = self:TopDebuff(u)
            if nm and p > bestP then
                bestUnit, bestDebuff, bestP = u, nm, p
            end
        end
    end
    if not bestUnit then return nil end
    local label = { [1] = "一般", [2] = "队友可驱散", [3] = "自身危险", [4] = "队友危险" }
    return bestUnit, bestDebuff, bestP, label[bestP] or "?"
end

function D:Diagnose()
    local lines = {}
    local A = Aux()
    if not (A and A.DispelPriority) then
        lines[#lines + 1] = "V2.Aux 未加载，无法评估驱散优先级"
        return lines
    end

    local u, debuff, p, why = self:Best()
    if u then
        lines[#lines + 1] = string.format("建议驱散：%s 的「%s」（优先级 %d · %s）",
            tostring(UnitName(u) or u), tostring(debuff), p, tostring(why))
    else
        lines[#lines + 1] = "当前没有需要驱散的可驱散 debuff"
    end

    local n = 0
    for _, unit in ipairs(self:Candidates()) do
        if UnitExists(unit) and not UnitIsDead(unit) then
            local nm, pp = self:TopDebuff(unit)
            if nm then
                n = n + 1
                if n <= 5 then
                    lines[#lines + 1] = string.format("  %s：%s（优先级 %d）",
                        tostring(UnitName(unit) or unit), tostring(nm), pp)
                end
            end
        end
    end
    local DD = LiuyueChrono.DispelData
    if DD and DD.Count then
        local dn, rn = DD:Count()
        lines[#lines + 1] = string.format("数据表：危险 debuff %d 条、可驱散 %d 条", dn, rn)
    end
    if n == 0 then
        lines[#lines + 1] = "全队干净"
    elseif n > 5 then
        lines[#lines + 1] = string.format("…共 %d 人有可驱散 debuff", n)
    end
    return lines
end
