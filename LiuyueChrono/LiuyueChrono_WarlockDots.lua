-- 圣光之花 1.14：用交战、控制、射程和预计存活筛副目标。
local _, L = ...
local D = {}
L.WarlockDots = D
local units = {"focus", "boss1", "boss2", "boss3", "boss4", "boss5"}
local control = {9484, 118, 6770, 2637, 3355, 710, 20066, 51514}
local samples, pending = {}, {}
local nextCleanup = 0
local PENDING_TIME = 1.3
local secondaryImmolateAt = -10
local CORRUPTION, IMMOLATE = 47813, 47811
local names = {[CORRUPTION]="腐蚀术", [IMMOLATE]="献祭"}

local function Seat(id, index)
    return (id == CORRUPTION and -8510 or -8520) - index
end

function D.AddActions(actions)
    for i, unit in ipairs(units) do
        for _, id in ipairs({CORRUPTION, IMMOLATE}) do
            actions[#actions+1] = {Seat(id, i), "macro", "/cast [@" .. unit .. ",harm,nodead] " .. names[id], id}
        end
    end
end

local function Worth(unit, guid, now, seconds)
    -- 手选焦点不必先被打掉血。自动发现的副首领仍须有掉血样本。
    if unit == "focus" then return D.FocusLifetime(guid, now) >= seconds end
    local hp = UnitHealth(unit)
    local t = samples[guid]
    if not t then
        samples[guid] = {hp=hp, at=now, seen=now}
        return false
    end
    t.seen = now
    local elapsed = now - t.at
    if elapsed >= 1 then
        local loss = t.hp - hp
        t.rate = loss > 0 and loss / elapsed or nil
        t.hp, t.at = hp, now
    end
    return t.rate and hp >= t.rate * seconds
end

function D.Direct(spec, id, unit)
    local name = names[id] or L.Util.SpellName(id)
    if not name or not L.RotationSkills.Allowed(spec, id) then return false end
    local learned = L.RotationSkills.Learned(name, id)
    if not learned then return false end
    if IsUsableSpell then
        local usable, low = IsUsableSpell(learned)
        if not usable or usable == 0 or (low and low ~= 0) then return false end
    end
    local range = IsSpellInRange(name, unit)
    return range == 1 or range == true, learned
end

local function Wants(spec, unit, guid, now, gcd, casting, id, castTime, lifetime)
    local shot = pending[guid]
    if casting == names[id] or (shot and now - (shot[id] or -10) <= PENDING_TIME) then return false end
    local ready, learned = D.Direct(spec, id, unit)
    if not ready or not Worth(unit, guid, now, lifetime) then return false end
    local remain = L.CombatState:GetDebuffMine(unit, learned) or 0
    return remain >= 0 and remain <= gcd + castTime + 0.1
end

-- 焦点独立于主动转火。仅在有近期掉血样本时排除短命目标。
local focusSample
function D.FocusLifetime(guid, now)
    now = now or GetTime()
    local hp = UnitHealth("focus")
    local sample = focusSample
    if not sample or sample.guid ~= guid or now - sample.at > 3 then
        focusSample = {guid=guid, hp=hp, at=now}
        return math.huge
    end
    local dt = now - sample.at
    if dt >= 1 then
        local lost = sample.hp - hp
        sample.rate = lost > 0 and lost / dt or nil
        sample.hp, sample.at = hp, now
    end
    return sample.rate and hp / sample.rate or math.huge
end

-- 所有术士共享同一套副目标检查。手选焦点不依赖主动换目标权限。
function D.Eligible(unit, current)
    local guid = UnitGUID(unit)
    if not guid or guid == current or not UnitCanAttack("player", unit)
        or UnitIsDead(unit) or not UnitAffectingCombat(unit) then return false end
    local name, policy = UnitName(unit), L.TargetPolicy
    if name == "恶魔之链" or L.APL:IsDotIgnoredUnit(unit)
        or (policy and not policy:ShouldDot(name)) then return false end
    for _, aura in ipairs(control) do
        if (L.CombatState:GetDebuff(unit, aura, "HARMFUL") or 0) ~= 0 then return false end
    end
    return guid
end

function D.Secondary(spec, gcd, moving, casting, focusEnabled, corruptionEnabled)
    local targetPolicy = L.TargetPolicy
    local expand = (not targetPolicy or not targetPolicy.AutoTargetEnabled or targetPolicy:AutoTargetEnabled())
        and L:GetSpecConfig("warlockBossDots") ~= false
    if L:IsForceSingle() or (not expand and not focusEnabled) then return nil end
    local now, current = GetTime(), UnitGUID("target")
    if UnitName("target") == "恶魔之链" then return nil end
    if now >= nextCleanup then
        nextCleanup = now + 15
        for guid, sample in pairs(samples) do
            if now - sample.seen > 20 then samples[guid] = nil end
        end
        for guid, shot in pairs(pending) do
            if now - math.max(shot[CORRUPTION] or -10, shot[IMMOLATE] or -10) > PENDING_TIME then
                pending[guid] = nil
            end
        end
    end
    for i, unit in ipairs(units) do
        if (i == 1 and focusEnabled) or (i > 1 and expand) then
            local guid = D.Eligible(unit, current)
            if guid then
                if corruptionEnabled and Wants(spec, unit, guid, now, gcd, casting, CORRUPTION, 0, moving and 7 or 10) then
                    return Seat(CORRUPTION, i)
                end
                if not moving then
                    local cast = L.Util.CastTime(IMMOLATE)
                    if Wants(spec, unit, guid, now, gcd, casting, IMMOLATE, cast, cast + 8) then
                        secondaryImmolateAt = now
                        return Seat(IMMOLATE, i)
                    end
                end
            end
        end
    end
end

function D.IsSecondaryImmolate()
    return GetTime() - secondaryImmolateAt <= 3.5
end

function D.Option()
    return {type="toggle", name="维护交战中的副首领 DoT", order=93,
        desc="开启自动转火后，给射程内、未受控且预计存活足够久的副首领补 DoT。手选焦点单独设置，强制单体时暂停多线。",
        get=function() return L:GetSpecConfig("warlockBossDots") ~= false end,
        set=function(_, value) L:SetSpecConfig("warlockBossDots", value) end}
end

if select(2, UnitClass("player")) == "WARLOCK" then
    local frame = CreateFrame("Frame")
    frame:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")
    frame:RegisterEvent("PLAYER_REGEN_ENABLED")
    frame:SetScript("OnEvent", function(_, event)
        if event == "PLAYER_REGEN_ENABLED" then focusSample = nil; wipe(samples); wipe(pending); secondaryImmolateAt = -10; return end
        if not CombatLogGetCurrentEventInfo then return end
        local _, sub, _, src, _, _, _, dest, _, _, _, spell, name = CombatLogGetCurrentEventInfo()
        if not dest or sub ~= "SPELL_CAST_SUCCESS" then return end
        local id = (spell == IMMOLATE or name == names[IMMOLATE]) and IMMOLATE
            or ((spell == CORRUPTION or name == names[CORRUPTION]) and CORRUPTION)
        if id and src == UnitGUID("player") then
            local row = pending[dest]
            if not row then row = {}; pending[dest] = row end
            row[id] = GetTime()
        end
    end)
end
