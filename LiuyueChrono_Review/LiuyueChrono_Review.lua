-- 复盘开关与推荐引擎无关。脱战后结算，不在战斗事件路径排序或刷新 UI。
local addon,R=...
local frame=CreateFrame("Frame")
local fight, pending, player, pet, ticker
local feed="COMBAT_LOG_EVENT_UNFILTERED"
local function active()
    return UnitAffectingCombat("player") or (InCombatLockdown and InCombatLockdown())
end
local function encounter()
    return IsEncounterInProgress and IsEncounterInProgress()
end
local function update()
    if R.Refresh and not active() then R.Refresh() end
end
local function stop()
    if ticker then ticker:Cancel(); ticker=nil end
    fight,pending,R.recording=nil,nil,nil
end
local function finish(now,result,partial)
    if not fight then return end
    local f=fight
    stop()
    if partial then f.r.partial=true end
    if f.r.total>0 and R.Store(R.Finish(f,now,result)) then R.newest=true end
    update()
end
local function begin(partial,id,name,diff)
    if not R.db or not R.db.options.enabled then return end
    pending=nil
    fight=R.New(GetTime(),partial,id,name,diff)
    R.recording=fight~=nil
    if fight and fight.r.role=="输出" then
        ticker=C_Timer.NewTicker(.25,function()
            if fight and not pending then R.Sample(fight,GetTime()) end
        end)
    end
end
local function endLater()
    local f=fight
    if not f then update();return end
    local at=GetTime()
    pending=at
    local function check()
        if fight~=f or pending~=at then return end
        if active() then pending=nil; return end
        if f.r.encounter and encounter() then
            C_Timer.After(3,check)
            return
        end
        finish(at,nil,f.r.encounter~=nil)
    end
    C_Timer.After(f.r.encounter and 6 or 1.5,check)
end
-- 兼容直接传参的时光客户端与通过 CombatLogGetCurrentEventInfo 取参的客户端。
local function log(stamp,ev,hidden,source,...)
    if not fight then
        -- 首击有时比进战事件早。仅以本人的伤害/对敌成功施法启动，忽略城内增益。
        if not source or (source~=player and source~=pet) then return end
        if ev~="SPELL_DAMAGE" and ev~="SWING_DAMAGE" and ev~="RANGE_DAMAGE" and ev~="SPELL_CAST_SUCCESS" then return end
        local flags=select(6,...) -- source 后的第六项是目标标记
        if not flags or bit.band(flags,0x60)==0 then return end
        begin(false)
        if not fight then return end
        if not active() then endLater() end
    end
    R.Event(fight,GetTime(),stamp,ev,hidden,source,...)
end
function R.Enable(value)
    R.db.options.enabled=value
    if value then
        player,pet=UnitGUID("player"),UnitGUID("pet")
        frame:RegisterEvent(feed)
        if active() and not fight then begin(true) end
    else
        frame:UnregisterEvent(feed)
        stop()
    end
end
frame:SetScript("OnEvent",function(_,ev,...)
    if ev=="ADDON_LOADED" then
        if (...)~=addon then return end
        R.Init()
        frame:UnregisterEvent(ev)
        R.Enable(R.db.options.enabled)
        return
    end
    if not R.db or not R.db.options.enabled then return end
    if ev==feed then
        if select("#",...)>=2 then log(...)
        elseif CombatLogGetCurrentEventInfo then log(CombatLogGetCurrentEventInfo()) end
    elseif ev:sub(1,15)=="UNIT_SPELLCAST_" then
        if fight then R.UnitSpell(fight,ev,...) end
    elseif ev=="UNIT_PET" then
        if (...)=="player" then
            pet=UnitGUID("pet")
            if fight then R.SetPet(fight) end
        end
    elseif ev=="PLAYER_ENTERING_WORLD" then
        player,pet=UnitGUID("player"),UnitGUID("pet")
        if active() and not fight then begin(true) end
    elseif ev=="PLAYER_LEAVING_WORLD" or ev=="PLAYER_LOGOUT" then
        finish(pending or GetTime(),"片段",true)
    elseif ev=="PLAYER_REGEN_DISABLED" then
        if fight and pending and not fight.r.encounter and GetTime()-pending>=1.5 then finish(pending) end
        pending=nil
        if not fight then begin(false) end
    elseif ev=="PLAYER_REGEN_ENABLED" then
        endLater()
    elseif ev=="ENCOUNTER_START" then
        local id,name,diff=...
        if fight and fight.r.encounter==id then pending=nil;return end
        if fight and not fight.r.encounter and GetTime()-fight.start<=2 then
            local r=fight.r
            r.encounter,r.title,r.diff,r.kind=id,name,diff or r.diff,"boss"
            pending=nil
        else
            if fight then finish(pending or GetTime(),nil,fight.r.encounter~=nil) end
            begin(false,id,name,diff)
        end
    elseif ev=="ENCOUNTER_END" then
        local id,name,diff,_,kill=...
        if not fight or (fight.r.encounter and fight.r.encounter~=id) then return end
        local r=fight.r
        if not r.encounter then
            r.encounter,r.title,r.diff,r.kind,r.partial=id,name,diff or r.diff,"boss",true
        end
        finish(GetTime(),(kill==1 or kill==true) and "击杀" or "未击杀")
    end
end)
for _,ev in ipairs({"ADDON_LOADED","PLAYER_ENTERING_WORLD","PLAYER_LEAVING_WORLD","PLAYER_LOGOUT","UNIT_PET",
    "PLAYER_REGEN_DISABLED","PLAYER_REGEN_ENABLED","ENCOUNTER_START","ENCOUNTER_END"}) do
    frame:RegisterEvent(ev)
end
for _,ev in ipairs({"UNIT_SPELLCAST_SENT","UNIT_SPELLCAST_START","UNIT_SPELLCAST_SUCCEEDED",
    "UNIT_SPELLCAST_INTERRUPTED","UNIT_SPELLCAST_FAILED"}) do
    frame:RegisterUnitEvent(ev,"player")
end
SLASH_LIUYUECHRONOREVIEW1="/lyreview"
SlashCmdList.LIUYUECHRONOREVIEW=function()
    R.Show()
end
