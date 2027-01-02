-- SPDX-License-Identifier: GPL-3.0-only
-- 社区版增强萨。以技能书和当前武器为依据，缺失技能跳过。
local _,L=...
local cs,apl=L.CombatState,L.APL
local LiuyueChrono,Util,APL,CS=L,L.Util,apl,cs
-- 增强只按当前目标判断首领。首领战中的小怪不自动继承整组召唤权限。
local function enhMode(key,boss)
    local mode=tonumber(LiuyueChrono:GetSpecConfig(key)) or 1
    return mode==2 or (mode==1 and boss)
end
local function enhCall(boss,mana)
    if not GetTotemInfo or mana<=20 or not enhMode("enhCallMode",boss) then return false end
    for i=1,4 do
        local present,name=GetTotemInfo(i)
        if present and name and name~="" then return false end
    end
    return true
end

-- 以实际生命变化估算副目标。刚出现的小怪不按 999 秒长寿命处理。
local enhSamples,enhClean={},0
local function enhLife(unit,boss,now)
    if unit=="target" then
        local estimate
        if not boss and LiuyueChrono.GetDeathPredictTime then
            estimate=LiuyueChrono:GetDeathPredictTime()
        else
            estimate=Util.TargetDeadTime()
        end
        if estimate and estimate>0 and (estimate<999 or boss) then return estimate end
    end
    local guid,hp=UnitGUID(unit),UnitHealth and UnitHealth(unit)
    if not guid or not hp or hp<=0 then return 0 end
    if now>=enhClean then
        enhClean=now+8
        for id,s in pairs(enhSamples) do if now-s.at>6 then enhSamples[id]=nil end end
    end
    local s=enhSamples[guid]
    if not s or now-s.at>6 or hp>s.hp then
        enhSamples[guid]={at=now,hp=hp}
        return 0
    elseif now-s.at>=1 then
        s.rate=(s.hp-hp)/(now-s.at)
        s.at,s.hp=now,hp
    end
    return s.rate and s.rate>0 and hp/s.rate or 0
end
local enhCC={118,12824,12825,12826,28271,28272,61305,61721,61780,9484,9485,10955,
    6770,2070,11297,51724,3355,14308,14309,2637,18657,18658,20066,51514,710,18647,
    19386,24132,24133,27068,49011,49012,2094,6358,5782,6213,6215,33786}
local function enhPack(boss,melee,life)
    local hit,long=false,false
    local now=GetTime()
    local function check(unit)
        if not UnitExists(unit) or not UnitCanAttack("player",unit) or UnitIsDead(unit) then return true end
        if not (unit=="target" and melee) and not (Util.WithinYardsStrict and Util.WithinYardsStrict(unit,10)) then return true end
        if not UnitAffectingCombat(unit) or (UnitIsCharmed and UnitIsCharmed(unit))
            or (CS.HasAnyDebuff and CS:HasAnyDebuff(unit,enhCC))
            or (APL.IsAOEIgnoredUnit and APL:IsAOEIgnoredUnit(unit)) then return false end
        hit=true
        if life and (life<=0 or enhLife(unit,boss,now)>=life) then long=true end
        return true
    end
    if not check("target") then return false,false end
    for unit in pairs(APL.activePlates or {}) do
        if not check(unit) then return false,false end
    end
    return hit,long
end

local spells={
    [66842]="元素的召唤",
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
    local mana=Util.ManaPercent()
    local boss=apl:IsBossFight() and apl:IsTargetBossUnit()
    local combat=UnitAffectingCombat("player")
    local melee=IsSpellInRange(spells[17364],"target")==1
    local close,long=enhPack(boss,melee,tonumber(L:GetSpecConfig("enhMagmaLife")) or 12)
    if combat and melee and close and GetUnitSpeed("player")==0 and enhCall(boss,mana) and ready(66842) then return 66842 end
    local shock=cs:GetDebuffMine("target",49233)
    local _,stacks=cs:GetBuff("player",53817)
    local burst=UnitAffectingCombat("player") and apl:IsBossFight() and apl:IsTargetBossUnit()
        and L:GetSpecConfig("autoBurst")
    local skill
    if burst then
        skill=ready(51533) or (L:GetSpecConfig("useFireElemental")~=false and not (name or ""):find("火元素",1,true) and ready(2894))
        if skill then return skill end
    end
    if stacks>=5 then
        skill=(aoe and ready(49271)) or (shock>1 and ready(60043)) or ready(49238)
        if skill then return skill end
    end
    if combat and close then
        if not fire and long and enhMode("enhMagmaMode",boss) and GetUnitSpeed("player")==0 and ready(58734) then return 58734 end
        if fire and name and name~="" and L:GetSpecConfig("enableFireNova")~=false
            and mana>=(tonumber(L:GetSpecConfig("enhNovaMana")) or 30) and ready(61657) then return 61657 end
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
    GetDefaultConfig=function() return {autoBurst=true,useFireElemental=true,enhCallMode=1, enhMagmaMode=1, enhMagmaLife=12, enableFireNova=true, enhNovaMana=30, recallAfterFight=false,} end,
    GetOptions=function() return {
            enhCallMode = {
                type="select", values={"仅首领","全部战斗","手动"}, name="元素的召唤", order=1.1,
                desc="仅首领默认开启。四槽全空、法力高于 20% 才铺整组，缺单根不重铺。脱战仅对已选中的首领准备。",
                get=function() return tonumber(LiuyueChrono:GetSpecConfig("enhCallMode")) or 1 end,
                set=function(_,v) LiuyueChrono:SetSpecConfig("enhCallMode",v) end,
            },
            enhMagmaMode = {
                type="select", values={"仅首领","全部战斗","手动"}, name="熔岩图腾", order=1.2,
                desc="独立补熔岩，不覆盖火元素和其他手动火图腾。全部战斗也会检查附近敌人和预计存活时间。",
                get=function() return tonumber(LiuyueChrono:GetSpecConfig("enhMagmaMode")) or 1 end,
                set=function(_,v) LiuyueChrono:SetSpecConfig("enhMagmaMode",v) end,
            },
            enhMagmaLife = {
                type="range", min=0, max=30, step=1, name="熔岩最低存活秒数", order=1.3,
                desc="10 码内至少一个有效目标预计还能存活这么久。0 不限制存活时间。",
                get=function() return tonumber(LiuyueChrono:GetSpecConfig("enhMagmaLife")) or 12 end,
                set=function(_,v) LiuyueChrono:SetSpecConfig("enhMagmaLife",v) end,
            },
            enableFireNova = {
                type="toggle", name="火焰新星", order=1.4,
                desc="允许配合手动放置的火图腾使用，受法力和近身安全检查限制。",
                get=function() return LiuyueChrono:GetSpecConfig("enableFireNova") ~= false end,
                set=function(_,v) LiuyueChrono:SetSpecConfig("enableFireNova",v) end,
            },
            enhNovaMana = {
                type="range", min=0, max=100, step=5, name="新星最低法力 (%)", order=1.5,
                desc="低于此比例不推荐火焰新星。0 取消额外法力限制。",
                get=function() return tonumber(LiuyueChrono:GetSpecConfig("enhNovaMana")) or 30 end,
                set=function(_,v) LiuyueChrono:SetSpecConfig("enhNovaMana",v) end,
            },
            recallAfterFight = {
                type="toggle", name="脱战收回图腾", order=1.6,
                desc="启用脱战准备时，战后 1.5 至 7 秒内可收回原有普通图腾。有敌对目标、倒数或元素在场时跳过。",
                get=function() return LiuyueChrono:GetSpecConfig("recallAfterFight") == true end,
                set=function(_,v) LiuyueChrono:SetSpecConfig("recallAfterFight",v) end,
            },
            useFireElemental = {
                type="toggle", name="火元素图腾", order=1.7,
                desc="需要同时开启爆发。",
                get=function() return LiuyueChrono:GetSpecConfig("useFireElemental") ~= false end,
                set=function(_,v) LiuyueChrono:SetSpecConfig("useFireElemental",v) end,
            },
    } end,
    GetNextSpell=nextHint
})
