local _, L = ...
local CS, Util, APL = L.CombatState, L.Util, L.APL
local plan = "arcane_mage"
local S = {
    blast=42897, missiles=42846, barrage=44781, explosion=42921, blizzard=42940,
    power=12042, veins=12472, mirror=55342, evocation=12051, fireball=133,
}
local names = {
    [S.blast]="奥术冲击", [S.missiles]="奥术飞弹", [S.barrage]="奥术弹幕",
    [S.explosion]="魔爆术", [S.blizzard]="暴风雪", [S.power]="奥术强化",
    [S.veins]="冰冷血脉", [S.mirror]="镜像", [S.evocation]="唤醒", [S.fireball]="火球术",
}
local actions = {}
for id, name in pairs(names) do
    local cast = id == S.blizzard and "/cast [@cursor,nochanneling] " or "/cast "
    actions[#actions + 1] = { id, "macro", cast .. name, GetSpellTexture(id) }
end
table.sort(actions, function(a, b) return a[1] < b[1] end)

local function Decide()
    if UnitChannelInfo("player") then return end
    if not UnitExists("target") or not UnitCanAttack("player", "target") or UnitIsDead("target") then return end
    local gcd, window = CS:GetSpellCD(61304) or 0, Util.CastWindow(0)
    local casting = UnitCastingInfo("player")
    if casting then
        gcd = Util.GCDCover(gcd)
        if not UnitAffectingCombat("player") or gcd > window then return end
    end
    local function ready(id)
        local known = L.RotationSkills.Learned(names[id], id)
        return known and L.RotationSkills.Allowed(plan, id) and Util.CD(known, gcd) <= window
            and (not IsUsableSpell or IsUsableSpell(known))
    end
    local moving = GetUnitSpeed("player") > 0
    local manaMax = UnitPowerMax("player", 0) or 0
    local mana = manaMax > 0 and UnitPower("player", 0) / manaMax or 0
    local _, stacks = CS:GetBuff("player", 36032, "HELPFUL")
    stacks = stacks or 0
    -- 正在完成的奥冲尚未记入光环，读条末端按即将获得的一层选择飞弹。
    if casting == names[S.blast] then stacks = math.min(4, stacks + 1) end
    local missileProc = (CS:GetBuff("player", 44401, "HELPFUL") or 0) > 0
    local arcanePower = (CS:GetBuff("player", S.power, "HELPFUL") or 0) > 0
    if not (L.MageMechanics and L.MageMechanics.hold) and UnitAffectingCombat("player") and APL:IsTargetBossUnit() and Util.SceneBurstOK()
        and mana >= 0.35 and not moving then
        if ready(S.power) then return S.power end
        if ready(S.veins) then return S.veins end
        if ready(S.mirror) then return S.mirror end
    end
    if not moving and mana < 0.30 and not arcanePower and ready(S.evocation) then return S.evocation end
    local nearby = not L:IsForceSingle() and APL:GetEnemyCount(10) or 0
    if not L:IsForceSingle() and (L:IsManualAOE() or nearby >= 3) then
        if nearby >= 3 and ready(S.explosion) then return S.explosion end
        if not moving and ready(S.blizzard) then return S.blizzard end
    end
    if moving then
        if ready(S.barrage) then return S.barrage end
        return
    end
    if ready(S.missiles) and ((stacks >= 4 and (missileProc or not arcanePower)) or (mana < 0.30 and missileProc)) then
        return S.missiles
    end
    if ready(S.blast) then return S.blast end
    if ready(S.fireball) then return S.fireball end
    if ready(S.missiles) then return S.missiles end
end

L:RegisterRotation(plan, {
    meta = {
        class="MAGE", tab=1, order=1, label="奥术", sqw=400, sqwLabel="法系400",
        keyTalents={{tab=1,spellID=44781,name="奥术弹幕"},{tab=1,spellID=12042,name="奥术强化"}},
    },
    name="小六月（法师-奥术）",
    ActionEntries=actions,
    GetDefaultConfig=function() return {} end,
    GetNextSpell=Decide,
})
