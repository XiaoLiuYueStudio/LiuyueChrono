-- ============================================================
-- 读条防打断（CastGuard，2026-11-02）
--
-- 来源：圣光之花猎人面板「读条防打断」(LR_DR)：
--   「目标正在施放沉默/恐惧/击退类打断法术、且本技能来不及读完时，
--     暂不施放读条技能」
--
-- 我们做成**全职业通用**的一层，挂在 APL 出招前：
--   · 扫描 target / boss1..5 / focus 的读条，命中"打断类"名单即视为威胁
--   · 若本技能是读条技能，且读条时间 > 距离打断落地的时间 → 本次不出手
--   · 瞬发技能不受影响（本来就不会被打断）
--
-- 只影响"读条技能"，不会让人发呆：瞬发照常、AOE 照常；
-- 默认开启但阈值保守（留 0.15 秒余量），并可在 V2 面板关闭。
-- ============================================================
local _, LiuyueChrono = ...

local V2 = LiuyueChrono.V2
if not V2 then return end

local G = {}
V2.CastGuard = G

-- 打断类法术名关键词（中文客户端口径）：命中即认为"接下来会被打断"
local KEYWORDS = {
    "沉默", "静默", "法术封锁", "音爆", "心灵尖啸", "恐惧", "惊骇",
    "击退", "击飞", "冲击波",
}

local MARGIN = 0.15     -- 余量：读条结束时间要早于打断落地这么多秒才算安全

local mage=select(2,UnitClass("player"))=="MAGE"
local function isInterruptish(name)
    if not name then return false end
    if mage and (name=="低沉咆哮" or name=="破胆咆哮" or name=="重型撞击") then return true end
    for i = 1, #KEYWORDS do
        if name:find(KEYWORDS[i], 1, true) then return true end
    end
    return false
end

local function scan()
    local units = { "target", "focus", "boss1", "boss2", "boss3", "boss4", "boss5" }
    local now, earliest = GetTime(), nil
    for _, u in ipairs(units) do
        if UnitExists(u) and UnitCanAttack("player", u) and not UnitIsDead(u)
            and (u ~= "focus" or UnitAffectingCombat(u)) then
            local name, _, _, startMS, endMS, _, _, notInterruptible = UnitCastingInfo(u)
            if not name then
                name, _, _, startMS, endMS, _, _, notInterruptible = UnitChannelInfo(u)
            end
            if name and startMS and endMS and isInterruptish(name) then
                local remain = (endMS / 1000) - now
                if remain > 0 and (not earliest or remain < earliest.remain) then
                    earliest = {unit = u, name = name, remain = remain, kickable = not notInterruptible}
                end
            end
        end
    end
    return earliest
end

-- 同帧缓存（性能，2026-11-02）：APL 每次评估都会问一次，而 UnitCastingInfo 要扫
-- target/focus/boss1..5 共 7 个单位。同一 GetTime 内结果必然相同，缓存即可，
-- 跨帧自动失效 —— 与 APL 里 GetEnemyCountRaw 的 tick 级缓存同款做法。
local cacheAt, cacheVal = -1, nil

function G:_scanCached()
    local t = GetTime()
    if t == cacheAt then return cacheVal end
    cacheAt, cacheVal = t, scan()
    return cacheVal
end

-- 当前是否有"打断威胁"在读条（供诊断）
function G:Incoming()
    local cfg = V2:Config()
    if cfg.castGuard and cfg.castGuard.enable == false then return nil end
    -- 脱战不判断（没有读条威胁，且省掉每帧 7 次 UnitCastingInfo）
    if not (UnitAffectingCombat and UnitAffectingCombat("player")) then return nil end
    return self:_scanCached()
end

-- 该技能本次是否应当放弃（读条来不及读完）
function G:ShouldHold(spellID)
    if not spellID then return false end
    local inc = self:Incoming()
    if not inc then return false end
    if mage and (spellID==-33312 or spellID==-33400 or spellID==-33401) then
        local plan=LiuyueChrono.Registry.ResolveActivePlan()
        if plan=="frost_mage" then spellID=42842
        elseif plan=="fire_mage" and spellID==-33312 then spellID=42833 end
    end
    local castSec = LiuyueChrono.Util.CastTime(spellID)
    if castSec <= 0 then return false end
    -- 读条时间 + 余量 > 打断落地时间 → 会被打断，放弃这次
    return (castSec + MARGIN) > inc.remain
end

-- 诊断
function G:Diagnose()
    local cfg = V2:Config()
    local lines = {}
    local on = not (cfg.castGuard and cfg.castGuard.enable == false)
    lines[#lines + 1] = "读条防打断：" .. (on and "开" or "关")
    local inc = scan()
    if inc then
        lines[#lines + 1] = string.format("威胁：%s 正在读「%s」，剩 %.1fs（%s）",
            tostring(inc.unit), tostring(inc.name), inc.remain,
            inc.kickable and "可打断" or "不可打断")
    else
        lines[#lines + 1] = "当前没有沉默/恐惧/击退类读条"
    end
    return lines
end
