-- ============================================================
-- 嫁祸优先级目标（2026-11-04）
--
-- 需求：不设焦点也能按名单嫁祸。名单 3 人，依次尝试；
--       都不可用 → 走目标的目标（原有宏链）；连续失败 N 次 → 本场跳过嫁祸，不影响输出。
--       功能可关闭，关闭后走原来的焦点宏逻辑。
--
-- 用法：/lyc tot 名字1,名字2,名字3     设置名单
--       /lyc tot on|off                 开关优先级模式
--       /lyc tot skip 2                 连续失败几次后跳过（默认 2）
--       /lyc tot                       查看当前状态
-- ============================================================
local _, LiuyueChrono = ...

local T = {}
LiuyueChrono.ToT = T

local spellName = "嫁祸诀窍"

local function cfg(k, d)
    local v = LiuyueChrono:GetConfig(k)
    if v == nil then return d end
    return v
end

function T:Enabled()
    return cfg("totPriorityOn", false) == true
end

function T:TargetNames()
    local out = {}
    for i = 1, 3 do
        local n = cfg("totTarget" .. i, "")
        if type(n) == "string" and n ~= "" then out[#out + 1] = n end
    end
    return out
end

-- 在同一队伍/团队里按名字找单位令牌（不切换目标）
local function findUnitByName(name)
    local groups = { "raid", "party" }
    for _, g in ipairs(groups) do
        for i = 1, 40 do
            local u = g .. i
            if g == "party" and i > 4 then break end
            if UnitExists(u) and UnitName(u) == name and not UnitIsUnit(u, "player") then
                if not UnitIsDeadOrGhost(u) and IsSpellInRange and IsSpellInRange(spellName, u) == 1 then
                    return u
                end
            end
        end
    end
    return nil
end

-- 解析出本次要嫁祸的单位令牌；nil = 名单都不行，交给原有宏链
function T:Resolve()
    if not self:Enabled() then return nil end
    for _, name in ipairs(self:TargetNames()) do
        local u = findUnitByName(name)
        if u then return u end
    end
    return nil
end

-- 连续失败计数与跳过
function T:NoteResult(ok)
    if ok then
        self.failCount = 0
        return
    end
    self.failCount = (self.failCount or 0) + 1
    local limit = tonumber(cfg("totFailSkip", 2)) or 2
    if limit > 0 and self.failCount >= limit then
        self.skipped = true
    end
end

function T:ShouldSkip()
    return self.skipped == true
end

function T:Reset()
    self.failCount = 0
    self.skipped = false
end

-- 动态宏文本（交给 RotationButton 的函数宏）
function T:BuildMacro()
    if not self:Enabled() or self:ShouldSkip() then
        return "/cast [@focus] " .. spellName .. "\n/cast [@targettarget] " .. spellName
    end
    local u = self:Resolve()
    if u then
        return string.format("/cast [@%s] %s\n/cast [@focus] %s\n/cast [@targettarget] %s", u, spellName, spellName, spellName)
    end
    local n = self:TargetNames()
    if #n > 0 then
        -- 名单里都不可用：先不嫁祸（等下一次尝试），避免随机嫁祸到不该嫁的人
        return nil
    end
    return "/cast [@focus] " .. spellName .. "\n/cast [@targettarget] " .. spellName
end

-- 状态文本
function T:Status()
    local names = self:TargetNames()
    return string.format("优先级=%s 名单=%s 失败=%d 跳过=%s",
        tostring(self:Enabled()),
        (#names > 0 and table.concat(names, "/") or "未设置"),
        self.failCount or 0, tostring(self:ShouldSkip()))
end
