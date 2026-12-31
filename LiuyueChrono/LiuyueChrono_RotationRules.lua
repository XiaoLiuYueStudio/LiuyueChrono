-- ============================================================
-- 决策表规则框架（2026-11-01）
--
-- 借鉴小易 RogueAssist 的 registerTalentDecision 结构：
--   把循环拆成有序的 { name, test, spell } 规则表，按顺序试，第一个通过的胜出。
--
-- 设计原则（重要）：
--   · **影子模式**：默认不参与真实输出，只是"旁路评估一遍"，
--     与现有循环的真实返回做对比，统计一致率。
--   · 只在 Rules.shadowEnabled 打开时运行，平时零开销。
--   · 规则用公开 API（CS:GetBuff / CS:GetSpellCD / UnitBuff / APL.ID）实现，
--     不碰循环内部的 file-local 函数 —— 这样才能独立演进。
--
-- 命令：/lyc rules            查看规则表与影子统计
--       /lyc rules on|off     开关影子评估
--       /lyc rules reset      清空统计
-- ============================================================
local _, LiuyueChrono = ...

local R = {}
LiuyueChrono.RotationRules = R

R.shadowEnabled = false
R.rules = {}          -- specKey -> { {name=, test=, spell=}, ... }
R.stats = {}          -- specKey -> { total, agree, mismatch, samples = {} }

local function statsFor(spec)
    local s = R.stats[spec]
    if not s then
        s = { total = 0, agree = 0, mismatch = 0, samples = {} }
        R.stats[spec] = s
    end
    return s
end

-- 注册一张规则表（按顺序）
function R:Define(specKey, list)
    if type(specKey) ~= "string" or type(list) ~= "table" then return false end
    self.rules[specKey] = list
    return true
end

-- 求值：返回第一个通过规则对应的 spell（没有则 nil）
function R:Evaluate(specKey)
    local list = self.rules[specKey]
    if not list then return nil, nil end
    for _, rule in ipairs(list) do
        local ok, res = pcall(rule.test, rule)
        if ok and res then return rule.spell, rule.name end
    end
    return nil, nil
end

-- 影子对比：把真实返回值和规则表结果比对，只记统计
function R:Compare(specKey, realSpell)
    local s = statsFor(specKey)
    s.total = s.total + 1
    local shadowSpell, ruleName = self:Evaluate(specKey)
    if shadowSpell == nil then
        -- 规则表没覆盖到（正常：规则集还很薄）
        s.mismatch = s.mismatch + 1
        if #s.samples < 10 then
            s.samples[#s.samples + 1] = string.format("未覆盖(真实 %s)", tostring(realSpell))
        end
        return
    end
    if shadowSpell == realSpell then
        s.agree = s.agree + 1
    else
        s.mismatch = s.mismatch + 1
        if #s.samples < 10 then
            s.samples[#s.samples + 1] = string.format("规则[%s]=%s 真实=%s",
                tostring(ruleName), tostring(shadowSpell), tostring(realSpell))
        end
    end
end

-- 给某个专精挂影子钩子（幂等）
function R:Hook(specKey)
    local rot = LiuyueChrono.Rotations and LiuyueChrono.Rotations[specKey]
    if not rot or type(rot.GetNextSpell) ~= "function" then return false end
    if rot.__rulesHooked then return true end
    local orig = rot.GetNextSpell
    rot.GetNextSpell = function(self, ...)
        local res = orig(self, ...)
        if R.shadowEnabled then
            pcall(R.Compare, R, specKey, res)
        end
        return res
    end
    rot.__rulesHooked = true
    return true
end

-- 诊断
function R:Diagnose()
    local lines = {}
    lines[#lines + 1] = "影子评估：" .. (self.shadowEnabled and "开" or "关") ..
        "（/lyc rules on 打开；只在开启时才有开销）"
    local any = false
    for spec, list in pairs(self.rules) do
        any = true
        local s = statsFor(spec)
        local rate = s.total > 0 and (s.agree / s.total * 100) or 0
        lines[#lines + 1] = string.format("  %s：规则 %d 条　样本 %d　一致 %.1f%%（不一致 %d）",
            tostring(spec), #list, s.total, rate, s.mismatch)
        for _, smp in ipairs(s.samples) do
            lines[#lines + 1] = "    " .. tostring(smp)
        end
    end
    if not any then
        lines[#lines + 1] = "  还没有注册任何规则表"
    end
    return lines
end

function R:Reset()
    self.stats = {}
end

-- ============================================================
-- 首批规则：敏锐贼（只覆盖最稳的几条，用于验证框架）
-- ============================================================
do
    local CS = LiuyueChrono.CombatState
    local APL = LiuyueChrono.APL
    if CS and APL and APL.ID then
        local ID = APL.ID
        local SLICE_MIN = 3.0      -- 切割剩余低于此值就补
        local RUPTURE_MIN_TTD = 14 -- 割裂要求的目标存活时间

        local function buffRemain(unit, spellID)
            local ok, name, _, _, _, remain = pcall(CS.GetBuff, CS, unit, spellID, "HELPFUL|PLAYER")
            if type(remain) == "number" then return remain end
            return 0
        end

        local function debuffRemain(unit, spellID)
            local ok, name, _, _, _, remain = pcall(CS.GetDebuff, CS, unit, spellID)
            if type(remain) == "number" then return remain end
            return 0
        end

        local function cp()
            return (GetComboPoints and GetComboPoints("player", "target")) or 0
        end

        local list = {
            {
                name = "sliceUpkeep",
                spell = ID.SliceAndDice,
                test = function()
                    if not UnitExists("target") then return false end
                    return buffRemain("player", ID.SliceAndDice) < SLICE_MIN and cp() >= 1
                end,
            },
            {
                name = "rupture",
                spell = ID.Rupture,
                test = function()
                    if not UnitExists("target") then return false end
                    if cp() < 5 then return false end
                    if debuffRemain("target", ID.Rupture) > 4 then return false end
                    local ttd = (LiuyueChrono.APL.GetTargetTTD and LiuyueChrono.APL:GetTargetTTD()) or 999
                    return ttd > RUPTURE_MIN_TTD
                end,
            },
            {
                name = "eviscerate",
                spell = ID.Eviscerate,
                test = function()
                    if not UnitExists("target") then return false end
                    return cp() >= 5
                end,
            },
        }
        R:Define("subtlety", list)
        R:Hook("subtlety")
    end
end
