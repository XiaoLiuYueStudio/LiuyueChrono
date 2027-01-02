-- 血冰传染。血符文优先保障下一轮续病，铜墙内再考虑双死湮没。
local _, L = ...
local Core = L.FrostDK
local ID, step = Core.ID, Core.steps
local Blood = {
    state = {},
    opener = {step.ice, step.plague, step.blood, step.wall, step.ob, step.dragon, step.pest, step.empower},
    packOpener = {step.ice, step.plague, step.pest, step.wall, step.blast, step.dragon, step.empower},
}
Core.Blood = Blood

function Blood.PestThreshold(build)
    -- 自动识别无法区分流派时保留旧版通用阈值。
    return build=="unknown" and 5 or 4
end

local function area(s)
    return Core.Cleave(s)
        or Core.AreaProcs(s)
        or Core.AreaRunes(s)
end

local function single(s)
    local canSpend = Core.CanSpendDeath(s)
    -- 短病要为传染留出一枚符文。单死符文留给后续填充，墙内或双死可提前湮没。
    if not s.dense and s.minDisease>10 and s.obNow and canSpend and (s.hasPoFBuff or s.DRune>=2) then
        return ID.Obliterate
    end
    return Core.SingleProcs(s) or Core.RuneFiller(s, canSpend)
end

function Blood.GetNextSpell()
    return Core.Evaluate(Blood)
end

-- 常规仍按 4 秒（或手填值）。只在最后一枚符文、铜墙和增效之间出现空档时提前刷新。
local function earlyRefresh(s)
    if s.finish or not s.pestCanRefresh or not s.pestReady or not s.pestIntervalOK
        or Core.PestPending() or Core.InSequence() or s.minDisease>10 or s.minDisease<=s.pestThreshold
        or s.BRune+s.DRune==0 then return end
    local wall=s.burstOK and s.hasPoFBuff
    local beforeEmpower=wall and s.autoEmpowerRune and s.EmpowerRuneCD<=s.CastWindow
        and s.FRune+s.URune==0 and s.BRune+s.DRune==1 and s.RunicPower<=s.RunePowerMax-35
    if beforeEmpower then return ID.Pestilence end
    if s.manualPest or s.protectDragon then return end
    -- 开墙前用一枚死符文续病，另一血槽马上到位且仍有完整冰邪对。
    if s.burstOK and s.autoUnbreakArmor and not s.hasPoFBuff and s.pofReady<=1
        and s.FRune+s.URune==4 and s.DRune>0 and math.max(s.Rune1CD,s.Rune2CD)<=1.5 then
        return ID.Pestilence
    end
    if not s.lastBlood then return end
    -- 不抢不耗死亡符文的湮没、免费凛风和已具备条件的龙喷。
    if s.obNow or (Core.RimeFor(s.r) and s.HowlingBlastCD<=s.CastWindow) then return end
    if s.minDisease>6 and s.permission and s.RunicPower>=s.RunePowerMax-10
        and s.FrostStrikeCD<=s.CastWindow then return end
    if wall or s.minDisease<6 or math.max(s.Rune1CD,s.Rune2CD)>=5 then return ID.Pestilence end
end

function Blood.Priority(s)
    local action = Core.FinishWall(s)
        or Core.RescueDisease(s)
        or Core.Burst(s)
        or Core.Resume(s)
        or Core.Finish(s)
        or Core.MissingDisease(s)
        or Core.Utility(s)
        or Core.Dragon(s)
        or Core.Empower(s)
        or Core.Refresh(s)
        or earlyRefresh(s)
        or Core.Spread(s)
    if action then return action end

    -- 旧副本严格序列允许本次返回空，等待符文恢复时不能抢插后面的填充。
    if Core.StartPestWall(s) then return Core.StepSequence(s) end
    action = Core.WallItems(s) or Core.PoolForWall(s)
    if action then return action end
    if Core.StartWallCombo(s) then return Core.StepSequence(s) end

    return Core.Wall(s)
        or area(s)
        or Core.DumpPower(s)
        or single(s)
        or Core.Fallback(s, 1.5)  -- 血冰等一个公共冷却，优先保住下一次传染。
end
