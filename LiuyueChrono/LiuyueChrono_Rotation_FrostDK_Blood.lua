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

local function burst(s)
    local action = Core.LastDragon(s) or Core.Potion(s)
    if action then return action end
    Core.CheckDragonProc(s)
    return Core.Equipment(s)
        or Core.WallDragon(s)
        or Core.Opener(s)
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

function Blood.Priority(s)
    local action = Core.FinishWall(s)
        or Core.RescueDisease(s)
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

    -- 旧副本严格序列允许本次返回空，等待符文恢复时不能抢插后面的填充。
    if Core.StartPestWall(s) then return Core.StepSequence(s) end
    action = Core.WallItems(s) or Core.PoolForWall(s)
    if action then return action end
    if Core.StartWallCombo(s) then return Core.StepSequence(s) end

    return Core.Wall(s)
        or area(s)
        or Core.DumpPower(s)
        or single(s)
        or Core.Fallback(s)
end
