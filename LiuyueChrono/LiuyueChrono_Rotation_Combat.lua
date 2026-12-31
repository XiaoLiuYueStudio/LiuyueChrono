-- ============================================================
-- 战斗贼输出循环（2026-08-21 重做）
-- 融合本项目框架：爆发门控(burstOK)、破甲兼容战士破甲(7386)、
-- 嫁祸射程检查(HasTricksTarget)、脚踢白名单、延迟BF场景门控、
-- 目标死亡预估(TTD)双档斩杀
-- ============================================================
local _, LiuyueChrono = ...

-- Named encounter units use the shared GUID-deduplicated scan, including boss tokens.
local ULDUAR_FAN_TARGETS = {
    [749] = { names = { "左臂", "右臂" }, count = 2 },
    [750] = { names = { "群居护卫者" }, count = 4 },
    [754] = { names = { "巨兽二型", "VX-001", "空中指挥单位", "空中指挥单元" }, count = 3 },
}

local function UlduarFanMode(apl, encounterID)
    local scene = ULDUAR_FAN_TARGETS[encounterID]
    if scene then return apl:CountNamedUnits(scene.names) >= scene.count end
end

local COMBAT_BURST_ENCOUNTERS = { [746] = true, [748] = true, [752] = true, [754] = true, [756] = true }
local MIMIRON_ROBOTS = {
    ["突击机器人"] = true, ["废物机器人"] = true, ["废弃机器人"] = true, ["炸弹机器人"] = true,
}

-- 场景返回乱舞、冲动、杀戮的放行条件，以及冲动在三招中的优先级。
local function CombatBurstScene(encounterID, target, nearby, assembled)
    if encounterID == 746 or encounterID == 752 then
        local onBoss = target == (encounterID == 746 and "锋鳞" or "托里姆")
        return onBoss, onBoss, onBoss, "last"
    elseif encounterID == 748 then
        local runeMaster = target == "符文大师莫尔基姆"
        local steelbreaker = target == "断钢者"
        return runeMaster or steelbreaker, runeMaster or steelbreaker, steelbreaker, "first"
    elseif encounterID == 754 then
        local feetOrTorso = target == "巨兽二型" or target == "VX-001"
        local head = target == "空中指挥单位" or target == "空中指挥单元"
        if assembled and (feetOrTorso or head) then return true, true, true, "last" end
        if feetOrTorso then return true, true, true, "last" end
        if head then return false, true, true, "middle" end
        local robotPack = MIMIRON_ROBOTS[target] and nearby >= 2
        return robotPack, robotPack, robotPack, "middle"
    elseif encounterID == 756 then
        if target == "尤格-萨隆的卫士" then
            local pack = nearby >= 2
            return pack, pack, pack, "last"
        elseif target == "尤格-萨隆的大脑" then
            return nearby >= 2, true, true, "last"
        elseif target == "重压触须" then
            return true, true, true, "last"
        elseif target == "尤格-萨隆" or target == "不朽守护者" then
            local pack = nearby >= 2
            return pack, true, true, "first"
        end
        return false, false, false
    end
end




LiuyueChrono.Rotations = LiuyueChrono.Rotations or {}

local CS = LiuyueChrono.CombatState

-- 【11-01】3.3.5 兼容 IsKnown（同刺杀）：IsPlayerSpell 在 MoP 才引入
local function IsKnown(spellID)
    if IsPlayerSpell and IsPlayerSpell(spellID) then return true end
    if IsSpellKnown and IsSpellKnown(spellID) then return true end
    return false
end

-- 【11-01】按名称查找单位帧（同刺杀 TocFindUnit）：target/focus/boss1-4/姓名板
local function TocFindUnit(name)
    if UnitExists("target") and UnitName("target") == name then return "target" end
    if UnitExists("focus") and UnitName("focus") == name then return "focus" end
    for i = 1, 4 do
        local u = "boss" .. i
        if UnitExists(u) and UnitName(u) == name then return u end
    end
    local plates = LiuyueChrono.APL and LiuyueChrono.APL.activePlates
    if plates then
        for u in pairs(plates) do
            if UnitExists(u) and UnitName(u) == name then return u end
        end
    end
    return nil
end

-- 【11-01】通用读条检测（同刺杀 GetBossCastElapsed，含魔改服 UnitCastingInfo 签名自适应）：返回「已进行秒数, 总时长」
local dodgeCastLoggedStart = nil
local function GetBossCastElapsed(bossName, castName)
    if not bossName or not castName then return nil end
    local u = TocFindUnit(bossName)
    if not u then return nil end
    local name, _, _, r4, r5, r6 = UnitCastingInfo(u)
    if name ~= castName then return nil end
    local startTime, endTime
    if type(r4) == "number" and type(r5) == "number" and r5 > r4 and (r5 - r4) < 60000 then
        startTime, endTime = r4, r5   -- 零售布局（魔改客户端）
    elseif type(r5) == "number" and type(r6) == "number" and r6 > r5 and (r6 - r5) < 60000 then
        startTime, endTime = r5, r6   -- 3.3.5 原生布局
    end
    if not startTime then return nil end
    local elapsed = GetTime() - startTime / 1000
    local total = (endTime - startTime) / 1000
    if elapsed < 0 or elapsed > total then return nil end
    if LiuyueChrono.DebugLog and dodgeCastLoggedStart ~= startTime then
        dodgeCastLoggedStart = startTime
        LiuyueChrono:DebugLog("DODGE-CAST", "检测读条 %s@%s elapsed=%.2f total=%.2f",
            tostring(castName), tostring(bossName), elapsed, total)
    end
    return elapsed, total
end

-- 战斗贼技能 ID 表
local S = {
    SinisterStrike = 48638,  -- 影袭（满级；实测数据用 48638；
                             -- APL.ID 的 48667 为历史遗留未使用值）
    KillingSpree   = 51690,  -- 杀戮盛筵
    AdrenalineRush = 13750,  -- 冲动
    SunderArmor    = 7386,   -- 战士破甲（与盗贼破甲 8647 同名异ID，需兼容检测）
    GCD            = 61304,
}

-- 时光服的部分遭遇号与十字军试炼重复。先校验副本，再归一化 100xxx 别名。
local sceneNames = {
    [649]="莫加尔大王", [650]="屠龙者格鲁尔", [651]="玛瑟里顿",
    [652]="猎手阿图门", [653]="莫罗斯", [655]="歌剧院", [656]="馆长",
    [657]="特雷斯坦·邪蹄", [658]="埃兰之影", [662]="夜之魇",
    [746]="锋鳞", [748]="钢铁议会", [749]="科隆加恩", [750]="欧尔莉亚",
    [752]="托里姆", [753]="弗蕾亚", [754]="米米尔隆", [755]="维扎克斯将军", [756]="尤格-萨隆",
}
local function ActiveScene()
    local id = LiuyueChrono.currentEncounterID or 0
    if id >= 100000 then id = id - 100000 end
    -- 战斗中重载后可能收不到开战事件。只恢复具名首领的位移保护，不授权特殊小怪。
    if id == 0 and GetInstanceInfo then
        local name = UnitName("target")
        if name == "埃兰之影" or name == "Shade of Aran" then id = 658
        elseif name == "科隆加恩" and select(8, GetInstanceInfo()) == 603 then id = 749 end
    end
    local boss = sceneNames[id]
    if not boss or not LiuyueChrono:GetConfig("bossStratsEnabled") then return end
    local off = LiuyueChrono:GetConfig("disabledBosses")
    if off and (off[id] or off[100000+id] or off[boss] or off[UnitName("target")]) then return end
    if id <= 662 then
        local expected = id <= 650 and 565 or id == 651 and 544 or 532
        if not GetInstanceInfo or select(8, GetInstanceInfo()) ~= expected then return end
    end
    return id
end

local function TargetNPC()
    local guid = UnitGUID("target")
    return guid and tonumber(guid:match("^%a+%-%d+%-%d+%-%d+%-%d+%-(%d+)%-") or "")
end

local function MountedAttumen()
    local npc = TargetNPC()
    return npc == 16152 or (not npc and UnitName("target") == "猎手阿图门"
        and LiuyueChrono.CastWatch and LiuyueChrono.CastWatch.attumenMounted)
end

-- 只在需要保控的战斗才检查。控制可能让单位退出普通 AOE 计数，故另查焦点和姓名板。
local locks = {9484, 118, 6770, 2637, 3355, 20066, 51514}
local function Controlled(u)
    if not UnitExists(u) or UnitIsDead(u) or not UnitCanAttack("player", u) then return false end
    if CheckInteractDistance and not CheckInteractDistance(u, 3) then return false end
    for _, id in ipairs(locks) do
        if (CS:GetDebuff(u, id, "HARMFUL") or 0) ~= 0 then return true end
    end
    return false
end
local ccAt, ccTarget, ccHeld
local function HoldCleave(enc)
    if enc ~= 649 and enc ~= 653 and enc ~= 662 and enc ~= 651 then return false end
    local now, guid = GetTime(), UnitGUID("target")
    if ccTarget == guid and ccAt and now - ccAt < 0.15 then return ccHeld end
    ccAt, ccTarget, ccHeld = now, guid, Controlled("focus") or Controlled("target")
    if not ccHeld then
        for u in pairs(LiuyueChrono.APL.activePlates or {}) do
            if Controlled(u) then ccHeld = true; break end
        end
    end
    return ccHeld
end

local animusNames = { "萨隆邪铁畸体" }
local function ActorsTogether()
    local _, names = LiuyueChrono.APL:GetEnemyCountWide(10)
    local romeo, juliet = false, false
    for _, name in ipairs(names) do
        if name == "罗密欧" or name == "罗米欧" then romeo = true end
        if name == "朱丽叶" then juliet = true end
    end
    return romeo and juliet
end

-- 在头部单独落地时，用本场观察到的杀戮实际冷却判断还能否赶上合体。
local function ReserveForAssembly(assembled)
    local cw = LiuyueChrono.CastWatch
    if not cw then return false end
    if assembled then cw.mimironAssembled = true end
    if not cw.spreeCooldown and GetSpellCooldown then
        local _, duration = GetSpellCooldown(S.KillingSpree)
        if duration and duration > 5 then cw.spreeCooldown = duration end
    end
    local name = UnitName("target")
    if cw.mimironAssembled or (name ~= "空中指挥单位" and name ~= "空中指挥单元") then return false end
    -- CS:GetTargetDeadTime 是血量百分比估算。这里只用当前部件实际掉血外推，刚换目标先等采样。
    local guid, now = UnitGUID("target"), GetTime()
    if cw.headGUID ~= guid then cw.headGUID, cw.headSince = guid, now end
    local remaining = LiuyueChrono.GetDeathPredictTime and LiuyueChrono:GetDeathPredictTime() or 0
    return not cw.spreeCooldown or now - (cw.headSince or now) < 3 or remaining < cw.spreeCooldown + 3
end

-- 危险位移不能只在推荐时检查，上一帧已推荐的杀戮也可能撞上花环。
local function MovementBlocked(enc)
    local cw = LiuyueChrono.CastWatch
    if enc == 749 then return true end
    if enc == 658 then
        local cast = UnitCastingInfo("target")
        return (LiuyueChrono.IsAranWreathActive and LiuyueChrono.IsAranWreathActive(enc, UnitName("target")))
            or (cw and (cw.aranBlastEnd or 0) > GetTime()) or cast == "魔爆术" or cast == "超强奥爆" or cast == "Arcane Explosion"
    elseif enc == 650 then
        local left = CS:GetDebuff("player", 39187, "HARMFUL") or 0
        if cw and left > 0 then cw.combatShatterAt = GetTime() + left + 2.65 end
        return left > 0 or (cw and (cw.combatShatterAt or 0) > GetTime()) or UnitCastingInfo("target") == "碎裂"
    elseif enc == 754 then
        return (cw and cw:IsCasting("震荡冲击")) or UnitCastingInfo("target") == "震荡冲击"
    elseif enc == 750 or enc == 753 then
        return UnitName("target") ~= sceneNames[enc]
    elseif enc == 655 then
        return (CS:GetDebuff("player", 30753, "HARMFUL") or 0) ~= 0
    end
    return false
end

-- 特殊目标只登记单技能，不复用可附加装备、药水、种族或炸弹的常规宏。
-- sceneKey 仅供索引使用，显示、日志、动作类型仍然用原技能。
local sceneActions = {
    {51690, "spell", "杀戮盛筵", sceneKey=-52690, option="enableKillingSpree"},
    {-201, "spell", "剑刃乱舞", sceneKey=-52201, option="enableBladeFlurry"},
    {-220, "spell", "冲动", sceneKey=-52220, option="enableAdrenalineRush"},
    {-200, "macro", "/use item:7676", sceneKey=-52200, option="enableThistleTea"},
}
local byAction = {}
for _, action in ipairs(sceneActions) do byAction[action[1]] = action end

local function PhaseTarget(enc, fan)
    if enc ~= 662 and enc ~= 651 and enc ~= 756 and enc ~= 652 and enc ~= 755 then return false end
    local name, cw = UnitName("target"), LiuyueChrono.CastWatch
    if enc == 662 then
        if name ~= "无法安息的骷髅" or not cw or (cw.boneRainUntil or 0) <= GetTime()
            or LiuyueChrono:IsForceSingle() then return false end
        local npc = TargetNPC()
        if npc and npc ~= 17261 then return false end
        if fan == nil then fan = LiuyueChrono.BossStrats:KarazhanFanMode(enc, name) end
        if not fan then return false end
    elseif enc == 651 then
        if name ~= "地狱火导魔者" or TargetNPC() ~= 17256 or not cw or cw.magtheridonActive
            or not LiuyueChrono:GetSpecConfig("combatChannelers") or LiuyueChrono:IsForceSingle() then return false end
    elseif enc == 756 or enc == 755 then
        if not GetInstanceInfo or select(8, GetInstanceInfo()) ~= 603 then return false end
        if enc == 756 and (name ~= "尤格-萨隆的大脑" or TargetNPC() ~= 33890) then return false end
        if enc == 755 and (name ~= "萨隆邪铁畸体" or TargetNPC() ~= 33524) then return false end
    elseif not MountedAttumen() then
        return false
    end
    local burst = LiuyueChrono.V2 and LiuyueChrono.V2.Burst
    if not burst or not UnitAffectingCombat("player") or not UnitExists("target") or not UnitGUID("target")
        or UnitIsDead("target") or not UnitCanAttack("player", "target") or HoldCleave(enc) then return false end
    local ok, reason = burst:AllowedOnTarget()
    if not ok and reason ~= "encounter_reserve" and reason ~= "trash_target" then return false end
    local policy, gate = LiuyueChrono.TargetPolicy, LiuyueChrono.BurstGate
    if policy and policy.ShouldBurst and not policy:ShouldBurst(name, true) then return false end
    return not (gate and gate:ShouldBlock())
end
local function Enabled(key, phase)
    if phase then return LiuyueChrono:GetSpecConfigRaw(key) == true end
    return LiuyueChrono:GetSpecConfig(key)
end
local phaseGUID, phaseEncounter, phaseAction
local function CombatSeat(id, phase)
    if not phase then return id end
    phaseGUID, phaseEncounter, phaseAction = UnitGUID("target"), LiuyueChrono.currentEncounterID, id
    return byAction[id].sceneKey
end

function LiuyueChrono.CombatScenePermit(action)
    if not phaseGUID or phaseGUID ~= UnitGUID("target") or phaseEncounter ~= LiuyueChrono.currentEncounterID
        or phaseAction ~= action[1] or byAction[action[1]] ~= action
        or LiuyueChrono.Registry.ResolveActivePlan() ~= "combat" or not Enabled(action.option, true) then return false end
    local melee = LiuyueChrono.Util.SpellName(S.SinisterStrike) or LiuyueChrono.Util.SpellName(48667)
    if not melee or IsSpellInRange(melee, "target") ~= 1 then return false end
    local enc = ActiveScene()
    if not PhaseTarget(enc) then return false end
    if action[1] == -200 then
        return UnitPower("player", 3) < 40 and CS:GetTeaCD() <= 0 and CS:ItemCountCached(7676) > 0
            and not CS:RenatakiUsedRecent(8)
    end
    if action[1] == -201 then return not LiuyueChrono:IsForceSingle() and IsKnown(13877) end
    if action[1] == -220 then return IsKnown(S.AdrenalineRush) end
    return IsKnown(S.KillingSpree) and not MovementBlocked(enc)
end
function LiuyueChrono.CombatSpreeBlocked()
    local enc = ActiveScene()
    if enc == 662 then return true end -- 骷髅波只通过上方的独立动作
    if enc == 652 and not MountedAttumen() then
        return not LiuyueChrono.BossStrats:KarazhanBladeFlurryAllowed(enc, UnitName("target"), 100, 0)
    end
    return MovementBlocked(enc) or HoldCleave(enc)
end


local function PickCombatBurst(bladeFlurry, adrenalineRush, killingSpree, rushOrder)
    if rushOrder == "first" and adrenalineRush then return -220 end
    if bladeFlurry then return -201 end
    if rushOrder == "middle" and adrenalineRush then return -220 end
    if killingSpree then return S.KillingSpree end
    if adrenalineRush then return -220 end
end

-- 战斗时间追踪（延迟BF场景门控用：进战记录，脱战清空）
local combatStartTime

-- 检查目标是否有任意来源的破甲效果（盗贼8647/战士7386，按专精破甲规范）
-- 只在允许杀戮的同一目标上等低能量。换目标、进入冷却或规则关闭时重新计时。
local spreeTarget, spreeSince
local function SpreeEnergyReady(energy, ttd)
    local guid, now = UnitGUID("target"), GetTime()
    if not spreeSince or guid ~= spreeTarget then
        spreeTarget, spreeSince = guid, now
    end
    return energy <= 45 or ttd <= 5 or now - spreeSince >= 4
end

-- ============================================================
-- 战斗贼专属席位表 = 盗贼三系共享席位表（敏锐定义，TOC 先加载）
-- + 影袭/杀戮盛筵/冲动爆发宏。不直接改共享表，避免影响敏锐/刺杀席位边界
-- ============================================================
local COMBAT_ACTIONS = {}
-- 降级防护（2026-10）：RogueSharedActions 由敏锐贼（TOC 先加载）导出。若敏锐贼整文件
-- 加载失败（曾发生主循环 upvalue 超 WoW Lua5.1 的 60 硬上限），此处 ipairs(nil) 会连锁崩溃，
-- 且把报错指向本文件、误导排查。用 `or {}` 兜底：共享席位缺失时战斗贼只是少公共席位、不再硬崩。
for _, e in ipairs(LiuyueChrono.RogueSharedActions or {}) do
    COMBAT_ACTIONS[#COMBAT_ACTIONS + 1] = e
end
COMBAT_ACTIONS[#COMBAT_ACTIONS + 1] = {48638, "spell", "影袭"}
COMBAT_ACTIONS[#COMBAT_ACTIONS + 1] = {51690, "spell", "杀戮盛筵"}
-- 冲动爆发宏（风格同 -201 乱舞宏：捆绑双饰品/种族；手套/炸弹已移至共享 -112 卡CD席位独立触发）
COMBAT_ACTIONS[#COMBAT_ACTIONS + 1] = {-220, "macro", "/cast 冲动\n/use 13\n/use 14\n/cast 狮心(种族特长)\n/cast 石像形态(种族特长)\n/cast 血性狂怒(种族特长)\n/cast 狂暴(种族特长)"}

LiuyueChrono:RegisterRotation("combat", {
    meta = {
        class = "ROGUE", tab = 2, hidden = true, label = "战斗",
        -- 注：剑刃乱舞13877不作为战斗系特征——剑舞毁伤贼（毁伤+乱舞、无血之饥渴）
        -- 需稳定落入刺杀系，由循环内部 IsKnown(13877) 运行时走乱舞分支
        keyTalents = {
            -- 杀戮盛筵(51点天赋)
            { tab = 2, spellID = 51690, name = "杀戮盛筵" },
        },
    },
    ActionEntries = COMBAT_ACTIONS,
    GroupActions = sceneActions,
    name = "小六月（盗贼-战斗）",

    GetDefaultConfig = function()
        return {
            autoTricksTrade = true,      -- 自动嫁祸
            autoKick = false,            -- 自动打断（脚踢）
            enableAdrenalineRush = true, -- 自动冲动
            enableKillingSpree = true,   -- 自动杀戮盛筵
            combatChannelers = false,
            enableThistleTea = true,     -- 首领低能量时使用菊花茶
            enableBladeFlurry = true,    -- 自动剑刃乱舞
            smartAOE = true,             -- 半自动AOE（刀扇）
            autoExposeArmor = false,     -- 自动保持破甲
            aoeThreshold = 2,            -- AOE目标数阈值
            autoBurstNonBoss = false,    -- 非Boss战也爆发
            useGloves = true,            -- 工程手套卡CD（有了就用，独立开关）
            useBombs = true,             -- 工程炸弹卡CD（有了就用，独立开关，需学工程）
    vanishReserveAll = true,     -- 【11-09】消失躲一切：按首领读条保留消失
        }
    end,

    GetOptions = function()
        return {
            combatHeader = {
                type = "header",
                name = "【战斗贼专精设置】",
                order = 1,
            },
            vanishReserveAll = {
                type = "toggle",
                name = "消失躲一切",
                desc = "开启后预留消失，在埃兰之影魔爆术、玛克扎尔王子暗影新星或格鲁尔碎裂读条最后 0.35 秒推荐。关闭后不为这三招保留消失。",
                order = 1.5,
                get = function() return LiuyueChrono:GetSpecConfig("vanishReserveAll") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("vanishReserveAll", v) end,
            },
            autoTricksTrade = {
                type = "toggle",
                name = "自动嫁祸",
                desc = "勾选后自动施放嫁祸诀窍（优先焦点，其次目标的目标；队友不在射程自动跳过）",
                order = 2,
                get = function() return LiuyueChrono:GetSpecConfig("autoTricksTrade") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoTricksTrade", v) end,
            },
            autoKick = {
                type = "toggle",
                name = "自动打断",
                desc = "勾选后自动打断目标施法（脚踢），Boss战仅打断白名单法术",
                order = 3,
                get = function() return LiuyueChrono:GetSpecConfig("autoKick") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoKick", v) end,
            },
            enableAdrenalineRush = {
                type = "toggle",
                name = "自动冲动",
                desc = "Boss 战切割在身且能量低位时自动开启冲动（捆绑手套/饰品/种族宏）",
                order = 4,
                get = function() return LiuyueChrono:GetSpecConfig("enableAdrenalineRush") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("enableAdrenalineRush", v) end,
            },
            enableKillingSpree = {
                type = "toggle",
                name = "自动杀戮盛筵",
                desc = "首领战优先在切割剩余超过 2.5 秒、能量不高于 45 时开杀戮，不再要求破甲。允许施放后最多等 4 秒降能量，首领规则优先。",
                order = 5,
                get = function() return LiuyueChrono:GetSpecConfig("enableKillingSpree") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("enableKillingSpree", v) end,
            },
            combatChannelers = {
                type = "toggle",
                name = "玛瑟里顿起手清导魔者",
                desc = "仅在团队安排清导魔者时开启。允许对当前导魔者使用乱舞、冲动、杀戮和菊花茶，仍受各技能开关限制，不附带饰品、种族或工程物品。",
                order = 5.6,
                get = function() return LiuyueChrono:GetSpecConfig("combatChannelers") == true end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("combatChannelers", v) end,
            },
            enableThistleTea = {
                type = "toggle",
                name = "菊花茶",
                desc = "首领战近战范围内，预计能量低于 40 且冷却结束时喝茶。遵循首领爆发窗口，避开杀戮盛筵及刚使用的回能饰品。",
                order = 5.5,
                get = function() return LiuyueChrono:GetSpecConfig("enableThistleTea") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("enableThistleTea", v) end,
            },
            enableBladeFlurry = {
                type = "toggle",
                name = "自动剑刃乱舞",
                desc = "目标数达到阈值或Boss战爆发窗口自动开启剑刃乱舞（捆绑手套/饰品/种族宏）",
                order = 6,
                get = function() return LiuyueChrono:GetSpecConfig("enableBladeFlurry") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("enableBladeFlurry", v) end,
            },
            smartAOE = {
                type = "toggle",
                name = "半自动AOE",
                desc = "目标数达到阈值时自动打刀扇群伤，关闭则始终按单目标循环",
                order = 7,
                get = function() return LiuyueChrono:GetSpecConfig("smartAOE") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("smartAOE", v) end,
            },
            aoeThreshold = {
                type = "range",
                name = "AOE目标数阈值",
                desc = "敌人数≥该值才开剑刃乱舞/打刀扇（默认2）",
                min = 2, max = 6, step = 1,
                order = 8,
                get = function() return LiuyueChrono:GetSpecConfig("aoeThreshold") or 2 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("aoeThreshold", v) end,
            },
            autoExposeArmor = {
                type = "toggle",
                name = "自动保持破甲",
                desc = "勾选后自动检测目标破甲，无破甲时优先补破甲；战士破甲存在时不重复补",
                order = 9,
                get = function() return LiuyueChrono:GetSpecConfig("autoExposeArmor") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoExposeArmor", v) end,
            },
            autoBurstNonBoss = {
                type = "toggle",
                name = "非Boss战也爆发",
                desc = "默认冲动/杀戮仅Boss战使用；勾选后小怪战也会自动爆发",
                order = 10,
                get = function() return LiuyueChrono:GetSpecConfigRaw("autoBurstNonBoss") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoBurstNonBoss", v) end,
            },
            -- 工程手套/炸弹卡CD（有了就用）：独立开关，切换后即时重建共享 -112 动态宏并重注入生效
            useGloves = {
                type = "toggle",
                name = "工程手套",
                desc = "勾选＝工程手套CD好即卡CD独立使用（不再等冲动/剑刃乱舞窗）；取消＝不推荐手套（切换后即时重建宏生效）",
                order = 10.1,
                get = function() return LiuyueChrono:GetSpecConfig("useGloves") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("useGloves", v) if LiuyueChrono.ApplyRogueItemMacroChange then LiuyueChrono.ApplyRogueItemMacroChange() end end,
            },
            useBombs = {
                type = "toggle",
                name = "炸弹",
                desc = "勾选＝工程炸弹（萨隆邪铁/通用热力）有了就卡CD独立使用；取消＝不投弹（需学工程；切换后即时重建宏生效）",
                order = 10.2,
                get = function() return LiuyueChrono:GetSpecConfig("useBombs") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("useBombs", v) if LiuyueChrono.ApplyRogueItemMacroChange then LiuyueChrono.ApplyRogueItemMacroChange() end end,
            },
            combatNote = {
                type = "description",
                name = "|cFF888888说明：循环核心为切割/割裂保持 → 刺骨终结，冲动/乱舞/杀戮按Boss战窗口自动爆发；目标濒死时自动转入斩杀（4星刺骨抢伤）。|r",
                order = 11,
                fontSize = "medium",
            },
        }
    end,

    GetNextSpell = function()
        phaseAction = nil
        local APL = LiuyueChrono.APL
        local ID = APL.ID

        local CastWindow = APL:GetCastWindow()
        local NextSpellID = ID.StartAttack

        -- 影袭名（射程判断）；极端情况未学时回退 48667 保射程检查不崩
        local ssName = LiuyueChrono.Util.SpellName(S.SinisterStrike) or LiuyueChrono.Util.SpellName(48667)

        for i = 1, 1 do
            -- GCD内能量回充预估（同刺杀：当前能量 + GCD剩余×10/s）
            local GCD = CS:GetSpellCD(S.GCD)
            local Energy = math.min(UnitPowerMax("player", 3), UnitPower("player", 3) + math.ceil(GCD * 10))
            local CP = GetComboPoints("player", "target")
            local inCombat = UnitAffectingCombat("player")
            local inMeleeRange = ssName and (IsSpellInRange(ssName, "target") == 1) or false
            local inBossFight = APL:IsBossFight()
            -- Boss战中小怪过滤：目标是Boss级单位才允许开爆发
            local targetIsBossUnit = APL:IsTargetBossUnit()
            -- 场景门控：策略表按目标名直压（SWP1外场卡雷苟斯压爆发只给内场萨索瓦尔，2026-09-08）
            local burstOK = ((inBossFight and targetIsBossUnit)
                or (not inBossFight and LiuyueChrono:GetSpecConfig("autoBurstNonBoss")))
                and LiuyueChrono.Util.SceneBurstOK()
            local aoeThreshold = LiuyueChrono:GetSpecConfig("aoeThreshold") or 2
            local targetDeadTime = CS:GetTargetDeadTime()
            if not targetDeadTime or targetDeadTime <= 0 then targetDeadTime = 15 end

            -- 战斗时间追踪（进战记录/脱战清空，供延迟BF场景门控使用）
            if inCombat and not combatStartTime then
                combatStartTime = GetTime()
            elseif not inCombat then
                combatStartTime = nil
            end
            local combatTime = combatStartTime and (GetTime() - combatStartTime) or 0

            -- 技能冷却
            local KickCD = CS:GetSpellCD(ID.Kick)
            local TotCD = math.max(0, CS:GetSpellCD(ID.TricksOfTrade) - GCD)
            local SnDCD = math.max(0, CS:GetSpellCD(ID.SliceAndDice) - GCD)
            local RuptureCD = math.max(0, CS:GetSpellCD(ID.Rupture) - GCD)
            local KSCD = math.max(0, CS:GetSpellCD(S.KillingSpree) - GCD)
            local ARCD = math.max(0, CS:GetSpellCD(S.AdrenalineRush) - GCD)
            local BFCD = math.max(0, CS:GetSpellCD(ID.BladeFlurry) - GCD)

            if not inCombat or not inMeleeRange or KSCD > CastWindow then spreeSince = nil end
            -- BUFF持续时间
            local StealthDur = CS:GetBuff("player", ID.Stealth, "HELPFUL|PLAYER")
            local SnDDur = math.max(0, CS:GetBuff("player", ID.SliceAndDice, "HELPFUL|PLAYER") - GCD)
            local ARDur = math.max(0, CS:GetBuff("player", S.AdrenalineRush, "HELPFUL|PLAYER") - GCD)
            local BFDur = math.max(0, CS:GetBuff("player", ID.BladeFlurry, "HELPFUL|PLAYER") - GCD)
            local _, RedirectCount = CS:GetBuff("player", ID.RedirectCharge, "HELPFUL|PLAYER")
            RedirectCount = RedirectCount or 0

            -- 目标DEBUFF（只认自己上的割裂）
            local myRuptureDur = math.max(0, CS:GetDebuff("target", ID.Rupture, "HARMFUL|PLAYER") - GCD)

            -- AOE态势：乱舞激活且目标数达标 → 刺骨替代割裂做群伤终结
            local aoeCount = APL:GetEnemyCount(5)
            -- 场景机制专用计数（09-29）：Raw 不受单体输出键影响。下方 delayedBF 的
            -- sceneBFOK（穆鲁/加亚莱/哈尔拉兹 BF 窗口）是 Boss 时序不是 AOE 循环决策，
            -- 被单体键掐成 0 会让 BF 整场只能等兜底放行；aoeCount（带门控）仍供
            -- aoeMode / BF门控 / 刀扇 三处循环决策使用，两者不可混用。
            local aoeCountRaw = APL:GetEnemyCountRaw(5)
            local manualAOE = LiuyueChrono:IsManualAOE()  -- 手动AOE按键（09-29）：场景 delayedBF 门控在手动之外，场景＞手动
            local encounterID = inCombat and ActiveScene() or nil
            local target = UnitName("target")
            local cw = LiuyueChrono.CastWatch
            if encounterID == 651 and target == "玛瑟里顿" and cw then cw.magtheridonActive = true end
            local sceneFan
            if encounterID then
                sceneFan = LiuyueChrono.BossStrats:KarazhanFanMode(encounterID, target)
                if sceneFan == nil then sceneFan = UlduarFanMode(APL, encounterID) end
            end
            local forceSingle = LiuyueChrono:IsForceSingle()
            local controlled = HoldCleave(encounterID)
            local smart = LiuyueChrono:GetSpecConfig("smartAOE")
            local packOpener = not controlled and not forceSingle and (manualAOE or smart)
                and ((encounterID == 649 and aoeCountRaw >= 2) or (encounterID == 653 and sceneFan == true))
            if packOpener then sceneFan = true end
            local fanMode = not forceSingle and not controlled and (manualAOE or sceneFan == true
                or (sceneFan == nil and smart and aoeCount >= aoeThreshold))
            local aoeMode = not forceSingle and not controlled and (sceneFan == true
                or (BFDur > 0 and (manualAOE or (sceneFan == nil and aoeCount >= aoeThreshold))))
            -- 兼容旧奥杜尔规则中由公共名单确认、但没进首领框且血量较低的部件。
            if COMBAT_BURST_ENCOUNTERS[encounterID] and not targetIsBossUnit and inBossFight
                and LiuyueChrono.V2 and LiuyueChrono.V2.Burst and LiuyueChrono.V2.Burst:AllowedOnTarget() then
                burstOK = LiuyueChrono.Util.SceneBurstOK()
            end
            -- 战斗贼专用阶段动作，不扩大公共爆发许可。小怪即使挂在首领框体也不能走普通宏。
            if (encounterID == 662 and target == "无法安息的骷髅") or (encounterID == 651 and target == "地狱火导魔者") then
                burstOK = false
            end
            local phase = inMeleeRange and not burstOK and PhaseTarget(encounterID, sceneFan)
            -- 有茶时连续采样回能饰品，避免刚用饰品立刻喝茶。
            local hasTea = inCombat and ((inBossFight and (targetIsBossUnit or burstOK)) or phase)
                and Enabled("enableThistleTea", phase) and CS:ItemCountCached(7676) > 0
            local recentEnergyTrinket = hasTea and CS:RenatakiUsedRecent(8)

            -- 脱战潜行
            if (not inCombat) and (StealthDur <= 0) and (CS:GetSpellCD(ID.Stealth) <= CastWindow) then
                NextSpellID = ID.Stealth
                break
            end

            -- 无目标
            if not UnitExists("target") or not UnitCanAttack("player", "target") or UnitIsDead("target") then
                NextSpellID = ID.StartAttack
                break
            end

            -- 0. 自动打断（与刺杀同源：Boss战仅打断白名单法术）
            if LiuyueChrono:GetSpecConfig("autoKick") and inCombat and Energy >= 25 and KickCD <= CastWindow then
                -- 离目标打断优先：目标不是读条 boss 时，[@boss1..5]/[@focus] 直接打断白名单可打断法术（不换当前目标）
                local otSeat = APL:GetOffTargetKickSeat(inBossFight)
                if otSeat then
                    NextSpellID = otSeat
                    break
                end
                local casting, _, _, _, _, _, _, notInterruptible = UnitCastingInfo("target")
                if not casting then
                    casting, _, _, _, _, _, notInterruptible = UnitChannelInfo("target")
                end
                if casting and (not notInterruptible) then
                    -- Boss战只打断白名单法术，非Boss战打断所有可打断施法（维扎克斯灼热烈焰按打断号轮流）
                    if APL:ShouldKick(casting, inBossFight) then
                        NextSpellID = ID.Kick
                        break
                    end
                end
            end

            -- 0. 转嫁（安全检查：确认法术名确实是"转嫁"）
            if LiuyueChrono.Util.SpellName(1282538) == "转嫁" and RedirectCount > CP then
                NextSpellID = ID.Redirect
                break
            end

            -- 0. 自动破甲维护（兼容战士破甲7386：任一来源在身即不重复补）
            -- 2026-10 收紧：破甲仅对 Boss 本体，删 TTD>=10 兜底（旧兜底会让耐活小怪也被破甲）
            if LiuyueChrono:GetSpecConfig("autoExposeArmor") and inCombat and inMeleeRange and targetIsBossUnit then
                local EADur = math.max(
                    math.max(0, CS:GetDebuff("target", ID.ExposeArmor, "HARMFUL") - GCD),
                    math.max(0, CS:GetDebuff("target", S.SunderArmor, "HARMFUL") - GCD)
                )
                if EADur <= 3 and CS:GetSpellCD(ID.ExposeArmor) <= CastWindow then
                    if CP >= 1 then
                        NextSpellID = ID.ExposeArmor
                        break
                    elseif Energy > 40 then
                        NextSpellID = S.SinisterStrike  -- 无星先影袭攒星
                        break
                    end
                end
            end

            local dangerousCast = false
            -- ==================== 【11-01】Boss读条躲避框架（dodgeCasts：米米尔隆P1震荡冲击 剩2s斗篷/剩1s消失）====================
            -- 战斗贼原无消失/斗篷出口，此处新建消费+出手；仅 bossStratsEnabled+Boss战 生效；
            --   窗口外不干预常规循环（cast模式周期性机制，不做整场消失压制）。
            if inCombat and inBossFight and LiuyueChrono:GetConfig("bossStratsEnabled") then
                local dodgeStrat = LiuyueChrono.BossStrats:GetStrategy(UnitName("target") or "", LiuyueChrono.currentEncounterID or 0)
                if dodgeStrat and dodgeStrat.dodgeCasts then
                    local p3NoVanish = LiuyueChrono.BossStrats:IsVanishSuppressed(UnitName("target"))  -- 【11-01】P3打头/小怪禁消失
                    local forceCloak, forceVanish = false, false
                    for _, dc in ipairs(dodgeStrat.dodgeCasts) do
                        local elapsed, total = GetBossCastElapsed(dc.bossName or UnitName("target"), dc.castName)
                        if elapsed then
                            dangerousCast = true
                            for _, w in ipairs(dc.windows or {}) do
                                local inWin
                                if w.preHit and total then inWin = elapsed >= (total - w.preHit)
                                else inWin = elapsed >= (w.eMin or 0) and elapsed <= (w.eMax or 999) end
                                if inWin then
                                    if w.act == "cloak" or w.act == "feintCloak" then
                                        local cloakDur = CS:GetBuff("player", ID.CloakOfShadows, "HELPFUL|PLAYER") or 0
                                        if IsKnown(ID.CloakOfShadows) and CS:GetSpellCD(ID.CloakOfShadows) <= CastWindow and cloakDur <= 0 then
                                            forceCloak = true
                                        end
                                    elseif w.act == "vanish" then
                                        local stealthDur = CS:GetBuff("player", ID.Stealth, "HELPFUL|PLAYER") or 0
                                        if IsKnown(ID.Vanish) and CS:GetSpellCD(ID.Vanish) <= CastWindow and stealthDur <= 0 and inMeleeRange and not p3NoVanish then
                                            forceVanish = true
                                        end
                                    end
                                    break
                                end
                            end
                        end
                    end
                    if forceCloak then
                        NextSpellID = ID.CloakOfShadows
                        break
                    end
                    if forceVanish then
                        NextSpellID = ID.Vanish
                        break
                    end
                end
            end

            -- 1. 嫁祸诀窍（须有队友在施法范围内；宏内置焦点→目标的目标回退链）
            if LiuyueChrono:GetSpecConfig("autoTricksTrade") and inCombat
                and TotCD <= CastWindow and IsKnown(ID.TricksOfTrade) and APL:HasTricksTarget(true)
                and (not IsUsableSpell or IsUsableSpell(ID.TricksOfTrade)) then
                NextSpellID = -208
                break
            end

            -- 2. 切割将断时也允许用满星续上，避免五点连击点却一直等切割才能杀戮。
            if inMeleeRange and CP >= 1 and Energy >= 25 and SnDCD <= CastWindow
                and SnDDur <= 1.5 and targetDeadTime > 10 then
                NextSpellID = ID.SliceAndDice
                break
            end

            -- ==================== Boss场景延迟BF门控（与敏锐/刺杀同源：BossStrats.delayedBF）====================
            -- 起手禁BF Boss（如加亚莱/哈尔拉兹）延后到多目标窗口再开乱舞
            local sceneBFOK = true
            if inCombat and inBossFight and combatTime > 0
                and LiuyueChrono:GetConfig("bossStratsEnabled") then
                local targetName = UnitName("target")
                local strategy = LiuyueChrono.BossStrats:GetStrategy(targetName or "", LiuyueChrono.currentEncounterID or 0)
                if strategy and strategy.delayedBF then
                    local dBFTime = strategy.delayedBF.time or 25
                    local dBFMinAOE = strategy.delayedBF.minAOE or 3
                    -- 兜底：BF长时间未触发（超时60秒）或Boss将死（≤20秒）→ 无条件放行
                    local dBFFallback = combatTime >= dBFTime + 60 or targetDeadTime <= 20
                    sceneBFOK = (combatTime >= dBFTime and aoeCountRaw >= dBFMinAOE) or dBFFallback
                end
            end

            local allowed = burstOK or phase
            local bladeAllowed, rushAllowed, spreeAllowed, teaAllowed = allowed, allowed, allowed, allowed
            local rushOrder
            local teaReady = hasTea and not recentEnergyTrinket and inMeleeRange and Energy < 40
                and not dangerousCast and CS:GetTeaCD() <= 0
            if encounterID and inMeleeRange and (BFCD <= CastWindow or KSCD <= CastWindow or teaReady)
                and LiuyueChrono.BossStrats:KarazhanHasBladeFlurryRule(encounterID) then
                local window = (encounterID == 652 and MountedAttumen())
                    or LiuyueChrono.BossStrats:KarazhanBladeFlurryAllowed(
                        encounterID, target, APL:GetHPPercent("target") or 100, targetDeadTime)
                sceneBFOK = sceneBFOK and window
                if encounterID == 652 then
                    spreeAllowed, teaAllowed = allowed and window, allowed and window
                elseif encounterID == 662 then
                    -- 空中只打白骨之雨的真实骷髅波。尾血乱舞兜底不能解锁杀戮。
                    spreeAllowed = phase and sceneFan == true
                    teaAllowed = allowed and (phase or target == "夜之魇")
                elseif encounterID == 657 and window then
                    rushOrder = "last"
                end
            end
            if COMBAT_BURST_ENCOUNTERS[encounterID] then
                local bf, ar, ks, order = CombatBurstScene(encounterID, target, aoeCountRaw, sceneFan == true)
                bladeAllowed, rushAllowed, spreeAllowed = allowed and bf, allowed and ar, allowed and ks
                teaAllowed = allowed and (bf or ar or ks)
                rushOrder = order
            end
            if packOpener then
                rushOrder = "middle" -- 聚怪时先乱舞、冲动，刀扇消耗能量后再杀戮。
            elseif encounterID == 655 and (target == "罗密欧" or target == "罗米欧" or target == "朱丽叶") then
                if cw and not cw.operaPair and ActorsTogether() then cw.operaPair = true end
                if not (cw and cw.operaPair) then bladeAllowed, rushAllowed = false, false end
            elseif encounterID == 754 and ReserveForAssembly(sceneFan == true) then
                spreeAllowed = false
            elseif encounterID == 755 and inMeleeRange
                and (BFCD <= CastWindow or KSCD <= CastWindow or ARCD <= CastWindow or teaReady) then
                -- 只在实见畸体时转入困难模式。停手等待由只打断键控制，不能按固定战斗时间推断。
                if target == "萨隆邪铁畸体" then
                    rushOrder = "last"
                elseif target ~= "维扎克斯将军" or (allowed and APL:CountNamedUnits(animusNames) > 0) then
                    bladeAllowed, rushAllowed, spreeAllowed, teaAllowed = false, false, false, false
                end
            end
            if controlled then bladeAllowed, spreeAllowed = false, false end
            if MovementBlocked(encounterID) then spreeAllowed = false end

            if inCombat and inMeleeRange and CS:GetBuff("player", S.KillingSpree, "HELPFUL|PLAYER") <= 0 then
                local bladeReady = bladeAllowed and sceneBFOK and not forceSingle
                    and Energy >= 25 and IsKnown(ID.BladeFlurry)
                    and BFDur <= 0 and BFCD <= CastWindow
                    and (rushOrder ~= nil or manualAOE or aoeCount >= aoeThreshold or inBossFight)
                    and Enabled("enableBladeFlurry", phase)
                local rushReady = rushAllowed and ARDur <= 0 and ARCD <= CastWindow
                    and SnDDur > 0 and Energy < (packOpener and 55 or 40) and IsKnown(S.AdrenalineRush) and Enabled("enableAdrenalineRush", phase)
                -- 普通首领同轮就绪时先杀戮再冲动。已在冲动中的长单体避开回能重叠。
                local holdSpreeForRush = ARDur > 0 and rushOrder == nil and not fanMode and targetDeadTime > 20
                local spreeWindow = spreeAllowed and not dangerousCast and not holdSpreeForRush and KSCD <= CastWindow
                    and (SnDDur > 2.5 or targetDeadTime <= 5) and IsKnown(S.KillingSpree)
                    and Enabled("enableKillingSpree", phase)
                if not spreeWindow then spreeSince = nil end
                local fanFirst = (packOpener or (encounterID == 750 and sceneFan and (smart or manualAOE)))
                    and fanMode and Energy >= 35 and targetDeadTime > 5 and LiuyueChrono.RotationSkills.Allowed("combat", ID.FanOfKnives)
                local waveClosing = phase and encounterID == 662 and cw.boneRainUntil - GetTime() <= 3
                local spreeReady = spreeWindow and (waveClosing or SpreeEnergyReady(Energy, targetDeadTime))
                if fanFirst and spreeReady and GetTime() - spreeSince < 4 then spreeReady = false end
                local burstSeat = PickCombatBurst(bladeReady, rushReady, spreeReady, rushOrder)
                if burstSeat then
                    NextSpellID = CombatSeat(burstSeat, phase)
                    break
                end
                -- 位移风险与回能分开处理。最后才启动背包消耗验证。
                if teaReady and teaAllowed and CS:TeaGateOK() then
                    NextSpellID = CombatSeat(-200, phase)
                    break
                end
            end

            -- 6. 割裂（单体DOT）：仅5星、AOE模式不维护、目标将死不挂
            if LiuyueChrono.RotationSkills.Allowed("combat", ID.Rupture) and RuptureCD <= CastWindow and Energy > 21 and CP == 5 and inMeleeRange
                and myRuptureDur <= 2 and targetDeadTime > 10 and not aoeMode then
                NextSpellID = ID.Rupture
                break
            end

            -- 7. 刺骨：TTD双档斩杀（<2秒CP≥4抢伤 / <10秒CP==5）+ AOE模式5星刺骨；
            -- 单体需切割/割裂维护到位才打（对齐口径：割裂>9 或 切割先于割裂断且割裂>6
            -- 或冲动期割裂>4）
            if Energy > 31 and inMeleeRange then
                local canEviscerate = false
                if targetDeadTime < 2 and CP >= 4 then
                    canEviscerate = true
                elseif targetDeadTime < 10 and CP == 5 then
                    canEviscerate = true
                elseif aoeMode and CP == 5 then
                    canEviscerate = true
                elseif CP == 5 then
                    if (SnDDur > 0 and myRuptureDur > 9)
                        or (SnDDur < myRuptureDur and myRuptureDur > 6)
                        or (ARDur > 4 and SnDDur > 0 and myRuptureDur > 4) then
                        canEviscerate = true
                    end
                end
                if canEviscerate and LiuyueChrono.RotationSkills.Allowed("combat", ID.Eviscerate) then
                    NextSpellID = ID.Eviscerate
                    break
                end
            end

            -- 8. 刀扇（半自动AOE）：目标数达标+切割在身+能量充足
            -- （复用共享席位 51723 刀扇宏，宏内预谋战斗贼未学会静默跳过）
            if fanMode and LiuyueChrono.RotationSkills.Allowed("combat", ID.FanOfKnives) and ((sceneFan == true and Energy >= 35) or Energy > 50) and SnDDur > 0 then
                NextSpellID = ID.FanOfKnives
                break
            end

            -- 8.5. 工程手套/炸弹卡CD（有了就用，off-GCD）：核心/终结技之后、纯填充攒星之前独立交，
            -- 不再等冲动/剑刃乱舞窗（-220 冲动宏手套/炸弹行已移除，改走共享 -112 动态宏）；2秒闩锁防空转。
            local auxGBSeat = inMeleeRange and LiuyueChrono.RogueGloveBombReady and LiuyueChrono.RogueGloveBombReady()
            if auxGBSeat then
                NextSpellID = auxGBSeat
                break
            end

            -- 9. 影袭攒星：CP<5即打；CP==5时能量>85溢出保护才打
            if inMeleeRange and Energy > 40 and (CP < 5 or Energy > 85) then
                NextSpellID = S.SinisterStrike
                break
            end

            -- 10. 自动攻击兜底
            NextSpellID = ID.StartAttack
        end

        return NextSpellID
    end,
})
