local L=LiuyueChrono
local api=LiuyueChronoAPI
assert(api.version==1)
assert(AzeUI.Panel and AzeUI.Button)
local tick=frames[#frames].scripts.OnUpdate
assert(tick)
local hits=0
assert(api.Subscribe("example",function(s) s.plan="changed"; hits=hits+1 end))
assert(not api.Subscribe("example",function() end))
assert(not api.Subscribe("../../",function() end))
assert(api.RegisterHint("bad",function() error("isolated") end))
local count,classes,errors=0,0,0
for cls in pairs(L.Registry.GetSupportedClasses()) do
    print(cls,#L.Registry.ClassPlans(cls))
    class=cls
    if #L.Registry.ClassPlans(cls)>0 then classes=classes+1 end
    for _,p in ipairs(L.Registry.ClassPlans(cls)) do
        assert(L:SetManualPlan(p.id),p.id)
        assert(L.Registry.ResolveActivePlan()==p.id,p.id)
        count=count+1
        tick(nil,.2)
        SlashCmdList.LIUYUECHRONO("status")
        if api.Snapshot().plan ~= p.id then
            errors=errors+1
            print("FAILED",p.id,L._lastAPLError or status or chat)
        end
    end
end
print("classes",classes,"plans",count,"errors",errors)
assert(classes==10 and count==37 and errors==0 and hits>=count)
-- In combat with one hostile NPC, no actionable spell in the mock spellbook.
UnitExists=function(u) return u=="player" or u=="target" end
UnitCanAttack=function(_,u) return u=="target" end
UnitAffectingCombat=UnitExists
UnitGUID=function(u)
    if u=="player" then return "Player-1-TEST"
    elseif u=="target" then return "Creature-0-0-0-0-16524-TEST" end
end
local failed=0
for cls in pairs(L.Registry.GetSupportedClasses()) do
    class=cls
    for _,p in ipairs(L.Registry.ClassPlans(cls)) do
        assert(L:SetManualPlan(p.id))
        local ok, err = pcall(L.Rotations[p.id].GetNextSpell)
        if not ok then failed=failed+1;print("FAILED",p.id,err) end
        tick(nil,.2)
        SlashCmdList.LIUYUECHRONO("status")
        if api.Snapshot().plan~=p.id or L._lastAPLError or not status:find("v1.2.5",1,true) then
            failed=failed+1
            print("FAILED",p.id,L._lastAPLError or status)
        end
    end
end
assert(failed==0)
SlashCmdList.LIUYUECHRONO("")
tick(nil,.2)
assert(LiuyueChronoWindow:IsShown())
assert(not L.RotationButton and not L.License and not L.PlanLoader)
class="SHAMAN"
L:SetManualPlan("enhancement")
known={[1272856]=true,[60103]=true}
GetInventoryItemID=function(_,slot) if slot==16 then return 123 end end
GetItemInfo=function() return "hammer",nil,nil,nil,nil,nil,nil,nil,"INVTYPE_2HWEAPON" end
IsUsableSpell=fixed(true)
IsSpellInRange=fixed(1)
assert(L.Rotations.enhancement.GetNextSpell()==1272856)
GetInventoryItemID=fixed(123)
assert(L.Rotations.enhancement.GetNextSpell()==60103)
fire("ENCOUNTER_START",658,"埃兰之影",244,25)
tick(nil,.2)
assert(api.Snapshot().encounter==658)
fire("ENCOUNTER_END",658,"埃兰之影",244,25,1)
tick(nil,.2)
assert(api.Snapshot().encounter==0)
print("PASS isolated callbacks, weapon variants and encounters")
