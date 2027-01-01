-- Minimal, deterministic client for Lua 5.1 tests. No saved player data.
local frameMethods={}
frames={}
local function noop() end
function wipe(t) for k in pairs(t) do t[k]=nil end return t end
local mt={__index=function(_,k)
    if frameMethods[k] then return frameMethods[k] end
    if k:match("^Set") or k:match("^Register") or k:match("^Enable") or k:match("^Clear") then return noop end
end}
function CreateFrame(kind,name,parent,template)
    assert(not (template or ""):find("Secure"))
    local f=setmetatable({scripts={},events={},visible=true,parent=parent},mt)
    frames[#frames+1]=f
    if name then _G[name]=f end
    return f
end
function frameMethods:CreateTexture() return CreateFrame(nil,nil,self) end
function frameMethods:GetParent() return self.parent end
function frameMethods:IsVisible() return self.visible end
frameMethods.CreateFontString=frameMethods.CreateTexture
function frameMethods:RegisterEvent(k) self.events[k]=true end
function frameMethods:UnregisterEvent(k) self.events[k]=nil end
function frameMethods:UnregisterAllEvents() self.events={} end
function frameMethods:SetScript(k,v) self.scripts[k]=v end
function frameMethods:HookScript(k,v) self.scripts[k]=v end
function frameMethods:GetScript(k) return self.scripts[k] end
function frameMethods:IsShown() return self.visible end
function frameMethods:Show() self.visible=true end
function frameMethods:Hide() self.visible=false end
function frameMethods:SetShown(v) self.visible=v end
function frameMethods:SetText(t) self.text=t end
function frameMethods:GetText() return self.text end
function frameMethods:GetWidth() return 800 end
function frameMethods:GetHeight() return 600 end
function frameMethods:GetFrameLevel() return 1 end
function fire(e,...)
    for i=1,#frames do
        local f=frames[i]
        if f.events[e] and f.scripts.OnEvent then f.scripts.OnEvent(f,e,...) end
    end
end
function fixed(x) return function() return x end end
UIParent=CreateFrame()
DEFAULT_CHAT_FRAME={AddMessage=function(_,s) if not s:find("bad ") then status=s end end}
SlashCmdList={}; UISpecialFrames={}; STANDARD_TEXT_FONT="Fonts"; tinsert=table.insert
class="ROGUE"
known={}
function UnitClass() return class,class end
function UnitRace() return "兽人","Orc" end
function UnitName(u) return u end
function UnitGUID(u) if u=="player" then return "Player-1-TEST" end end
function UnitExists(u) return u=="player" end
UnitIsUnit=function(a,b) return a==b end
function GetSpellInfo(id) return tostring(id),nil,42,0,nil,40,id end
function GetSpellCooldown() return 0,0,1 end
function GetInventoryItemCooldown() return 0,0,0 end
GetItemCooldown=GetInventoryItemCooldown
function GetTalentTabInfo() return "test",nil,0 end
function GetSpellTabInfo() return "tab",1,0,0 end
function GetBuildInfo() return "3.80.2","",nil,38002 end
function IsSpellKnown(id) return known[id] or false end
IsPlayerSpell=IsSpellKnown
GetLocale=fixed("zhCN")
GetTime=fixed(300)
GetSpellTexture=fixed(42)
GetInventoryItemLink=noop
GetSpellCritChance=fixed(10)
UnitSpellHaste=fixed(0)
UnitAttackSpeed=fixed(2.6)
function GetPowerRegen() return 10,10 end
CheckInteractDistance=fixed(true)
GetActiveTalentGroup=fixed(1)
GetNumTalentTabs=fixed(3)
UnitLevel=fixed(80)
UnitHealth=fixed(95)
UnitHealthMax=fixed(100)
UnitPowerMax=fixed(100)
UnitFactionGroup=fixed("Horde")
GetCVar=fixed("400")
GetServerTime=fixed(1)
UnitClassification=fixed("normal")
IsLoggedIn=fixed(true)
GetSpellPowerCost=fixed({})
C_Timer={After=noop,NewTicker=noop}
bit={band=fixed(0),bxor=fixed(0)}
for word in ("UnitPower GetInventorySlotInfo GetNumTalents GetNumSpellTabs GetNumGroupMembers GetUnitSpeed GetComboPoints GetNumPartyMembers GetNumRaidMembers GetShapeshiftForm GetTotemTimeLeft GetPetHappiness GetSpellBonusDamage GetSpellCount GetItemCount GetTimePreciseSec GetNumSubgroupMembers GetRuneCount GetNumShapeshiftForms"):gmatch("%S+") do _G[word]=fixed(0) end
for word in ("IsMounted IsResting UnitAffectingCombat UnitIsDeadOrGhost UnitIsDead IsInGroup IsInRaid IsInInstance IsStealthed IsInGuild IsUsableSpell InCombatLockdown UnitCanAttack UnitIsEnemy IsFlying IsFalling UnitIsGhost IsCurrentSpell IsAutoRepeatSpell UnitOnTaxi UnitIsPlayer UnitCanAssist UnitIsFriend IsSwimming IsEating IsSpellInRange IsInParty IsEquippedItem IsEquippedItemType IsSpellKnownOrOverridesKnown"):gmatch("%S+") do _G[word]=fixed(false) end
for word in ("GetItemInfo GetItemSpell GetInventoryItemID GetInventoryItemTexture GetGlyphSocketInfo GetTalentInfo GetSpellSubtext GetTotemInfo UnitChannelInfo UnitCastingInfo UnitBuff UnitDebuff UnitAura UnitCreatureType GetWeaponEnchantInfo GetInstanceInfo UnitThreatSituation UnitDetailedThreatSituation GetRuneCooldown GetRuneType GetShapeshiftFormInfo GetPetActionInfo GetNetStats GetActionInfo GetSpecialization"):gmatch("%S+") do _G[word]=noop end

time=fixed(1700000000)
date=os.date
