-- ============================================================
-- 自动驱散（AutoDispel，2026-11-02）
--
-- 定位：给四个治疗专精补上「该驱散谁」的自动化推荐。
--   只在开关 autoDispel 打开时工作，默认关闭（治疗习惯差异大，先让用户自己开）。
--
-- 判定链：
--   1) 必须是治疗专精（按当前方案 key 判断）
--   2) 战斗中 / 队伍内有目标
--   3) 用 LiuyueChrono.Dispel:Best() 找优先级最高的队友（危险 debuff > 普通）
--   4) 映射到公共驱散席位 -120..-124（player / party1..4）
--
-- 安全设计：
--   · 只在「优先级 ≥ 2」（队友可驱散）时才接管，避免为一个普通 debuff 打断治疗
--   · 宏里列的是本职业真正拥有的驱散技能（GetSpellInfo 过滤），点错不会报错
--   · 40 人团不自动驱散（席位只到 party4），团刷仍按原循环
-- ============================================================
local _, LiuyueChrono = ...

local AD = {}
LiuyueChrono.AutoDispel = AD

local HEALER_PLANS = {
    resto_druid = true,
    holy_paladin = true,
    discipline = true,
    resto_shaman = true,
}

-- 单位 → 驱散席位（-120 = player，-121..-124 = party1..4）
local SEAT_OF_UNIT = {
    player = -120,
    party1 = -121,
    party2 = -122,
    party3 = -123,
    party4 = -124,
}

function AD:IsHealerPlan(plan)
    return plan ~= nil and HEALER_PLANS[plan] == true
end

-- 返回应使用的席位（nil = 不接管）
function AD:Check(plan)
    if not LiuyueChrono:GetConfig("autoDispel") then return nil end
    if not self:IsHealerPlan(plan) then return nil end
    if IsInRaid and IsInRaid() then return nil end        -- 40 人团不自动驱散
    if not UnitAffectingCombat("player") then return nil end
    if UnitCastingInfo("player") or UnitChannelInfo("player") then return nil end

    local D = LiuyueChrono.Dispel
    if not (D and D.Best) then return nil end
    local ok, unit, debuff, prio = pcall(D.Best, D)
    if not ok or not unit then return nil end
    if (tonumber(prio) or 0) < 2 then return nil end      -- 只处理队友级别的可驱散
    local seat = SEAT_OF_UNIT[unit]
    if not seat then return nil end
    return seat, debuff, prio
end

-- 诊断：/lyc v2 dispel 已覆盖建议；这里给「自动驱散是否接管」的结论
function AD:Diagnose()
    local plan = (LiuyueChrono.Registry and LiuyueChrono.Registry.ResolveActivePlan)
        and LiuyueChrono.Registry.ResolveActivePlan()
        or (LiuyueChronoCommunityDB and LiuyueChronoCommunityDB.selectedSpec)
    local lines = {}
    lines[#lines + 1] = string.format("自动驱散：%s（方案 %s%s）",
        LiuyueChrono:GetConfig("autoDispel") and "开" or "关",
        tostring(plan or "?"),
        self:IsHealerPlan(plan) and "" or " · 非治疗专精不生效")
    local seat, debuff, prio = self:Check(plan)
    if seat then
        lines[#lines + 1] = string.format("当前会接管：席位 %d ← %s（优先级 %s）", seat, tostring(debuff), tostring(prio))
    else
        lines[#lines + 1] = "当前不接管（未开启 / 非治疗 / 团本 / 无值得驱散的目标）"
    end
    return lines
end
