-- ============================================================
-- 开怪倒数引擎（Prepull，2026-11-02）
--
-- 来源：圣光之花「倒数系统」Lun_Countdown / Lun_Prepull_*
-- 我们先把**计时源**和**查询 API**做出来（不改变任何输出行为），
-- 各专精/模块可以按需接入：
--   Prepull:Active()       是否处于倒数窗口
--   Prepull:Remain()       剩余秒数（无倒数返回 0）
--   Prepull:Within(n)      剩余 ≤ n 秒（最常用：Within(5) = 最后 5 秒）
--   Prepull:Source()       计时来源（countdown / timer / mirror）
--
-- 计时源（4 路并联，与 FOHL 一致）：
--   ① START_PLAYER_COUNTDOWN / CANCEL_PLAYER_COUNTDOWN  暴雪官方倒数
--   ② START_TIMER                                       DBM / BigWigs 开怪计时
--   ③ MIRROR_TIMER_START                                镜像计时器（名字含 pull/countdown/combat，≤30s 才认）
--   ④ 手动：/lyc prepull 10   自己起一个 10 秒倒数（没有 DBM 时兜底、也方便测试）
--
-- 安全：无倒数时 Remain() 恒为 0，任何接入方都不会被误触发。
-- ============================================================
local _, LiuyueChrono = ...

local P = {}
LiuyueChrono.HealPrepull = P

local MAX_SECONDS = 30      -- 超过这个值的计时器不认（多半不是开怪倒数）

local state = {
    active   = false,
    start    = 0,
    duration = 0,
    source   = nil,
}

local function setTimer(seconds, source)
    seconds = tonumber(seconds)
    if not seconds or seconds <= 0 or seconds > MAX_SECONDS then return false end
    state.active   = true
    state.start    = GetTime()
    state.duration = seconds
    P.changed = true
    state.source   = source
    return true
end

local function stopTimer()
    if state.active then P.changed = true end
    state.active = false
    state.source = nil
    state.duration = 0
end

-- ---------- 对外 API ----------
function P:Remain()
    if not state.active then return 0 end
    local left = state.duration - (GetTime() - state.start)
    if left <= 0 then
        stopTimer()
        return 0
    end
    return left
end

function P:Active()
    return self:Remain() > 0
end

function P:Within(n)
    local r = self:Remain()
    return r > 0 and r <= (tonumber(n) or 0)
end

function P:Source()
    return state.source
end

-- 手动起倒数（/lyc prepull 10）
function P:Start(seconds, source)
    return setTimer(seconds, source or "manual")
end

function P:Stop()
    stopTimer()
end

-- ---------- 事件源 ----------
local frame = CreateFrame("Frame")
local function onEvent(_, event, ...)
    if event == "START_PLAYER_COUNTDOWN" then
        local a, b = ...
        local secs = tonumber(b) or tonumber(a)
        if not setTimer(secs, "countdown") then stopTimer() end
    elseif event == "CANCEL_PLAYER_COUNTDOWN" or event == "PLAYER_REGEN_DISABLED" or event == "PLAYER_ENTERING_WORLD" then
        stopTimer()
    elseif event == "START_TIMER" then
        -- DBM/BigWigs: START_TIMER 可能带 (msg, seconds) 或 (seconds)
        local a, b, c = ...
        local secs
        if type(a) == "number" and type(b) ~= "number" then secs = a
        elseif tonumber(b) then secs = tonumber(b)
        else secs = tonumber(c) end
        if (state.source == "manual" or state.source == "countdown") and P:Active() then return end
        setTimer(secs, "timer")
    elseif event == "MIRROR_TIMER_START" then
        if (state.source == "manual" or state.source == "countdown") and P:Active() then return end
        local name, value, maxv = ...
        if type(name) == "string" then
            local low = name:lower()
            if low:find("pull", 1, true) or low:find("countdown", 1, true) or low:find("combat", 1, true) then
                local secs = (tonumber(maxv) or tonumber(value) or 0) / 1000
                if secs > 0 and secs <= MAX_SECONDS then setTimer(secs, "mirror") end
            end
        end
    end
end

for _, ev in ipairs({ "START_PLAYER_COUNTDOWN", "CANCEL_PLAYER_COUNTDOWN", "START_TIMER", "MIRROR_TIMER_START", "PLAYER_REGEN_DISABLED", "PLAYER_ENTERING_WORLD" }) do
    pcall(function() frame:RegisterEvent(ev) end)
end
frame:SetScript("OnEvent", onEvent)

-- ---------- 诊断 ----------
function P:Diagnose()
    local lines = {}
    local r = self:Remain()
    if r > 0 then
        lines[#lines + 1] = string.format("倒数中：剩 %.1fs（来源：%s）", r, tostring(state.source))
    else
        lines[#lines + 1] = "当前没有倒数（/lyc prepull 10 可手动起一个测试）"
    end
    lines[#lines + 1] = "接入方式：Prepull:Within(5) 返回「最后 5 秒内」（各专精按需调用，无倒数时恒为 false）"
    return lines
end
