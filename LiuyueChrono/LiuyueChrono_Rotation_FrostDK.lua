-- 冰霜死亡骑士。默认方案按三系投入选择血冰/邪冰，手选方案优先。
-- 双病、铜墙、冰龙和符文增效按真实战斗状态衔接，保留魔印舞及旧副本规则。
local _, LiuyueChrono = ...
LiuyueChrono.Rotations = LiuyueChrono.Rotations or {}

local CS = LiuyueChrono.CombatState
local APL = LiuyueChrono.APL
local Util = LiuyueChrono.Util

-- ============================================================
-- 法术 ID 表
-- ============================================================
-- 实测技能名/ID漂移教训（血DK dknames 定案）：关键技能按书名解析真身
local function ResolveByName(name, fallback)
    local id = select(7, GetSpellInfo(name))
    return id or fallback
end

local ID = {
    Obliterate     = 51425,   -- 湮没
    FrostStrike    = 55268,   -- 冰霜打击
    HowlingBlast   = 51411,   -- 凛风冲击
    BloodStrike    = 49930,   -- 鲜血打击
    BloodBoil      = ResolveByName("血液沸腾", 48721), -- 血液沸腾（按书名解析，防漂移）
    DeathStrike    = 49924,   -- 灵界打击
    IcyTouch       = 49909,   -- 冰冷触摸
    PlagueStrike   = 49921,   -- 暗影打击
    Pestilence     = 50842,   -- 传染
    UnbreakArmor   = 51271,   -- 铜墙铁壁
    BloodTap       = 45529,   -- 活力分流
    WinterHorn     = 57623,   -- 寒冬号角
    FrostWyrm      = 1314847, -- 死从天降（该服自定义技能）
    EmpowerRune    = 47568,   -- 符文武器增效
    RaiseDead      = 46584,   -- 亡者复生
    BloodPres      = 48266,   -- 鲜血灵气
    MindFreeze     = 47528,   -- 心灵冰冻
    MindFreezeBoss1 = -755,   -- 维扎克斯离目标打断席位（[@boss1] 心灵冰冻，不换当前目标）
    DeathDecay     = 49938,   -- 枯萎凋零
    GCD            = 61304,
    StartAttack    = 6603,
    KillingMachine = 51124,   -- 杀戮机器 buff
    FreezingFog    = 59052,   -- 白霜（冰冻之雾）buff
    FrostFever     = 55095,   -- 冰霜热疫（冰病）
    BloodPlague    = 55078,   -- 血之疫病（暗病）
    UnholyStrength = 53365,   -- 堕落十字军（符文十字军武器触发，高质量冰龙等的就是它）
    BlackBladeFrost = 49796,  -- 黑锋冰寒（该服额外技能，未学则分支自动失效）
    Army           = 42650,   -- 亡者大军（开怪前绿脸预铺，autoArmy 开关）
    UnholyPres     = 48265,   -- 邪恶灵气（绿脸，大军前切换）
    AMS            = 48707,   -- 反魔法护罩（useAMS 自动吸收特定周期魔法）
    IceBound       = 48792,   -- 冰封之韧（低血自动减伤保命）
    DeathCoil      = 47541,   -- 凋零缠绕（AOE 捏杀戮机器时的高符能泄能）
}
local HAS_BLACKBLADE = false  -- 黑锋冰寒是否已学：GetSpellInfo 对未学技能也返回信息（旧口径误判已学，
                              -- 第4.9层推荐放不出的技能卡死循环）；KnowsAny 定义后按天赋法术探测计算并战内刷新
local HAS_DEATHCOIL = false   -- 凋零缠绕是否可学（ID 漂移/未学时禁用 AOE 凋零缠绕泄能，防推荐了按不动卡循环）
ID.PoFBurst = -7103   -- 起手爆发宏席位（宏负ID无法被CLEU直接命中，推进靠 hit=铜墙成功事件）
ID.Bomb     = -7105   -- 工程炸弹席位（战中低优爆发：萨隆邪铁41119/通用热力42641，useBombs 开关驱动）
-- 墙内爆发品席位（09-04）：铜墙窗内种族/手套/饰品13/饰品14 各自证据窗推荐
ID.RacialBurst = -7106   -- 种族爆发（RebuildBurstMacros 按本族真名构建 /cast 行，显示名+图标走 FirstCastName 解析）
ID.Gloves      = -7107   -- 工程手套（/use 10，显示名+图标走 /use 槽位解析取装备真名）
ID.Trinket13   = -7108   -- 饰品槽13（/use 13）
ID.Trinket14   = -7109   -- 饰品槽14（/use 14）

-- 雕文 spellID
local GLYPH_DISEASE = 63334     -- 疾病雕文
local GLYPH_FROSTSTRIKE = 58647

-- ============================================================
-- 强制名单（副本实战定案）
-- ============================================================
local SINGLE_TARGET_FORCE_LIST = {
    ["哈尔拉兹"] = true,
    ["妖术师金度"] = true,
    ["高阶祭司娅尔罗"] = true,
    ["穿刺者戈莫克"] = true,
    ["英雄训练假人"] = true,
}
local AOE_TARGET_FORCE_LIST = {
    ["妖术师领主马拉卡斯"] = true,
}

local function IsInSingleTargetForceList()
    local name = UnitExists("target") and UnitName("target")
    return name and SINGLE_TARGET_FORCE_LIST[name] or false
end

local function IsInAOEForceList()
    local name = UnitExists("target") and UnitName("target")
    return name and AOE_TARGET_FORCE_LIST[name] or false
end

-- 共用函数包（2026-09-05）：GetNextSpell 引用的文件级局部变量数超过 Lua 5.1
-- 60 upvalue 硬限，把仅它使用的辅助函数收进 FN 表，10 个名字只占 1 个名额
local FN = {}
function FN.SceneEnabled(id,name)
    local raid=LiuyueChrono.RaidMechanics
    if raid and raid.Enabled then return raid.Enabled(id,name) end
    return LiuyueChrono:GetConfig("bossStratsEnabled")~=false
end

-- 当前目标本体是否Boss（铜墙/冰龙/增效兜底只服务Boss本体）
function FN.IsCurrentTargetBoss()
    if not UnitExists("target") then return false end
    if APL:IsTargetBossUnit() then return true end
    local en=LiuyueChrono.V2 and LiuyueChrono.V2.Enemies
    return en and en.IsBossTarget and en:IsBossTarget("target",true) or false
end

-- 英雄训练假人识别（09-03，09-23 扩充）：名字含"假人/木桩/Dummy"且含"英雄/大领主"→ 视作 Boss 本体，
-- 便于在假人上验证完整爆发/起手/DFTD 链；普通假人不触发（防误爆）
-- 09-23：加入"木桩"关键词——英雄训练木桩(NPC 31146)与大领主的训练假人(32547)是同类测试目标，
-- 只认"假人"会让木桩进不了 inBossFight/opener，用户在木桩上看不到爆发链。
function FN.IsHeroDummy()
    if not UnitExists("target") then return false end
    local name = UnitName("target") or ""
    local isDummy = name:find("假人", 1, true) or name:find("木桩", 1, true)
        or name:find("Dummy", 1, true) or name:find("dummy", 1, true)
    return isDummy and (name:find("英雄", 1, true) or name:find("大领主", 1, true))
end

-- 训练木桩/假人识别（09-23 用户要求）：任何训练木桩/假人（英雄训练木桩31146、大领主的训练假人32547、
-- 普通训练假人等）视作"永不死亡"，用于压制临死模块——与 IsHeroDummy 职责不同：
-- IsHeroDummy 决定"是否当 Boss 打爆发"（保留爆发链），本函数只负责"不走临死/处决脊线"。
function FN.IsTrainingDummy()
    if not UnitExists("target") then return false end
    local name = UnitName("target") or ""
    if name == "" then return false end
    local isDummy = name:find("木桩", 1, true) or name:find("假人", 1, true)
        or name:find("Dummy", 1, true) or name:find("dummy", 1, true)
    return isDummy and (name:find("训练", 1, true) or name:find("英雄", 1, true) or name:find("大领主", 1, true))
end

-- 双子瓦格里识别（09-04 twinRime）：光明邪使菲奥拉/黑暗邪使艾蒂丝（TOC 双子，
-- BossStrats encounterID 641 已登记同名 aliases）→ 铜墙内白霜+杀戮机器双暴击协同专用；名字含匹配即算
local TWIN_VALKYR_LIST = { "光明邪使菲奥拉", "黑暗邪使艾蒂丝" }
function FN.IsTwinValkyr()
    if not UnitExists("target") then return false end
    local name = UnitName("target") or ""
    for _, n in ipairs(TWIN_VALKYR_LIST) do
        if name:find(n, 1, true) then return true end
    end
    return false
end

-- ============================================================
-- 运行时状态（进战事件刷新）
-- ============================================================
local hasDiseaseGlyph = false  -- 是否插了疾病雕文
local hasFSGlyph = false
local LastUnbreakArmorTime = 0 -- 铜墙铁壁真实施放时间（CLEU记录；内置技能游戏CD显示不可靠，冰龙预憋按真实CD算）
local LastBloodTapTime = 0     -- 活力分流真实施放时间（分流符文用掉后推取消分流，防符文乱序）
local lastLynxSig = ""         -- 山猫场景门诊断日志签名（状态变化才打，防每帧刷屏）

-- 双子瓦格里 twinRime 白霜协同状态（09-04）：
-- twinRimeFSRequested = 已推荐冰打、等 CLEU 确认；twinRimePending = 冰打真实成功且白霜仍在，待强制凛风收尾
local twinRimeFSRequested = false
local twinRimePending = false

-- 战斗开始时间（09-04 场景爆发延迟门控用：进战事件记，脱战清；GetNextSpell 兜底补记防中途加载）
local combatStartTime = nil

-- ============================================================
-- 场景爆发延迟门控（09-04 同敏锐贼 beastPhases/delayedBF 规则）
-- 特定 Boss 的铜墙铁壁全爆发/死从天降要等到指定窗口才放行：held 时 burstOK=false，
-- 起手入场/冰龙预憋/铜墙(第4层)/死从天降(第4.5层)/墙内DFTD 全部压制，放行瞬间自动补触发起手。
-- 其它 Boss 一律返回 false（不受影响）。数值对齐敏锐贼：踉跄晕眩66758、加亚莱延迟36秒。
-- ============================================================
local TOC_STAGGER_ID = 66758   -- 冰吼踉跄晕眩（撞墙后15秒易伤窗口，与敏锐贼 TOC_STAGGER_ID 同源）
local JIALAI_DELAY_TIME = 36   -- 加亚莱龙鹰小怪波到位时间（敏锐贼 BossStrats[1191].delayedBF.time 实测值；用户口述33秒，取 36 留余量）
local JIALAI_MIN_AOE = 5       -- 加亚莱目标数门槛（用户要求“大于5以上”，DK铜墙+死从天降是大爆发，值得等更多龙鹰；敏锐贼为3）

-- 按名称查单位帧（target/focus/boss1-4/姓名板）：冰吼未必是当前目标，需扫描（与敏锐贼 TocFindUnit 同源）
local function SceneFindUnit(name)
    if UnitExists("target") and UnitName("target") == name then return "target" end
    if UnitExists("focus") and UnitName("focus") == name then return "focus" end
    for i = 1, 4 do
        local u = "boss" .. i
        if UnitExists(u) and UnitName(u) == name then return u end
    end
    local plates = APL and APL.activePlates
    if plates then
        for u in pairs(plates) do
            if UnitExists(u) and UnitName(u) == name then return u end
        end
    end
    return nil
end

-- 冰吼是否拥有踉跄晕眩(66758)：撞墙后易伤窗口，DK 铜墙全爆发的唯一放行条件（与敏锐贼 TocHasStagger 同源）
local function IcehowlHasStagger()
    local u = SceneFindUnit("冰吼")
    if not u then return false end
    local dur = CS:GetDebuff(u, TOC_STAGGER_ID, "HARMFUL")
    return (dur or 0) > 0 or dur == -1  -- -1=存在但时长未知
end

-- 场景爆发是否应被 HOLD（true=压制铜墙/死从天降/起手入场，等放行窗口）
local function SceneBurstHold(AOECount)
    local tname = UnitExists("target") and UnitName("target") or ""
    -- ① 冰吼（TOC1 P3 诺森德猛兽 649）：撞墙踉跄晕眩出现前压制铜墙全爆发
    if SceneFindUnit("冰吼") and FN.SceneEnabled(649,"诺森德猛兽") then
        if IcehowlHasStagger() then return false end              -- 踉跄晕眩易伤窗口 → 放行全爆发
        if tname:find("冰吼", 1, true) then                        -- 冰吼将死兜底：宁晚开不空留
            local ttd = Util.TargetDeadTime()
            if ttd and ttd > 0 and ttd <= 15 then return false end
        end
        return true                                                -- 未撞墙 → 压制
    end
    -- ② 加亚莱（ZAM3 龙鹰 1191）：龙鹰小怪波到位前压制铜墙+死从天降
    if (tname:find("加亚莱", 1, true) or SceneFindUnit("加亚莱")) and FN.SceneEnabled(1191,"加亚莱") then
        local combatTime = combatStartTime and (GetTime() - combatStartTime) or 0
        local reached = combatTime >= JIALAI_DELAY_TIME and (AOECount or 0) >= JIALAI_MIN_AOE
        local timeout = combatTime >= JIALAI_DELAY_TIME + 40
        -- 将死兜底只看加亚莱本体：龙鹰小怪 TTD 短，若纳入会导致 hold 期误放行（提前把大爆发交在残血小怪上）
        local bossDying = false
        if tname:find("加亚莱", 1, true) then
            local ttd = Util.TargetDeadTime()
            bossDying = (ttd and ttd > 0 and ttd <= 30) or false
        end
        if reached or timeout or bossDying then return false end   -- 到点+目标够多 / 超时 / 本体将死 → 放行
        return true                                                -- 未到点/目标不够 → 压制
    end
    return false  -- 其它 Boss 不受影响
end

-- ============================================================
-- 反魔法护罩自动开盾：监听特定周期性魔法伤害，开 2.5 秒机会窗吸收
-- PERIODIC_MAGIC 为当前环境已确认的周期魔法 spellID → 伤害 spellID，可按 Boss 机制扩充
-- ============================================================
local PERIODIC_MAGIC = { [43382] = 43383 }
local amsOpportunityActive = false
local amsOpportunityOpenedAt = 0
local amsOpportunitySpellID = nil
local amsLastEventAt = 0
local function OpenAMSOpportunity(spellID)
    local now = GetTime()
    if not amsOpportunityActive and (amsLastEventAt == 0 or now - amsLastEventAt > 2.5) then
        amsOpportunityActive, amsOpportunityOpenedAt, amsOpportunitySpellID = true, now, spellID
    end
    amsLastEventAt = now
end
local function CloseAMSOpportunity()
    amsOpportunityActive, amsOpportunityOpenedAt, amsOpportunitySpellID = false, 0, nil
end
-- 机会窗未过期且护罩就绪才开；窗过期或护罩在CD立即清窗
function FN.ShouldUseAMS(amsCD)
    if not amsOpportunityActive then return false end
    if GetTime() - amsOpportunityOpenedAt > 2.5 then CloseAMSOpportunity() return false end
    if amsCD and amsCD > 0 then CloseAMSOpportunity() return false end
    return true
end

local lastTargetGUID = nil      -- 换目标重进起手用
local lastPestilenceCast = 0    -- 传染最小间隔防抖用
local lastBombRecommendAt = 0   -- 炸弹推荐防卡死闩锁：推荐后2秒内不重推（宏没真丢出炸弹时防每帧顶掉填充冰打）

-- ============================================================
-- 冰血循环升级全量状态（09-04 多轮测试最优结果：常规循环/爆发/补病/等饰品/绿脸大军全量升级）
-- ============================================================
local dftdCastThisWall = false  -- 本面铜墙墙内死从天降已出手（CLEU 置位，铜墙成功/进战重置）
local pofReadySince = 0         -- 铜墙就绪却一直没开墙的起始时间（>10秒对齐丢失兜底强开）
local combatArmyPending = 0     -- 战中自动大军链：0=无 1=待切绿脸 2=待放大军 3=待切红脸
local wallGloveAt, finishGloveAt, racialAt

-- ============================================================
-- 白霜识别保留名称兜底，每轮推荐最多扫一次。
local function HasRime()
    if (CS:GetBuff("player", ID.FreezingFog, "HELPFUL") or 0) > 0 then return true end
    local i = 1
    while true do
        local name = UnitBuff("player", i, "HELPFUL")
        if not name then break end
        if name == "冰冻之雾" then return true end
        i = i + 1
    end
    return false
end

function FN.RimeFor(r)
    if r.rime==nil then r.rime=HasRime() end
    return r.rime
end

-- 起手以实际施放推进。后续资源不足时直接交给优先级循环。
local openerActive = false
local openerTriggered = false
local openerStep = 1
local openerStepTime = 0
local openerStartTime = 0
local openerTable = nil
local diseaseRecoveryActive = false  -- 起手疾病恢复态（09-04：疾病掉暂停起手补病而非中止）
local OPENER_STEP_TIMEOUT = 2    -- 单步超时（防卡死）
local OPENER_TOTAL_TIMEOUT = 30  -- 总超时兜底（防异常卡死）

-- （传染未命中/强制血系消耗标记已随本轮循环升级移除：primaryPestilence 签名状态机替代，见辅助层）

-- mks(id, cond, hit)：hit=推进命中ID（宏席位负ID无法被CLEU命中时，指定宏内真法术作为推进信号）
local function mks(id, cond, hit)
    return { id = id, cond = cond, hit = hit }
end

-- 两套方案只约束第一轮双病、开墙和符文转换。其后按实际符文和符能决策。
local function openingDisease(e) return e.FrostFeverDur<=0 and e.IcyTouchCD<=e.CastWindow and e.FRune+e.DRune>0 end
local function openingPlague(e) return e.BloodPlagueDur<=0 and e.PlagueStrikeCD<=e.CastWindow and e.URune+e.DRune>0 end
local function openingWall(e)
    return e.autoWall and not e.hasPoFBuff and e.UnbreakArmorCD<=e.CastWindow
        and (e.BloodTapCD<=e.CastWindow or e.FRune+e.DRune>0)
end
local function openingDragon(e)
    return e.autoDFTD and e.FrostWyrmCD<=e.CastWindow and e.RunicPower>=40
        and e.hasPoFBuff and not e.sceneHoldDFTD
end
local function openingPest(e) return e.pestUseful and e.pestReady end
local function openingERW(e)
    return e.autoEmpowerRune and e.EmpowerRuneCD<=e.CastWindow and e.spent
        and e.RunicPower<=e.powerMax-25
end
-- 各流派在加载时排列起手步骤。只读共享条件，推进、命中和超时由公共事件处理。
local Core = { ID = ID }
LiuyueChrono.FrostDK = Core
Core.steps = {
    ice = mks(ID.IcyTouch, openingDisease),
    plague = mks(ID.PlagueStrike, openingPlague),
    blood = mks(ID.BloodStrike, function(e) return e.bloodReady and e.BRune>0 end),
    pest = mks(ID.Pestilence, openingPest),
    -- 分流成功不代表铜墙成功。
    wall = mks(ID.PoFBurst, openingWall, {ID.UnbreakArmor}),
    blast = mks(ID.HowlingBlast, function(e) return e.blast end),
    ob = mks(ID.Obliterate, function(e) return e.ob end),
    dragon = mks(ID.FrostWyrm, openingDragon),
    empower = mks(ID.EmpowerRune, openingERW),
}
local function EnterOpener(steps)
    openerTable = steps
    openerActive,openerTriggered,openerStep=true,true,1
    diseaseRecoveryActive=false
    openerStepTime=GetTime()
    openerStartTime=openerStepTime
end
local function EndOpener()
    openerActive = false
    openerTable = nil
    diseaseRecoveryActive = false
end

-- 前置声明：魔印舞常量/函数定义在 RunOpener 之后，而 RunOpener 开头穿插提前引用；
-- 未前置声明的 local 会静默变全局查找，运行时为 nil（08-28 APL错误 line310 根因）
local SigilDanceEnabled
local RebuildSigilDanceMacros
local RebuildBurstMacros   -- 爆发宏按种族动态构建，炸弹独立判断
local sigilMacrosReady
local SIGIL_SLOT, SIGIL_START_ITEM_ID, SIGIL_SWAP_BACK_ID
local SigilSlotCDReady   -- 圣物槽换装CD就绪判定；定义在 RunOpener 之后，起手魔印舞块要调用，前置声明防变全局

-- 执行起手：返回推荐法术ID；nil=序列结束/中止（调用方落回普通优先级）
local function RunOpener(e)
    local now = e.now
    -- 总超时兜底（09-04 移到魔印舞块之前：换装宏迟迟没按也能超时收官，防永久卡在切回推荐上）
    if now - openerStartTime > OPENER_TOTAL_TIMEOUT then EndOpener() return nil end
    -- 【09-04 疾病恢复】第4步起疾病掉了不再中止起手，改为暂停-补病-继续原节点：
    -- 旧逻辑 EndOpener 会把剩余起手步全丢并在补病前留出疾病真空（起手打不完+断病根因）。
    if openerStep >= 3 and (e.FrostFeverDur <= 0 or e.BloodPlagueDur <= 0) then
        diseaseRecoveryActive = true
    end
    if diseaseRecoveryActive then
        if (e.FrostFeverDur<=0 and e.IcyTouchCD>=999) or (e.BloodPlagueDur<=0 and e.PlagueStrikeCD>=999) then
            EndOpener()
            return nil
        end
        if e.FrostFeverDur > 0 and e.BloodPlagueDur > 0 then
            -- 双病回来：退出恢复态，重置步钟给原节点完整超时窗口，继续打原节点（不重启起手）
            diseaseRecoveryActive = false
            openerStepTime = now
        else
            -- 恢复期：冻结步钟（防单步超时误跳步），优先补冰触/暗打；补病暂不可用则落回普通循环兜底
            openerStepTime = now
            if e.FrostFeverDur <= 0 and e.IcyTouchCD <= e.CastWindow and (e.FRune > 0 or e.DRune > 0) then
                return ID.IcyTouch
            end
            if e.BloodPlagueDur <= 0 and e.PlagueStrikeCD <= e.CastWindow and (e.URune > 0 or e.DRune > 0) then
                return ID.PlagueStrike
            end
            return nil
        end
    end
    if openerStep > #openerTable then EndOpener() return nil end
    -- 恢复魔印舞的增效前换回。未装备、物品未缓存或冷却中则继续循环。
    if openerTable[openerStep].id==ID.EmpowerRune and e.sigilReady and SigilDanceEnabled()
        and SigilSlotCDReady() and GetInventoryItemID("player",SIGIL_SLOT)==SIGIL_START_ITEM_ID
        and sigilMacrosReady and now-openerStepTime<OPENER_STEP_TIMEOUT then return SIGIL_SWAP_BACK_ID end

    local step = openerTable[openerStep]
    -- 条件不满足立即跳步（疾病已在则跳冰触/暗打步等）
    if step.cond and not step.cond(e) then
        openerStep = openerStep + 1
        openerStepTime = now
        return RunOpener(e)
    end
    -- 单步超时：资源迟迟不满足/用户没按，跳过防卡死
    if now - openerStepTime > OPENER_STEP_TIMEOUT then
        openerStep = openerStep + 1
        openerStepTime = now
        return RunOpener(e)
    end
    if step.id == ID.Pestilence and not e.pestReady then return nil end
    if step.id==ID.PoFBurst and e.BloodTapCD>=999 then return ID.UnbreakArmor end
    return step.id
end

-- ============================================================
-- 魔印舞：脱战切恶意魔印偷力量buff，起手第一个湮没出手后切回警觉魔印；
-- 起手序列内在增效步之前穿插切回推荐（见 RunOpener）。
-- （/equip 通道+延迟闩锁+死宏防护，本插件实战验证版）
-- ============================================================
SIGIL_SLOT = 18                          -- DK圣物槽（远程槽）
SIGIL_START_ITEM_ID = 47673              -- 恶意魔印（起手偷力量buff，内置ID，用户无需配置）
local SIGIL_END_ITEM_ID = 40207          -- 警觉魔印（湮没出手后切回）
SIGIL_SWAP_BACK_ID = -7101               -- 席位：切回警觉魔印
local SIGIL_SWAP_START_ID = -7102        -- 席位：起手换恶意魔印
local sigilDanceSwapped = false          -- 本场"已切回"闩锁：检测到已装备警觉才置位（推荐时不置位），脱战重置
local sigilDanceObliterateDone = false   -- 本场第一个湮没已出手
local sigilDanceCombatStart = 0          -- 进战时间（兜底强切计时）
sigilMacrosReady = false                 -- 两条换装宏文本是否构建成功（物品名未缓存时不推荐死宏）
local sigilDanceDebugLeft = 0            -- /sigildance log 调试剩余次数（转储CLEU原始字段）
local sigilEquipVariant = 3              -- 换装宏方案：3=/equip（实测战内可用，默认） 1=/run EquipItemByName（战内失效） 2=/equipslot 4=item安全动作（/sigildance test可切）

-- 两枚魔印物品ID（内置常量）
local function GetSigilDanceIDs()
    return SIGIL_START_ITEM_ID, SIGIL_END_ITEM_ID
end

-- 物品名已缓存不代表随身携带。只查另一枚，银行中的魔印不能用于换装。
SigilDanceEnabled = function()
    if not LiuyueChrono:GetSpecConfig("enableSigilDance") then return false end
    local s, e = GetSigilDanceIDs()
    local eq = GetInventoryItemID("player", SIGIL_SLOT)
    local other = eq == s and e or (eq == e and s)
    local count = GetItemCount or (C_Item and C_Item.GetItemCount)
    return other and count and (count(other, false) or 0) > 0 or false
end

-- 圣物槽换装CD就绪（物品换装有内置冷却）
SigilSlotCDReady = function()
    local start, dur = GetInventoryItemCooldown("player", SIGIL_SLOT)
    if not start or start <= 0 then return true end
    return (start + dur - GetTime()) <= 0
end

-- 聊天打印辅助（诊断命令与CLEU调试共用）
local function SigilChat(fmt, ...)
    DEFAULT_CHAT_FRAME:AddMessage("|cffffff00LiuyueChrono|r " .. string.format(fmt, ...))
end

-- IsPlayerSpell/IsSpellKnown 双通道查询（天赋法术）
local function KnowsAny(ids)
    for _, id in ipairs(ids) do
        local known = false
        if IsPlayerSpell then
            local ok, r = pcall(IsPlayerSpell, id)
            if ok and r then known = true end
        end
        if not known and IsSpellKnown then
            local ok, r = pcall(IsSpellKnown, id)
            if ok and r then known = true end
        end
        if known then return true end
    end
    return false
end

-- 黑锋冰寒已学探测（08-28 修复）：改用天赋法术双通道判定；未学则第4.9层永不推荐（防卡循环）
local function RefreshBlackBladeState()
    HAS_BLACKBLADE = KnowsAny({ ID.BlackBladeFrost })
    HAS_DEATHCOIL = KnowsAny({ ID.DeathCoil })
end
RefreshBlackBladeState()  -- 加载期先探一次（增效宏文本构建依赖此结果），进战再刷新兜底

-- 只在加载、换天赋/雕文及进入战斗时扫描，不在每帧遍历天赋树。
local talents = { blood=0, frost=0, unholy=0, build="unknown" }
function FN.Build(plan)
    if plan == "frost_dk_unholy" then return "unholy" end
    if plan == "frost_dk_blood" then return "blood" end
    return talents.build
end

local function readTree(tab)
    if not (GetNumTalents and GetTalentInfo) then return 0 end
    local points = 0
    for i=1,GetNumTalents(tab) or 0 do
        local _,_,_,_,rank=GetTalentInfo(tab,i)
        points=points+(tonumber(rank) or 0)
    end
    return points
end
-- 预设保存雕文法术，实装接口一般给效果 ID。绝不按图标匹配（小传染雕文同图标）。
function FN.ReadGlyphs(group)
    local disease, strike, seen=false,false,false
    if not GetGlyphSocketInfo then return false,false,false end
    for i=1,6 do
        local ok,enabled,kind,third,fourth
        if group then
            ok,enabled,kind,third,fourth=pcall(GetGlyphSocketInfo,i,group)
        else
            ok,enabled,kind,third,fourth=pcall(GetGlyphSocketInfo,i)
        end
        if ok and enabled and enabled~=0 then
            local id=type(fourth)=="number" and fourth>0 and fourth or nil
            -- 第三位在部分客户端是槽位序号或图标，仅认明确匹配的法术。
            if not id and (third==GLYPH_DISEASE or third==63959 or third==GLYPH_FROSTSTRIKE or third==58715) then
                id=third
            end
            if type(id)=="number" and id>0 then
                seen=true
                if id==GLYPH_DISEASE or id==63959 then disease=true end
                if id==GLYPH_FROSTSTRIKE or id==58715 or GetSpellInfo(id)=="冰霜打击雕文" then strike=true end
            end
        end
    end
    return disease,strike,seen
end

local function RefreshBuildState(group)
    RefreshBlackBladeState()
    local b,f,u=readTree(1),readTree(2),readTree(3)
    talents.blood,talents.frost,talents.unholy=b,f,u
    talents.build="unknown"
    if f>=51 and b>=10 and u<=5 then talents.build="blood"
    elseif f>=51 and u>=10 and b<=5 then talents.build="unholy" end
    talents.dragon = KnowsAny({ID.FrostWyrm})
    talents.wall = KnowsAny({ID.UnbreakArmor})
    talents.erw = KnowsAny({ID.EmpowerRune})
    talents.loaded=true
    talents.group=group
    local seen
    hasDiseaseGlyph,hasFSGlyph,seen=FN.ReadGlyphs(group)
    if group and not seen then hasDiseaseGlyph,hasFSGlyph,seen=FN.ReadGlyphs() end
    talents.fsCost=hasFSGlyph and 32 or 40
    talents.tap=KnowsAny({ID.BloodTap})
    local skills=LiuyueChrono.RotationSkills
    talents.pest=KnowsAny({ID.Pestilence}) or (skills and skills.Learned and skills.Learned("传染",ID.Pestilence))
    -- 登录、切组时可能早于法术书及雕文同步。空结果不永久缓存。
    talents.retryAt=(not seen or not talents.pest) and GetTime()+2 or nil
    talents.bloodStrike=KnowsAny({ID.BloodStrike}) or (skills and skills.Learned and skills.Learned("鲜血打击",ID.BloodStrike))
    talents.diseaseSeconds=IsPlayerSpell and (IsPlayerSpell(49562) and 21 or IsPlayerSpell(49036) and 18 or 15)
    talents.setCount=0
    if GetInventoryItemID then
        for _,slot in ipairs({1,3,5,7,10}) do
            local item=GetInventoryItemID("player",slot)
            if item and item>=271844 and item<=271848 then talents.setCount=talents.setCount+1 end
        end
    end
    -- 能读实际消耗时以客户端为准。仅在没有消耗接口且确认穿齐四件时估算套装减免。
    talents.costSource="雕文估算"
    local getCost=GetSpellPowerCost or (C_Spell and C_Spell.GetSpellPowerCost)
    if not getCost and talents.setCount>=4 then
        talents.fsCost,talents.costSource=talents.fsCost-5,"四件套估算"
    elseif getCost then
        local ok,costs=pcall(getCost,ID.FrostStrike)
        if ok and type(costs)=="table" then
            for _,row in ipairs(costs) do
                local n=tonumber(row.cost)
                if row.type==6 and n then
                    if n>=270 then n=n/10 end
                    if n==27 or n==32 or n==35 or n==40 then
                        talents.fsCost,talents.costSource=n,"技能接口"
                        break
                    end
                end
            end
        end
    end
end

-- 只在后续单体铜墙的头几个按键检查。读实际装备对应的光环，不把主动饰品冷却当作触发。
function FN.WaitForProc(s)
    local elapsed = s.now - LastUnbreakArmorTime + s.GCD
    if not talents.dragonAt or LastUnbreakArmorTime<=talents.dragonAt
        or elapsed>=3 or s.wallLeft<=17 or s.remain<=8
        or (s.remain<9999 and s.remain%60<3) then return false end
    if (CS:GetBuff("player",ID.UnholyStrength,"HELPFUL") or 0)~=0
        or (CS:GetBuff("player",67383,"HELPFUL") or 0)~=0
        or (CS:GetBuff("player",67703,"HELPFUL") or 0)~=0
        or (CS:GetBuff("player",67708,"HELPFUL") or 0)~=0 then return false end
    -- 社区版没有外部饰品库。只为已核对装备的触发留出额外等待，其他配装按基础时限放行。
    local passive=false
    for slot=13,14 do
        local id=GetInventoryItemID("player",slot)
        if id==46038 then
            passive=true
            if (CS:GetBuff("player",65024,"HELPFUL") or 0)~=0 then return false end
        elseif id==47464 or id==47131 then
            passive=true
            if (CS:GetBuff("player",67772,"HELPFUL") or 0)~=0
                or (CS:GetBuff("player",67773,"HELPFUL") or 0)~=0 then return false end
        end
    end
    return passive or elapsed<1.5
end

-- 活力分流只在两个血槽均未就绪，或一死一空时补一枚。等待实际符文变化再使用。
function FN.Tap(now)
    if LastBloodTapTime>0 and now-LastBloodTapTime<1 then return nil end
    if not talents.tapAttempt or now-talents.tapAttempt>2 then talents.tapAttempt=now end
    if now-talents.tapAttempt<0.55 then return ID.BloodTap end
end

function FN.Profile(plan)
    local group=GetActiveTalentGroup and GetActiveTalentGroup()
    if not talents.loaded or talents.group~=group or (talents.retryAt and GetTime()>=talents.retryAt) then
        RefreshBuildState(group)
    end
    return FN.Build(plan),talents.fsCost,talents
end

-- 时光服按项目已有的客户端实测映射读取符文，1 血、2 冰、3 邪、4 死。
local runeWasActive, runeReadySince = {}, {}   -- 符文就绪宽限计时（KM 双宽限≤1秒冰打分支用）
function FN.GetRuneState()
    local st = { blood = 0, frost = 0, unholy = 0, death = 0, active = {}, cd = {}, kind = {} }
    for slot = 1, 6 do
        local start, dur, ready = GetRuneCooldown(slot)
        local remain = 0
        if not ready then
            remain = (start and start>0 and dur and dur>0) and math.max(0,start+dur-GetTime()) or 999
        end
        local kind = GetRuneType(slot)
        st.cd[slot], st.kind[slot], st.active[slot] = remain, kind, remain <= 0
        if st.active[slot] then
            if not runeWasActive[slot] then runeReadySince[slot] = GetTime() end
        else
            runeReadySince[slot] = nil
        end
        runeWasActive[slot] = st.active[slot]
        if remain <= 0 then
            if kind == 1 then st.blood = st.blood + 1
            elseif kind == 2 then st.frost = st.frost + 1
            elseif kind == 3 then st.unholy = st.unholy + 1
            elseif kind == 4 then st.death = st.death + 1 end
        end
    end
    return st
end

function FN.NextBlood(r,gcd)
    local nextCD=999
    for i=1,6 do
        if r.kind[i]==1 or r.kind[i]==4 then nextCD=math.min(nextCD,r.cd[i]) end
    end
    return math.max(0,nextCD-gcd)
end

function FN.MeleeRange()
    if not UnitExists("target") then return false end
    local reach=IsSpellInRange(Util.SpellName(ID.BloodStrike) or "鲜血打击","target")
    if reach==nil then reach=IsSpellInRange(Util.SpellName(ID.PlagueStrike) or "暗影打击","target") end
    if reach==nil then reach=IsSpellInRange(Util.SpellName(ID.FrostStrike) or "冰霜打击","target") end
    if reach==nil then reach=IsSpellInRange(Util.SpellName(ID.Pestilence) or "传染","target") end
    return reach==1 or reach==true
end

function FN.RuneGraceForKind(r, kind)
    local best = 999
    for slot = 1, 6 do
        if r.active[slot] and r.kind[slot] == kind and runeReadySince[slot] then
            best = math.min(best, GetTime() - runeReadySince[slot])
        end
    end
    return best
end

function FN.AllBaseRunesBeyond(seconds, r)
    for slot = 1, 6 do
        if (r.cd[slot] or 0) < (seconds or 0.5) then return false end
    end
    return true
end

function FN.CanObliterateFU(r, obReady)
    return obReady and r.frost >= 1 and r.unholy >= 1
end

function FN.CanObliterateAny(r, obReady)
    return obReady
        and r.frost + r.death >= 1
        and r.unholy + r.death >= 1
        and r.frost + r.unholy + r.death >= 2
end

function FN.CanBloodStrike(r, bsReady)
    return bsReady and r.blood + r.death >= 1
end

function FN.CanHowlingBlast(r, hbReady)
    return hbReady and (FN.RimeFor(r) or FN.CanObliterateAny(r,true))
end

-- 完整限制：双死+疾病≥8+白霜/杀戮即将过期(＜3秒)不用+符能＜100
function FN.CanSafeDoubleDeathObliterate(r, obReady, minDisease)
    if r.death < 2 or minDisease < 8 or not FN.CanObliterateAny(r, obReady) then return false end
    if FN.RimeFor(r) and (CS:GetBuff("player", ID.FreezingFog, "HELPFUL|PLAYER") or 0) < 3 then return false end
    local km = CS:GetBuff("player", ID.KillingMachine, "HELPFUL|PLAYER") or 0
    if km > 0 and km < 3 then return false end
    if (UnitPower("player", 6) or 0) >= 100 then return false end
    return true
end

function FN.CanSafeWaitingBloodStrike(r, bsReady, minDisease)
    return bsReady and (r.blood > 0 or r.death > 0) and minDisease >= 8
end

-- 五种族爆发（RACIALS）：按种族返回真实法术ID+名字；未学返回 nil
local RACIAL_TABLE = {
    Orc = { id = 20572, fallback = "血性狂怒" },
    Troll = { id = 26297, fallback = "狂暴" },
    BloodElf = { id = 50613, fallback = "奥术洪流" },
    Human = { id = 20599, fallback = "狮心" },
    Dwarf = { id = 20594, fallback = "石像形态" },
}
local function GetRacialBurst()
    local _, raceKey = UnitRace("player")
    local racial = raceKey and RACIAL_TABLE[raceKey]
    if not racial or not KnowsAny({ racial.id }) then return nil end
    return { id = racial.id, name = Util.SpellName(racial.id) or racial.fallback }
end
local cachedRacial = GetRacialBurst()   -- 加载期缓存，进战 RefreshBuildState 刷新（防每帧 pcall）

-- 装备槽可用性：手套认超级加速器附魔3604或物品法术；饰品认物品法术
local function InventoryCooldownReady(slot)
    if not GetInventoryItemID("player", slot) then return false end
    local start,dur,enabled=GetInventoryItemCooldown("player",slot)
    return enabled==1 and start and dur and (start==0 or start+dur<=GetTime())
end
local function InventoryEnchantID(slot)
    local link = GetInventoryItemLink("player", slot)
    return link and tonumber(link:match("item:%-?%d+:(%-?%d+)")) or nil
end
function FN.SlotHasUsableEffect(slot)
    local itemID = GetInventoryItemID("player", slot)
    if not itemID then return false end
    if slot == 10 and InventoryEnchantID(10) == 3604 then return true end
    if GetItemSpell then
        if GetItemSpell(itemID) then return true end
    end
    return false
end
function FN.InventoryActionReady(slot)
    return InventoryCooldownReady(slot) and FN.SlotHasUsableEffect(slot)
end

-- 开墙和收尾分别计时。上一轮手套用过，不影响长战斗收尾时再用一次。
local function ResetBurstItemWindow()
    wallGloveAt, finishGloveAt, racialAt = nil,nil,nil
end

-- 传染签名状态机：波次=目标+姓名板 GUID 排序拼接；
-- 首铺每波只一次（confirmedSig 匹配即锁），MISS 后 primaryPestMiss 重推
local pestPending, pestAttemptSig, pestConfirmedSig = false, nil, nil
local primaryPestPending, primaryPestMiss = false, false
local primaryPestAt, primaryPestGUID = 0, nil
local pestByTarget = {}
local diseaseClock = {}
function FN.DiseaseLeft(id,now,gcd)
    local guid=UnitGUID("target")
    if diseaseClock.guid~=guid then diseaseClock={guid=guid} end
    local duration=CS:GetDebuff("target",id,"HARMFUL|PLAYER") or 0
    if duration==-1 then
        local expiry=diseaseClock[id] or now+5
        diseaseClock[id]=expiry
        local last=pestByTarget[guid]
        if hasDiseaseGlyph and last and last+0.2<=now then
            expiry=math.max(expiry,last+(talents.diseaseSeconds or 15))
        end
        duration=math.max(0,expiry-now)
    else
        diseaseClock[id]=duration>0 and now+duration or nil
    end
    return math.max(0,duration-gcd)
end
-- 同一批近身、已接战且可计数的单位只扩散一次。远处姓名板和脱战小怪不参与确认。
local wave={at=-1,units={},seen={},ids={},sig="",count=0}
local cc={ [118]=true,[12824]=true,[12825]=true,[12826]=true,[28271]=true,[28272]=true,
    [9484]=true,[9485]=true,[10955]=true,[3355]=true,[14308]=true,[14309]=true,
    [6770]=true,[2070]=true,[11297]=true,[51724]=true,[51514]=true,[20066]=true,[710]=true,[18647]=true }
local function closeEnemy(u,rec)
    if not UnitExists(u) or UnitIsDead(u) or not UnitCanAttack("player",u) then return end
    local g=UnitGUID(u)
    if not g or wave.seen[g] or not ((rec and rec.close) or CheckInteractDistance(u,3)) then return end
    wave.seen[g]=true
    if g~=wave.target and not UnitAffectingCombat(u) then wave.unsafe=true; return end
    if UnitDebuff then
        for j=1,40 do
            local name,_,_,_,_,_,_,_,_,id,id2=UnitDebuff(u,j)
            if not name then break end
            if cc[id] or cc[id2] then wave.unsafe=true; return end
        end
    end
    if APL:IsAOEIgnoredUnit(u) then return end
    local rules=LiuyueChronoCommunityDB and LiuyueChronoCommunityDB.targetPolicy
    local rule=rules and rules[UnitName(u)]
    if rule and rule.aoe==false then return end
    wave.ids[#wave.ids+1]=g
    if g~=wave.target then wave.units[#wave.units+1]=u end
end
function FN.Wave(now)
    local guid=UnitGUID("target")
    if now-wave.at<0.12 and guid==wave.target then return wave end
    wave.at,wave.target,wave.unsafe=now,guid,false
    for k in pairs(wave.seen) do wave.seen[k]=nil end
    for i=#wave.ids,1,-1 do wave.ids[i]=nil end
    for i=#wave.units,1,-1 do wave.units[i]=nil end
    local en=LiuyueChrono.V2 and LiuyueChrono.V2.Enemies
    if en and en.IsActive and en:IsActive() and en.Each then en:Each(closeEnemy) end
    closeEnemy("target")
    for u in pairs(APL.activePlates or {}) do closeEnemy(u) end
    table.sort(wave.ids)
    wave.sig=table.concat(wave.ids,"|")
    wave.count=#wave.ids
    return wave
end
-- 邪 DK 只读同一份已过滤的近身单位快照，不重复扫姓名板。
Util.DKNearbyWave = FN.Wave
function FN.SecondaryDiseasesEstablished()
    if #wave.units==0 then return false end
    for _,u in ipairs(wave.units) do
        if (CS:GetDebuff(u,ID.FrostFever,"HARMFUL|PLAYER") or 0)<=0
            or (CS:GetDebuff(u,ID.BloodPlague,"HARMFUL|PLAYER") or 0)<=0 then return false end
    end
    return true
end
-- 阶段只决定技能的取舍，实际聚怪数和首领状态决定何时出手。
function FN.Encounter()
    if LiuyueChrono:GetConfig("bossStratsEnabled")==false then return 0 end
    local enc=LiuyueChrono.currentEncounterID or 0
    local name=UnitName("target")
    local bs=LiuyueChrono.BossStrats
    if enc==0 then
        enc=(bs and bs.AliasIndex and bs.AliasIndex[name]) or (name=="地狱火导魔者" and 651) or 0
    end
    local key=bs and bs.EncounterKey and bs:EncounterKey(enc,name) or enc
    local strat=bs and bs.Strategies and bs.Strategies[key]
    -- 649、661 和十字军试炼重号，先按副本/名称解析，不能套用卡拉赞规则。
    if strat and not strat.p7ID and (key==649 or key==661) then return 0 end
    enc=strat and strat.p7ID or (enc>=100000 and enc-100000 or enc)
    if not FN.SceneEnabled(enc,strat and strat.name or name) then return 0 end
    return enc
end
-- 仅限制智能档。莫加尔、导魔者与歌剧院按实际聚怪，保留手动单体/群体及控怪保护。
local singleBoss={[650]=true,[654]=true,[658]=true,[659]=true,[661]=true}
local noGround={[652]=true,[656]=true,[747]=true,[749]=true,[750]=true,[754]=true}
local packBoss={[633]=true,[637]=true,[645]=true,[728]=true,[729]=true,
    [747]=true,[749]=true,[750]=true,[754]=true,[1191]=true,[1192]=true,[1193]=true}
local bombMinimum={[645]=3,[1192]=2,[1191]=10,[728]=5,[729]=4}
local dragonMinimum={[645]=3,[1191]=5,[728]=5,[729]=4}
function FN.CanDnD(r)
    return math.max(0,1-r.blood)+math.max(0,1-r.frost)+math.max(0,1-r.unholy)<=r.death
end

-- 战中严格小序列引擎（SequenceRecommendation 简化版）：
-- PE_POF/OB_BT_PE/PE_BT_WAIT_OB 三条隐藏序列；断病穿插补病不推进；
-- wait_ob 节点等湮没符文期间不插填充；PE 节点等 primaryPest 短窗结果；
-- 单步4秒/总15秒超时兜底防按钮没按永久卡序列。
local midSeq, midSeqStep, midSeqStepAt, midSeqName = nil, 1, 0, nil
local WAIT_OB = { waitOB = true }
function FN.StartMidSeq(name, steps)
    midSeqName, midSeq, midSeqStep, midSeqStepAt = name, steps, 1, GetTime()
end
local function StopMidSeq()
    midSeq, midSeqStep, midSeqName = nil, 1, nil
end
function FN.RunMidSeq(e)
    local now = e.now
    if now - midSeqStepAt > 15 then StopMidSeq() return nil end
    -- 断病穿插：补齐双病再继续原节点（序列内断病处理同口径）
    if e.FF <= 0 then return e.itReady and ID.IcyTouch or ID.StartAttack end
    if e.BP <= 0 then return e.psReady and ID.PlagueStrike or ID.StartAttack end
    local step = midSeq[midSeqStep]
    if not step then StopMidSeq() return nil end
    local function advance()
        midSeqStep = midSeqStep + 1
        midSeqStepAt = now
    end
    -- primaryPest 短窗确认：0.2秒无 MISS 视为成功，推进 PE 节点
    if primaryPestPending and now - primaryPestAt >= 0.2 then
        primaryPestPending, primaryPestMiss, primaryPestGUID = false, false, nil
        if step == ID.Pestilence then
            advance()
            step = midSeq[midSeqStep]
            if not step then StopMidSeq() return nil end
        end
    end
    if step == WAIT_OB then
        if FN.CanObliterateAny(e.r, e.obReady) then advance() return FN.RunMidSeq(e) end
        return ID.StartAttack
    end
    if step == ID.Pestilence then
        if primaryPestPending then return ID.StartAttack end
        if not e.pestUseful then advance() return FN.RunMidSeq(e) end
        if e.pestReady then return ID.Pestilence end
        return nil
    end
    if step == ID.BloodTap and e.btOnCD then advance() return FN.RunMidSeq(e) end
    if step == ID.UnbreakArmor then
        if e.autoUnbreakArmor == false then advance() return FN.RunMidSeq(e) end
        if e.pofOnCD or not e.burstEligible then advance() return FN.RunMidSeq(e) end
        return e.pofSeat
    end
    if step == ID.FrostStrike and e.RP < e.fsCost then
        if e.hoWReady then return ID.WinterHorn end
        if FN.CanObliterateAny(e.r, e.obReady) then return ID.Obliterate end
        if now - midSeqStepAt >= 2.5 then advance() return FN.RunMidSeq(e) end
        return ID.StartAttack
    end
    -- 按钮范式兜底：单步4秒没按到跳过（靠推荐按钮回执，防永久卡）
    if now - midSeqStepAt > 4 then advance() return FN.RunMidSeq(e) end
    return step
end

-- 传染结果每帧清算 UpdatePrimaryPestResult（普通推荐头部每帧调用）：
-- 本服传染成功刷新主目标疾病不产生可靠 SPELL_AURA_REFRESH，只在 0.2 秒短窗内等明确 MISS；
-- 超窗无 MISS 视为成功清窗（当前小序列节点是传染则同步推进）。普通循环必须每帧调：
-- 漏调则传染出手后 primaryPestPending 门永久锁 StartAttack（2026-09-05 发呆根因）。
function FN.UpdatePrimaryPestResult(now)
    if primaryPestPending and now - primaryPestAt >= 0.2 then
        primaryPestPending, primaryPestMiss = false, false
        primaryPestAt, primaryPestGUID = 0, nil
        if midSeq and midSeq[midSeqStep] == ID.Pestilence then
            midSeqStep = midSeqStep + 1
            midSeqStepAt = now
            if not midSeq[midSeqStep] then StopMidSeq() end
        end
        return true
    end
    return false
end

-- 死从天降执行门（CanExecuteDFTD）：墙内或首领收尾；每墙只一次
function FN.CanExecuteDFTD(e)
    -- autoDFTD 开关（09-24）：关闭＝不推死从天降，用户手动放（墙内和首领收尾一起停）
    if e.autoDFTD == false then return false end
    if not e.burstEligible or e.dftdCastThisWall or e.dftdOnCD or e.RP < 40 then return false end
    if e.pofBuff then return true end
    return e.finish == true
end

-- DFTD 墙内攒能桥（DFTDRecoveryAction）：差符能时先湮没/号角产能，不平砍干等
function FN.DFTDRecoveryAction(e)
    if FN.CanObliterateAny(e.r, e.obReady) then return ID.Obliterate end
    if e.hoWReady then return ID.WinterHorn end
    if e.spread and e.pestReady then return ID.Pestilence end
    if e.bloodReady and e.r.blood>0 then return ID.BloodStrike end
    return nil
end

-- ============================================================
-- 事件管理（CLEU推进/回退 + 进战武装 + 脱战重置）
-- ============================================================
-- 玩家 GUID 一次登录内不变，缓存后 CLEU 里直接比对，省掉每条日志重复调 UnitGUID("player")。
-- 团本 CLEU 每秒数百条，逐条查户口是白耗（playerGUID 缓存范式）。
local playerGUID
local Manager = CreateFrame("Frame")
Manager:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")
Manager:RegisterEvent("PLAYER_REGEN_DISABLED")
Manager:RegisterEvent("PLAYER_REGEN_ENABLED")
Manager:RegisterEvent("PLAYER_TALENT_UPDATE")
Manager:RegisterEvent("GLYPH_UPDATED")
for _,event in ipairs({"GLYPH_ADDED","GLYPH_REMOVED","ACTIVE_TALENT_GROUP_CHANGED","PLAYER_ENTERING_WORLD"}) do
    pcall(Manager.RegisterEvent,Manager,event)
end
Manager:RegisterEvent("SPELLS_CHANGED")
Manager:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
Manager:SetScript("OnEvent", function(_, evt)
    if evt=="PLAYER_TALENT_UPDATE" or evt=="GLYPH_UPDATED" or evt=="SPELLS_CHANGED" or evt=="PLAYER_EQUIPMENT_CHANGED"
        or evt=="GLYPH_ADDED" or evt=="GLYPH_REMOVED" or evt=="ACTIVE_TALENT_GROUP_CHANGED" or evt=="PLAYER_ENTERING_WORLD" then
        talents.loaded=false
        if evt=="PLAYER_TALENT_UPDATE" or evt=="ACTIVE_TALENT_GROUP_CHANGED" then EndOpener();StopMidSeq() end
        return
    end
    if not LiuyueChrono:IsSpecListening("frost_dk") then return end   -- 关闭态/非冰DK：静默短路
    if evt == "COMBAT_LOG_EVENT_UNFILTERED" then
        playerGUID = playerGUID or UnitGUID("player")   -- 惰性缓存：首条 CLEU 取一次，之后复用
        local ok, _, sub, _, src = pcall(CombatLogGetCurrentEventInfo)
        if not ok then return end
        -- /sigildance log 调试模式：转储玩家施法事件原始字段，定位湮没检测口径问题
        if sigilDanceDebugLeft > 0 and sub == "SPELL_CAST_SUCCESS" then
            local info = { CombatLogGetCurrentEventInfo() }
            SigilChat("CLEU调试: r4=%s myGUID=%s [12]=%s(%s) [13]=%s",
                tostring(info[4]), tostring(playerGUID),
                tostring(info[12]), type(info[12]), tostring(info[13]))
            sigilDanceDebugLeft = sigilDanceDebugLeft - 1
        end
        -- 反魔法护罩：玩家受到特定周期性魔法伤害 → 开吸收机会窗（伤害源是敌方，dst 才是玩家）
        if sub == "SPELL_PERIODIC_DAMAGE" then
            local ainfo = { CombatLogGetCurrentEventInfo() }
            if ainfo[8] == playerGUID and PERIODIC_MAGIC[ainfo[12]] then
                OpenAMSOpportunity(ainfo[12])
            end
        end
        if src == playerGUID then
            if sub == "SPELL_CAST_SUCCESS" then
                local info = { CombatLogGetCurrentEventInfo() }
                local sID, sName = info[12], info[13]
                -- 传染成功（OnCastSuccess PE 分支）：冻结主目标 MISS 短窗 + AOE 时开签名校验窗；
                if sID == ID.Pestilence or (sName and sName == Util.SpellName(ID.Pestilence)) then
                    lastPestilenceCast = GetTime()   -- 传染最小间隔防抖基准
                    primaryPestPending, primaryPestMiss = true, false
                    primaryPestAt, primaryPestGUID = lastPestilenceCast, info[8]
                    if not primaryPestGUID or primaryPestGUID=="" or primaryPestGUID==playerGUID then
                        primaryPestGUID=UnitGUID("target")
                    end
                    if primaryPestGUID then pestByTarget[primaryPestGUID]=primaryPestAt end
                    if FN.Wave(GetTime()).count>=2 then
                        pestPending=true
                        pestAttemptSig=wave.sig
                    end
                end
                -- 铜墙/分流真实施放时间（内置技能游戏内建CD显示不可靠，冰龙预憋与取消分流按真实时间算）
                -- 铜墙成功同时重置墙内 DFTD 标记与爆发品证据窗（OnCastSuccess PoF 分支）
                if sID == ID.UnbreakArmor then
                    LastUnbreakArmorTime = GetTime()
                    dftdCastThisWall = false
                    pofReadySince = 0
                    ResetBurstItemWindow()
                end
                if sID == ID.BloodTap then LastBloodTapTime = GetTime() end
                -- 死从天降成功：本墙已出手闩锁（dftdCastThisWall）
                if sID == ID.FrostWyrm then dftdCastThisWall,talents.dragonAt=true,GetTime() end
                if sID == ID.EmpowerRune then talents.erwAt=GetTime() end
                if sID == ID.AMS then CloseAMSOpportunity() end   -- 护罩已开，清机会窗
                -- 魔印舞：记录第一个湮没出手（ID/技能名双通道，防客户端ID漂移）
                if sID == ID.Obliterate or sName == Util.SpellName(ID.Obliterate) then
                    sigilDanceObliterateDone = true
                end
                -- 双子瓦格里 twinRime：冰打真实成功且白霜仍在 → 置待强制凛风收尾；凛风成功 → 清联动
                if sID == ID.FrostStrike then
                    if twinRimeFSRequested and HasRime() then twinRimePending = true end
                    twinRimeFSRequested = false
                elseif sID == ID.HowlingBlast then
                    twinRimePending, twinRimeFSRequested = false, false
                end
                -- 起手推进：命中当前期望步才推进（ID/技能名双通道防该客户端ID漂移；
                -- 宏席位负ID用 st.hit 指定的真法术作为推进信号；魔印换装等非技能动作不产生施法事件）
                if openerActive and openerTable then
                    local st = openerTable[openerStep]
                    if st then
                        local hits = st.hit or { st.id }
                        if type(hits) ~= "table" then hits = { hits } end
                        for _, h in ipairs(hits) do
                            if sID == h or (type(sName) == "string" and sName == Util.SpellName(h)) then
                                openerStep = openerStep + 1
                                openerStepTime = GetTime()
                                break
                            end
                        end
                    end
                end
                -- 战中严格小序列推进（OnCastSuccess 序列分支）：命中当前期望步才推进；
                -- PE 不在此推进（等 primaryPest 0.2秒 MISS 短窗结果，见 RunMidSeq）
                if midSeq and midSeq[midSeqStep] == sID and sID ~= ID.Pestilence then
                    midSeqStep = midSeqStep + 1
                    midSeqStepAt = GetTime()
                    if not midSeq[midSeqStep] then StopMidSeq() end
                end
            elseif sub == "SPELL_MISSED" then
                -- 只处理当前主目标的传染抵抗，避免其他技能丢失时倒退起手。
                local info = { CombatLogGetCurrentEventInfo() }
                local dstG, miss = info[8], info[15]
                if dstG ~= src and (miss == "MISS" or miss == "DODGE" or miss == "PARRY" or miss == "RESIST") then
                    -- 传染 MISS：主目标 MISS → 重推传染；AOE 签名窗标记观察到 MISS
                    if info[12] == ID.Pestilence then
                        if dstG and (dstG==primaryPestGUID or (pestByTarget[dstG]==lastPestilenceCast
                            and GetTime()-lastPestilenceCast<1)) then
                            pestByTarget[dstG]=nil
                            if dstG==UnitGUID("target") then primaryPestPending, primaryPestMiss=false,true end
                        end
                    end
                    -- 白字、其他技能或副目标未命中不能回退起手。断病及主目标传染抵抗单独补救。
                end
            elseif sub=="SPELL_AURA_APPLIED" or sub=="SPELL_AURA_REFRESH" then
                -- 接口只有“存在”标记时，直接补病后的计时也必须重新开始。
                local dst,_,_,_,id=select(8,CombatLogGetCurrentEventInfo())
                if dst and dst==diseaseClock.guid and (id==ID.FrostFever or id==ID.BloodPlague) then
                    diseaseClock[id]=GetTime()+(talents.diseaseSeconds or 15)
                end
            elseif sub == "SPELL_AURA_REMOVED" then
                -- 起手期当前目标疾病被移除 → 快速置疾病恢复态（事件驱动，不等下一帧轮询）
                if openerActive and not diseaseRecoveryActive and openerStep >= 4 then
                    local ainfo = { CombatLogGetCurrentEventInfo() }
                    if ainfo[8] == UnitGUID("target") and (ainfo[12] == ID.FrostFever or ainfo[12] == ID.BloodPlague) then
                        diseaseRecoveryActive = true
                    end
                end
            end
        end
    elseif evt == "PLAYER_REGEN_DISABLED" then
        RefreshBuildState(GetActiveTalentGroup and GetActiveTalentGroup())
        -- 每场战斗刷新一次 APL 错误锁：本战若再报错必打印（防旧错误吞掉新错误提示）
        LiuyueChrono._lastAPLError = nil
        sigilDanceCombatStart = GetTime()
        combatStartTime = GetTime()
        sigilDanceSwapped = false
        -- 进战后只能用脱战时已注入的换装宏。缓存刚补齐也不能在战斗中变更安全按钮。
        CloseAMSOpportunity()
        lastPestilenceCast = 0
        pestByTarget={}
        diseaseClock={}
        talents.erwAt,talents.dragonAt,talents.tapAttempt=nil,nil,nil
        lastTargetGUID = UnitExists("target") and UnitGUID("target") or nil
        dftdCastThisWall = false
        pofReadySince = 0
        combatArmyPending = 0
        ResetBurstItemWindow()
        StopMidSeq()
        pestPending, pestAttemptSig, pestConfirmedSig = false, nil, nil
        primaryPestPending, primaryPestMiss = false, false
        primaryPestAt, primaryPestGUID = 0, nil
        cachedRacial = GetRacialBurst()
        -- 起手入场：勾选 + 自动爆发 + Boss战 + 铜墙就绪；
        -- 未满足（Boss判定延迟/铜墙未好）留待战中补触发（GetNextSpell 内）
        openerActive = false
        openerTriggered = false
        twinRimeFSRequested, twinRimePending = false, false
        wave.at=-1
        -- 进战时姓名板和天赋可能尚未稳定，首次实际进入近战范围后再选起手。
    elseif evt == "PLAYER_REGEN_ENABLED" then
        -- 魔印舞：真脱战重置本场状态，下场可再偷一次；
        -- 脱战重建宏文本并重注入安全侧（安全属性战内锁死，进战前必须就绪；物品名缓存此时通常已可用）
        RebuildSigilDanceMacros()
        RebuildBurstMacros()
        if LiuyueChrono.RotationButton and LiuyueChrono.RotationButton.ReinjectActions then
            pcall(LiuyueChrono.RotationButton.ReinjectActions)
        end
        sigilDanceSwapped = false
        sigilDanceObliterateDone = false
        LastUnbreakArmorTime = 0
        LastBloodTapTime = 0
        CloseAMSOpportunity()
        lastPestilenceCast = 0
        talents.erwAt,talents.dragonAt,talents.tapAttempt=nil,nil,nil
        lastTargetGUID = nil
        -- LeaveCombat 重置：大军链/证据窗/小序列/传染签名全清，下场重新决策
        dftdCastThisWall = false
        pofReadySince = 0
        combatArmyPending = 0
        ResetBurstItemWindow()
        StopMidSeq()
        pestPending, pestAttemptSig, pestConfirmedSig = false, nil, nil
        primaryPestPending, primaryPestMiss = false, false
        primaryPestAt, primaryPestGUID = 0, nil
        EndOpener()
        openerTriggered = false
        twinRimeFSRequested, twinRimePending = false, false
        combatStartTime = nil
    end
end)


-- 普通输出统一预留下一次传染所需的符文。给冰邪配对、死亡符文替代和凋零分别算成本。
-- 这里不改变符文快照，免费凛风、急救与收尾仍看真实资源。
function FN.ProtectRunes(s)
    s.lastBlood,s.holdPair,s.saveIce,s.savePlague=false,false,false,false
    if s.finish or not s.diseaseWorth or s.minDisease<=0 or not s.inMeleeRange then return end
    local cd=s.r.cd
    local one=s.BRune+s.DRune
    local margin=math.max(2,1.5+s.CastWindow)
    local frostLate=s.FRune==1 and math.max(cd[3],cd[4])-s.GCD+margin>=s.FrostFeverDur
    local unholyLate=s.URune==1 and math.max(cd[5],cd[6])-s.GCD+margin>=s.BloodPlagueDur
    s.saveIce,s.savePlague=frostLate,unholyLate
    local canRefresh=s.pestCanRefresh and math.max(s.nextBlood,s.PestilenceCD)+s.CastWindow<s.minDisease
    local deathCost=(s.FRune==0 and 1 or 0)+(s.URune==0 and 1 or 0)
    if canRefresh and s.minDisease<10+margin then
        local nextSlot=999
        for i=1,6 do
            if (s.r.kind[i]==1 or s.r.kind[i]==4) and not s.r.active[i] then
                nextSlot=math.min(nextSlot,cd[i]-s.GCD)
            end
        end
        if nextSlot+margin>=s.minDisease then
            s.lastBlood=one==1
            -- 下一枚血槽赶不上时，双死湮没也不能花掉最后一枚。
            s.holdPair=deathCost>0 and one<=deathCost
            if s.lastBlood then s.BloodStrikeCD,s.BloodBoilCD=999,999 end
            if one<=deathCost+1 then s.DeathDecayCD=999 end
        end
    elseif not canRefresh and s.minDisease<10+margin then
        -- 没有把握用传染续病时，不消耗最后的补病资源。分流成功后下一帧重新评估。
        local needsDeath=(s.FRune==0 and math.min(cd[3],cd[4])-s.GCD+margin>=s.FrostFeverDur)
            or (s.URune==0 and math.min(cd[5],cd[6])-s.GCD+margin>=s.BloodPlagueDur)
        if frostLate or unholyLate or needsDeath then
            s.holdPair=true
            s.DeathDecayCD=999
            if needsDeath and s.BRune==0 then
                s.BloodStrikeCD,s.BloodBoilCD=999,999
                s.pestCanSpread,s.pestUseful=false,s.pestCanRefresh
            end
        end
    end
    if s.holdPair then
        s.ObliterateCD,s.obNow=999,false
        if not FN.RimeFor(s.r) then s.HowlingBlastCD=999 end
    end
    -- 铜墙也会消耗冰或死亡符文。无替代资源时先保病，下一帧按实际符文重新评估。
    if (s.lastBlood and s.FRune==0) or (not canRefresh and s.holdPair and (frostLate or s.FRune==0)) then
        s.readyWall,s.autoUnbreakArmor=false,false
    end
end

-- 每次评估只读取一次符文、冷却和首领状态。各流派复用自己的快照，事件状态保留在本文件。
-- Prepare 直接返回必须优先执行的动作（战前、打断、保命）。否则交给对应流派排序。
local function cfg(k) return LiuyueChrono:GetSpecConfig(k) end
local function Prepare(s, policy, plan, build, fsCost, learned)
    local now = GetTime()
    if UnitAffectingCombat("player") and not combatStartTime then combatStartTime = now end
    local CastWindow = Util.CastWindow()
    local GCD = CS:GetSpellCD(ID.GCD) or 0
    local RunicPower = UnitPower("player", 6) or 0
    -- P7 看近身参战单位，旧副本保留场景计数。单体键在下方单独处理。
    local pack=FN.Wave(now)
    local enc=FN.Encounter()
    local p7=(enc>=649 and enc<=662) or enc==3762
    local AOECount=(p7 or packBoss[enc]) and pack.count or APL:GetEnemyCountRaw(10) or 1
    -- 山猫(哈尔拉兹, ZAM4, 1192)场景门（09-24 WCL定案）：铜墙/起手不延迟，只憋冰龙等灵体；
    -- 白霜凛风窗外一发不放(憋6-11s)、窗内等杀戮机器一起兑现；杀戮机器窗外照常被冰打吃掉。
    -- 灵体窗 = AOECount≥2（本体+灵体）；识别走目标名+场扫，不依赖策略表。
    local sceneHoldDFTD = false
    local sceneHoldHB = false
    local sceneHoldKM = false
    do
        local tnameL = UnitExists("target") and UnitName("target") or ""
        if (tnameL == "哈尔拉兹" or tnameL == "山猫之灵" or SceneFindUnit("哈尔拉兹"))
            and FN.SceneEnabled(1192,"哈尔拉兹") then
            local combatTimeL = combatStartTime and (GetTime() - combatStartTime) or 0
            local windowOpen = (AOECount or 0) >= 2
            -- 冰龙门：≥10秒且灵体在场放行；兜底 ≥50秒 或 本体TTD≤30（防最后一次分裂后憋到死）
            local dftdGo = (combatTimeL >= 10 and windowOpen) or combatTimeL >= 50
                or (tnameL == "哈尔拉兹" and (Util.TargetDeadTime() or 9999) <= 30)
            sceneHoldDFTD = not dftdGo
            -- 白霜门：烂proc前≤2s无条件放行；窗内+杀戮机器放行；其余压制
            local rimeRem = CS:GetBuff("player", ID.FreezingFog, "HELPFUL|PLAYER") or 0
            local rimeExpiring = rimeRem > 0 and rimeRem <= 2
            local kmDurL = CS:GetBuff("player", ID.KillingMachine, "HELPFUL|PLAYER") or 0
            sceneHoldHB = rimeRem > 0 and not rimeExpiring and not (windowOpen and kmDurL > 0)
            -- 窗内憋白霜时也不让冰打吃掉杀戮机器（窗内杀戮等白霜凛风，窗外才冰打吃掉）
            sceneHoldKM = windowOpen and rimeRem > 0 and not rimeExpiring and kmDurL > 0
            if LiuyueChrono.DebugLog then
                local sigL = tostring(windowOpen) .. tostring(sceneHoldDFTD) .. tostring(sceneHoldHB) .. tostring(sceneHoldKM)
                if sigL ~= lastLynxSig then
                    lastLynxSig = sigL
                    LiuyueChrono:DebugLog("SCENE-LYNX", "win=%s holdDFTD=%s holdHB=%s holdKM=%s AOE=%d rime=%.1f @%.1fs",
                        tostring(windowOpen), tostring(sceneHoldDFTD), tostring(sceneHoldHB), tostring(sceneHoldKM),
                        AOECount, rimeRem, combatTimeL)
                end
            end
        end
    end
    local isHeroDummy = FN.IsHeroDummy()
    local isTwin = FN.IsTwinValkyr()  -- 双子瓦格里：twinRime 白霜协同专用门控
    local inBossFight = APL:IsBossFight() or isHeroDummy
    local isCurrentTargetBoss = FN.IsCurrentTargetBoss() or isHeroDummy
    local inMeleeRange = FN.MeleeRange()

    local autoBurst = cfg("autoBurst")
    local autoDnD = cfg("autoDnD")
    local autoInterrupt = cfg("autoInterrupt")
    local useAMS = cfg("useAMS")
    local autoArmy = cfg("autoArmy")
    local autoDFTD = cfg("autoDFTD") ~= false and learned.dragon
    local autoUnbreakArmor = cfg("autoUnbreakArmor") ~= false and learned.wall
    local autoEmpowerRune = cfg("autoEmpowerRune") ~= false and learned.erw
    local useBombs = cfg("useBombs") ~= false   -- 工程炸弹开关（战中低优爆发席位 -7105 门控）
    local enableBossOpener = cfg("enableBossOpener")
    local enableDeathStrikeHeal = cfg("enableDeathStrikeHeal")
    local deathStrikeThreshold = cfg("deathStrikeThreshold") or 60
    local CHUANRAN_MANUAL = cfg("pestilenceHold") or 0  -- 传染阈值手动覆盖（0=天赋自适应）
    local SHULIANG = cfg("aoeCount") or 2           -- AOE目标数门槛
    local BINGDA = cfg("frostStrikeRP") or 80       -- 冰打符能阈值
    local smartAOE = cfg("smartAOE") ~= false
    local burstOK = autoBurst and inBossFight and (not p7 or isCurrentTargetBoss)
        and not SceneBurstHold(AOECount) and Util.SceneBurstOK()

    -- ============ 模式决议（09-29 三键并联，全文唯一入口）============
    -- 场景名单结论先算：单体强制表（山猫等）优先于 AOE 强制表，与改前外层 if 同序；
    -- GetAOEMode 统一表达优先级「场景 > 按键 > 智能」，不再靠包裹位置维持。
    local sceneMode = nil
    if IsInSingleTargetForceList() and (isHeroDummy or FN.SceneEnabled(enc,UnitName("target"))) then
        sceneMode = "single"
    elseif IsInAOEForceList() and FN.SceneEnabled(enc,UnitName("target")) then
        sceneMode = "aoe"
    end
    local aoMode = LiuyueChrono:GetAOEMode(sceneMode)
    -- useAOE（AOE 分支前置计算，AOE铜墙前分流等分支需早于常规层用到）：
    -- · 场景强制单体 → 恒 false，压过 AOE输出键（Boss 机制安全阀）
    -- · 场景强制AOE名单 / AOE输出键 → true（09-29 用户定案：场景名单 > 总开关，
    --   马拉卡斯等关智能AOE总开关也走AOE循环；SceneBurstHold/SceneBurstOK、
    --   小怪波窗口等 Boss 时序规则在 useAOE 之外独立计算，不受影响）
    -- · 智能档 → 总开关开 且 8码内敌数 ≥ 门槛
    -- · 单体输出键 → false
    local useAOE = false
    if aoMode == "aoe" then
        useAOE = true
    elseif aoMode == "smart" then
        useAOE = smartAOE and (AOECount >= SHULIANG)
    end
    if aoMode=="smart" and isCurrentTargetBoss then
        if singleBoss[enc] then useAOE=false end
        if noGround[enc] or (packBoss[enc] and AOECount<5) then autoDnD=false end
    end
    if pack.unsafe then useAOE=false end
    if bombMinimum[enc] and pack.count<bombMinimum[enc] then useBombs=false end
    local dense=useAOE and (AOECount>=3 or (aoMode=="aoe" and AOECount>=2))
    -- 两目标保留湮没，免费凛风和传染照常。多人波次才考虑花整套符文铺地。
    local spreadWave = useAOE and AOECount>=2 and pack.count>=2
    local function cd(id)
        return Util.CD(id, GCD)
    end
    local IcyTouchCD = cd(ID.IcyTouch)
    local PlagueStrikeCD = cd(ID.PlagueStrike)
    local BloodStrikeCD = cd(ID.BloodStrike)
    local BloodBoilCD = cd(ID.BloodBoil)
    local ObliterateCD = cd(ID.Obliterate)
    local HowlingBlastCD = cd(ID.HowlingBlast)
    local PestilenceCD = cd(ID.Pestilence)
    local FrostStrikeCD = cd(ID.FrostStrike)
    local UnbreakArmorCD = cd(ID.UnbreakArmor)
    local RaiseDeadCD = cd(ID.RaiseDead)
    local WinterHornCD = cd(ID.WinterHorn)
    local DeathDecayCD = cd(ID.DeathDecay)
    local FrostWyrmCD = cd(ID.FrostWyrm)
    local DeathStrikeCD = cd(ID.DeathStrike)
    local BloodTapCD = CS:GetSpellCD(ID.BloodTap) or 0
    local EmpowerRuneCD = CS:GetSpellCD(ID.EmpowerRune) or 0
    local AMSCD = CS:GetSpellCD(ID.AMS) or 0
    local IceBoundCD = CS:GetSpellCD(ID.IceBound) or 0
    local ArmyCD = CS:GetSpellCD(ID.Army) or 0
    local skills=LiuyueChrono.RotationSkills
    if not learned.tap then BloodTapCD=999 end
    local pestMode=cfg("pestilenceMode") or "auto"
    if pestMode=="off" or not learned.pest then PestilenceCD=999 end
    if skills and skills.Allowed then
        if not skills.Allowed(plan,ID.FrostWyrm) then autoDFTD=false end
        if not skills.Allowed(plan,ID.UnbreakArmor) then autoUnbreakArmor=false end
        if not skills.Allowed(plan,ID.EmpowerRune) then autoEmpowerRune=false end
        if not skills.Allowed(plan,ID.IcyTouch) then IcyTouchCD=999 end
        if not skills.Allowed(plan,ID.PlagueStrike) then PlagueStrikeCD=999 end
        if not skills.Allowed(plan,ID.Obliterate) then ObliterateCD=999 end
        if not skills.Allowed(plan,ID.HowlingBlast) then HowlingBlastCD=999 end
        if not skills.Allowed(plan,ID.FrostStrike) then FrostStrikeCD=999 end
        if not skills.Allowed(plan,ID.BloodStrike) then BloodStrikeCD=999 end
        if not skills.Allowed(plan,ID.BloodTap) then BloodTapCD=999 end
        if not skills.Allowed(plan,ID.Pestilence) then PestilenceCD=999 end
    end
    if pack.unsafe then
        HowlingBlastCD,autoDFTD=999,false
    end
    -- 客户端冷却和上次成功事件取较晚者，二者都只扣一次公共冷却。
    local pofCDReal = UnbreakArmorCD
    if LastUnbreakArmorTime > 0 then
        pofCDReal = math.max(UnbreakArmorCD, LastUnbreakArmorTime + 60 - now - GCD)
    end

    -- 时间未知不能每帧都当作还剩 5 秒。按当前目标最近一次明确的到期时间递减。
    local FrostFeverDur = FN.DiseaseLeft(ID.FrostFever,now,GCD)
    local BloodPlagueDur = FN.DiseaseLeft(ID.BloodPlague,now,GCD)
    local minDisease = math.min(FrostFeverDur, BloodPlagueDur)
    -- 疾病维护 TTD 门控：目标即将死亡（剩余存活 ≤ 疾病剩余+1.5 秒）就不再花 GCD 补病/传染
    local ttdNow = Util.TargetDeadTime()
    -- 木桩测试口径（09-23 用户要求）：训练木桩/假人视作"永不死亡"→ TTD 恒 9999。
    -- 效果：临死倾泻（铜墙+冰龙）、处决脊线（remain<=10/8/5/3 的湮没/冰霜打击/凛风/血打）、
    -- CanExecuteDFTD 的"百万血+TTD<=3 裸放冰龙"兜底全部不触发；墙内 DFTD（pofBuff 路径）与
    -- 常规爆发链照常 → 用户在木桩上看到的是正常爆发循环，不会被兜底逻辑误导。
    if FN.IsTrainingDummy() then ttdNow = 9999 end
    local aux=LiuyueChrono.AuxManager
    local finish,estimate=false,nil
    if aux and aux.BossFinish and inBossFight and isCurrentTargetBoss and not FN.IsTrainingDummy() then
        finish,estimate=aux:BossFinish()
    end
    if estimate and estimate>0 then ttdNow=estimate end
    if not ttdNow or ttdNow<=0 then ttdNow=9999 end
    local diseaseWorth = ttdNow>minDisease+1.5
    -- 传染最小间隔防抖：距上次传染不足 2.5 秒不重复推（避免双病都低于阈值时闪烁互抢）
    local lastOnTarget=pestByTarget[UnitGUID("target")]
    local pestIntervalOK = not lastOnTarget or now-lastOnTarget>=2.5

    -- 铜墙 buff 剩余与 CD
    local pofRemain = math.max(0, Util.Remain(CS:GetBuff("player", ID.UnbreakArmor, "HELPFUL|PLAYER"), 0))
    local hasPoFBuff = pofRemain>0
    local KillingMachineDur = math.max(0, Util.Remain(CS:GetBuff("player", ID.KillingMachine, "HELPFUL|PLAYER"), 10) - GCD)
    local RunePowerMax = UnitPowerMax("player", 6) or 130

    -- 符文状态表（GetRuneState：每槽 CD/类型/就绪+就绪宽限；计数由表派生）
    local r = FN.GetRuneState()
    local BRune, FRune, URune, DRune = r.blood, r.frost, r.unholy, r.death
    -- 下一次允许按键的时刻才是传染要用的符文快照。保留其它技能的实时计数。
    local nextBlood=FN.NextBlood(r,GCD)
    local readyInTime=math.max(PestilenceCD,nextBlood)
    local pestReady = inMeleeRange and readyInTime<=CastWindow and readyInTime<minDisease
    local pestCanRefresh=hasDiseaseGlyph and PestilenceCD<999 and diseaseWorth and minDisease>0 and not pack.unsafe
    local pestCanSpread=pestMode=="auto" and PestilenceCD<999 and spreadWave and minDisease>0 and not pack.unsafe
    local pestUseful=pestCanRefresh or pestCanSpread
    local PestilenceThreshold=CHUANRAN_MANUAL
    if PestilenceThreshold<=0 then
        PestilenceThreshold = policy.PestThreshold(build, learned.diseaseSeconds)
    end

    -- 血符文槽1/2冷却：血打5条件/传染分支/分流条件用，判断血符文转死符文的时间窗
    local Rune1CD = math.max(0, r.cd[1] - GCD)
    local Rune2CD = math.max(0, r.cd[2] - GCD)

    -- ============ 普通推荐前置 ============
    -- 原始CD（仅GCD窗内归零；真实长CD不再减GCD，防8/28秒阈值随GCD翻转）
    local function readyIn(id)
        local raw = CS:GetSpellCD(id) or 0
        if raw <= GCD + 0.05 then return 0 end
        return raw
    end
    local pofReady = (pofCDReal <= 0.05) and 0 or pofCDReal   -- 铜墙真实CD（CLEU口径）
    local dftdReady = readyIn(ID.FrostWyrm)
    local hbCDRaw = readyIn(ID.HowlingBlast)
    local remain = ttdNow or 9999
    -- DFTD 墙内攒能桥门：墙内+本墙未放+DFTD就绪+符能<40（autoDFTD 关时不攒能，符能照常泄放）
    -- 起手、铜墙和收尾共用资格。每面铜墙只打一次，上一面已结束不妨碍最后一次。
    local dragonEligible = autoDFTD and burstOK and inMeleeRange and not (hasPoFBuff and dftdCastThisWall)
    -- 以本次公共冷却结束为准。龙喷能赶上这轮铜墙才提前五秒留能。
    local wallLeft = pofRemain-GCD
    -- 小怪波尚未聚齐时只短等铜墙前六秒，绝不因为首领名单整场禁用龙喷。
    if dragonMinimum[enc] and aoMode=="smart" and smartAOE and hasPoFBuff and wallLeft>14
        and pack.count<dragonMinimum[enc] and not finish and remain>12 then sceneHoldDFTD=true end
    local pending=dragonEligible and not sceneHoldDFTD and hasPoFBuff
        and FrostWyrmCD<=5 and FrostWyrmCD<wallLeft
    local dftdNeedsRecovery=pending and RunicPower<40 and (FrostWyrmCD<=CastWindow or wallLeft<=10)
    local reserve=pending or (dragonEligible and not sceneHoldDFTD and dftdReady<=2
        and ((autoUnbreakArmor and pofReady<=3) or finish))
    local permission=not reserve or RunicPower>=fsCost+40
    local waveSig=pack.sig
    if pestPending and pestAttemptSig ~= waveSig then
        pestPending, pestAttemptSig = false, nil
    end
    local pestAge = now - lastPestilenceCast
    if pestPending and pestAttemptSig == waveSig and pestAge <= 2.5
    and AOECount >= 2 and FN.SecondaryDiseasesEstablished() then
        pestConfirmedSig = waveSig
        pestPending, pestAttemptSig = false, nil
    elseif pestPending and pestAge >= 2.5 then
        pestPending, pestAttemptSig = false, nil
    end
    -- 铜墙就绪后给符文留出对齐时间。P7 最多等 1.5 秒，其余沿用 10 秒。
    if pofReady <= 0 and not hasPoFBuff then
        if pofReadySince == 0 then pofReadySince = now end
    else
        pofReadySince = 0
    end

    -- ============================================================
    -- 战斗外/空闲状态（强制红脸 → 魔印 → 号角 → 冰触）
    -- ============================================================
    if not UnitAffectingCombat("player") then
        -- 魔印舞起手：脱战时切恶意魔印（不占GCD，先于号角推荐）
        if SigilDanceEnabled() then
            local sdStart, sdEnd = GetSigilDanceIDs()
            if GetInventoryItemID("player", SIGIL_SLOT) == sdEnd and SigilSlotCDReady() then
                if not sigilMacrosReady and GetItemInfo(sdStart) and GetItemInfo(sdEnd)
                    and not InCombatLockdown() then
                    RebuildSigilDanceMacros()
                    local button = LiuyueChrono.RotationButton
                    if button and button.ReinjectActions and button.ReinjectActions() == false then
                        sigilMacrosReady = false
                    end
                end
                if sigilMacrosReady then
                    return SIGIL_SWAP_START_ID
                end
            end
        end
        -- 亡者大军预铺（PrecombatRecommendation）：大军未手动使用→切绿脸后持续平砍等待
        -- （不提示大军本体，玩家自行引导）；放完自动回落红脸
        if not inBossFight then
            -- 与1.9一致：普通小怪不进入Boss准备序列，直接提示冰触
            if FrostFeverDur <= 0 and IcyTouchCD <= CastWindow then return ID.IcyTouch end
            return ID.StartAttack
        end
        if autoArmy and autoBurst and ArmyCD <= CastWindow then
            if GetShapeshiftForm and GetShapeshiftForm() ~= 3 and cd(ID.UnholyPres) <= CastWindow then
                return ID.UnholyPres
            end
            return ID.StartAttack
        end
        -- 大军已由玩家手动使用：红脸 → 号角(符能<20) → 冰触
        if GetShapeshiftForm and GetShapeshiftForm() ~= 1 and cd(ID.BloodPres) <= CastWindow then
            return ID.BloodPres
        end
        if WinterHornCD <= CastWindow and RunicPower < 20 then return ID.WinterHorn end
        if FrostFeverDur <= 0 and IcyTouchCD <= CastWindow then return ID.IcyTouch end
        return ID.StartAttack
    end

    -- 无效目标
    if not UnitExists("target") or UnitIsDeadOrGhost("target") or not UnitCanAttack("player", "target") then
        return ID.StartAttack
    end

    local curGUID = UnitGUID("target")
    if curGUID ~= lastTargetGUID then
        lastTargetGUID = curGUID
        talents.tapAttempt,talents.erwAt=nil,nil
        -- 换目标停止旧目标序列，重新查看当前目标的双病。
        pestPending, pestAttemptSig = false, nil
        primaryPestPending, primaryPestMiss = false, false
        primaryPestAt, primaryPestGUID = 0, nil
        twinRimeFSRequested, twinRimePending = false, false
        combatArmyPending = 0
        if openerActive then EndOpener() end
        if midSeq then StopMidSeq() end
        -- 切回本体不重新武装整套起手。首次接触本体仍允许开场。
        pestConfirmedSig=nil
    end

    -- 打断（与盗贼同源 APL:ShouldKick）：Boss战仅白名单法术，非Boss战全打，
    -- 维扎克斯灼热烈焰按打断号轮流；取名走 UnitCastingInfo/UnitChannelInfo
    -- 起手抢占超时补偿（09-03 StrictSequencePause）：打断/护罩/冰封都在起手块之前 return，
    -- 抢占期间冻结 openerStepTime，防 OPENER_STEP_TIMEOUT(2秒) 被空耗误触发而跳掉铜墙/DFTD 等起手步
    if autoInterrupt and CS:GetSpellCD(ID.MindFreeze) <= 0 then
        -- 离目标打断优先：目标不是读条 boss 时，[@boss1..5]/[@focus] 直接打断白名单可打断法术（不换当前目标）
        local otSeat = APL:GetOffTargetKickSeat(inBossFight)
        if otSeat then
            if openerActive then openerStepTime = now end
            return otSeat
        end
        local casting, _, _, _, _, _, _, notInterruptible = UnitCastingInfo("target")
        if not casting then
            casting, _, _, _, _, _, notInterruptible = UnitChannelInfo("target")
        end
        if casting and (not notInterruptible) and APL:ShouldKick(casting, inBossFight) then
            if openerActive then openerStepTime = now end
            return ID.MindFreeze
        end
    end

    -- 反魔法护罩自动开盾：吸收特定周期性魔法伤害（机会窗 2.5 秒，useAMS 开关）
    if useAMS and FN.ShouldUseAMS(AMSCD) then
        if openerActive then openerStepTime = now end
        return ID.AMS
    end
    -- 冰封之韧保命：血量 <50% 且减伤就绪自动开（DK 核心技能恒可学，无需 Known 门）
    if Util.HPPercent("player") < 0.5 and IceBoundCD <= 0 then
        if openerActive then openerStepTime = now end
        return ID.IceBound
    end

    -- 打断与生存之后才处理输出。换目标、关爆发及首领收尾都可立即退出旧序列。
    local spent = BRune+FRune+URune+DRune==0
    local readyWall=autoUnbreakArmor and pofReady<=CastWindow and not hasPoFBuff
        and (FRune+DRune>0 or BloodTapCD<=CastWindow)
    local obNow=FN.CanObliterateAny(r,ObliterateCD<=CastWindow)
    local steps = dense and policy.packOpener or policy.opener
    if openerActive and (not burstOK or not enableBossOpener or not isCurrentTargetBoss or finish
        or openerTable~=steps) then EndOpener() end
    if midSeq and (not burstOK or finish or pack.unsafe) then StopMidSeq() end
    s.opener = steps
    s.erwAt = learned.erwAt
    s.dragonReady = dragonEligible and FrostWyrmCD<=CastWindow and RunicPower>=40
    s.wallLeft, s.protectDragon = wallLeft, pending and wallLeft<=5
    s.now, s.enc, s.p7, s.pack, s.waveSig = now, enc, p7, pack, waveSig
    s.useAOE, s.dense, s.AOECount, s.isTwin = useAOE, dense, AOECount, isTwin
    s.inBossFight, s.isCurrentTargetBoss, s.inMeleeRange, s.burstOK = inBossFight, isCurrentTargetBoss, inMeleeRange, burstOK
    s.sceneHoldDFTD, s.sceneHoldKM, s.sceneHoldHB = sceneHoldDFTD, sceneHoldKM, sceneHoldHB
    -- 先按铜墙保留符能，再短等人马或星界光芒。最后五秒完全归还铜墙的龙喷优先级。
    local raid=LiuyueChrono.RaidMechanics
    if raid and s.dragonReady and hasPoFBuff and wallLeft>5 and not finish and not pack.unsafe
        and s.AOECount<2 and raid.PairHold(8,9,10) then s.sceneHoldDFTD=true end
    s.finish, s.estimate, s.aux, s.remain = finish, estimate, aux, remain
    s.GCD, s.CastWindow = GCD, CastWindow
    s.RunicPower, s.RunePowerMax, s.fsCost, s.dumpRP, s.permission = RunicPower, RunePowerMax, fsCost, BINGDA, permission
    s.r, s.BRune, s.FRune, s.URune, s.DRune = r, BRune, FRune, URune, DRune
    s.Rune1CD, s.Rune2CD, s.spent, s.obNow = Rune1CD, Rune2CD, spent, obNow
    s.FrostFeverDur, s.BloodPlagueDur, s.minDisease, s.diseaseWorth = FrostFeverDur, BloodPlagueDur, minDisease, diseaseWorth
    s.pestCanRefresh, s.pestCanSpread, s.pestReady, s.pestIntervalOK = pestCanRefresh, pestCanSpread, pestReady, pestIntervalOK
    s.pestUseful, s.pestThreshold, s.PestilenceCD = pestUseful, PestilenceThreshold, PestilenceCD
    s.nextBlood,s.pestMode,s.manualPest=nextBlood,pestMode,CHUANRAN_MANUAL>0
    s.isBlood=policy==Core.Blood
    s.readyWall, s.hasPoFBuff, s.pofReady, s.pofRemain = readyWall, hasPoFBuff, pofReady, pofRemain
    s.dragonEligible, s.dftdNeedsRecovery, s.KillingMachineDur = dragonEligible, dftdNeedsRecovery, KillingMachineDur
    s.enableBossOpener, s.autoUnbreakArmor, s.autoDFTD, s.autoEmpowerRune = enableBossOpener, autoUnbreakArmor, autoDFTD, autoEmpowerRune
    s.autoArmy, s.autoDnD, s.enableDeathStrikeHeal, s.deathStrikeThreshold = autoArmy, autoDnD, enableDeathStrikeHeal, deathStrikeThreshold
    s.useBombs=useBombs and burstOK and isCurrentTargetBoss and inMeleeRange and not pack.unsafe
        and not s.protectDragon and (finish or minDisease>PestilenceThreshold)
    s.IcyTouchCD, s.PlagueStrikeCD, s.BloodStrikeCD = IcyTouchCD, PlagueStrikeCD, BloodStrikeCD
    s.UnbreakArmorCD, s.BloodTapCD, s.EmpowerRuneCD = UnbreakArmorCD, BloodTapCD, EmpowerRuneCD
    s.FrostWyrmCD, s.FrostStrikeCD, s.ObliterateCD = FrostWyrmCD, FrostStrikeCD, ObliterateCD
    s.HowlingBlastCD, s.hbCDRaw, s.BloodBoilCD = HowlingBlastCD, hbCDRaw, BloodBoilCD
    s.DeathDecayCD, s.DeathStrikeCD, s.WinterHornCD = DeathDecayCD, DeathStrikeCD, WinterHornCD
    s.ArmyCD, s.RaiseDeadCD = ArmyCD, RaiseDeadCD
    FN.ProtectRunes(s)
    if s.holdPair then
        -- 旧副本的严格序列有直接返回湮没的步骤，不能绕过预留。
        if midSeq and (midSeq[midSeqStep]==ID.Obliterate or midSeq[midSeqStep]==WAIT_OB) then StopMidSeq() end
        s.useBombs=false
    end
end

-- 下列函数只处理一个决策环节。返回 nil 时由血冰或邪冰继续选择下一项。
function Core.FinishWall(s)
    if s.finish and s.burstOK and s.inMeleeRange and s.readyWall then
        return s.BloodTapCD<=s.CastWindow and ID.PoFBurst or ID.UnbreakArmor
    end
end

function Core.RescueDisease(s)
    -- 避免在主目标疾病即将中断、或刚好有资源可以接龙时，用装备挤掉技能。
    local urgent=s.isBlood and not s.manualPest and 3.2 or 2.5
    if s.inMeleeRange and s.pestCanRefresh and s.minDisease<=urgent and s.pestReady and (s.pestIntervalOK or primaryPestMiss)
        and not primaryPestPending and not s.finish then return ID.Pestilence end
    -- 先安排最早到期的疾病。符文系统有时把等符文的时间直接报成传染冷却。
    if not s.finish and s.inMeleeRange and not primaryPestPending and s.minDisease>0 and s.diseaseWorth then
        local nextBlood=s.nextBlood
        local refresh=s.pestCanRefresh and s.PestilenceCD<999 and (s.pestIntervalOK or primaryPestMiss)
        if refresh and s.pestReady and (primaryPestMiss or s.minDisease<=math.max(2.5,s.pestThreshold)
            and LastBloodTapTime>0 and s.now-LastBloodTapTime<2) then
            return ID.Pestilence
        end
        -- 下一枚血符文马上转好，但再打一发填充会占掉最后一次续病机会。
        local waitFor=math.max(nextBlood,s.PestilenceCD)
        if refresh and (s.minDisease<1.5+s.CastWindow or (s.minDisease<=urgent and waitFor<0.5))
            and waitFor+s.CastWindow<s.minDisease then
            if s.pestReady then return ID.Pestilence end
            if not (s.spent and s.burstOK and s.autoEmpowerRune and s.EmpowerRuneCD<=s.CastWindow and s.hasPoFBuff) then
                return ID.StartAttack
            end
        end
        if refresh and s.BRune+s.DRune==0 and nextBlood+s.CastWindow>=s.minDisease
            and s.minDisease<=math.max(2.5,s.pestThreshold) and s.BloodTapCD<=s.CastWindow
            and s.PestilenceCD<=nextBlood+s.CastWindow then
            local tap=FN.Tap(s.now)
            if tap then return tap end
        end
        -- 无雕文、禁止传染或分流来不及，保留冰邪符文给短病。
        if s.minDisease<=4.5 and (not s.pestCanRefresh or s.PestilenceCD>=999
            or (not s.pestReady and math.max(nextBlood,s.PestilenceCD)+s.CastWindow>=s.minDisease and not (s.spent and s.burstOK
                and s.autoEmpowerRune and s.EmpowerRuneCD<=s.CastWindow and s.hasPoFBuff))) then
            -- 当前这枚是最后一枚可用符文，另一枚回转赶不上时，最多额外提前一个公共冷却。
            local needIce=s.FrostFeverDur<=3 or (s.FrostFeverDur<=4.5 and s.saveIce)
            local needPlague=s.BloodPlagueDur<=3 or (s.BloodPlagueDur<=4.5 and s.savePlague)
            local ice=needIce and s.IcyTouchCD<=s.CastWindow and s.FRune+s.DRune>0
            local plague=needPlague and s.PlagueStrikeCD<=s.CastWindow and s.URune+s.DRune>0
            if ice and (not plague or s.FrostFeverDur<=s.BloodPlagueDur) then return ID.IcyTouch end
            if plague then return ID.PlagueStrike end
        end
    end
end

-- 打断和保命已由 Prepare 处理。最后三秒排在续病、装备、起手序列之前。
function Core.LastDragon(s)
    if not s.hasPoFBuff or s.sceneHoldDFTD or not s.dragonEligible then return end
    if s.dragonReady and (s.finish or s.wallLeft<=3) then return ID.FrostWyrm end
    -- 龙喷即将转好，再占一个公共冷却就会错过本轮。保留最后一次出手机会。
    if s.protectDragon and s.wallLeft<=1.5 and s.RunicPower>=40 then return ID.StartAttack end
end

function Core.Potion(s)
    if s.burstOK and s.inMeleeRange and s.isCurrentTargetBoss and cfg("usePotions")~=false then
        local pm=LiuyueChrono.PotionManager
        if pm and pm.CheckCombatPotion then
            local seat=pm:CheckCombatPotion({
                frostDK=true,potionType=LiuyueChrono:GetConfig("combatPotion"),inBossFight=s.inBossFight,
                combatTime=s.now-(combatStartTime or s.now),ShadowDanceDur=s.pofRemain,finish=s.finish,
                HpPct=APL:GetHPPercent("target") or 100,
            })
            if seat then return seat end
        end
    end
end

function Core.CheckDragonProc(s)
    if s.dragonReady and s.hasPoFBuff and not s.sceneHoldDFTD and not s.finish and not openerActive
        and s.AOECount==1 and not s.pack.unsafe and s.minDisease>4 and (s.obNow or (s.permission and s.FrostStrikeCD<=s.CastWindow))
        and FN.WaitForProc(s) then
        s.sceneHoldDFTD=true
    end
end

-- 只按实际生效的铜墙给出手套。分流或增效成功、铜墙 CD 转好均不能代替光环。
function Core.Gloves(s)
    if not s.burstOK or not s.inMeleeRange or not s.isCurrentTargetBoss then return end
    if not s.hasPoFBuff then
        local remaining = s.estimate and s.estimate>0 and s.estimate or 15
        if not s.finish or s.pofReady<=remaining then return end
    end
    local at = s.hasPoFBuff and wallGloveAt or finishGloveAt
    if at then
        -- 每次只提示半秒。错过首按时两秒后补一次，不能挤掉已就绪的龙喷。
        local age = s.now-at
        if age>=0.5 and (age<2 or age>=2.5 or s.dragonReady) then return end
    end
    if not LiuyueChrono:IsGlovesEnabled() or not FN.InventoryActionReady(10) then return end
    local plan=LiuyueChrono.CDPlan
    if cfg("glovesNoBloodlust") and plan and plan:InBloodlust() then return end
    if not at then
        if s.hasPoFBuff then wallGloveAt=s.now else finishGloveAt=s.now end
    end
    return ID.Gloves
end

function Core.Equipment(s)
    if s.burstOK and s.inMeleeRange and s.aux and s.aux.CheckEquipment then
        local item=s.aux:CheckEquipment("frost_dk",s.hasPoFBuff,s.finish,s.estimate)
        if item then return item end
    end
end

function Core.Burst(s)
    -- 双病已在流派内抢救。墙内六秒后不再为装备延误冰龙，后半程缺能先产能。
    if s.hasPoFBuff and s.wallLeft<=14 and s.dragonReady and not s.sceneHoldDFTD then return ID.FrostWyrm end
    if s.dftdNeedsRecovery and s.wallLeft<=10 then
        -- 补病本身也能产能。尚有余裕时先补缺失的病，不能补时继续找湮没或号角。
        if s.wallLeft>3 and s.minDisease<=0 then
            local disease=Core.MissingDisease(s)
            if disease==ID.IcyTouch or disease==ID.PlagueStrike then return disease end
        end
        local generator=Core.Dragon(s)
        if generator then return generator end
    end
    if not s.protectDragon then
        local action=Core.Gloves(s) or Core.Potion(s)
        if action then return action end
        if s.useBombs and s.burstOK and s.isCurrentTargetBoss and s.inMeleeRange and not s.pack.unsafe
            and s.aux and s.aux.CheckBombs then
            action=s.aux:CheckBombs()
            if action then return action end
        end
    end
    Core.CheckDragonProc(s)
    return (not s.protectDragon and Core.Equipment(s)) or Core.WallDragon(s) or Core.Opener(s)
end

function Core.WallDragon(s)
    -- 仅莫罗斯开场的宾客合流保留短等。莫加尔分拉、导魔者分散时不为第三目标扣冰龙。
    if s.enc==653 and s.useAOE and s.AOECount==2 and s.hasPoFBuff
        and LastUnbreakArmorTime>0 and s.now-LastUnbreakArmorTime<2
        and s.now-(combatStartTime or s.now)<14 and not s.finish then s.sceneHoldDFTD=true end
    if s.dragonReady and s.hasPoFBuff and not s.sceneHoldDFTD
        and (not openerActive or openerTable[openerStep] and openerTable[openerStep].id==ID.FrostWyrm) then
        return ID.FrostWyrm
    end
end

function Core.Opener(s)
    if s.enableBossOpener and s.burstOK and s.autoUnbreakArmor and s.inMeleeRange and s.isCurrentTargetBoss
        and s.IcyTouchCD<999 and s.PlagueStrikeCD<999
        and not openerActive and not openerTriggered and s.inBossFight and not s.finish and s.readyWall
        and s.now-(combatStartTime or s.now)<=15 then
        EnterOpener(s.opener)
    end
    if openerActive then
        local openerID=RunOpener({
            now=s.now, sigilReady=sigilDanceObliterateDone, FrostFeverDur=s.FrostFeverDur, BloodPlagueDur=s.BloodPlagueDur,
            BRune=s.BRune, FRune=s.FRune, URune=s.URune, DRune=s.DRune, RunicPower=s.RunicPower,
            IcyTouchCD=s.IcyTouchCD, PlagueStrikeCD=s.PlagueStrikeCD, bloodReady=s.BloodStrikeCD<=s.CastWindow,
            UnbreakArmorCD=s.UnbreakArmorCD, FrostWyrmCD=s.FrostWyrmCD, autoWall=s.autoUnbreakArmor,
            BloodTapCD=s.BloodTapCD, EmpowerRuneCD=s.EmpowerRuneCD, ob=s.obNow,
            blast=FN.CanHowlingBlast(s.r,s.HowlingBlastCD<=s.CastWindow),
            CastWindow=s.CastWindow, hasPoFBuff=s.hasPoFBuff, spent=s.spent, powerMax=s.RunePowerMax,
            pestUseful=(s.dense and s.pestCanSpread) or (not s.dense and s.pestCanRefresh),
            pestReady=s.pestReady and s.pestIntervalOK and not primaryPestPending,
            sceneHoldDFTD=s.sceneHoldDFTD, autoDFTD=s.dragonEligible, autoEmpowerRune=s.autoEmpowerRune,
        })
        if openerID then return openerID end
    end
end

-- 旧副本开墙小序列。只有已进入序列才需要构造参数。
function Core.StepSequence(s)
    local eMid = {
        now = s.now, FF = s.FrostFeverDur, BP = s.BloodPlagueDur, RP = s.RunicPower, r = s.r, fsCost=s.fsCost,
        obReady = s.ObliterateCD <= s.CastWindow, btOnCD = s.BloodTapCD > s.CastWindow,
        pofOnCD = s.UnbreakArmorCD > s.CastWindow, pofSeat = ID.UnbreakArmor,
        burstEligible = s.burstOK, autoUnbreakArmor = s.autoUnbreakArmor, itReady = s.IcyTouchCD <= s.CastWindow,
        psReady = s.PlagueStrikeCD <= s.CastWindow, hoWReady = s.WinterHornCD <= s.CastWindow,
        pestUseful = s.pestUseful, pestReady = s.pestReady and (s.pestIntervalOK or primaryPestMiss),
    }
    return FN.RunMidSeq(eMid)
end

function Core.Resume(s)
    if midSeq then
        local action = Core.StepSequence(s)
        if action then return action end
    end
    -- 普通循环也必须清算传染的命中确认，避免待确认状态卡住循环。
    FN.UpdatePrimaryPestResult(s.now)
end

function Core.InSequence() return midSeq ~= nil end
function Core.PestMissed() return primaryPestMiss end
function Core.PestPending() return primaryPestPending end
Core.Tap = FN.Tap
Core.RimeFor = FN.RimeFor

function Core.Finish(s)
    -- 收尾不把副目标或训练假人当成首领。各爆发开关始终优先。
    if s.finish and s.burstOK and s.inMeleeRange then
        if s.dragonReady and not s.sceneHoldDFTD then return ID.FrostWyrm end
        if s.autoEmpowerRune and s.EmpowerRuneCD<=s.CastWindow and s.spent then return ID.EmpowerRune end
    end
    if s.remain <= 10 and FN.CanObliterateAny(s.r, s.ObliterateCD <= s.CastWindow) then return ID.Obliterate end
    if s.remain <= 5 and s.RunicPower >= s.fsCost and s.permission and s.FrostStrikeCD <= s.CastWindow then return ID.FrostStrike end
    if s.remain <= 5 and FN.CanHowlingBlast(s.r, s.HowlingBlastCD <= s.CastWindow) then return ID.HowlingBlast end
    if s.remain <= 3 and FN.CanBloodStrike(s.r, s.BloodStrikeCD <= s.CastWindow) then return ID.BloodStrike end
end

function Core.MissingDisease(s)
    -- 补病（掉了才补，快断由下方传染刷新层接管；符文门控为本插件防卡死附加）
    if s.FrostFeverDur <= 0 and s.IcyTouchCD<999 then
        if s.IcyTouchCD <= s.CastWindow and s.FRune+s.DRune>0 then return ID.IcyTouch end
        return ID.StartAttack
    end
    if s.BloodPlagueDur <= 0 and s.PlagueStrikeCD<999 then
        if s.PlagueStrikeCD <= s.CastWindow and s.URune+s.DRune>0 then return ID.PlagueStrike end
        return ID.StartAttack
    end
    -- primaryPest 短窗：窗内等结果不平砍乱插；MISS → 重推传染（号角桥）
    if primaryPestPending then return ID.StartAttack end
    if primaryPestMiss and s.pestUseful and s.pestReady then return ID.Pestilence end
end

function Core.Utility(s)
    -- 魔印舞（战中）：恶意魔印在场 + 第一个湮没已出手 → 切回警觉魔印；
    -- 兜底：进战超15秒仍未打湮没也强切回，防恶意魔印常驻；
    -- 装备CD就绪 + GCD快转完才推荐（防吞技能）。
    -- 关键：推荐时不闩锁——按按钮才真正换装，推一次就锁的话没按到就永远不再推（实测卡不回警觉的根因）；
    -- 持续推荐直到检测到装备已切成警觉（用户按过了/手动换了）才闩锁收工。
    if not sigilDanceSwapped and SigilDanceEnabled() then
        local sdStart, sdEnd = GetSigilDanceIDs()
        local equipped = GetInventoryItemID("player", SIGIL_SLOT)
        if equipped == sdEnd then
            sigilDanceSwapped = true
        elseif equipped == sdStart
        and (sigilDanceObliterateDone or (s.now - sigilDanceCombatStart) > 15)
        and SigilSlotCDReady() and s.GCD <= 0.3 then
            if sigilMacrosReady then return SIGIL_SWAP_BACK_ID end
            -- 缓存在战斗中才补齐时，本场跳过，脱战再同步换装宏。
        end
    end

    -- 低血量时灵界打击自疗（需疾病在身且冰/邪符文可用，死符文两边通用）
    if s.enableDeathStrikeHeal and Util.HPPercent("player") < s.deathStrikeThreshold
    and s.minDisease > 0 and s.DeathStrikeCD <= s.CastWindow
    and ((s.FRune >= 1 and s.URune >= 1) or (s.FRune >= 1 and s.DRune >= 1)
        or (s.URune >= 1 and s.DRune >= 1) or s.DRune >= 2) then
        return ID.DeathStrike
    end

    -- ============================================================
    -- 战中自动大军链：安全窗口内 绿脸→大军→红脸；autoArmy 关时清链。
    -- 触发窗：大军就绪+爆发可用+目标存活>15+双病≥10+铜墙外+铜墙真实CD>12+无杀戮+无白霜。
    -- ============================================================
    if s.autoArmy and s.burstOK and not s.finish then
        if combatArmyPending == 0 and s.ArmyCD <= s.CastWindow and s.burstOK and s.remain > 15
        and s.minDisease >= 10 and not s.hasPoFBuff and s.pofReady > 12
        and s.KillingMachineDur <= 0 and not FN.RimeFor(s.r) then
            combatArmyPending = 1
        end
        if combatArmyPending == 1 then
            if GetShapeshiftForm and GetShapeshiftForm() ~= 3 then
                if Util.CD(ID.UnholyPres, s.GCD) <= s.CastWindow then return ID.UnholyPres end
            else
                combatArmyPending = 2
            end
        end
        if combatArmyPending == 2 then
            if s.ArmyCD <= s.CastWindow then return ID.Army end
            combatArmyPending = 3
        end
        if combatArmyPending == 3 then
            if GetShapeshiftForm and GetShapeshiftForm() ~= 1 then
                if Util.CD(ID.BloodPres, s.GCD) <= s.CastWindow then return ID.BloodPres end
            else
                combatArmyPending = 0
            end
        end
    else
        combatArmyPending = 0
    end

    -- 红脸维护：Boss/英雄假人非大军链期间一律血脸输出（无疾病门）
    if s.inBossFight and not s.finish and combatArmyPending == 0 and GetShapeshiftForm
    and GetShapeshiftForm() ~= 1 and Util.CD(ID.BloodPres, s.GCD) <= s.CastWindow then
        return ID.BloodPres
    end
end

function Core.Dragon(s)
    -- 铜墙内或确认首领收尾时放冰龙，优先攒足 40 符能。
    -- 墙内差符能 → 湮没/号角产能桥（不平砍干等）
    local eDFTD = {
        burstEligible = s.dragonEligible and not s.sceneHoldDFTD, dftdCastThisWall = s.hasPoFBuff and dftdCastThisWall,
        dftdOnCD = s.FrostWyrmCD > s.CastWindow, RP = s.RunicPower, pofBuff = s.hasPoFBuff, finish=s.finish and s.inMeleeRange,
        ttd = s.remain, r = s.r, obReady = s.ObliterateCD <= s.CastWindow, hoWReady = s.WinterHornCD <= s.CastWindow,
        autoDFTD = s.autoDFTD,
    }
    if FN.CanExecuteDFTD(eDFTD) then return ID.FrostWyrm end
    if s.dftdNeedsRecovery then
        eDFTD.spread,eDFTD.pestReady=s.pestCanSpread and pestConfirmedSig~=s.waveSig,s.pestReady and s.pestIntervalOK
        eDFTD.bloodReady=s.BloodStrikeCD<=s.CastWindow and s.minDisease>5
        local generator=FN.DFTDRecoveryAction(eDFTD)
        if generator then return generator end
    end
end

function Core.Empower(s)
    -- 增效前尽量花掉符文，避免让增效在首轮错过后整场等两枚死符文。
    if s.autoEmpowerRune and s.burstOK and s.inMeleeRange and s.EmpowerRuneCD<=s.CastWindow
        and s.spent and s.RunicPower<=s.RunePowerMax-25 and (s.hasPoFBuff or not s.autoUnbreakArmor
        or (s.pofReady>15 and (combatStartTime and s.now-combatStartTime>18))) then
        return ID.EmpowerRune
    end
end

function Core.Refresh(s)
    -- 疾病雕文续病：以双病中先到期的一条为准，留足刷新时间
    if s.pestCanRefresh and s.minDisease<=s.pestThreshold and s.pestReady and s.pestIntervalOK then
        return ID.Pestilence
    end
end

function Core.Spread(s)
    -- 波次首铺传染：有价值新波只做一次首铺（签名校验）；双子不走该分支
    if s.pestCanSpread and not s.isTwin and pestConfirmedSig ~= s.waveSig
        and not pestPending and s.pestIntervalOK and s.remain>5 and s.pestReady
        and not FN.SecondaryDiseasesEstablished() then
        return ID.Pestilence
    end
end

function Core.StartPestWall(s)
    -- PE_POF 隐藏严格序列：铜墙将好(≤1.5)+1/2槽死符文就绪对齐 → 传染接铜墙开墙
    if not s.p7 and s.pestUseful and s.autoUnbreakArmor and s.burstOK and not midSeq and s.pofReady <= 1.5
    and s.r.kind[1] == 4 and s.r.kind[2] == 4
    and s.r.active[1] and (s.r.cd[2] or 0) <= 1.5
    and not s.r.active[5] and not s.r.active[6] then
        FN.StartMidSeq("PE_POF", { ID.Pestilence, ID.UnbreakArmor })
        return true
    end
end

function Core.WallItems(s)
    if s.burstOK and s.hasPoFBuff and not s.protectDragon then
        if cachedRacial and (not racialAt or s.now-racialAt<2.5)
            and LiuyueChrono:GetConfig("auxRacial")~=false and Util.CD(cachedRacial.id,s.GCD)<=s.CastWindow then
            racialAt=racialAt or s.now
            return ID.RacialBurst
        end
    end
end

function Core.PoolForWall(s)
    -- 墙即将转好且分流不可用时，留最后一枚冰符文给铜墙。优先只消耗符能。
    if s.burstOK and s.autoUnbreakArmor and s.inMeleeRange and not s.hasPoFBuff and not s.finish
        and not s.dense and s.pofReady<=1.5 and s.BloodTapCD>1.5 and s.FRune==1 and s.DRune==0
        and math.max(s.r.cd[3],s.r.cd[4])>s.GCD+1.5 and s.minDisease>s.pestThreshold+1.5 then
        if s.pofReady<=s.CastWindow then return ID.UnbreakArmor end
        if s.permission and s.RunicPower>=s.fsCost and s.FrostStrikeCD<=s.CastWindow and not s.sceneHoldKM then return ID.FrostStrike end
        if s.BRune>=2 and s.BloodStrikeCD<=s.CastWindow then return ID.BloodStrike end
        if s.WinterHornCD<=s.CastWindow and s.RunicPower<=s.RunePowerMax-10 then return ID.WinterHorn end
    end
end

function Core.StartWallCombo(s)
    -- OB_BT_PE 隐藏严格序列：铜墙内+1/2槽死符文就绪+分流就绪 → 湮没→分流→传染
    if not s.p7 and not s.holdPair and s.pestCanRefresh and s.burstOK and not midSeq and s.hasPoFBuff
        and s.r.kind[1]==4 and s.r.kind[2]==4
        and s.r.active[1] and s.r.active[2] and s.BloodTapCD<=s.CastWindow then
        FN.StartMidSeq("OB_BT_PE", { ID.Obliterate, ID.BloodTap, ID.Pestilence })
        return true
    end

    -- PE_BT_WAIT_OB 隐藏严格序列：铜墙剩≥10+冰病(0,6]+传染/分流就绪 →
    -- 传染→分流→等湮没符文(等待期不插填充)→湮没
    if not s.p7 and s.burstOK and not midSeq and s.hasPoFBuff and s.pofRemain >= 10
    and s.pestCanRefresh and s.minDisease <= s.pestThreshold
    and s.pestReady and s.pestIntervalOK and s.BloodTapCD <= s.CastWindow then
        FN.StartMidSeq("PE_BT_WAIT_OB", { ID.Pestilence, ID.BloodTap, WAIT_OB, ID.Obliterate })
        return true
    end
end

function Core.Wall(s)
    -- P7 短等对齐，旧副本继续保留原有的符文序列和兜底。
    if s.autoUnbreakArmor and s.burstOK and s.inMeleeRange and s.pofReady<=0 and not s.hasPoFBuff
        and pofReadySince>0 and s.now-pofReadySince>(s.p7 and 1.5 or 10) and s.minDisease>s.pestThreshold
        and (s.FRune+s.DRune>0 or s.BloodTapCD<=s.CastWindow) then
        return (s.BloodTapCD<=s.CastWindow and s.FRune+s.DRune==0) and ID.PoFBurst or ID.UnbreakArmor
    end
end

function Core.Cleave(s)
    -- 双子瓦格里(641) twinRime 白霜协同：铜墙内杀戮+白霜+双病≥3+符能≥32+泄放门放行 →
    -- 先冰打吃掉杀戮机器(暴击)，冰打真实成功且白霜仍在 → 强制凛风冲击吃掉白霜(免费暴击)，一个铜墙窗口双暴击倾泻
    if s.isTwin then
        if twinRimePending and FN.RimeFor(s.r) and s.HowlingBlastCD <= s.CastWindow then
            return ID.HowlingBlast
        end
        if s.hasPoFBuff and s.KillingMachineDur > 0 and FN.RimeFor(s.r)
        and s.FrostFeverDur >= 3 and s.BloodPlagueDur >= 3
        and s.RunicPower >= s.fsCost and s.permission and s.FrostStrikeCD <= s.CastWindow then
            twinRimeFSRequested = true
            return ID.FrostStrike
        end
    end

    -- 普通双目标：保留杀戮给凛风，不用单目标的铜墙内先冰打分支
    if s.useAOE and s.AOECount == 2 and not s.isTwin and s.KillingMachineDur > 0 and FN.RimeFor(s.r)
    and s.FrostFeverDur >= 3 and s.BloodPlagueDur >= 3 and s.HowlingBlastCD <= s.CastWindow then
        return ID.HowlingBlast
    end
end

function Core.AreaProcs(s)
    -- 三目标及以上：完整等待链，保留杀戮不用冰打吞掉即将到来的杀戮凛风
    if s.useAOE and s.AOECount >= 3 and s.KillingMachineDur > 0 and FN.CanHowlingBlast(s.r, s.HowlingBlastCD <= s.CastWindow) then
        return ID.HowlingBlast
    end
    if s.useAOE and s.AOECount >= 3 and s.KillingMachineDur > 0 and s.hbCDRaw > 0 and s.hbCDRaw <= 4 then
        if FN.CanSafeDoubleDeathObliterate(s.r, s.ObliterateCD <= s.CastWindow, s.minDisease) then return ID.Obliterate end
        if FN.CanSafeWaitingBloodStrike(s.r, s.BloodStrikeCD <= s.CastWindow, s.minDisease) then return ID.BloodStrike end
        if s.pestUseful and s.pestIntervalOK and not primaryPestPending and not primaryPestMiss
        and s.pestReady and (s.BRune + s.DRune) >= 2
        and (s.pestCanRefresh and s.minDisease <= s.pestThreshold
            or s.pestCanSpread and pestConfirmedSig ~= s.waveSig and not pestPending) then return ID.Pestilence end
        -- 凛风仍在冷却时不再空推，继续检查能实际打出的技能。
    end

    -- 白霜凛风（AOE，「白霜吹风」）：有白霜优先免费吹，不浪费白霜 proc，且先于凋零
    if s.useAOE and FN.RimeFor(s.r) and s.HowlingBlastCD <= s.CastWindow then
        return ID.HowlingBlast
    end
end

function Core.AreaRunes(s)
    if s.p7 and s.dense and s.AOECount>=3 and FN.CanHowlingBlast(s.r,s.HowlingBlastCD<=s.CastWindow) then
        return ID.HowlingBlast
    end
    if s.autoDnD and s.dense and s.DeathDecayCD<=s.CastWindow and FN.CanDnD(s.r)
        and s.inMeleeRange and s.remain>6 and s.minDisease>s.pestThreshold
        and (not s.p7 or s.AOECount>=3) then return ID.DeathDecay end

    -- 三目标及以上「常规吹风」：凛风冲击命中所有目标，总伤远超单体湮没；无杀戮机器/白霜时也默认
    -- 用凛风替代湮没（3+目标凛风不要求杀戮/白霜）。多目标偏弱主因：
    -- 原逻辑3+目标无杀戮时落到下方 CanObliterateFU 打单体湮没，把AOE窗口浪费在单目标技能上。
    if s.useAOE and s.AOECount >= 3 and FN.CanHowlingBlast(s.r, s.HowlingBlastCD <= s.CastWindow) then
        return ID.HowlingBlast
    end
    if s.dense and s.AOECount>=3 and s.BRune>0 and s.BloodBoilCD<=s.CastWindow
        and s.minDisease>s.pestThreshold and not FN.CanObliterateFU(s.r,s.ObliterateCD<=s.CastWindow) then
        return ID.BloodBoil
    end
end

function Core.DumpPower(s)
    -- 冰打阈值按用户配置和符能上限取较低值。给即将可用的冰龙留出 40 点。
    if s.RunicPower>=math.max(s.fsCost,math.min(s.dumpRP,s.RunePowerMax-15))
        and s.permission and s.FrostStrikeCD<=s.CastWindow and not s.sceneHoldKM then return ID.FrostStrike end
end

function Core.CanSpendDeath(s)
    if s.holdPair then return false end
    return not s.pestCanRefresh or s.BRune>0 or s.minDisease>=11.5
        or (s.Rune1CD>0 and s.Rune1CD+1.5<s.minDisease) or (s.Rune2CD>0 and s.Rune2CD+1.5<s.minDisease)
end

function Core.SingleProcs(s)
    -- 山猫灵体窗内优先用凛风兑现白霜和杀戮机器。
    if not s.useAOE and s.sceneHoldKM and FN.RimeFor(s.r) and s.KillingMachineDur > 0
    and s.FrostFeverDur >= 3 and s.HowlingBlastCD <= s.CastWindow then
        return ID.HowlingBlast
    end

    -- 单目标行：铜墙内先冰打不强制接凛风；铜墙外直接凛风；随后杀戮/白霜/湮没/泄能/传染/血打分层
    if not s.useAOE and s.hasPoFBuff and s.KillingMachineDur > 0 and FN.RimeFor(s.r)
    and s.FrostFeverDur >= 3 and s.BloodPlagueDur >= 3
    and s.RunicPower >= s.fsCost and s.permission and s.FrostStrikeCD <= s.CastWindow
    and not s.sceneHoldKM then
        return ID.FrostStrike
    end
    if not s.useAOE and not s.hasPoFBuff and FN.RimeFor(s.r) and s.FrostFeverDur >= 3 and s.HowlingBlastCD <= s.CastWindow
    and not s.sceneHoldHB then
        return ID.HowlingBlast
    end
    if s.KillingMachineDur > 0 and s.FrostFeverDur >= 3
    and FN.RuneGraceForKind(s.r, 2) <= 1 and FN.RuneGraceForKind(s.r, 3) <= 1
    and s.RunicPower >= s.fsCost and s.permission and s.FrostStrikeCD <= s.CastWindow
    and not s.sceneHoldKM then
        return ID.FrostStrike
    end
end

function Core.RuneFiller(s, canSpendDeath)
    if FN.CanObliterateFU(s.r, s.ObliterateCD <= s.CastWindow) then return ID.Obliterate end
    -- 普通白霜凛风（先于泄能冰打/传染/低优血打）
    if FN.RimeFor(s.r) and s.HowlingBlastCD <= s.CastWindow and not s.sceneHoldHB then return ID.HowlingBlast end
    if s.obNow and s.DRune>0 and canSpendDeath and not s.dense then return ID.Obliterate end
    if s.minDisease>s.pestThreshold and s.BRune>=1 and s.BloodStrikeCD<=s.CastWindow
        and (s.BRune>=2 or s.minDisease>10 or not s.pestCanRefresh) then return ID.BloodStrike end
end

-- 仅填补原本要平砍的单体空档。血打会优先消费红符文，所以只处理血槽转出的死亡符文。
function FN.CanBloodStrikeWithDeathRune(s, pairWait)
    if s.BRune~=0 or s.DRune==0 or s.useAOE or s.AOECount>1 or not s.inMeleeRange
        or not talents.bloodStrike or s.BloodStrikeCD>s.CastWindow or s.RunicPower>=s.RunePowerMax-10
        or not s.pestCanRefresh or primaryPestPending or primaryPestMiss
        or openerActive or midSeq or s.hasPoFBuff or s.protectDragon then return false end

    -- 双病已扣掉当前公共冷却。下次传染至少要有一个完整的施法机会，手填阈值也要遵守。
    local reserve = math.max(s.pestThreshold, 1.5+s.CastWindow)
    if s.minDisease<=reserve or (s.erwAt and s.now-s.erwAt<6)
        or (LastBloodTapTime>0 and s.now-LastBloodTapTime<1.5)
        or (CS:GetBuff("player",ID.BloodTap,"HELPFUL|PLAYER") or 0)~=0 then return false end

    local r = s.r
    for slot=1,6 do
        if r.cd[slot]>=999 then return false end
    end
    -- 两个血槽以外的符文不用来推算续病。冰或邪符文即将转好时，先等湮没。
    local nextFrost = math.min(r.cd[3],r.cd[4])-s.GCD
    if math.min(nextFrost, r.cd[5]-s.GCD, r.cd[6]-s.GCD)<=pairWait+s.CastWindow then return false end
    if s.burstOK and s.autoUnbreakArmor and s.pofReady<=math.max(6,nextFrost) then return false end

    local first = r.active[1] and r.kind[1]==4
    local second = r.active[2] and r.kind[2]==4
    if s.DRune==2 then
        -- 两枚都用于湮没会断病时，只花一枚，另一枚留给传染。
        return first and second and s.minDisease<7.5
    end
    if s.DRune~=1 or not (first or second) then return false end
    local other = first and 2 or 1
    local otherCD = first and s.Rune2CD or s.Rune1CD
    if otherCD<=0 or otherCD+reserve>=s.minDisease then return false end
    if r.kind[other]==4 then
        -- 另一枚死亡符文很快就绪，或双死湮没后仍来得及续病，保留这一对。
        return otherCD>pairWait+s.CastWindow and s.minDisease<otherCD+11.5
    end
    return r.kind[other]==1
end

function Core.Fallback(s, pairWait)
    -- 亡者复生：爆发窗内无宠/宠物已死 → 补个宝宝助兴
    if s.burstOK and not s.finish and (not UnitExists("pet") or UnitHealth("pet") == 0) and s.RaiseDeadCD <= s.CastWindow then
        return ID.RaiseDead
    end
    -- 工程炸弹（保留附加，useBombs 开关）：近战内+背包有炸弹且物品CD就绪 → 丢炸弹（先萨隆邪铁41119后通用热力42641）。
    -- 防卡死闩锁（09-04）：推荐后2秒内不重推——宏没真把炸弹丢出时防每帧顶掉后排填充冰打(实测卡红色"?"宏+符能满130根因)
    -- 场景门控：XT-002心脏出来前憋住炸弹(SceneBurstOK,与亡者复生burstOK同源)，心脏本体才放行；非场景压制期照常丢
    if s.useBombs and s.burstOK and s.isCurrentTargetBoss and s.inMeleeRange and not s.pack.unsafe
        and not s.protectDragon and not (s.aux and s.aux.CheckBombs) and (s.now - lastBombRecommendAt) > 2 then
        if (GetItemCount(41119) or 0) > 0 and (CS:GetBagItemCD(41119) or 999) <= 0 then
            lastBombRecommendAt = s.now
            return ID.Bomb
        end
        if (GetItemCount(42641) or 0) > 0 and (CS:GetBagItemCD(42641) or 999) <= 0 then
            lastBombRecommendAt = s.now
            return ID.Bomb
        end
    end
    if s.RunicPower>=s.fsCost and s.permission and s.FrostStrikeCD<=s.CastWindow then return ID.FrostStrike end
    -- 号角：所有基础符文都将好(>0.5秒)时吹号角填 GCD/攒符能
    if FN.AllBaseRunesBeyond(0.5, s.r) and s.WinterHornCD <= s.CastWindow then return ID.WinterHorn end

    if FN.CanBloodStrikeWithDeathRune(s, pairWait) then return ID.BloodStrike end
    return ID.StartAttack
end

-- 每轮只解析一次方案。手选直接传入对应流派，自动识别时使用当前天赋。
-- 混合天赋沿用血冰起手和通用的 5 秒续病阈值。
function Core.Evaluate(policy)
    Core.bombAt,Core.lastState=nil,nil
    local plan = LiuyueChrono.Registry.ResolveActivePlan()
    local build, fsCost, learned = FN.Profile(plan)
    if not policy then policy = build=="unholy" and Core.Unholy or Core.Blood end
    local s = policy.state
    local urgent=Prepare(s, policy, plan, build, fsCost, learned)
    if urgent then return urgent end
    local action=Core.LastDragon(s) or policy.Priority(s)
    Core.lastState,s.lastPlan,s.lastAction=s,plan,action
    if s.useBombs then Core.bombAt,Core.bombTarget=s.now,UnitGUID("target") end
    return action
end

-- 推荐出口的「炸弹+填充」也必须是同一轮、同一首领已放行的炸弹。
function Core.AllowBomb()
    return Core.bombAt and GetTime()-Core.bombAt<0.1 and Core.bombTarget==UnitGUID("target")
end

local function GetNextSpell()
    return Core.Evaluate()
end

-- ============================================================
-- 冰DK专精动作席位表（按专精独立组表）
-- 注意：msgr 位置编码通道下每个动作占 1 个帧位（池 2000），本表 + 公共席位远未触及容量上限
-- ============================================================
-- 爆发宏通用种族行（五种族特长补齐，用户定稿口径；非本族种族该行静默失败，无害）
-- 09-03：补血精灵奥术洪流（DK 版 +15 符能+沉默，既是种族爆发也是符能源）
local BURST_RACIAL_LINES = "/cast 狮心(种族特长)\n/cast 石像形态(种族特长)\n/cast 血性狂怒(种族特长)\n/cast 狂暴(种族特长)"

local FROST_DK_ACTIONS = {
    {51425, "macro", "/cast [nochanneling] 湮没\n/petattack [combat]"},
    {55268, "macro", "/cast [nochanneling] 冰霜打击\n/petattack [combat]"},
    {49930, "macro", "/cast [nochanneling] 鲜血打击\n/petattack [combat]"},
    {ID.BloodBoil, "macro", "/cast [nochanneling] 血液沸腾"},
    {49924, "macro", "/cast [nochanneling] 灵界打击\n/petattack [combat]"},
    {49909, "macro", "/cast [nochanneling] 冰冷触摸\n/petattack [combat]"},
    {49921, "macro", "/cast [nochanneling] 暗影打击\n/petattack [combat]"},
    {50842, "spell", "传染"},
    {51411, "spell", "凛风冲击"},
    -- 铜墙铁壁提到种族行之前（09-20）：核心 /cast 必须先于任何可能吃 GCD 的种族行，否则铜墙静默失败自我复现。
    {51271, "macro", "/cqs\n/cast 铜墙铁壁\n" .. BURST_RACIAL_LINES .. "\n/cast 黑锋冰寒"},
    -- 分流与铜墙同开。炸弹走独立席位，避免在未聚怪或需要保病时被组合宏抢放。
    {-7103, "macro", "/cast 活力分流\n/cast 铜墙铁壁\n" .. BURST_RACIAL_LINES},
    {45529, "spell", "活力分流"},
    {-7104, "macro", "/cancelaura 活力分流"},
    {-7105, "macro", "/use 通用热力工程炸药\n/use [@player] 萨隆邪铁炸弹"},
    -- 独立保留种族与手套。旧饰品席位仅供兼容，实际使用由装备模式调度。
    {ID.RacialBurst, "macro", BURST_RACIAL_LINES},
    {ID.Gloves, "macro", "/use 10"},
    {ID.Trinket13, "macro", "/use 13"},
    {ID.Trinket14, "macro", "/use 14"},
    {57623, "spell", "寒冬号角"},
    {1314847, "spell", "死从天降"},
    -- 增效宏双版本：学了黑锋冰寒附带同放（用户定稿宏；未学用纯增效宏，避免尾行静默失败报错）
    -- 符文武器增效提到种族行之前（09-20，同铜墙宏根因）：核心 /cast 先于种族行，防被 GCD 吃掉静默失败。
    {47568, "macro", HAS_BLACKBLADE
        and ("/cast 符文武器增效\n" .. BURST_RACIAL_LINES .. "\n/startattack\n/cast 黑锋冰寒")
        or  ("/cast 符文武器增效\n" .. BURST_RACIAL_LINES .. "\n/startattack")},
    {46584, "spell", "亡者复生"},
    {48266, "spell", "鲜血灵气"},
    {47528, "spell", "心灵冰冻"},
    {-755, "macro", "#showtooltip 心灵冰冻\n/cast [@boss1] 心灵冰冻"},
    -- 离目标打断扩展席位（boss2-5 + focus）：APL:GetOffTargetKickSeat 按命中令牌返回对应席位
    {-756, "macro", "#showtooltip 心灵冰冻\n/cast [@boss2] 心灵冰冻"},
    {-757, "macro", "#showtooltip 心灵冰冻\n/cast [@boss3] 心灵冰冻"},
    {-758, "macro", "#showtooltip 心灵冰冻\n/cast [@boss4] 心灵冰冻"},
    {-759, "macro", "#showtooltip 心灵冰冻\n/cast [@boss5] 心灵冰冻"},
    {-760, "macro", "#showtooltip 心灵冰冻\n/cast [@focus] 心灵冰冻"},
    {-762, "macro", "#showtooltip 心灵冰冻\n/target 维扎克斯将军\n/cast 心灵冰冻\n/targetlasttarget"},   -- 无焦点打断兜底(-762)：维扎克斯不在 boss 帧/焦点时按名字切目标打断、打完 /targetlasttarget 切回
    {49938, "macro", "/cast [@player] 枯萎凋零"},
    {49796, "macro", "/cast 黑锋冰寒"},
    -- 亡者大军/绿脸/反魔法护罩/冰封之韧/凋零缠绕席位（autoArmy/useAMS 等开关驱动）
    {42650, "macro", "/cast [nochanneling] 亡者大军"},
    {48265, "spell", "邪恶灵气"},
    {48707, "macro", "/cast [nochanneling] 反魔法护罩\n/petattack [combat]"},
    {48792, "macro", "/cast [nochanneling] 冰封之韧\n/petattack [combat]"},
    {47541, "macro", "/cast [nochanneling] 凋零缠绕\n/petattack [combat]"},
    -- 魔印舞席位在脱战时构建。equipID 仅供推荐图标读取，不参与宏执行。
    {SIGIL_SWAP_BACK_ID, "macro", ""},
    {SIGIL_SWAP_START_ID, "macro", ""},
}

-- 完整爆发宏别名保留兼容（当前未引用）
ID.PoFFullBurst = -7103

function FN.ActiveActionEntries()
    local plan = LiuyueChrono.Registry.ResolveActivePlan()
    local rotation = LiuyueChrono.Rotations[plan]
    if rotation and rotation.meta and rotation.meta.baseSpec == "frost_dk" then
        return rotation.ActionEntries
    end
    return FROST_DK_ACTIONS
end

RebuildSigilDanceMacros = function()
    local s, e = GetSigilDanceIDs()

    for _,a in ipairs(FN.ActiveActionEntries()) do
        local id = (a[1]==SIGIL_SWAP_START_ID and s) or (a[1]==SIGIL_SWAP_BACK_ID and e)
        if id then a.equipID, a[2], a[3] = id, "item", (GetItemInfo(id) or "检查魔印") end
    end
    sigilMacrosReady = (GetItemInfo(s) ~= nil) and (GetItemInfo(e) ~= nil)
end
RebuildSigilDanceMacros()

-- 手套仅由独立席位 -7107 使用，避免铜墙未成功时提前进入冷却。
-- 安全侧 ActionList 是注入快照，本函数只改非安全侧条目，脱战由调用方触发 ReinjectActions 重注入生效。
RebuildBurstMacros = function()
    -- 铜墙铁壁开关在推荐前判断。
    local unbreak = "/cast 铜墙铁壁\n" -- 循环通过开关控制整条席位，避免战斗中开关变化后留下空宏。
    -- 核心 /cast（铜墙铁壁 / 符文武器增效）一律提到种族行之前（09-20）：/use 物品与多数种族不占 GCD，
    -- 但只要种族行有任一占 GCD，其后 /cast 全部静默失败；推荐器下一帧仍推同席位→失败自我复现。
    local rb = LiuyueChrono:GetConfig("auxRacial")~=false and GetRacialBurst()
    local raceLine=rb and ("/cast "..rb.name.."(种族特长)") or ""
    local pofText   = "/cqs\n" .. unbreak .. raceLine .. (HAS_BLACKBLADE and "\n/cast 黑锋冰寒" or "")
    local burstText = "/cast 活力分流\n" .. unbreak .. raceLine
    local erwText   = "/cast 符文武器增效\n" .. raceLine .. "\n/startattack"
        .. (HAS_BLACKBLADE and "\n/cast 黑锋冰寒" or "")
    for _, action in ipairs(FN.ActiveActionEntries()) do
        if action[1] == ID.UnbreakArmor then action[3] = pofText
        elseif action[1] == ID.PoFBurst then action[3] = burstText
        elseif action[1] == ID.EmpowerRune then action[3] = erwText
        elseif action[1] == ID.RacialBurst then action[3] = rb and ("/cast " .. rb.name) or BURST_RACIAL_LINES end
    end
end
RebuildBurstMacros()

-- 配置切换即时生效：重建爆发宏文本 + 重注入安全侧动作条（战内安全属性锁死→pcall 兜底；脱战 PLAYER_REGEN_ENABLED 会再重建重注入一次）
local function ApplyBurstMacroChange()
    RebuildBurstMacros()
    if LiuyueChrono.RotationButton and LiuyueChrono.RotationButton.ReinjectActions then
        pcall(LiuyueChrono.RotationButton.ReinjectActions)
    end
end

-- 【11-14】供「通用设置 → 工程手套/工程炸弹/自动药水」直接触发重建（不依赖专精页开关）
function LiuyueChrono.RebuildFrostBurstMacro()
    ApplyBurstMacroChange()
end

-- ============================================================
-- 注册
-- ============================================================
LiuyueChrono:RegisterRotation("frost_dk", {
    meta = {
        class = "DEATHKNIGHT", tab = 2, order = 1, label = "冰霜DK", planLabel = "冰霜 DK（自动识别）",
        keyTalents = {
            -- 铜墙铁壁(冰霜树51点天赋)
            -- 注：49203 实为饥饿之寒（邪系），不可用于冰霜识别（游戏内实测验证）
            { tab = 2, spellID = 51271, name = "铜墙铁壁" },
        },
    },
    ActionEntries = FROST_DK_ACTIONS,
    RebuildMacros = function()
        RebuildSigilDanceMacros()
        RebuildBurstMacros()
    end,
    name = "小六月（死亡骑士-冰霜）",

    GetDefaultConfig = function()
        return {
            autoBurst = true,
            autoDFTD = true,
            autoUnbreakArmor = true,
            autoEmpowerRune = true,
            autoDnD = true,
            autoInterrupt = true,
            useAMS = false,
            autoArmy = false,
            useBombs = true,
            usePotions = true,
            useGloves = true,
            enableDeathStrikeHeal = true,
            deathStrikeThreshold = 60,
            bossOnlyBurst = true,
            enableBossOpener = true,
            pestilenceMode = "auto",
            pestilenceHold = 0,
            aoeCount = 2,
            smartAOE = true,
            frostStrikeRP = 80,
            enableSigilDance = false,
        }
    end,

    GetOptions = function()
        return {
            dkHeader = {
                type = "header",
                name = "【冰霜DK专精设置】",
                order = 1,
            },
            autoBurst = {
                type = "toggle",
                name = "自动爆发",
                desc = "Boss 战自动铜墙铁壁+死从天降+符文武器增效（关闭则起手与开墙全部停用）",
                order = 2,
                get = function() return LiuyueChrono:GetSpecConfig("autoBurst") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoBurst", v) end,
            },
            autoDFTD = {
                type = "toggle",
                name = "自动死从天降",
                desc = "铜墙期间优先配合十字军和饰品，提前留 40 符能。最后 3 秒满足施放条件时优先推荐死从天降。关闭后由你手动施放，不影响铜墙。",
                order = 2.2,
                get = function() return LiuyueChrono:GetSpecConfig("autoDFTD") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoDFTD", v) end,
            },
            autoUnbreakArmor = {
                type = "toggle",
                name = "自动铜墙铁壁",
                desc = "勾选＝起手/墙内/临死窗口自动推荐铜墙铁壁（爆发宏含铜墙行）；取消＝铜墙改由你手动施放（手动开墙后墙内冰龙与爆发品仍自动；切换后即时重建宏生效）",
                order = 2.3,
                get = function() return LiuyueChrono:GetSpecConfig("autoUnbreakArmor") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoUnbreakArmor", v) ApplyBurstMacroChange() end,
            },
            autoEmpowerRune = {
                type = "toggle",
                name = "自动符文武器增效",
                desc = "勾选＝起手式与符文全空兜底自动推荐符文武器增效；取消＝插件不再推荐增效，由你手动施放",
                order = 2.4,
                get = function() return LiuyueChrono:GetSpecConfig("autoEmpowerRune") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoEmpowerRune", v) end,
            },
            usePotions = {
                type = "toggle",
                name = "自动药水",
                desc = "战斗药水按通用设置选择品种和时机，智能模式优先配合铜墙铁壁。",
                order = 2.6,
                get = function() return LiuyueChrono:GetSpecConfig("usePotions") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("usePotions", v) ApplyBurstMacroChange() end,
            },
            useBombs = {
                type = "toggle",
                name = "自动炸弹",
                desc = "仅首领战使用。优先续病与龙喷，指定首领等小怪聚齐，拆解者等心脏。关闭后组合宏也不投弹。",
                order = 2.7,
                get = function() return LiuyueChrono:GetSpecConfig("useBombs") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("useBombs", v) ApplyBurstMacroChange() end,
            },
            useGloves = {
                type = "toggle",
                name = "工程手套",
                desc = "铜墙铁壁生效后推荐工程手套，手动开墙也可配合。首领临死且等不到下次铜墙时提前使用。",
                order = 2.8,
                get = function() return LiuyueChrono:GetSpecConfig("useGloves") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("useGloves", v) ApplyBurstMacroChange() end,
            },
            autoDnD = {
                type = "toggle",
                name = "自动枯萎凋零",
                desc = "双病和符文充裕时铺凋零。智能群体按首领和有效近身人数判断，强制群体仍保留控怪与续病保护。",
                order = 3,
                get = function() return LiuyueChrono:GetSpecConfig("autoDnD") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoDnD", v) end,
            },
            autoInterrupt = {
                type = "toggle",
                name = "自动打断",
                desc = "目标施法时自动心灵冰冻打断",
                order = 4,
                get = function() return LiuyueChrono:GetSpecConfig("autoInterrupt") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoInterrupt", v) end,
            },
            enableDeathStrikeHeal = {
                type = "toggle",
                name = "灵界打击自疗",
                desc = "血量低于阈值时优先灵界打击回血（需疾病在身）",
                order = 5,
                get = function() return LiuyueChrono:GetSpecConfig("enableDeathStrikeHeal") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("enableDeathStrikeHeal", v) end,
            },
            deathStrikeThreshold = {
                type = "range",
                name = "自疗血量阈值",
                desc = "血量低于该百分比时推荐灵界打击自疗（默认60）",
                min = 20, max = 90, step = 5,
                order = 6,
                get = function() return LiuyueChrono:GetSpecConfig("deathStrikeThreshold") or 60 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("deathStrikeThreshold", v) end,
            },
            bossOnlyBurst = {
                type = "toggle",
                name = "爆发仅BOSS生效",
                desc = "开启=仅 Boss 本体战自动铜墙/死从天降/增效；关闭=小怪战也爆发",
                order = 7,
                get = function() return LiuyueChrono:GetSpecConfig("bossOnlyBurst") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("bossOnlyBurst", v) end,
            },
            autoArmy = {
                type = "toggle",
                name = "自动亡者大军",
                desc = "开怪前对 Boss 目标切绿脸预铺亡者大军（食尸鬼快照吃属性），放完自动切回红脸",
                order = 7.1,
                get = function() return LiuyueChrono:GetSpecConfig("autoArmy") == true end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoArmy", v) end,
            },
            useAMS = {
                type = "toggle",
                name = "自动反魔法护罩",
                desc = "受到特定周期性魔法伤害时自动开反魔法护罩吸收（机会窗 2.5 秒；ID 表需按当前环境 Boss 机制扩充）",
                order = 7.2,
                get = function() return LiuyueChrono:GetSpecConfig("useAMS") == true end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("useAMS", v) end,
            },
            enableBossOpener = {
                type = "toggle",
                name = "首领自适应起手",
                desc = "血冰优先血打转换符文，邪冰优先开墙、湮没、死从天降和第一轮传染。近身三目标先扩散，符文不足时转普通优先级。",
                order = 7.5,
                get = function() return LiuyueChrono:GetSpecConfig("enableBossOpener") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("enableBossOpener", v) end,
            },
            thresholdHeader = {
                type = "header",
                name = "【判断阈值】",
                order = 7.6,
            },
            pestilenceMode = {
                type = "select", name = "传染", order = 7.65,
                desc = "续病需要大疾病雕文。仅续病时不为扩散单独施放，传染本身仍会波及周围。附近有受控或未参战敌人时改用冰触、暗打。",
                values = {auto="续病与扩散", refresh="仅主目标续病", off="关闭", __order={"auto","refresh","off"}},
                get = function()
                    local mode=LiuyueChrono:GetSpecConfig("pestilenceMode")
                    return (mode=="off" or mode=="refresh") and mode or "auto"
                end,
                set = function(_,v) LiuyueChrono:SetSpecConfig("pestilenceMode",v) end,
            },
            pestilenceHold = {
                type = "range",
                name = "传染续病阈值",
                desc = "0 为自动。血冰 4 秒，邪冰长病 3 秒、短病 4 秒，混合天赋 5 秒。手动值控制常规续病。符文即将用尽时会提前保病。施放方式在「技能与宏」的传染卡上选择。",
                min = 0, max = 8, step = 1,
                order = 7.7,
                get = function() return LiuyueChrono:GetSpecConfig("pestilenceHold") or 0 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("pestilenceHold", v) end,
            },
            smartAOE = {
                type = "toggle",
                name = "智能AOE",
                desc = "智能模式根据近身参战目标数切换。双目标优先扩散和白霜，三个及以上优先凛风冲击。关闭后按单体处理。",
                order = 7.78,
                get = function() return LiuyueChrono:GetSpecConfig("smartAOE") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("smartAOE", v) end,
            },
            aoeCount = {
                type = "range",
                name = "AOE目标数",
                desc = "10码内达到该目标数走AOE分支与AOE起手（默认2；智能AOE关闭时本项不生效）",
                min = 2, max = 5, step = 1,
                order = 7.8,
                get = function() return LiuyueChrono:GetSpecConfig("aoeCount") or 2 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("aoeCount", v) end,
            },
            frostStrikeRP = {
                type = "range",
                name = "冰打符能阈值",
                desc = "达到此值优先冰打，默认 80。杀戮机器或符文空档可提前打，死从天降临近时预留 40 符能。",
                min = 50, max = 110, step = 5,
                order = 7.9,
                get = function() return LiuyueChrono:GetSpecConfig("frostStrikeRP") or 80 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("frostStrikeRP", v) end,
            },
            sigilHeader = {
                type = "header",
                name = "【魔印舞】",
                order = 8,
            },
            enableSigilDance = {
                type = "toggle",
                name = "启用魔印舞",
                desc = "需装备其中一枚，另一枚放在背包。脱战推荐换上恶意魔印获取力量增益，首次湮没后推荐换回警觉魔印。",
                order = 9,
                get = function() return LiuyueChrono:GetSpecConfig("enableSigilDance") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("enableSigilDance", v) end,
            },
        }
    end,

    GetNextSpell = GetNextSpell,
})
