-- 邪冰传染。保持长病，优先在铜墙内用分流和增效争取连续湮没。
local _, L = ...
local Core = L.FrostDK
local ID, step = Core.ID, Core.steps
local Unholy = {
    state = {},
    opener = {step.ice, step.plague, step.wall, step.ob, step.dragon, step.pest, step.empower},
    packOpener = {step.ice, step.plague, step.pest, step.wall, step.blast, step.dragon, step.empower},
}
Core.Unholy = Unholy

function Unholy.PestThreshold(_, diseaseSeconds)
    return diseaseSeconds==15 and 4 or 3
end

local function beforeEmpower(s)
    -- 增效前，若只剩一枚血或死符文且双病不足一轮，优先用它刷新双病。
    if s.finish or not s.inMeleeRange or Core.PestPending() or not s.pestCanRefresh
        or not (s.pestIntervalOK or Core.PestMissed()) or not s.pestReady then return end
    if not s.dense and s.burstOK and s.hasPoFBuff and s.autoEmpowerRune and s.EmpowerRuneCD<=s.CastWindow
        and s.FRune+s.URune==0 and s.BRune+s.DRune==1 and s.minDisease<=10.5
        and s.RunicPower<=s.RunePowerMax-35 then return ID.Pestilence end
end

local function burst(s)
    local action = Core.LastDragon(s) or Core.Potion(s)
    if action then return action end
    Core.CheckDragonProc(s)
    return Core.Equipment(s)
        or Core.WallDragon(s)
        or Core.Opener(s)
end

local function wallObliterate(s)
    if s.useAOE or s.finish or s.pack.unsafe or Core.InSequence() or not s.burstOK
        or not s.inMeleeRange or not s.hasPoFBuff or s.minDisease<=10.5 or Core.PestMissed()
        or s.RunicPower>s.RunePowerMax-20 or s.ObliterateCD>=999 then return end

    -- 增效成功后每次重算资源。若杀戮机器即将消失或需要留符文续病，交回常规优先级。
    if s.erwAt and s.now-s.erwAt<6 and s.obNow
        and (s.FRune*s.URune>0 or s.minDisease>=11.5)
        and not (s.KillingMachineDur>0 and s.KillingMachineDur<1.5) then return ID.Obliterate end

    -- 目前只有一枚可配对的符文。等另一枚来不及时才尝试进攻分流。
    local r = s.r
    local bloodCD = math.max(s.Rune1CD,s.Rune2CD)
    if s.BloodTapCD<=s.CastWindow and s.BRune==0 and s.DRune+s.FRune+s.URune==1
        and s.minDisease>=11.5 and s.pofRemain>1.5 and not Core.RimeFor(r)
        and (s.DRune==1 and (r.active[1] or r.active[2])
            or s.FRune==1 and math.min(r.cd[5],r.cd[6])>s.GCD+1.5
            or s.URune==1 and math.min(r.cd[3],r.cd[4])>s.GCD+1.5)
        and bloodCD>1.5 and s.ObliterateCD<=bloodCD+s.CastWindow then
        return Core.Tap(s.now)
    end
end

local function area(s)
    return Core.Cleave(s)
        or Core.AreaProcs(s)
        or Core.AreaRunes(s)
end

local function single(s)
    local canSpend = Core.CanSpendDeath(s)
    if not s.dense and s.minDisease>8 and s.obNow and canSpend then return ID.Obliterate end
    return Core.SingleProcs(s) or Core.RuneFiller(s, canSpend)
end

function Unholy.GetNextSpell()
    return Core.Evaluate(Unholy)
end

function Unholy.Priority(s)
    local action = Core.FinishWall(s)
        or Core.RescueDisease(s)
        or beforeEmpower(s)
        or burst(s)
        or Core.Resume(s)
        or Core.Finish(s)
        or Core.MissingDisease(s)
        or Core.Utility(s)
        or Core.Dragon(s)
        or Core.Empower(s)
        or Core.Refresh(s)
        or Core.Spread(s)
    if action then return action end

    if Core.StartPestWall(s) then return Core.StepSequence(s) end
    action = Core.WallItems(s) or wallObliterate(s) or Core.PoolForWall(s)
    if action then return action end
    if Core.StartWallCombo(s) then return Core.StepSequence(s) end

    return Core.Wall(s)
        or area(s)
        or Core.DumpPower(s)
        or single(s)
        or Core.Fallback(s)
end
