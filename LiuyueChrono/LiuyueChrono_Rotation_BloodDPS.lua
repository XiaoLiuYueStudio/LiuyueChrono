local _, L = ...
local CS, Util, APL = L.CombatState, L.Util, L.APL
local plan = "blood_dk_dps"
local S = {
    touch=45477, plague=45462, spread=50842, heart=55262, blood=49930, death=49924,
    coil=49895, weapon=49028, frenzy=49016, empower=47568, pet=46584, boil=49941,
}
local names = {
    [S.touch]="冰冷触摸", [S.plague]="暗影打击", [S.spread]="传染", [S.heart]="心脏打击",
    [S.blood]="鲜血打击", [S.death]="灵界打击", [S.coil]="死亡缠绕", [S.weapon]="符文刃舞",
    [S.frenzy]="邪恶狂乱", [S.empower]="符文武器增效", [S.pet]="亡者复生", [S.boil]="血液沸腾",
}
local actions = {}
for id, name in pairs(names) do
    local target = id == S.frenzy and " [@player]" or ""
    actions[#actions + 1] = { id, "macro", "/cast" .. target .. " " .. name, GetSpellTexture(id) }
end
table.sort(actions, function(a, b) return a[1] < b[1] end)

local lastSpread = -math.huge
local castEvents = CreateFrame("Frame")
castEvents:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
castEvents:SetScript("OnEvent", function(_, _, unit, _, spell)
    if unit == "player" and spell == S.spread then lastSpread = GetTime() end
end)

local function HasDiseaseGlyph()
    if not GetGlyphSocketInfo then return false end
    for socket = 1, 6 do
        local enabled, _, _, spell = GetGlyphSocketInfo(socket)
        if enabled and spell == 63334 then return true end
    end
    return false
end

local function MissingNearbyDiseases()
    if not APL.activePlates then return false end
    local target = UnitGUID("target")
    for unit in pairs(APL.activePlates) do
        if UnitExists(unit) and UnitGUID(unit) ~= target and UnitCanAttack("player", unit)
            and not UnitIsDead(unit) and not APL:IsAOEIgnoredUnit(unit)
            and CheckInteractDistance(unit, 3)
            and ((CS:GetDebuff(unit, 55095, "HARMFUL|PLAYER") or 0) <= 0
                or (CS:GetDebuff(unit, 55078, "HARMFUL|PLAYER") or 0) <= 0) then
            return true
        end
    end
    return false
end

local function Decide()
    if not UnitExists("target") or not UnitCanAttack("player", "target") or UnitIsDead("target") then return end
    local gcd, window = CS:GetSpellCD(61304) or 0, Util.CastWindow()
    local function ready(id)
        local known = L.RotationSkills.Learned(names[id], id)
        if not known or not L.RotationSkills.Allowed(plan, id) or Util.CD(known, gcd) > window then return false end
        return IsSpellInRange(names[id], "target") ~= 0
    end
    local b, u, f, d = Util.CountDKRunes(gcd)
    local runeOK = Util.DKRunesCover
    local ff = CS:GetDebuff("target", 55095, "HARMFUL|PLAYER") or 0
    local bp = CS:GetDebuff("target", 55078, "HARMFUL|PLAYER") or 0
    local rp = UnitPower("player", 6) or 0
    local boss = UnitAffectingCombat("player") and APL:IsTargetBossUnit() and Util.SceneBurstOK()
    local weaponReady = boss and ready(S.weapon)
    if ff <= gcd and runeOK(b,u,f,d,0,0,1) and ready(S.touch) then return S.touch end
    if bp <= gcd and runeOK(b,u,f,d,0,1,0) and ready(S.plague) then return S.plague end
    local aoe = not L:IsForceSingle() and (L:IsManualAOE() or APL:GetEnemyCount(10) >= 3)
    if ff > gcd and bp > gcd and b + d > 0 and ready(S.spread)
        and GetTime() - lastSpread >= 3 then
        if math.min(ff, bp) <= gcd + 3 and HasDiseaseGlyph() then return S.spread end
        if aoe and MissingNearbyDiseases() then return S.spread end
    end
    if weaponReady and ff > gcd and bp > gcd and rp >= 60 then
        if ready(S.frenzy) then return S.frenzy end
        if not UnitExists("pet") and ready(S.pet) then return S.pet end
        return S.weapon
    end
    if boss and b + u + f + d == 0 and ready(S.empower) then return S.empower end
    if aoe and b + d > 0 and ready(S.boil) then return S.boil end
    if b + d > 0 and ready(S.heart) then return S.heart end
    if runeOK(b,u,f,d,0,1,1) and ready(S.death) then return S.death end
    if b + d > 0 and ready(S.blood) then return S.blood end
    if not weaponReady and rp >= 40 and ready(S.coil) then return S.coil end
end

L:RegisterRotation(plan, {
    meta={class="DEATHKNIGHT",tab=1,baseSpec="blood_dk",order=4,planLabel="鲜血 DK 输出"},
    name="小六月（死亡骑士-鲜血输出）",
    ActionEntries=actions,
    GetDefaultConfig=function() return {} end,
    GetNextSpell=Decide,
})
