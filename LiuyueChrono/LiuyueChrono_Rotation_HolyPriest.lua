local _, L = ...
local HK, CS, Util = L.HealKit, L.CombatState, L.Util
local plan = "holy_priest"
local S = { guardian=47788, circle=48089, prayer=48072, flash=48071, renew=48068, bouncing=48113, heal=2055 }
local names = {
    [S.guardian]="守护之魂", [S.circle]="治疗之环", [S.prayer]="治疗祷言",
    [S.flash]="快速治疗", [S.renew]="恢复", [S.bouncing]="愈合祷言", [S.heal]="治疗术",
}
local units = HK.BuildUnits(false, false)
local actions, seats, noop = {}, {}, 3000
actions[1] = { noop, "macro", "/stopmacro", GetSpellTexture(S.flash) }
for _, unit in ipairs(units) do
    seats[unit] = {}
    local spells = { S.guardian, S.circle, S.prayer, S.flash, S.renew, S.bouncing, S.heal }
    for _, spell in ipairs(spells) do
        local id = noop + #actions
        seats[unit][spell] = id
        actions[#actions + 1] = { id, "macro", "/cast [@" .. unit .. ",help,nodead] " .. names[spell],
            GetSpellTexture(spell) }
    end
end

local function Decide()
    if UnitCastingInfo("player") or UnitChannelInfo("player") then return noop end
    local gcd = CS:GetSpellCD(61304) or 0
    local moving, window, mode = HK.IsMoving(), Util.CastWindow(), HK.GroupMode()
    local function cast(unit, spell)
        local id = unit and seats[unit][spell]
        local known = id and L.RotationSkills.Learned(names[spell], spell)
        if known and L.RotationSkills.Allowed(plan, id) and Util.CD(known, gcd) <= window
            and (not IsUsableSpell or IsUsableSpell(known))
            and HK.Healable(unit, known) then
            return id
        end
    end
    local lowest, lowestPct = nil, 1
    local groups, seen = {}, {}
    local playerGroup
    if mode == "raid" and GetRaidRosterInfo then
        for i = 1, (GetNumGroupMembers and GetNumGroupMembers() or 25) do
            if UnitIsUnit("player", "raid" .. i) then
                playerGroup = select(3, GetRaidRosterInfo(i))
                break
            end
        end
    end
    local pool = HK.DistinctUnits(HK.FilterUnits(units))
    for _, unit in ipairs(pool) do
        local guid = UnitGUID(unit)
        local healable = guid and not seen[guid] and HK.ProfileAllows(unit) and HK.Healable(unit, S.flash)
        if healable then
            seen[guid] = true
            local maxHealth = UnitHealthMax(unit)
            local pct = maxHealth > 0 and UnitHealth(unit) / maxHealth or 1
            if pct < lowestPct then lowest, lowestPct = unit, pct end
            if pct < 0.83 then
                local raidIndex = tonumber(unit:match("^raid(%d+)$"))
                local group = mode ~= "raid" and 1 or (unit == "player" and playerGroup
                    or (raidIndex and GetRaidRosterInfo and select(3, GetRaidRosterInfo(raidIndex))))
                if group then
                    local bucket = groups[group]
                    if not bucket then
                        bucket = { count=0, pct=1 }
                        groups[group] = bucket
                    end
                    bucket.count = bucket.count + 1
                    if pct < bucket.pct then bucket.anchor, bucket.pct = unit, pct end
                end
            end
        end
    end
    if not lowest then return noop end
    if lowestPct < 0.28 and UnitAffectingCombat("player") then
        local guardian = cast(lowest, S.guardian)
        if guardian then return guardian end
    end
    if lowestPct < 0.45 and not moving then
        local emergency = cast(lowest, S.flash) or cast(lowest, S.heal)
        if emergency then return emergency end
    end
    local largest
    for group = 1, 8 do
        local bucket = groups[group]
        if bucket and (not largest or bucket.count > largest.count) then largest = bucket end
    end
    if largest and largest.count >= 3 then
        local circle = cast(largest.anchor, S.circle)
        if circle then return circle end
        if not moving then
            local prayer = cast(largest.anchor, S.prayer)
            if prayer then return prayer end
        end
    end
    if lowestPct < 0.78 then
        local bouncing = not HK.HasAura(lowest, S.bouncing, false, true) and cast(lowest, S.bouncing)
        if bouncing then return bouncing end
        if not moving then
            local direct = cast(lowest, S.flash) or cast(lowest, S.heal)
            if direct then return direct end
        end
    end
    if lowestPct < 0.90 and not HK.HasAura(lowest, S.renew, false, true) then
        return cast(lowest, S.renew) or noop
    end
    return noop
end

L:RegisterRotation(plan, {
    meta={
        class="PRIEST",tab=2,order=2,label="神圣",healer=true,sqw=400,sqwLabel="法系400",
        keyTalents={{tab=2,spellID=47788,name="守护之魂"},{tab=2,spellID=34861,name="治疗之环"}},
    },
    name="小六月（牧师-神圣）",
    ActionEntries=actions,
    GetDefaultConfig=function() return {} end,
    GetNextSpell=Decide,
})
