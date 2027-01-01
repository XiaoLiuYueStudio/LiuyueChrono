-- SPDX-License-Identifier: GPL-3.0-only
-- 社区版增强萨。以技能书和当前武器为依据，缺失技能跳过。
local _,L=...
local cs,apl=L.CombatState,L.APL
local spells={
    [17364]="风暴打击",[60103]="熔岩猛击",[1272856]="熔岩强击",
    [60043]="熔岩爆裂",[49233]="烈焰震击",[49238]="闪电箭",[49271]="闪电链",
    [49231]="大地震击",[61657]="火焰新星",[58734]="熔岩图腾",[49281]="闪电之盾",
    [51533]="野性狼魂",[2894]="火元素图腾",
}
local actions={}
for id,name in pairs(spells) do actions[#actions+1]={id,"spell",name} end
table.sort(actions,function(a,b) return a[1]<b[1] end)
local function ready(id)
    local actual=L.RotationSkills.Learned(spells[id],id)
    if not actual or cs:GetSpellCD(actual)>.25 then return end
    if IsUsableSpell and not IsUsableSpell(actual) then return end
    if IsSpellInRange and IsSpellInRange(spells[id],"target")==0 then return end
    return actual
end
local function nextHint()
    if not UnitCanAttack("player","target") or UnitIsDeadOrGhost("target") then return 6603 end
    local mode=L:GetAOEMode()
    local aoe=mode=="aoe" or (mode=="smart" and (apl:GetSceneEnemyCount(10) or apl:GetEnemyCount(10) or 1)>=3)
    local fire,name=GetTotemInfo(1)
    local autoTotems=L:GetSpecConfig("autoTotems")~=false
    local shock=cs:GetDebuffMine("target",49233)
    local _,stacks=cs:GetBuff("player",53817)
    local burst=UnitAffectingCombat("player") and apl:IsBossFight() and apl:IsTargetBossUnit()
        and L:GetSpecConfig("autoBurst")
    local skill
    if burst then
        skill=ready(51533) or (autoTotems and name~="火元素图腾" and ready(2894))
        if skill then return skill end
    end
    if stacks>=5 then
        skill=(aoe and ready(49271)) or (shock>1 and ready(60043)) or ready(49238)
        if skill then return skill end
    end
    if aoe then
        skill=(fire and ready(61657)) or (autoTotems and not fire and ready(58734))
        if skill then return skill end
    end
    if shock<=1.5 and ready(49233) then return ready(49233) end
    local main=GetInventoryItemID("player",16)
    local equip=main and select(9,GetItemInfo(main))
    local off=GetInventoryItemID("player",17)
    local smash=not off and (equip=="INVTYPE_2HWEAPON" or not equip) and ready(1272856)
    return ready(17364) or smash or (off and ready(60103)) or ready(49231)
        or (cs:GetBuff("player",49281)==0 and ready(49281)) or 6603
end
L:RegisterRotation("enhancement",{
    name="增强萨", meta={class="SHAMAN",tab=2,order=2,label="增强萨",sqw=180,
        keyTalents={{tab=2,spellID=17364,name="风暴打击"},{tab=2,spellID=51533,name="野性狼魂"}}},
    ActionEntries=actions,
    GetDefaultConfig=function() return {autoBurst=true,autoTotems=true} end,
    GetOptions=function() return {
            autoTotems = {
                type = "toggle", name = "自动提示图腾", order = 1.5,
                desc = "关闭后不再提示放置图腾。",
                get = function() return L:GetSpecConfig("autoTotems") ~= false end,
                set = function(_, v) L:SetSpecConfig("autoTotems", v == true) end,
            },
    } end,
    GetNextSpell=nextHint
})
