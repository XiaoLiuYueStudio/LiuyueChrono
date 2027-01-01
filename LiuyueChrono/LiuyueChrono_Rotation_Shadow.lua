-- ============================================================
-- 暗牧输出循环
-- 固定起手为可选模式。默认按交织、目标寿命、本人 DOT 与实际引导决策。
-- 渊读条与引导期间保持空宏。升空衔接走同目标瞬发，智能灼烧须单独开启。
-- 额外目标沿用单位宏，焦点独立维护，不修改当前目标。
-- ============================================================
local _, LiuyueChrono = ...
LiuyueChrono.Rotations = LiuyueChrono.Rotations or {}

local CS = LiuyueChrono.CombatState
local APL = LiuyueChrono.APL
local Util = LiuyueChrono.Util

local SHADOW_BURST_RACIALS = { "狮心", "石像形态", "血性狂怒", "狂暴" }
local shadowBurstOfferedAt
-- 仅宏内保留种族技能。手套、戒指和两个饰品槽在独立装备管理器内决策。
local function ShadowBurstSourceReady()
    local skills = LiuyueChrono.RotationSkills
    if not skills then return false end
    for _, name in ipairs(SHADOW_BURST_RACIALS) do
        local id = skills.LearnedRacial(name)
        if id and (not IsUsableSpell or IsUsableSpell(id)) and (CS:GetSpellCD(id) or 999) <= 0 then
            return true
        end
    end
    return false
end

local function OfferShadowBurst(now)
    if not (not LiuyueChrono.GetConfig or LiuyueChrono:GetConfig("auxRacial") ~= false) then return false end
    if not LiuyueChrono:GetSpecConfig("autoBurst") or not Util.SceneBurstOK()
        or (UnitChannelInfo and UnitChannelInfo("player")) then return false end
    local elapsed = shadowBurstOfferedAt and now - shadowBurstOfferedAt
    -- 一个短推荐窗，给按键留出响应时间。就绪状态一直不变时让常规输出先继续。
    if elapsed and elapsed >= 0.7 and elapsed < 6 then return false end
    if not ShadowBurstSourceReady() then return false end
    if not elapsed or elapsed >= 6 then shadowBurstOfferedAt = now end
    return true
end

-- ============================================================
-- 法术 ID 表
-- ============================================================
local S = {
    VampiricTouch   = 48160,   -- 吸血鬼之触
    DevouringPlague = 48300,   -- 噬灵疫病
    MindBlast       = 48127,   -- 心灵震爆
    MindFlay        = 48156,   -- 精神鞭笞
    Dispersion      = 47585,   -- 消散
    MindSear        = 48045,   -- 精神灼烧（09-29 手动AOE按键新增：以目标为中心10码群体引导）
    InnerFocus      = 14751,   -- 心灵专注
    ShadowWordDeath = 48158,   -- 暗言术：灭
    ShadowWordPain  = 48125,   -- 暗言术：痛
    ShadowFiend     = 34433,   -- 暗影魔
    Shadowform      = 15473,   -- 暗影形态
    ShadowWordAbyss = 1299469, -- 暗言术：渊（自定义技能）
    InnerFire       = 48168,   -- 心灵之火
    VampiricEmbrace = 15286,   -- 吸血鬼的拥抱
    Spirit          = 48073,   -- 神圣之灵
    SpiritAlt       = 48074,   -- 神圣之灵（备用ID）
    GCD             = 61304,
    StartAttack     = 6603,
    ShadowWeaving   = 15258,   -- 暗影交织 buff
    ReaperMercy     = 1303678, -- 死神慈悲 buff（自定义技能）
    MFDamage        = 58381,   -- 鞭笞伤害判定 ID
}

-- 断鞭版/焦点版宏席位偏移（与席位表 ID 严格对应）
local CLIP_OFFSET = 100000
local FOCUS_OFFSET = 200000
local BURST_MACRO = -30000     -- 已学习的种族爆发宏

-- 普通版 → 断鞭版查表。查不到说明这个技能没做断鞭版（暗影形态/心灵之火/
-- 拥抱/神圣之灵），此时**不能**直接 spell + CLIP_OFFSET——算出来的 ID 席位表里
-- 没有，送进派发层会退化成平砍（同款坑）
local CLIP_OF = {
    [S.VampiricTouch]                  = S.VampiricTouch + CLIP_OFFSET,
    [S.DevouringPlague]                = S.DevouringPlague + CLIP_OFFSET,
    [S.MindBlast]                      = S.MindBlast + CLIP_OFFSET,
    [S.InnerFocus]                     = S.InnerFocus + CLIP_OFFSET,
    [S.ShadowWordDeath]                = S.ShadowWordDeath + CLIP_OFFSET,
    [S.ShadowWordPain]                 = S.ShadowWordPain + CLIP_OFFSET,
    [S.ShadowFiend]                    = S.ShadowFiend + CLIP_OFFSET,
    [S.ShadowWordAbyss]                = S.ShadowWordAbyss + CLIP_OFFSET,
    [S.ShadowWordPain + FOCUS_OFFSET]  = S.ShadowWordPain + FOCUS_OFFSET + CLIP_OFFSET,
    [S.VampiricTouch + FOCUS_OFFSET]   = S.VampiricTouch + FOCUS_OFFSET + CLIP_OFFSET,
    [BURST_MACRO]                      = BURST_MACRO + CLIP_OFFSET,
}

-- 宏首带 /cqs 的席位。/cqs 清技能队列时会掐断**正在进行的读条/引导**
-- （冰法垫箭读条实测同款），宏后面的 [nochanneling] 拦不住它——/cqs 在前。
-- 渊引导中推荐这些 = 玩家亲手掐断自己 8 秒的大招，一律降级待机
local CQS_SEATS = {
    [S.DevouringPlague]                  = true,
    [S.DevouringPlague + CLIP_OFFSET]    = true,
    [S.ShadowWordDeath]                  = true,
    [S.ShadowWordDeath + CLIP_OFFSET]    = true,
    [S.InnerFocus]                       = true,
    [S.InnerFocus + CLIP_OFFSET]         = true,
    [BURST_MACRO]                        = true,
    [BURST_MACRO + CLIP_OFFSET]          = true,
}

-- 疫病/痛苦与折磨看门狗（秒）
local DP_RECAST_LOCK = 4
-- 无急速时的起算时长。施法后用真实周期伤害修正。
local DP_BASE_DUR = 24
-- 常规疫病等最后一跳。只在准备进入渊时允许提前补。
local DP_RECAST_LEAD = 0.2
local DP_PRE_SWA_LEAD = 6
local PAIN_WAIT_LOCK = 4
local PAIN_WAIT_RESET = 8
-- 焦点痛保险锁（秒）：焦点痛 debuff 万一仍读不回来（本服 [@focus] 施法者字段异常），也不会每个 GCD
-- 重推焦点痛把渊/触/震爆主循环顶死；两次焦点痛推荐至少间隔这么久
local FOCUS_PAIN_RECAST_LOCK = 3

-- ============================================================
-- 辅助函数（通用判定见 Util 公共工具层）
-- ============================================================

-- 目标是否在鞭笞射程内（30码）→ 决定渊/焦点dot续期阈值
local function IsFlayRange(unit)
    if not UnitExists(unit) then return false end
    local name = Util.SpellName(S.MindFlay) or "精神鞭笞"
    return IsSpellInRange(name, unit) == 1
end

-- 渊目标黑名单（改动四，am_notUseYuan/F()）：解析逗号分隔配置，命中目标名(不区分大小写)
-- 则禁用渊——起手序列第7步与常规 P1.7/P1.8/P2 全部跳过。留空=不禁用（默认）。
local function IsYuanBlacklisted(unit)
    local cfg = LiuyueChrono:GetSpecConfig("yuanBlacklist")
    if not cfg or cfg == "" or not UnitExists(unit) then return false end
    local name = UnitName(unit)
    if not name then return false end
    name = name:lower()
    for entry in string.gmatch(cfg, "[^,]+") do
        entry = strtrim(entry)
        if entry ~= "" and entry:lower() == name then return true end
    end
    return false
end

-- 引导信息，返回 技能名 / 开始时刻(秒) / 结束时刻(秒)。
-- 两套客户端的返回位置不一样：
--     3.3.5a  name, rank, text, texture, startMS, endMS, ...
--     Classic name, text, texture, startMS, endMS, ...
-- 靠「第 4 个返回是不是数字」分（Classic 那套第 4 个是 startMS）。
-- 原来写死取第 4/5 位，签名不符时会把 texture 当成时间戳，
-- ClipDecision 的 tickInterval 直接算飞 → 断鞭判定长期失真
local function ChannelInfo()
    if type(UnitChannelInfo) ~= "function" then return nil end
    local a1, a2, a3, a4, a5, a6 = UnitChannelInfo("player")
    if not a1 then return nil end
    if type(a4) == "number" then
        return a1, (tonumber(a4) or 0) / 1000, (tonumber(a5) or 0) / 1000
    end
    return a1, (tonumber(a5) or 0) / 1000, (tonumber(a6) or 0) / 1000
end

-- 10-03 修双目标断渊：CHANNEL_START 事件闩锁的渊引导窗口（存引导结束时刻），CHANNEL_STOP 清除。
-- 名字独立：自定义渊(1299469)名字匹配失效、UnitChannelInfo 名字/时长双兜底也漏判时，
-- 硬护栏仍能凭闩锁认出引导窗口，不让焦点鞭笞/焦点DOT席位漏出打断渊
local abyssChannelUntil = 0
local trackedAbyssEnd, postAbyssDeathUntil = 0, 0

-- 当前是否在引导渊。名字匹配为主，**引导总时长兜底（阈值随急速缩放）**：
-- 暗牧只有两个引导技——精神鞭笞基础 3 秒、渊基础 6 秒，二者都受急速缩短，取中点 4.5/急速 为界：
-- 引导总时长 > 4.5/急速 必是渊。渊是当前环境自定义技能(1299469)，GetSpellInfo 取名一旦对不上，
-- 单靠名字匹配就会漏判 → 引导中跑完整优先级 → 断渊。
-- 阈值不能写死 >4：高急速(>50%，暗牧常态)下渊引导 6/急速 < 4 秒，名字再对不上就双重失效漏判引导 → 断渊。
local function IsChannelingAbyss()
    -- 10-03：事件闩锁的引导窗口优先（名字独立，见 abyssChannelUntil 注释）
    if GetTime() < abyssChannelUntil then return true end
    local name, startAt, endAt = ChannelInfo()
    if not name then return false end
    if name == (Util.SpellName(S.ShadowWordAbyss) or "暗言术：渊") then return true end
    if name == (Util.SpellName(S.MindFlay) or "精神鞭笞")
        or name == (Util.SpellName(S.MindSear) or "精神灼烧") then return false end
    -- 时长兜底阈值随急速同比缩放（渊 6/急速 > 4.5/急速 恒成立、鞭笞 3/急速 < 4.5/急速 恒成立），
    -- 与引导开始时的急速快照有1.5秒容差，足够覆盖引导期急速波动。
    local hasteFactor = 1 + (UnitSpellHaste("player") or 0) / 100
    if startAt and endAt and (endAt - startAt) > 4.5 / hasteFactor then return true end
    return false
end

-- ============================================================
-- 运行时状态
-- ============================================================
local P5SuitActive = false
-- 测试模式（/lyc test2pc on）：强制模拟太阳井2件套。09-16 起固定起手对暗牧恒定生效
-- （进战即武装，与此开关无关），test2pc 只切换 2 件套的两处差异：尾段断鞭收灭 + P2.5 卡CD灭。
-- 仅本地测试用，默认关闭；开启后 REGEN_DISABLED 检测直接把 P5SuitActive 置真。
local debugForceP5Suit = false

-- 渊升空追踪：0=普通，1=已确认渊，2=已确认瞬发
local SWALiftoffState = 0
local shadowCombatStart
local SWALiftoffTime = 0

-- 痛暴击快照（主目标/焦点分开记录）
local PainCritRecorded = 0
local FocusPainCritRecorded = 0
-- 焦点痛保险锁计时：上次推荐焦点痛的时刻（GetNextSpell 侧记录，不依赖 CLEU）
local lastFocusPainRecTime = 0

-- 上一次真的把噬灵疫病放出去的时刻（CLEU 确认，名字也比一份）。
-- P4.6「疫病没上就补」的唯一退出条件是「目标身上查得到疫病」，查不到
-- 就会一直补、把下面震爆/灭/鞭笞整段截断。这是第二道保险：刚放出去
-- 没几秒的，不管查不查得到都不再推，让优先级往下走
local lastDPCastTime = 0
-- 上次施放疫病的目标 GUID：CLEU 按实际跳伤修正的计时仅在目标未变时可信，
-- 切目标后旧计时作废（否则会把旧目标的疫病剩余误判到新目标身上 → 该补不补）
local lastDPTargetGUID = nil

local gloveSince, gloveAttempt
local dpExpires, dpTicks, lastAbyssAt = 0, 0, 0
local function PlagueRemaining(now, gcd)
    local aura = CS:GetDebuffMine("target", S.DevouringPlague)
    if lastDPCastTime > 0 and lastDPTargetGUID == UnitGUID("target") then
        -- 有些客户端缺少来源或只返回总时长。0 / -1 不能压掉刚成功施放的自计时。
        local left = math.max(0, dpExpires-now)
        if aura and aura > 0 then left = math.min(left,aura) end
        return math.max(0,left-gcd)
    end
    return math.max(0,(aura or 0)-gcd)
end

local function SkillOn(id)
    local skills = LiuyueChrono.RotationSkills
    return not skills or skills.Allowed("shadow",id)
end

local function Learned(id)
    local skills = LiuyueChrono.RotationSkills
    if skills and skills.Learned then return skills.Learned(Util.SpellName(id),id) end
    return IsSpellKnown(id)
end

local function Moving()
    if type(IsPlayerMoving) == "function" then return IsPlayerMoving() end
    return GetUnitSpeed and GetUnitSpeed("player") > 0
end

-- 仅保存这一轮渊的意图。UNIT 和战斗日志可能同时到达，也可能顺序相反。
local Flow = { GAP_PAIN=-31101, GAP_PLAGUE=-31102, GAP_DEATH=-31103, ADD_PAIN=-31200 }
function Flow.Trace(reason, now)
    if not LiuyueChrono.DebugLog or not LiuyueChrono:GetSpecConfig("shadowTrace") then return end
    if not Flow.logged then Flow.logged={} end
    if now-(Flow.logged[reason] or -10)<0.5 then return end
    Flow.logged[reason]=now
    LiuyueChrono:DebugLog("暗牧","%.3f %s",now,reason)
end

function Flow.CancelPlan()
    Flow.planID,Flow.planGUID,Flow.planAt = nil,nil,nil
end

function Flow.Reset()
    Flow.CancelPlan()
    Flow.first,Flow.fillUntil,Flow.gripAt,Flow.dispersionAt = nil,nil,nil,nil
    Flow.searHits,Flow.searRetry,Flow.addOffers,Flow.logged = nil,nil,nil,nil
    Flow.alertAt,Flow.gloveReason = nil,nil
    Flow.preCastAt,Flow.preGUID,Flow.preSuccess = nil,nil,nil
    Flow.equipAt = nil
    SWALiftoffState,SWALiftoffTime,lastAbyssAt = 0,0,0
    trackedAbyssEnd,postAbyssDeathUntil,abyssChannelUntil = 0,0,0
    gloveSince,gloveAttempt = nil,nil
end

function Flow.AbyssSuccess(now,dest)
    if Flow.planID and (now-Flow.planAt>4 or (dest and dest~=Flow.planGUID)) then Flow.CancelPlan() end
    if lastAbyssAt>0 and now-lastAbyssAt<1 then
        if Flow.preSuccess and dest and dest~=Flow.preGUID then Flow.preSuccess=nil end
        return
    end
    -- 开怪前读条可能在进战后才完成。只认可同一目标的成功事件。
    if not UnitAffectingCombat("player") then
        Flow.preGUID = dest or UnitGUID("target")
        Flow.preSuccess = now
    elseif Flow.preCastAt and now-Flow.preCastAt<=4 and Flow.preGUID==(dest or UnitGUID("target")) then
        Flow.preSuccess = now
    else
        Flow.preSuccess = nil
    end
    Flow.preCastAt = nil
    Flow.first = lastAbyssAt==0
    lastAbyssAt,SWALiftoffTime,SWALiftoffState = now,now,1
    Flow.Trace("渊施放成功",now)
end

function Flow.ConfirmInstant(now)
    if SWALiftoffState==1 and now-SWALiftoffTime<=0.8 then
        SWALiftoffState=2
        Flow.CancelPlan()
        Flow.Trace("升空瞬发成功",now)
    end
end

-- 公共入口及专精入口共享保护。空档内只能返回预先选好的安全宏，不能转入常规优先级。
local function ProtectedCast()
    local channel = ChannelInfo()
    local cast = UnitCastingInfo("player")
    local now = GetTime()
    if (cast and cast ~= (Util.SpellName(S.MindBlast) or "心灵震爆")
        and cast ~= (Util.SpellName(S.VampiricTouch) or "吸血鬼之触"))
        or (channel and channel ~= (Util.SpellName(S.MindFlay) or "精神鞭笞"))
        or now<abyssChannelUntil then return true end
    if SWALiftoffState>0 and now-SWALiftoffTime<=0.8 then
        if not cast and not channel and Flow.planID then return true,Flow.Gap(now) end
        return true
    end
    return Flow.Mechanic(now,cast or channel)
end

-- 痛苦与折磨看门狗：P2「痛撑不过渊就先鞭笞续痛」在鞭笞刷不动痛的号上
-- 没有任何退出条件（痛剩余一直 ≤ 阈值 → 一直 return 鞭笞），从灭/暗影魔/触/
-- 疫病到震爆整条优先级被截断。连等 4 秒痛还没变长就认了往下走
local painWaitFrom = 0
local painWaitDur = -1

-- ============================================================
-- 暗牧固定起手序列（CLEU 驱动推进，进战即武装——09-16 用户定案：不再限2件套，恒定生效）
-- 序列：MB→暗影魔→爆发→触→灭→疫病→渊→痛→MB→鞭笞填CD→灭
-- 与 /castsequence 同语义（渊读条+引导期由 [nochanneling] 挡住后续，引导结束才续）。
-- 2件套唯一差异在尾段：有2件套鞭笞读满2跳即断鞭收灭；无2件套整鞭读满3跳再收灭。
-- 学了心灵专注则最后一步用「专注+灭」合并席位。
-- 起手打完（尾段收灭）后，两种情况都回落常规优先级 DecidePriority（P0~P7）继续循环。
-- ============================================================
local OPENER_SEQ = {
    { seat = S.MindBlast,       id = S.MindBlast,       name = "心灵震爆", cdAdvance = true },  -- 1 拉怪那发MB常在武装前成功→已在CD即视为已放，跳过
    { seat = S.ShadowFiend,     id = S.ShadowFiend,     name = "暗影魔", cdAdvance = true },  -- 2
    { seat = BURST_MACRO,       burst = true },                                 -- 3 已学种族技能
    { seat = S.VampiricTouch,   id = S.VampiricTouch,   name = "吸血鬼之触" },   -- 4
    { seat = S.ShadowWordDeath, id = S.ShadowWordDeath, name = "暗言术：灭", cdAdvance = true },   -- 5 P2.5卡CD灭常在武装前放掉→已在CD即跳过
    { seat = S.DevouringPlague, id = S.DevouringPlague, name = "噬灵疫病" },     -- 6
    { seat = S.ShadowWordAbyss, id = S.ShadowWordAbyss, name = "暗言术：渊" },   -- 7 引导开始即推进
    { seat = S.ShadowWordPain,  id = S.ShadowWordPain,  name = "暗言术：痛" },   -- 8
    { seat = S.MindBlast,       id = S.MindBlast,       name = "心灵震爆" },     -- 9
}
local OPENER_SEQ_LEN = #OPENER_SEQ
local OPENER_TAIL_IDX = OPENER_SEQ_LEN+1      -- >=10 进入尾段（鞭笞填CD + 收手灭）
local OPENER_STEP_TIMEOUT = 12  -- 单步看门狗（渊引导6秒由下一步「痛」承接，留足余量）
local OPENER_TOTAL_TIMEOUT = 45 -- 整套看门狗

local openerActive = false
local openerIdx = 0             -- 1..9=固定序列；>=10=尾段；0=未开始/已完成
local openerStepTime = 0        -- 当前步开始推荐时刻（单步看门狗）
local openerStartTime = 0       -- 起手武装时刻（整套看门狗）
local openerDoneThisCombat = false -- 本场已武装：防看门狗放弃后同战斗反复重装

-- 鞭笞跳数追踪
local MFTicks = 0
local MFTick2Time = 0
local HighPrioSinceTime = 0
local MFStartTime = 0
local MFHasteRatio = 1
local MFLockUntil = 0

-- ============================================================
-- 暗牧固定起手：武装 / 重置（必须在事件处理器之前定义——处理器的
-- PLAYER_REGEN_DISABLED / PLAYER_REGEN_ENABLED / PEW 分支会调用它们；Lua 局部
-- 函数需先声明后引用，否则处理器内会解析成全局 nil 调用报错）。
-- 推荐逻辑 OpenerRecommend 依赖 ClipDecision，定义在其后
-- ============================================================

-- 武装：进战 + 有可攻击目标 + 本场未武装过（09-16 用户定案：固定起手对暗牧恒定生效，
-- 不再限2件套；P5SuitActive 只保留给「尾段断鞭」和「P2.5 卡CD灭」两处差异用）
local function OpenerArm(now)
    if openerActive or openerIdx ~= 0 or openerDoneThisCombat then return end
    -- 10-03「暗牧起手序列」开关：关闭后不武装固定起手，直接走常规优先级
    if not LiuyueChrono:GetSpecConfig("useOpener") then return end
    if not UnitAffectingCombat("player") then return end
    if not (UnitExists("target") and UnitCanAttack("player", "target") and not UnitIsDead("target")) then return end
    openerActive = true
    openerIdx = 1
    openerStepTime = now
    openerStartTime = now
    openerDoneThisCombat = true
end

-- 重置：脱战清场，下场战斗可重新武装
local function OpenerReset()
    openerActive = false
    openerIdx = 0
    openerStepTime = 0
    openerStartTime = 0
    openerDoneThisCombat = false
end

-- 玩家GUID登录内不变，缓存后CLEU直接比对，免每条日志重复调UnitGUID("player")
local playerGUID
local EventFrame = CreateFrame("Frame")
-- 生命周期协议（Phase 1 试点）：事件注册收进可开关函数，供 OnActivate/OnDeactivate
-- 钩子调度；文件加载时默认激活（保持现状），专精切走休眠、切入唤醒，钩子幂等
local function EnableShadowEvents()
    EventFrame:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")
    EventFrame:RegisterEvent("UNIT_SPELLCAST_CHANNEL_START")
    EventFrame:RegisterEvent("UNIT_SPELLCAST_CHANNEL_STOP")
    -- 渊升空空档桥接（改动一B）：读条成功事件与 CLEU 无关，兜底 CLEU 延迟/丢失/施法侧ID失配
    EventFrame:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
    EventFrame:RegisterEvent("UNIT_SPELLCAST_START")
    EventFrame:RegisterEvent("PLAYER_TARGET_CHANGED")
    EventFrame:RegisterEvent("PLAYER_REGEN_DISABLED")
    EventFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
    EventFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
end
EnableShadowEvents()
EventFrame:SetScript("OnEvent", function(_, e, ...)
    if not LiuyueChrono:IsSpecListening("shadow") then return end   -- 关闭态/非暗牧：静默短路
    local now = GetTime()
    if e == "PLAYER_TARGET_CHANGED" then
        Flow.CancelPlan()
        Flow.fillUntil,Flow.first = nil,nil
        Flow.preCastAt,Flow.preGUID,Flow.preSuccess = nil,nil,nil
        postAbyssDeathUntil = 0
    elseif e == "UNIT_SPELLCAST_START" then
        local unit = ...
        if unit=="player" and not UnitAffectingCombat("player") then
            if UnitCastingInfo("player")==Util.SpellName(S.ShadowWordAbyss) then
                Flow.preCastAt,Flow.preGUID = now,UnitGUID("target")
            else
                Flow.preCastAt = nil
            end
        end
        Flow.MaidenCast(unit,now,select(2,...))
    elseif e == "UNIT_SPELLCAST_CHANNEL_START" then
        local unit = ...
        if unit == "player" then
            local channelName, _, channelEnd = ChannelInfo()
            Flow.CancelPlan()
            Flow.fillUntil,Flow.searHits = nil,nil
            if channelName==(Util.SpellName(S.MindSear) or "精神灼烧") and LiuyueChrono:GetSpecConfig("p7SmartSear") then
                Flow.searHits={}
            end
            if channelName == (Util.SpellName(S.MindFlay) or "精神鞭笞") then
                Flow.Trace("鞭笞开始",now)
                MFTicks = 0
                MFTick2Time = 0
                HighPrioSinceTime = 0
                MFStartTime = now
                MFHasteRatio = 1 + (UnitSpellHaste("player") or 0) / 100
                local _, currentSW = CS:GetBuff("player", S.ShadowWeaving, "HELPFUL|PLAYER")
                if (currentSW or 0) < 5 then
                    MFLockUntil = channelEnd or 0
                end
            elseif channelName then
                -- 10-03 修双目标断渊：闩锁任何非鞭笞引导（渊/灼烧/名字失配的自定义渊）的结束时刻，
                -- 供 IsChannelingAbyss/硬护栏做名字独立的引导窗口判定；防焦点鞭笞/焦点DOT席位
                -- 漏出打断渊（焦点鞭笞宏守卫是名字条件 [nochanneling:暗言术：渊]，名字失配拦不住）
                abyssChannelUntil = (channelEnd or 0) > 0 and channelEnd or (now + 6)
                if channelName == (Util.SpellName(S.ShadowWordAbyss) or "暗言术：渊") then
                    Flow.Trace("渊引导开始",now)
                    trackedAbyssEnd = channelEnd or 0
                    postAbyssDeathUntil = 0
                    -- SWA 刚出手不到 200ms 可能是延迟压缩到同一帧，不重置 flag
                    if now - SWALiftoffTime >= 0.2 then
                        SWALiftoffState = 0
                        SWALiftoffTime = 0
                    end
                end
            end
        end
    elseif e == "UNIT_SPELLCAST_CHANNEL_STOP" then
        -- 10-03：引导结束（完成或被打断）立即清闩锁窗口，免硬护栏残留空转推荐位
        local unit = ...
        if unit == "player" then
            if trackedAbyssEnd > 0 and now >= trackedAbyssEnd - 0.15 then
                postAbyssDeathUntil = now + 2
                if Flow.first then Flow.fillUntil = now + 2 end
                Flow.Trace("渊完整结束",now)
            end
            if Flow.searHits then
                local first = next(Flow.searHits)
                if not first or not next(Flow.searHits,first) then Flow.searRetry=now+4 end
                Flow.searHits=nil
            end
            Flow.first=nil
            MFLockUntil,trackedAbyssEnd,abyssChannelUntil = 0,0,0
        end
    elseif e == "UNIT_SPELLCAST_SUCCEEDED" then
        -- 渊升空空档桥接（改动一B）：读条成功恰好发生在 cast→gap 交界，此处武装 SWALiftoffState，
        -- 与 CLEU 无关——防 CLEU 延迟/丢失、或施法侧 spellID 与 1299469 失配（渊铸法ID≠引导ID）
        -- 导致空档护栏漏武装 → 空档期跑完整优先级顶掉即将开始的渊引导（用户「小概率渊被打断」根因）。
        -- vararg 扫描兼容两套客户端签名（3.3.5a spellName=arg2 / Classic spellID=arg4）：ID 或名字任一命中即可。
        local unit = ...
        if unit == "player" then
            local yuanName = Util.SpellName(S.ShadowWordAbyss) or "暗言术：渊"
            for i = 2, select("#", ...) do
                local value = select(i,...)
                if value==S.ShadowWordAbyss or value==yuanName then
                    Flow.AbyssSuccess(now)
                    break
                elseif SWALiftoffState==1 and (value==S.DevouringPlague or value==S.ShadowWordPain
                    or value==S.ShadowWordDeath or value=="暗言术：灭"
                    or value=="噬灵疫病" or value=="暗言术：痛") then
                    Flow.ConfirmInstant(now)
                    break
                end
            end
        end
    elseif e == "COMBAT_LOG_EVENT_UNFILTERED" then
        local ok, _, subEvent, _, srcGUID, _, _, _, destGUID, _, _, _, spellID, spellName = pcall(CombatLogGetCurrentEventInfo)
        if not ok then return end
        playerGUID = playerGUID or UnitGUID("player")   -- 惰性缓存
        if spellID==33572 and destGUID==playerGUID then
            if subEvent=="SPELL_AURA_APPLIED" then Flow.gripAt=now
            elseif subEvent=="SPELL_AURA_REMOVED" then Flow.gripAt=nil end
        end
        if srcGUID == playerGUID then
            if Flow.searHits and destGUID and (spellID==53022 or spellName=="精神灼烧")
                and (subEvent=="SPELL_DAMAGE" or subEvent=="SPELL_PERIODIC_DAMAGE") then
                Flow.searHits[destGUID]=true
            end
            if subEvent=="SPELL_CAST_SUCCESS" then
                if spellID==54758 then Flow.Trace("手套使用成功",now)
                elseif spellID==S.MindBlast or spellID==S.VampiricTouch then
                    Flow.Trace(spellID==S.MindBlast and "震爆成功" or "触成功",now)
                end
            end
            local focusGUID = UnitGUID("focus")
            if subEvent == "SPELL_CAST_SUCCESS"
                and (spellID == S.ShadowWordDeath or spellName == "暗言术：灭") then
                postAbyssDeathUntil = 0
                Flow.ConfirmInstant(now)
            end
            -- 名字也认一份：编号对不上时光比编号会漏，看门狗跟着失灵
            if subEvent == "SPELL_CAST_SUCCESS"
                and (spellID == S.DevouringPlague
                    or (spellName ~= nil and spellName == (Util.SpellName(S.DevouringPlague) or "噬灵疫病"))) then
                lastDPCastTime = now
                -- 记录施放目标：供 DPDur 的 CLEU 自计时判「目标是否还是当初挂病那个」
                lastDPTargetGUID = destGUID or UnitGUID("target")
                dpTicks = 0
                dpExpires = now+DP_BASE_DUR/(1+(UnitSpellHaste("player") or 0)/100)
                Flow.ConfirmInstant(now)
            elseif spellID == S.DevouringPlague and destGUID == lastDPTargetGUID and lastDPCastTime>0
                and (subEvent=="SPELL_PERIODIC_DAMAGE" or subEvent=="SPELL_PERIODIC_MISSED") then
                dpTicks=dpTicks+1
                local interval = (now-lastDPCastTime)/dpTicks
                if dpTicks>=8 then dpExpires = now
                elseif dpTicks>=2 and interval>=0.8 and interval<=3.2 then
                    dpExpires = math.min(lastDPCastTime+DP_BASE_DUR,now+(8-dpTicks)*interval)
                end
            elseif subEvent=="SPELL_AURA_REMOVED" and spellID==S.DevouringPlague
                and destGUID==lastDPTargetGUID and now-lastDPCastTime>0.4 then
                dpExpires = now
            elseif subEvent == "SPELL_CAST_SUCCESS"
                and (spellID == S.ShadowWordAbyss
                    or (spellName ~= nil and spellName == (Util.SpellName(S.ShadowWordAbyss) or "暗言术：渊"))) then
                -- 改动一A：加名字兜底（对齐上方疫病双通道）——施法侧 spellID 与 1299469 失配时仍能武装空档窗口
                Flow.AbyssSuccess(now,destGUID)
            elseif subEvent == "SPELL_CAST_SUCCESS"
                and (spellID == S.ShadowWordPain
                    or (spellName ~= nil and spellName == (Util.SpellName(S.ShadowWordPain) or "暗言术：痛"))) then
                Flow.ConfirmInstant(now)
                -- 痛暴击快照：焦点痛记 FocusPainCritRecorded、主目标痛记 PainCritRecorded。
                -- 加名字兜底（对齐上方疫病/渊双通道）——本服痛 spellID 与 48125 失配时仍能记录，
                -- 否则两个阈值恒冻在 0 → currentCrit > 阈值+1 恒成立 → 主/焦点痛都会被无限重推。
                if focusGUID and destGUID == focusGUID and destGUID ~= UnitGUID("target") then
                    FocusPainCritRecorded = GetSpellCritChance(6) or 0
                else
                    PainCritRecorded = GetSpellCritChance(6) or 0
                end
            elseif (subEvent == "SPELL_DAMAGE" or subEvent == "SPELL_PERIODIC_DAMAGE")
                and spellID == S.MFDamage then
                MFTicks = MFTicks + 1
                if MFTicks == 2 then
                    MFTick2Time = now
                elseif MFTicks==3 then
                    Flow.Trace("鞭笞第三跳",now)
                end
            end
            -- 起手推进：序列步(1..9) 匹配当前步技能(ID+名字双通道)；渊在引导开始即
            -- SPELL_CAST_SUCCESS → 推进到「痛」，由 [nochanneling] 挡住直到渊引导结束才放出。
            -- 尾段(>=10) 收到灭/心灵专注即整套完成，交回常规优先级
            if openerActive and subEvent == "SPELL_CAST_SUCCESS" then
                if openerIdx >= OPENER_TAIL_IDX then
                    if spellID == S.ShadowWordDeath or spellID == S.InnerFocus
                        or (spellName ~= nil and (spellName == (Util.SpellName(S.ShadowWordDeath) or "暗言术：灭")
                            or spellName == (Util.SpellName(S.InnerFocus) or "心灵专注"))) then
                        openerActive = false
                        openerIdx = 0
                    end
                elseif openerIdx >= 1 and openerIdx <= OPENER_SEQ_LEN then
                    local step = OPENER_SEQ[openerIdx]
                    if step and not step.burst then
                        local expectName = (step.id and Util.SpellName(step.id)) or step.name
                        if (step.id and spellID == step.id) or (expectName and spellName == expectName) then
                            openerIdx = openerIdx + 1
                            openerStepTime = now
                            if openerIdx > OPENER_SEQ_LEN then openerIdx = OPENER_TAIL_IDX end
                        end
                    end
                end
            end
        end
    elseif e == "PLAYER_REGEN_DISABLED" then
        shadowBurstOfferedAt = nil
        shadowCombatStart = now
        if Flow.preSuccess and now-Flow.preSuccess>10 then
            Flow.preSuccess,lastAbyssAt = nil,0
        end
        -- P5套装效果战前检测（手腕/腰带/鞋子任两件）
        -- 10-03：治疗版启示件（袖口34435/腰带34527/之靴34562）套装效果同样生效，一并纳入识别
        local P5SuitCount = 0
        local wristID = GetInventoryItemID("player", INVSLOT_WRIST)
        local waistID = GetInventoryItemID("player", INVSLOT_WAIST)
        local feetID = GetInventoryItemID("player", INVSLOT_FEET)
        if wristID == 34434 or wristID == 34435 then P5SuitCount = P5SuitCount + 1 end
        if waistID == 34528 or waistID == 34527 then P5SuitCount = P5SuitCount + 1 end
        if feetID == 34563 or feetID == 34562 then P5SuitCount = P5SuitCount + 1 end
        P5SuitActive = (P5SuitCount >= 2) or debugForceP5Suit   -- 测试模式强制激活
        -- 固定起手对暗牧恒武装（不再看2件套）；P5SuitActive 仅供尾段断鞭 / P2.5卡CD灭判定
        OpenerArm(now)
    elseif e == "PLAYER_REGEN_ENABLED" then
        shadowBurstOfferedAt = nil
        shadowCombatStart = nil
        P5SuitActive = false
        Flow.Reset()
        -- 看门狗跟场清零：否则下一场开头 4 秒内不推疫病、P2 也不等痛续杯
        lastDPCastTime = 0
        lastDPTargetGUID = nil
        dpTicks, dpExpires, MFLockUntil = 0, 0, 0
        PainCritRecorded, FocusPainCritRecorded = 0, 0
        painWaitFrom, painWaitDur = 0, -1
        lastFocusPainRecTime = 0
        OpenerReset()
    elseif e == "PLAYER_ENTERING_WORLD" then
        Flow.Reset()
        -- 脱战复位兜底（REGEN_ENABLED 偶发不触发时也能清起手状态）
        if not UnitAffectingCombat("player") then OpenerReset() end
    end
end)

-- ============================================================
-- 断鞭判定：当前鞭笞引导是否已过安全跳数
-- 返回 "none"(未在引导) / "wait"(还需等) / "clip"(可断鞭)
-- ============================================================
local function ClipDecision()
    local channelName, startAt, endAt = ChannelInfo()
    if not channelName then return "none" end
    if channelName ~= (Util.SpellName(S.MindFlay) or "精神鞭笞") then return "none" end
    if not startAt or not endAt or endAt <= startAt then return "none" end
    if MFTicks >= 2 and math.abs(MFStartTime - startAt) <= 0.4 then return "clip" end

    -- 服务器时间反算，3跳均分（ChannelInfo 已把毫秒折成秒）
    local tickInterval = (endAt - startAt) / 3
    local remaining = endAt - GetTime()

    -- 二段鞭可调延迟（改动二）：clipDelay 越大越早断鞭去放高优先级技能（erduanbian_yanchi）。
    -- 默认 0 = 现行手感（读满2跳、剩余<1跳才断）；上限 0.4s，仅影响 CLIP_OF 高优先级席位的断鞭时机。
    local clipDelay = LiuyueChrono:GetSpecConfig("clipDelay") or 0
    -- 剩余 < 1 跳(+可调延迟) → 第 2 跳已完成，可以断鞭
    if remaining < tickInterval + clipDelay then
        return "clip"
    end
    return "wait"
end

-- ============================================================
-- 暗牧固定起手：推荐（武装/重置 OpenerArm/OpenerReset 已前置到事件处理器之前）
-- ============================================================

-- 推荐当前起手套位；未激活返回 nil（回落常规优先级）。
-- 序列步直接返回宏席位（自带 [nochanneling]，渊引导期自动挡住后续，引导结束才续）；
-- 尾段自调节：灭CD未就绪用鞭笞填，就绪即收手灭（读满2跳可断鞭）。
-- 只认本人身上的真实增益，手动开的戒指也有效。鞭笞不可用时保留震爆，避免远距离空转。
function Flow.HasteOverlap()
    return (CS:GetBuff("player",1334288,"HELPFUL") or 0) > 0
        and ((CS:GetBuff("player",2825,"HELPFUL") or 0)>0 or (CS:GetBuff("player",32182,"HELPFUL") or 0)>0)
        and SkillOn(S.MindFlay) and Learned(S.MindFlay) and IsFlayRange("target")
        and (not IsUsableSpell or IsUsableSpell(S.MindFlay))
        and Util.CD(S.MindFlay,CS:GetSpellCD(S.GCD) or 0)<=Util.CastWindow()
end

local function OpenerRecommend(CastWindow, SWDCD, now)
    if not openerActive or openerIdx < 1 then return nil end
    if now-openerStartTime > OPENER_TOTAL_TIMEOUT or now-openerStepTime > OPENER_STEP_TIMEOUT then
        openerActive, openerIdx = false, 0
        return nil
    end
    local autoSWD = LiuyueChrono:GetSpecConfig("autoSWD") ~= false and SkillOn(S.ShadowWordDeath)
    local cd = CS:GetSpellCD(S.GCD) or 0
    -- 连续跳过未学、关闭、黑名单和冷却中的步骤，不在下一个同样不可用的技能上卡住。
    while openerIdx <= OPENER_SEQ_LEN do
        local step = OPENER_SEQ[openerIdx]
        local id = step.id
        if step.burst then
            if APL:IsBossFight() and OfferShadowBurst(now) then return BURST_MACRO end
        elseif id and SkillOn(id)
            and (id ~= S.MindBlast or not Flow.HasteOverlap())
            and (id ~= S.ShadowWordDeath or autoSWD)
            and (id ~= S.ShadowFiend or (LiuyueChrono:GetSpecConfig("autoShadowFiend") and APL:IsBossFight() and Util.SceneBurstOK()))
            and (id ~= S.ShadowWordAbyss or (not IsYuanBlacklisted("target") and Util.CD(id, cd) <= CastWindow))
            and (not step.cdAdvance or Util.CD(id,cd) <= CastWindow) then
            if UnitCastingInfo("player") == (Util.SpellName(id) or step.name) then return -761 end
            if id ~= S.MindBlast or Util.CD(id,cd) <= CastWindow then return step.seat end
        end
        openerIdx, openerStepTime = openerIdx+1, now
    end
    if not autoSWD or (SWDCD > CastWindow and not SkillOn(S.MindFlay)) then
        openerActive, openerIdx = false, 0
        return nil
    end
    if SWDCD > CastWindow then return S.MindFlay end
    local clip = ClipDecision()
    if clip ~= "none" and (not P5SuitActive or clip ~= "clip") then return -761 end
    local seat = IsSpellKnown(S.InnerFocus) and Util.CD(S.InnerFocus,cd) <= CastWindow and S.InnerFocus or S.ShadowWordDeath
    return clip == "clip" and CLIP_OF[seat] or seat
end

local SHADOW_GUARDIAN_NPC = "34014"

local function IsSanctumSentry(guid)
    return guid and guid:match("^Creature%-%d+%-%d+%-%d+%-%d+%-(%d+)%-") == SHADOW_GUARDIAN_NPC
end

local function PrioritizeFirstAbyss(encounter, targetName, combatAge, abyssCD, window, blacklisted)
    return (encounter == 757 or (encounter == 754 and targetName == "巨兽二型"))
        and combatAge >= 0 and combatAge < 14 and abyssCD <= window and not blacklisted
end

local sanctumNames = { "圣所警卫" }
local shadowDotUnits = { "focus", "mouseover" }
for i = 1, 5 do shadowDotUnits[#shadowDotUnits + 1] = "boss" .. i end
for i = 1, 4 do shadowDotUnits[#shadowDotUnits + 1] = "party" .. i .. "target" end
for i = 1, 25 do shadowDotUnits[#shadowDotUnits + 1] = "raid" .. i .. "target" end
local SANCTUM_TOUCH_BASE = -31000

local function FindSanctumTouch(vtName, gcd, refreshWindow)
    local targetGUID = UnitGUID("target")
    local seen = {}
    for i, unit in ipairs(shadowDotUnits) do
        local guid = UnitGUID(unit)
        if guid ~= targetGUID and IsSanctumSentry(guid) and not seen[guid] then
            if UnitCanAttack("player", unit) and not UnitIsDead(unit)
                and IsSpellInRange(vtName, unit) == 1 and Util.HPPercent(unit) > 20 then
                seen[guid] = true
                if Util.Remain(CS:GetDebuffMine(unit, S.VampiricTouch), 15) - gcd <= refreshWindow then
                    return SANCTUM_TOUCH_BASE - i
                end
            end
        end
    end
end

local P7 = {
    samples = {},
    rules = {
        [649] = { map = 565, adds = {["克洛什·火拳"]=true,["召唤者沃尔姆"]=true,["盲眼先知"]=true,["疯狂的基戈尔"]=true} },
        [650] = { map = 565, gruul = true },
        [651] = { map = 544, magtheridon = true, adds = {["地狱火导魔者"]=true,["地狱火导魔师"]=true,["深渊燃魔"]=true} },
        [652] = { map = 532, adds = {["午夜"]=true,["猎手阿图门"]=true}, attumen = true },
        [653] = { map = 532, adds = {["吉拉·拜瑞巴克女伯爵"]=true,["卡翠欧娜·沃宁迪女伯爵"]=true,["克里斯宾·费伦斯伯爵"]=true,
            ["拉弗·德鲁格尔男爵"]=true,["杜萝希·米尔斯迪普女伯爵"]=true,["罗宾·达尼斯伯爵"]=true} },
        [656] = { map = 532, adds = {["星界光芒"]=true}, quickAdds = true },
        [657] = { map = 532, adds = {["基尔里克"]=true}, chain = true },
        [658] = { map = 532, elements = true, adds = {["被召唤的元素"]=true} },
        [662] = { map = 532, adds = {["无法安息的骷髅"]=true}, nightbane = true },
    },
    controls = { 9484, 9485, 10955, 118, 12824, 12825, 12826, 28271, 28272, 710, 18647, 3355, 14308, 14309, 6770, 2070, 11297, 51724 },
}

local P7_NAMES = {
    [649]="莫加尔大王",[650]="屠龙者格鲁尔",[651]="玛瑟里顿",[652]="猎手阿图门",
    [653]="莫罗斯",[654]="贞节圣女",[655]="歌剧院",[656]="馆长",[657]="特雷斯坦·邪蹄",
    [658]="埃兰之影",[659]="虚空幽龙",[661]="玛克扎尔王子",[662]="夜之魇",[3762]="特里斯·黯血王子",
}
local P7_ID = {["格鲁尔"]=650,["午夜"]=652,["Prince Tenris Mirkblood"]=3762}
for id,name in pairs(P7_NAMES) do P7_ID[name]=id end
P7.rules[649].focusOnly = true
P7.rules[653].guests = true
P7.rules[655] = {map=532, adds={["罗密欧"]=true,["朱丽叶"]=true,["多萝茜"]=true,
    ["铁皮人"]=true,["稻草人"]=true,["胆小的狮子"]=true,["托托"]=true}}
for _,id in ipairs({654,659,661,3762}) do P7.rules[id]={map=532} end

P7.rules[654].maiden = true
P7.rules[655].opera = true

function P7.Encounter()
    local id = LiuyueChrono.currentEncounterID or 0
    if id >= 100000 then id = id-100000 end
    if id == 0 then id = P7_ID[UnitName("target")] end
    return id
end

function P7.Active()
    local id = P7.Encounter()
    local rule = P7.rules[id]
    if not rule or not UnitAffectingCombat("player") or not GetInstanceInfo
        or select(8,GetInstanceInfo()) ~= rule.map or LiuyueChrono:GetConfig("bossStratsEnabled")==false then return end
    local off = LiuyueChrono:GetConfig("disabledBosses")
    if off and (off[id] or off[id+100000] or off["shadow:"..id] or off["shadow:"..(id+100000)]
        or off[P7_NAMES[id]] or off[UnitName("target")]) then return end
    return rule
end

local function Controlled(unit)
    for _,id in ipairs(P7.controls) do
        if (CS:GetDebuff(unit,id,"HARMFUL") or 0) ~= 0 then return true end
    end
    return false
end

local function DotUnit(unit)
    local policy = LiuyueChrono.TargetPolicy
    return UnitExists(unit) and not UnitIsDead(unit) and UnitCanAttack("player",unit)
        and UnitAffectingCombat(unit) and not APL:IsDotIgnoredUnit(unit)
        and (not policy or policy:ShouldDot(UnitName(unit)))
end

function P7.AddPhase(rule, targetName)
    return rule and rule.magtheridon and targetName ~= "玛瑟里顿"
end

function P7.LongCastBlocked(rule, targetName)
    if not rule then return false end
    if P7.AddPhase(rule, targetName) then return true end
    if rule.chain and (targetName == "恶魔之链" or targetName == "恶魔小鬼") then return true end
    if rule.quickAdds and targetName=="星界光芒" then return true end
    if rule.focusOnly and targetName~="莫加尔大王" then return true end
    if rule.nightbane and targetName == "无法安息的骷髅" then return true end
    if not rule.gruul then return false end
    if Flow.gripAt and GetTime()-Flow.gripAt<7.5 then return true end
    return (UnitCastingInfo and UnitCastingInfo("target") == "大地冲击")
        or (CS:GetDebuff("player", 39187, "HARMFUL") or 0) ~= 0
        or (CS:GetDebuff("player", 33572, "HARMFUL") or 0) ~= 0
        or (CS:GetDebuff("player", 33652, "HARMFUL") or 0) ~= 0
end

function Flow.CanWeave(rule, id)
    -- 其他副本仅开放续病。明确关闭的 P7 规则不能借公共逻辑重新启用。
    if not rule then
        local enc = P7.Encounter()
        if id ~= S.DevouringPlague or P7.rules[enc] or not UnitAffectingCombat("player")
            or LiuyueChrono:GetConfig("bossStratsEnabled")==false then return false end
        local off = LiuyueChrono:GetConfig("disabledBosses")
        if off and (off[UnitName("target")] or (enc and (off[enc] or off[enc+100000]
            or off["shadow:"..enc] or off["shadow:"..(enc+100000)]))) then return false end
    end
    return LiuyueChrono:GetSpecConfig("shadowWeave") == true
        and not LiuyueChrono:GetSpecConfig("useOpener") and not LiuyueChrono:IsManualAOE()
        and APL:IsTargetBossUnit() and UnitGUID("target") and DotUnit("target")
        and not Controlled("target") and not IsYuanBlacklisted("target")
        and not P7.LongCastBlocked(rule,UnitName("target"))
end

-- 只展示计划，实际按键在读条期间仍是 -761。取消读条、转火或进入引导即失效。
function Flow.Preview()
    local id = Flow.planID
    if not id or UnitGUID("target")~=Flow.planGUID or GetTime()-Flow.planAt>4
        or UnitCastingInfo("player")~=Util.SpellName(S.ShadowWordAbyss)
        or UnitChannelInfo("player") or Util.CastingRemain()>Util.CastWindow()
        or not SkillOn(id) or not Flow.CanWeave(P7.Active(),id) or Flow.Mechanic(GetTime(),true)
        or (id==S.ShadowWordDeath and not Flow.SafeDeath()) then return end
    return id
end

function Flow.SafeDeath()
    return LiuyueChrono:GetSpecConfig("autoSWD")~=false
        and Util.HPPercent("player")>35
        and (P5SuitActive or (CS:GetBuff("player",S.ReaperMercy,"HELPFUL|PLAYER") or 0)~=0)
end

function Flow.Gap(now)
    local id = Flow.planID
    if SWALiftoffState~=1 or now-SWALiftoffTime>0.32 or UnitGUID("target")~=Flow.planGUID
        or Flow.Mechanic(now,true)
        or not Flow.CanWeave(P7.Active(),id) or not SkillOn(id) or not Learned(id)
        or IsSpellInRange(Util.SpellName(id),"target")~=1
        or (id==S.ShadowWordPain and (CS:GetDebuffMine("target",id) or 0)~=0)
        or (id==S.DevouringPlague and PlagueRemaining(now,0)>DP_PRE_SWA_LEAD)
        or (id==S.ShadowWordDeath and (not Flow.SafeDeath() or Util.CD(id,0)>Util.CastWindow())) then
        Flow.CancelPlan()
        return
    end
    if id==S.ShadowWordPain then
        -- 成功事件和交织第五层到达顺序不固定，窗口内等一次真实层数。
        local _, stacks = CS:GetBuff("player", S.ShadowWeaving, "HELPFUL|PLAYER")
        if (stacks or 0)<5 then return end
        Flow.Trace("升空推荐痛",now)
        return Flow.GAP_PAIN
    elseif id==S.ShadowWordDeath then
        Flow.Trace("升空推荐灭",now)
        return Flow.GAP_DEATH
    end
    Flow.Trace("升空推荐疫病",now)
    return Flow.GAP_PLAGUE
end

function Flow.RecentPlague(now,remaining)
    if lastDPCastTime<=0 or lastDPTargetGUID~=UnitGUID("target") then return false end
    if remaining>0 then return true end
    return dpExpires>0 and now-dpExpires<=1.5
end

function Flow.MaidenCast(unit,now,...)
    if not unit or (unit~="target" and not unit:match("^boss%d+$")) then return end
    if (Flow.alertAt and now-Flow.alertAt<5) or UnitName(unit)~="贞节圣女" then return end
    local rule = P7.Active()
    if not rule or not rule.maiden then return end
    local hit = UnitCastingInfo(unit)=="忏悔"
    for i=1,select("#",...) do
        local value=select(i,...)
        if value==29511 or value=="忏悔" then hit=true end
    end
    if hit and LiuyueChrono.Print then
        Flow.alertAt=now
        LiuyueChrono:Print("贞节圣女即将施放忏悔，注意站位和解控。")
    end
end

function Flow.Mechanic(now,busy)
    local encounter = P7.Encounter()
    if encounter~=650 and encounter~=654 then return false end
    local rule = P7.Active()
    if not rule then return false end
    if rule.maiden then return (CS:GetDebuff("player",29511,"HARMFUL") or 0)~=0 end
    if (CS:GetBuff("player",S.Dispersion,"HELPFUL") or 0)~=0 then return true end
    if busy or not LiuyueChrono:GetSpecConfig("gruulDispersion") then return false end
    local remaining = CS:GetDebuff("player",33572,"HARMFUL") or 0
    if Flow.gripAt and now-Flow.gripAt>7.5 then Flow.gripAt=nil end
    local age = Flow.gripAt and now-Flow.gripAt
    -- 石化之握每层都会刷新。以首次命中本人的事件为准，缺失时才读取光环。
    local danger = (age and age>=1.25 and age<=3.8) or (not age and remaining>0 and remaining<=5.4)
    if not danger or (CS:GetDebuff("player",33652,"HARMFUL") or 0)~=0
        or not Learned(S.Dispersion) or (CS:GetSpellCD(S.Dispersion) or 999)>0
        or (IsUsableSpell and not IsUsableSpell(S.Dispersion)) then return false end
    if Flow.dispersionAt and now-Flow.dispersionAt>0.8 and now-Flow.dispersionAt<8 then return false end
    if not Flow.dispersionAt or now-Flow.dispersionAt>=8 then Flow.dispersionAt=now end
    return true,S.Dispersion
end

function P7.WorthTouch(unit, guid, now, seconds, minimumHP)
    local hp = UnitHealth(unit)
    local sample = P7.samples[guid]
    if not sample then
        sample = { hp = hp, at = now }
        P7.samples[guid] = sample
    elseif now - sample.at >= 1.5 then
        local loss = sample.hp - hp
        sample.rate = loss > 0 and loss / (now - sample.at) or nil
        sample.hp, sample.at = hp, now
    end
    if sample.rate then return hp >= sample.rate * seconds end
    return Util.HPPercent(unit) >= minimumHP
end

-- P7 多目标名单只用于额外的单位宏，玩家指定的敌对焦点始终独立检查。
-- 对同一 GUID 最多检查一次。只缓存空结果，刚换目标或切换场景立即重算。
local touchScan = { seen={}, at=-1 }
local function CandidateTouch(rule, targetName, vtName, gcd, castTime, now, allowPain)
    if rule and (not rule.adds or rule.focusOnly or (rule.chain and targetName == "恶魔之链")) then return end
    local targetGUID = UnitGUID("target")
    if touchScan.rule == rule and touchScan.guid == targetGUID and now-touchScan.at < 0.12 then return end
    if rule and rule.attumen then
        local midnight = Util.FindUnitByName("午夜")
        local attumen = Util.FindUnitByName("猎手阿图门")
        if not midnight or not attumen or not DotUnit(midnight) or not DotUnit(attumen) then return end
    end
    local quick = rule and rule.quickAdds
    local painIndex, painGUID
    local seen = touchScan.seen
    for k in pairs(seen) do seen[k]=nil end
    local focus = UnitGUID("focus")
    for i=rule and 2 or 3,rule and #shadowDotUnits or 7 do
        local unit = shadowDotUnits[i]
        local guid = UnitGUID(unit)
        if guid and guid ~= targetGUID and guid ~= focus and not seen[guid] then
            seen[guid]=true
            local name = UnitName(unit)
            if (not rule or rule.adds[name]) and DotUnit(unit) and IsSpellInRange(vtName,unit)==1 then
                local remaining = Util.Remain(CS:GetDebuffMine(unit,S.VampiricTouch),15)-gcd
                if remaining<=castTime then
                    if P7.WorthTouch(unit,guid,now,castTime+(quick and 5 or 8),quick and 55 or 45)
                        and not Controlled(unit) then return SANCTUM_TOUCH_BASE-i end
                elseif allowPain and not painIndex and remaining>castTime+1.5
                    and ((rule.chain and name=="基尔里克") or (rule.opera and (name=="罗密欧" or name=="朱丽叶")))
                    and CS:GetDebuffMine(unit,S.ShadowWordPain)==0
                    and P7.WorthTouch(unit,guid,now,12,65) and not Controlled(unit)
                    and IsSpellInRange(Util.SpellName(S.ShadowWordPain),unit)==1 then
                    painIndex,painGUID=i,guid
                end
            end
        end
    end
    -- 先保所有合格目标的触。重复预览时保持同一席位，光环迟迟不可见时让出主循环。
    if painIndex then
        Flow.addOffers=Flow.addOffers or {}
        local offered = Flow.addOffers[painGUID]
        if not offered or now-offered>=3 then
            Flow.addOffers[painGUID]=now
            return Flow.ADD_PAIN-painIndex
        end
        if now-offered<0.4 then return Flow.ADD_PAIN-painIndex end
    end
    touchScan.rule,touchScan.guid,touchScan.at = rule,targetGUID,now
end

-- 按群体键或开启 P7 智能灼烧时检查候选群体，实际命中不足时暂停智能推荐。
-- 法术只伤及中心旁的敌人。先检查名单内的其他活动单位和控场。
local searScan = {seen={}, at=-1}
local function PackReady(rule, name, now)
    if not rule or not (rule.guests or rule.chain or rule.nightbane or rule.magtheridon or rule.elements) then return false end
    if rule.chain and name ~= "特雷斯坦·邪蹄" and name ~= "基尔里克" and name ~= "恶魔小鬼" then return false end
    if rule.nightbane and name ~= "无法安息的骷髅" then return false end
    if rule.elements and name ~= "埃兰之影" and not rule.adds[name] then return false end
    if rule.guests and name ~= "莫罗斯" and not rule.adds[name] then return false end
    if rule.magtheridon and not rule.adds[name] then return false end
    local guid = UnitGUID("target")
    local smart = LiuyueChrono:GetSpecConfig("p7SmartSear") and not LiuyueChrono:IsManualAOE()
    if searScan.rule == rule and searScan.guid == guid and searScan.smart == smart and now-searScan.at < 0.12 then return searScan.ready end
    searScan.smart=smart
    searScan.rule,searScan.guid,searScan.at,searScan.ready,searScan.unsafe = rule,guid,now,false,true
    local seen, count = searScan.seen, 0
    for k in pairs(seen) do seen[k]=nil end
    local function check(unit)
        if not UnitExists(unit) or UnitIsDead(unit) or not UnitCanAttack("player",unit) then return true end
        local id, other = UnitGUID(unit), UnitName(unit)
        if not id or seen[id] then return true end
        seen[id]=true
        if rule.chain and other=="恶魔之链" then return false end
        if smart and not rule.adds[other] and Controlled(unit) then return false end
        if rule.adds[other] or (rule.chain and other=="恶魔小鬼") then
            if not UnitAffectingCombat(unit) or Controlled(unit) then return false end
            local policy = LiuyueChrono.TargetPolicy
            if id ~= guid and not APL:IsAOEIgnoredUnit(unit) and (not policy or policy:CountsForAoe(other))
                and IsSpellInRange("精神灼烧",unit)==1 then count=count+1 end
        end
        return true
    end
    if not check("target") then return false end
    for unit in pairs(APL.activePlates or {}) do if not check(unit) then return false end end
    for _,unit in ipairs(shadowDotUnits) do if not check(unit) then return false end end
    searScan.unsafe = false
    searScan.ready = count >= (rule.chain and 4 or 3)
    return searScan.ready
end

local function SmartSear(rule, targetName, now)
    if LiuyueChrono:IsForceSingle()
        or (Flow.searRetry and now<Flow.searRetry) or not PackReady(rule,targetName,now) then return false end
    local policy = LiuyueChrono.TargetPolicy
    return UnitAffectingCombat("target") and not APL:IsAOEIgnoredUnit("target") and not Controlled("target")
        and (not policy or policy:CountsForAoe(targetName))
        and IsSpellInRange(Util.SpellName(S.MindSear),"target")==1
end

local function GloveState(reason,now)
    if Flow.gloveReason~=reason then
        Flow.gloveReason=reason
        Flow.Trace(reason,now)
    end
end

local function ShadowEquipment(rule,hold,now)
    if not UnitAffectingCombat("player") then return end
    if not LiuyueChrono:GetSpecConfig("autoBurst") or LiuyueChrono:GetSpecConfig("enableAutoBurst")==false then
        gloveSince,gloveAttempt=nil,nil
        return GloveState("爆发已关",now)
    end
    if hold or not APL:IsBossFight() or not UnitExists("target")
        or not UnitCanAttack("player","target") or UnitIsDead("target") or ChannelInfo() then
        return GloveState("装备等待首领或施法结束",now)
    end
    local aux = LiuyueChrono.AuxManager
    if not aux or not Util.SceneBurstOK() then return GloveState("场景禁止装备",now) end
    local gcd = Util.GCDCover(CS:GetSpellCD(S.GCD))
    local ready = SkillOn(S.ShadowWordAbyss) and not IsYuanBlacklisted("target")
        and Util.CD(S.ShadowWordAbyss,gcd)<=3
    local vt = CS:GetDebuff("target",S.VampiricTouch,"HARMFUL|PLAYER")
    local prepared = vt ~= 0 or not SkillOn(S.VampiricTouch) or UnitCastingInfo("player")=="吸血鬼之触"
    local align = (prepared and ready) or now < postAbyssDeathUntil
        or (LiuyueChrono:IsManualAOE() and rule and PackReady(rule,UnitName("target"),now))
    -- 给就绪的渊留出按键，未响应的装备不能反复占用窗口。
    local imminent = ready and prepared and Util.CD(S.ShadowWordAbyss,gcd)<=Util.CastWindow()
    if not imminent then Flow.equipAt=nil end
    if Flow.equipAt and now-Flow.equipAt>=0.55 and now-Flow.equipAt<3 then return end
    local item = aux:CheckEquipment("shadow",align)
    if item then
        if imminent and (not Flow.equipAt or now-Flow.equipAt>=3) then Flow.equipAt=now end
        GloveState("饰品或戒指优先",now)
        return item
    end
    local gloveCD = LiuyueChrono:IsGlovesEnabled() and CS:GetGlovesCD()
    if gloveCD~=0 then
        gloveSince,gloveAttempt=nil,nil
        return GloveState(not gloveCD and "手套已关" or (gloveCD==999 and "手套无可用效果" or "手套冷却中"),now)
    end
    if not APL:IsTargetBossUnit() then return GloveState("手套等待首领目标",now) end
    gloveSince = gloveSince or now
    local life = Util.TargetDeadTime()
    local limit = math.min(8,tonumber(LiuyueChrono:GetConfig("glovesHoldMax")) or 8)
    local specWindow = align or now-gloveSince>=limit or (life>0 and life<=12)
    if not specWindow and ready then return GloveState("手套等待渊",now) end
    -- 客户端报告手套就绪但使用失败时，让常规输出继续。
    if gloveAttempt and now-gloveAttempt>=0.9 and now-gloveAttempt<4 then return GloveState("手套等待重试",now) end
    local seat = aux:CheckGloves(true,specWindow)
    if seat and imminent and (not Flow.equipAt or now-Flow.equipAt>=3) then Flow.equipAt=now end
    if seat and (not gloveAttempt or now-gloveAttempt>=4) then gloveAttempt=now end
    GloveState(seat and "推荐手套" or (Util.CastingRemain()>Util.CastWindow() and "手套等待读条" or "手套等待冷却计划或嗜血结束"),now)
    return seat
end

local function DecidePriority(p7Rule, p7HoldAbyss)
    local CastWindow = Util.CastWindow()
    local isCombat = UnitAffectingCombat("player")
    local inBossFight = APL:IsBossFight()
    local GCD = CS:GetSpellCD(S.GCD) or 0
    local now = GetTime()

    local autoBurst = LiuyueChrono:GetSpecConfig("autoBurst") and LiuyueChrono:GetSpecConfig("enableAutoBurst")~=false
    local autoShadowFiend = LiuyueChrono:GetSpecConfig("autoShadowFiend")
    -- 灭开关（autoSWD）：关闭后常规优先级不再推灭（P0升空快照 / P0.6死神慈悲），需手动施放
    local autoSWD = LiuyueChrono:GetSpecConfig("autoSWD") ~= false
    -- 移动填充开关（改动三）：移动中读条/引导放不出，改推瞬发疫病/痛/灭，避免按钮变死
    local moveFiller = LiuyueChrono:GetSpecConfig("moveFiller") ~= false

    -- 施法中调整 GCD（读条剩余时间计入公共冷却）
    local targetTTD = isCombat and Util.TargetDeadTime() or 0
    local castingSpellName = UnitCastingInfo("player")
    -- 10-03 修双目标断渊：记录是否来自「读条栏」(UnitCastingInfo 非nil)。暗牧的读条技能只有
    -- 震爆/触/渊三者，下方 MB/触 两分支消费后，读条栏剩余的任何名字必是渊的读条——自定义渊
    -- 名字失配致 castingSpellName ~= swnName 时也能凭此锁住硬护栏，防焦点鞭笞/焦点DOT席位
    -- 在渊读条期漏出打断读条
    local fromCastBar = castingSpellName ~= nil
    if castingSpellName then
        GCD = Util.GCDCover(GCD)
    else
        castingSpellName = ChannelInfo()
    end
    if targetTTD>0 then targetTTD=math.max(0.01,targetTTD-GCD) end
    local currentCrit = GetSpellCritChance(6) or 0
    -- 多目标DOT开关：关闭后不维护焦点dot（含渊引导焦点切换），始终只打主目标
    local smartMultiDot = LiuyueChrono:GetSpecConfig("smartMultiDot") and not LiuyueChrono:IsForceSingle()
    local encounterID = LiuyueChrono.currentEncounterID
    local sceneEnabled = isCombat and LiuyueChrono:GetConfig("bossStratsEnabled")
    local p7Target = p7Rule and UnitName("target")
    local p7AddPhase = P7.AddPhase(p7Rule, p7Target)
    local p7DotMode = p7Rule and p7Rule.adds and smartMultiDot and not LiuyueChrono:IsForceSingle()
    local sanctumScene = sceneEnabled and encounterID == 750
    local sanctumMultiDot = sanctumScene and smartMultiDot and not LiuyueChrono:IsForceSingle()
    -- 焦点可维护判定（对齐兽王猎/恶魔术焦点保持逻辑）：30码射程内 + 血量>8%
    -- （防超距焦点触反复推荐施放失败卡按钮、防快死目标浪费dot）
    local focusMaintainable = smartMultiDot and DotUnit("focus") and IsSpellInRange(Util.SpellName(S.VampiricTouch) or "吸血鬼之触", "focus") == 1
        and Util.HPPercent("focus") > 8
    local targetPolicy = LiuyueChrono.TargetPolicy
    local hasFocus = not sanctumScene and focusMaintainable and UnitGUID("focus") ~= UnitGUID("target")
        and (not targetPolicy or targetPolicy:IsKologarnPart("focus"))
    -- 实验（默认关，设置→战斗设置 可开）：多目标 DOT 排序——
    -- 焦点价值（BOSS/精英/血量）明显低于主目标时，不值得为它切目标补 DOT。
    if hasFocus then
        local V2 = LiuyueChrono.V2
        if V2 and V2.Get and V2:Get("aux", "dotSort") then
            local tScore = V2.Aux:EnemyScore("target")
            local fScore = V2.Aux:EnemyScore("focus")
            if fScore + 120 < tScore then hasFocus = false end
        end
    end
    -- 焦点痛保险锁门控：距上次推荐焦点痛不足 FOCUS_PAIN_RECAST_LOCK 秒则本轮不推焦点痛（防读不回来时刷屏顶死主循环）
    local focusPainReady = (now - lastFocusPainRecTime) >= FOCUS_PAIN_RECAST_LOCK
    local _, SWStack = CS:GetBuff("player", S.ShadowWeaving, "HELPFUL|PLAYER")
    SWStack = SWStack or 0
    local ReaperDur = math.max(Util.Remain(CS:GetBuff("player", S.ReaperMercy, "HELPFUL|PLAYER"), 8) - GCD, 0)
    local VTouchDur = math.max(Util.Remain(CS:GetDebuff("target", S.VampiricTouch, "HARMFUL|PLAYER"), 15) - GCD, 0)
    -- 焦点痛/触改用 GetDebuffMine（不靠 |PLAYER，空施法者也算自己的）：本服用 [@focus] 宏打到焦点的痛/触
    -- 施法者字段常为空 → 带 |PLAYER 恒读 0 → FocusPainDur 恒 0 → P1.6 每帧重推焦点痛、把渊/触/震爆整条主循环
    -- 顶死（用户「一直重复上痛、焦点痛覆盖主目标」根因）。与噬灵疫病同源同修法（见 CombatState:GetDebuffMine）。
    local FocusVTDur = hasFocus and math.max(Util.Remain(CS:GetDebuffMine("focus", S.VampiricTouch), 15) - GCD, 0) or 0
    local PainDur = math.max(Util.Remain(CS:GetDebuff("target", S.ShadowWordPain, "HARMFUL|PLAYER"), 24) - GCD, 0)
    local FocusPainDur = hasFocus and math.max(Util.Remain(CS:GetDebuffMine("focus", S.ShadowWordPain), 24) - GCD, 0) or 0
    local DPDur = PlagueRemaining(now,GCD)
    local SWDCD = Util.CD(S.ShadowWordDeath, GCD)
    local SWACD = Util.CD(S.ShadowWordAbyss, GCD)
    local VTouchCT = (select(4, GetSpellInfo(S.VampiricTouch)) or 1500) / 1000
    local vtName = Util.SpellName(S.VampiricTouch) or "吸血鬼之触"
    local mbName = Util.SpellName(S.MindBlast) or "心灵震爆"

    if castingSpellName == mbName then
        isCombat = true
        -- 这发震爆落地会加一层交织，先预支，别为凑 5 层多等一发
        SWStack = math.min(5, SWStack + 1)
    elseif castingSpellName == vtName then
        -- 触已经在路上了，按「刚上完」算，别重复上
        VTouchDur = 15
        FocusVTDur = 15
        SWStack = math.min(5, SWStack + 1)
    elseif fromCastBar then
        return -761
    end

    -- 暗影形态（最高优先级，无论战斗/读条/引导）
    -- -1 哨兵视为形态在身，避免无脑重开
    local shadowformRaw = CS:GetBuff("player", S.Shadowform, "HELPFUL|PLAYER")
    if shadowformRaw == 0 and Learned(S.Shadowform) then
        return S.Shadowform
    end

    -- 补buff（战斗外，缺了或剩余<10分钟时补，不需要目标）
    if not isCombat then
        local ifDur = Util.Remain(CS:GetBuff("player", S.InnerFire, "HELPFUL|PLAYER"), 999)
        if ifDur < 600 and Learned(S.InnerFire) then
            return S.InnerFire
        end
        local veDur = Util.Remain(CS:GetBuff("player", S.VampiricEmbrace, "HELPFUL|PLAYER"), 999)
        if veDur < 600 and Learned(S.VampiricEmbrace) then
            return S.VampiricEmbrace
        end
        local spDur = math.max(Util.Remain(CS:GetBuff("player", S.Spirit, "HELPFUL"), 999),
            Util.Remain(CS:GetBuff("player", S.SpiritAlt, "HELPFUL"), 999))
        if spDur < 600 and Learned(S.Spirit) then
            return S.Spirit
        end
        if UnitExists("target") and UnitCanAttack("player", "target") and not Moving() and SkillOn(S.MindBlast) and not Flow.HasteOverlap() then
            return S.MindBlast
        end
    end

    if not UnitExists("target") or not UnitCanAttack("player", "target") or UnitIsDead("target") then
        return S.StartAttack
    end

    local moving = Moving()
    local canDot = not targetPolicy or targetPolicy:ShouldDot(UnitName("target"),"target")
    local targetCanTick = canDot and (targetTTD <= 0 or targetTTD >= VTouchCT+3)
    local targetCanKeepPain = canDot and (targetTTD <= 0 or targetTTD >= 9)
    local canUseDeath = autoSWD and SkillOn(S.ShadowWordDeath) and SWDCD <= CastWindow
        and (not p7Rule or Util.HPPercent("player")>35)
    local afterAbyss = now < postAbyssDeathUntil
    local timedDeath = canUseDeath and (P5SuitActive or ReaperDur > 0 or (afterAbyss and not p7Rule))
    local canUsePlague = canDot and SkillOn(S.DevouringPlague)
        and (lastDPTargetGUID ~= UnitGUID("target") or now-lastDPCastTime > DP_RECAST_LOCK)
    local canUseTouch = SkillOn(S.VampiricTouch)
    local canUseAbyss = SWACD<=CastWindow and SkillOn(S.ShadowWordAbyss) and not p7HoldAbyss and not IsYuanBlacklisted("target")
    local canUseSear = LiuyueChrono:GetSpecConfig("autoMindSear") ~= false and SkillOn(S.MindSear)
    local canPain = SkillOn(S.ShadowWordPain)
    local canFlay = SkillOn(S.MindFlay) and IsFlayRange("target")
    local canBlast = SkillOn(S.MindBlast) and castingSpellName ~= mbName and Util.CD(S.MindBlast,GCD) <= CastWindow
        and not Flow.HasteOverlap()
    local manualSear = canUseSear and LiuyueChrono:IsManualAOE()
    local searReady = canUseSear and Util.CD(S.MindSear,GCD)<=CastWindow and not castingSpellName
    local burstWindow = inBossFight and isCombat and not p7AddPhase and not p7HoldAbyss
    local canFiend = autoShadowFiend and autoBurst and burstWindow and SkillOn(S.ShadowFiend)
        and (targetTTD<=0 or targetTTD>10) and Util.CD(S.ShadowFiend,GCD)<=CastWindow and Util.SceneBurstOK()

    if p7Rule and p7Rule.chain and p7Target == "恶魔之链" then
        if canUseDeath then return S.ShadowWordDeath end
        if not moving and canBlast then return S.MindBlast end
        if not moving and canFlay and not castingSpellName then return S.MindFlay end
        return -761
    end
    if moving and isCombat then
        if not moveFiller then return -761 end
        if timedDeath then return S.ShadowWordDeath end
        if canUsePlague and DPDur <= DP_RECAST_LEAD then return S.DevouringPlague end
        if canPain and targetCanKeepPain and SWStack==5 and PainDur<=0 then return S.ShadowWordPain end
        if canUseDeath then return S.ShadowWordDeath end
        return -761
    end

    if manualSear and searReady and p7Rule then
        if PackReady(p7Rule,p7Target,now) then return S.MindSear end
        if searScan.rule==p7Rule and searScan.guid==UnitGUID("target") and searScan.unsafe then manualSear=false end
    end
    if p7Rule and not manualSear and searReady and not moving and LiuyueChrono:GetSpecConfig("p7SmartSear")
        and (p7HoldAbyss or not canUseAbyss or not APL:IsTargetBossUnit())
        and (p7HoldAbyss or not targetCanTick or ((not canUseTouch or VTouchDur>VTouchCT+2)
            and (not canUsePlague or DPDur>2) and (not canPain or PainDur>3)))
        and SmartSear(p7Rule,p7Target,now) then return S.MindSear end
    if not targetCanTick then
        if manualSear and searReady then return S.MindSear end
        if canUseDeath then return S.ShadowWordDeath end
        if canUsePlague and DPDur <= DP_RECAST_LEAD then return S.DevouringPlague end
        if canBlast and (targetTTD<=0 or targetTTD>VTouchCT) then return S.MindBlast end
        if canFlay and not castingSpellName then return S.MindFlay end
        return -761
    end

    local singleAbyss = canUseAbyss and not manualSear
    local abyssThreshold = (select(4,GetSpellInfo(S.ShadowWordAbyss)) or 2000)/1000
        + 0.6 + 6/(1+(UnitSpellHaste("player") or 0)/100)
    local timeForAbyss = targetTTD<=0 or targetTTD>abyssThreshold
    local preferFirstAbyss = singleAbyss and sceneEnabled and shadowCombatStart
        and PrioritizeFirstAbyss(encounterID,UnitName("target"),now-shadowCombatStart,SWACD,CastWindow,false)
    local firstP7 = p7Rule and lastAbyssAt==0 and singleAbyss and timeForAbyss
        and burstWindow and APL:IsTargetBossUnit() and (targetTTD<=0 or targetTTD>10)
    local preOpener = p7Rule and Flow.preSuccess and now-Flow.preSuccess<=10
        and Flow.preGUID==UnitGUID("target") and burstWindow and not manualSear
        and APL:IsTargetBossUnit() and targetCanKeepPain
    local firstWindow = preferFirstAbyss or firstP7 or preOpener

    -- 保留五层痛的快照。首轮若四层、触和病均在，渊本身可以补到五层。
    -- 默认保留升空保护。仅在开启升空衔接时预选一个同目标瞬发。
    if firstP7 and canBlast and SWStack==0 and VTouchDur<=0 and DPDur<=0 then return S.MindBlast end
    if firstWindow and canFiend then return S.ShadowFiend end
    if preOpener and canPain and PainDur<=0 and SWStack>=5 then return S.ShadowWordPain end
    if firstWindow and canUseTouch and VTouchDur==0 then return S.VampiricTouch end

    -- 渊前衔接由当前目标的三个减益决定。仅在病刚掉或正要掉时允许跨过常规补病分支。
    local abyssReady = singleAbyss and timeForAbyss and (SWStack>=5
        or (firstP7 and SWStack==4 and VTouchDur>VTouchCT and DPDur>0))
    local threshold = abyssThreshold+SWACD
    local weave = abyssReady and Flow.CanWeave(p7Rule, S.DevouringPlague)
    local weavePain = p7Rule and weave and targetCanKeepPain and canPain and PainDur<=0
        and (firstP7 or (lastAbyssAt>0 and DPDur>threshold and VTouchDur>threshold))
    local weavePlague = weave and SWStack>=5 and canUsePlague and Learned(S.DevouringPlague)
        and IsSpellInRange(Util.SpellName(S.DevouringPlague),"target")==1
        and PainDur>threshold and VTouchDur>threshold and DPDur<=math.min(DP_PRE_SWA_LEAD,threshold)
        and (DPDur>0 or Flow.RecentPlague(now,DPDur))
    local weaveDeath = p7Rule and weave and lastAbyssAt>0 and canUseDeath and timedDeath
        and PainDur>threshold and VTouchDur>threshold and DPDur>threshold and Flow.SafeDeath()

    if p7Rule and afterAbyss and not manualSear then
        if canPain and targetCanKeepPain and PainDur<=0 and SWStack>=5 then return S.ShadowWordPain end
        if canUseTouch and VTouchDur<=VTouchCT then return S.VampiricTouch end
        if canUsePlague and DPDur<=DP_RECAST_LEAD then return S.DevouringPlague end
    end
    if (timedDeath and not weavePain and not weavePlague and not weaveDeath)
        or (firstP7 and canUseDeath and SWStack<4) then return S.ShadowWordDeath end
    if canUseTouch and VTouchDur>0 and VTouchDur<=VTouchCT then return S.VampiricTouch end
    if burstWindow and autoBurst and VTouchDur>VTouchCT and not castingSpellName and OfferShadowBurst(now) then
        return BURST_MACRO
    end
    if canUsePlague and DPDur<=DP_RECAST_LEAD and not weavePlague then return S.DevouringPlague end

    if targetCanKeepPain and not manualSear then
        if canPain and PainDur<=0 and not preferFirstAbyss and not weavePain
            and (SWStack>=5 or (targetTTD>0 and targetTTD<25 and SWStack>=3 and not abyssReady)) then
            return S.ShadowWordPain
        elseif canPain and PainDur>0 and SWStack==5 and currentCrit>PainCritRecorded+1 and not abyssReady then
            return S.ShadowWordPain
        end
        if canFlay and PainDur>0 and PainDur<2.5 then
            local firstTick = 1/(1+(UnitSpellHaste("player") or 0)/100)
            if PainDur>firstTick+CastWindow then return S.MindFlay end
        end
    end

    if abyssReady then
        local refresh = canUsePlague and DPDur<=math.min(DP_PRE_SWA_LEAD,threshold)
        if refresh and not weavePlague then return S.DevouringPlague end
        if canUseTouch and VTouchDur<=math.min(threshold,11) then return S.VampiricTouch end
        if PainDur>0 and PainDur<=threshold then
            if canFlay then
                if painWaitFrom==0 or PainDur>painWaitDur+1 or now-painWaitFrom>PAIN_WAIT_RESET then
                    painWaitFrom,painWaitDur = now,PainDur
                end
                if now-painWaitFrom<=PAIN_WAIT_LOCK then return S.MindFlay end
            end
            if canPain and SWStack>=5 then return S.ShadowWordPain end
        end
        if weavePain or weavePlague or weaveDeath then
            Flow.planID = weavePain and S.ShadowWordPain or (weavePlague and S.DevouringPlague or S.ShadowWordDeath)
            Flow.planGUID,Flow.planAt = UnitGUID("target"),now
        end
        return S.ShadowWordAbyss
    end

    if canFiend then return S.ShadowFiend end
    if canUseTouch and (not manualSear or targetTTD<=0 or targetTTD>=12) and VTouchDur<=VTouchCT then
        return S.VampiricTouch
    end
    if manualSear and searReady then return S.MindSear end
    if firstP7 and SWStack<4 and canBlast then return S.MindBlast end

    -- 焦点优先于名单中其他副目标。开场和渊转好前先保主目标。
    local secondary = not manualSear and not firstP7 and not (singleAbyss and SWStack>=4)
    if hasFocus and secondary and (FocusVTDur<=VTouchCT or FocusPainDur<3
        or currentCrit>FocusPainCritRecorded+1) and not Controlled("focus") then
        if canUseTouch and FocusVTDur<=VTouchCT then return S.VampiricTouch+FOCUS_OFFSET end
        if canPain and SWStack==5 and focusPainReady and (FocusPainDur==0 or currentCrit>FocusPainCritRecorded+1) then
            return S.ShadowWordPain+FOCUS_OFFSET
        end
        if FocusPainDur>0 and FocusPainDur<3 and SkillOn(S.MindFlay) and IsFlayRange("focus") and not castingSpellName then
            return S.MindFlay+FOCUS_OFFSET
        end
    end
    local sanctumPack = sanctumMultiDot and UnitName("target")=="欧尔莉亚" and APL:CountNamedUnits(sanctumNames)>=4
    if canUseTouch and not castingSpellName and secondary then
        local seat
        if p7DotMode then
            seat = CandidateTouch(p7Rule,p7Target,vtName,GCD,VTouchCT,now,canPain and SWStack==5)
        elseif sanctumPack then
            seat = FindSanctumTouch(vtName,GCD,VTouchCT)
        elseif smartMultiDot and inBossFight and sceneEnabled and not P7.rules[P7.Encounter()] then
            seat = CandidateTouch(nil,nil,vtName,GCD,VTouchCT,now)
        end
        if seat then return seat end
    end
    if sanctumPack and searReady then return S.MindSear end

    -- 首轮完整引导后，主副目标维护、限时灭和暗影魔仍在填充之前。
    local flayReady = canFlay and Util.CD(S.MindFlay,GCD)<=CastWindow
    if afterAbyss and p7Rule and canUseDeath and not canBlast
        and not (Flow.fillUntil and now<Flow.fillUntil) and not castingSpellName then return S.ShadowWordDeath end
    if flayReady and p7Rule and Flow.fillUntil and now<Flow.fillUntil and not castingSpellName
        and (targetTTD<=0 or targetTTD>3) and (not canUseTouch or VTouchDur>VTouchCT+1)
        and (not canUsePlague or DPDur>1) and (not canPain or PainDur>2.5) then
        Flow.Trace("首渊后推荐鞭笞",now)
        return S.MindFlay
    end
    local flayFiller = canFlay and LiuyueChrono:GetSpecConfig("preferMindFlay")
        and (CS:GetBuff("player",57669,"HELPFUL") or 0)>3
    if canBlast and not preferFirstAbyss and not flayFiller then return S.MindBlast end
    if flayReady then
        -- 触、震爆尾部可预排。满鞭尾部仅提前显示带 nochanneling 的同一技能，不提前掐末跳。
        local tail = fromCastBar and Util.CastingRemain()<=CastWindow
        if castingSpellName and not fromCastBar then
            local channel,_,finish = ChannelInfo()
            tail = channel==Util.SpellName(S.MindFlay) and finish and finish>now and finish-now<=CastWindow
        end
        if tail or (not castingSpellName and now>=MFLockUntil) then
            Flow.Trace(tail and "尾部预排鞭笞" or "推荐鞭笞",now)
            return S.MindFlay
        end
    end
    if canBlast then return S.MindBlast end
    if canUseDeath and not castingSpellName then return S.ShadowWordDeath end
    return -761
end

-- ============================================================
-- 主回调：优先级 + 断鞭管理
-- ============================================================
local function GetNextSpell()
    -- 暗牧固定起手：先武装（目标进战后锁定）再推荐；激活时直接返回起手套位，
    -- 绕过常规优先级与断鞭/慈悲后处理（避免 P0 升空窗口、慈悲替换专注、CQS 渊护栏打乱固定序列）
    local now = GetTime()
    -- 10-03「暗牧起手序列」开关：开启才武装；战斗中途关闭则立即退出起手、回落常规优先级
    if UnitAffectingCombat("player") then
        shadowCombatStart = shadowCombatStart or now
    else
        shadowCombatStart = nil
    end
    local locked,action = ProtectedCast()
    if locked then return action or -761 end
    if Flow.planID then Flow.CancelPlan() end
    if not shadowCombatStart then gloveSince,gloveAttempt=nil,nil end
    local p7Rule = P7.Active()
    local activeEncounter = shadowCombatStart and (LiuyueChrono.currentEncounterID or 0)
    if activeEncounter ~= P7.current then
        P7.samples = {}
        touchScan.at, searScan.at = -1,-1
        P7.current = activeEncounter
    end
    local targetName = p7Rule and UnitName("target")
    local p7HoldAbyss = P7.LongCastBlocked(p7Rule, targetName)
    local equipment = ShadowEquipment(p7Rule,p7HoldAbyss,now)
    if equipment then return equipment end
    if P7.AddPhase(p7Rule, targetName) or not LiuyueChrono:GetSpecConfig("useOpener") then
        if openerActive or openerIdx ~= 0 then OpenerReset() end
    elseif not p7HoldAbyss and not LiuyueChrono:IsManualAOE()
        and not Moving() and UnitExists("target") and UnitCanAttack("player","target") and not UnitIsDead("target") then
        OpenerArm(now)
        local openerRec = OpenerRecommend(Util.CastWindow(), Util.CD(S.ShadowWordDeath, CS:GetSpellCD(S.GCD) or 0), now)
        if openerRec then return openerRec end
    end

    local spell = DecidePriority(p7Rule, p7HoldAbyss)

    -- 焦点痛保险锁：记录本次推荐焦点痛的时刻（含断鞭版），配合 DecidePriority 里 focusPainReady 门控，
    -- 万一焦点痛 debuff 仍读不回来也不会每个 GCD 刷屏、把渊/触/震爆主循环顶死
    if spell == S.ShadowWordPain + FOCUS_OFFSET or spell == S.ShadowWordPain + FOCUS_OFFSET + CLIP_OFFSET then
        lastFocusPainRecTime = now
    end

    -- 渊引导护栏：带 /cqs 的席位宏首会掐断**正在进行中的引导**（宏后面的
    -- [nochanneling] 拦不住，/cqs 在它之前执行）。渊引导中一律降级待机，
    -- 绝不让玩家亲手掐断自己 8 秒的大招
    if spell and CQS_SEATS[spell] and IsChannelingAbyss() then
        return S.StartAttack
    end

    -- 不需要断鞭判断的技能直接返回
    if spell == S.StartAttack or spell == -761 then
        P7.clipCandidate = nil
        HighPrioSinceTime = 0
        return spell
    end
    if spell == S.MindFlay or spell == S.MindFlay + FOCUS_OFFSET or spell == S.MindSear then  -- 09-29 灼烧同为引导填充，走鞭笞同款早退（不进断鞭判定）
        HighPrioSinceTime = 0
        return spell
    end

    -- 有慈悲的情况替换成专注灭（未学心灵专注就不换）
    local reaperRaw = CS:GetBuff("player", S.ReaperMercy, "HELPFUL|PLAYER")
    if (reaperRaw > 0 or reaperRaw == -1) and (CS:GetSpellCD(S.InnerFocus) or 0) <= 0
        and spell == S.ShadowWordDeath and IsSpellKnown(S.InnerFocus) and SkillOn(S.ShadowWordDeath) then
        spell = S.InnerFocus
    end

    -- 只有同一个高优先动作在第二跳前就绪，才值得丢掉最后一跳。
    if HighPrioSinceTime == 0 or P7.clipCandidate ~= spell then
        P7.clipCandidate = spell
        HighPrioSinceTime = now
    end

    -- 需要断鞭判断的技能（VT/DP/MB/SWD/SWP/SWA）
    local clip = ClipDecision()
    if clip == "none" then return spell end
    if clip == "clip" then
        local _, startAt, endAt = ChannelInfo()
        local tick2EndTime = startAt + 2 * ((endAt - startAt) / 3)
        if HighPrioSinceTime <= tick2EndTime and CLIP_OF[spell] then
            return CLIP_OF[spell]
        end
    end
    -- /cqs 在宏的引导条件之前执行，等待时不能交出这类普通宏。
    if CQS_SEATS[spell] then return -761 end
    return spell
end

-- ============================================================
-- 暗牧专精动作席位表（每个技能 nochanneling 版 + 断鞭版双席位）
-- ============================================================
local SHADOW_ACTIONS = {
    -- nochanneling版
    {S.MindFlay, "macro", "/startattack\n/cast [nochanneling] 精神鞭笞"},
    {S.MindSear,                    "macro", "/cast [nochanneling] 精神灼烧"},  -- 09-29 手动AOE新增席位
    {S.VampiricTouch, "macro", "/startattack\n/cast [nochanneling] 吸血鬼之触"},
    {S.DevouringPlague, "macro", "/startattack\n/cqs\n/cast [nochanneling] 噬灵疫病"},
    {S.MindBlast, "macro", "/startattack\n/cast [nochanneling] 心灵震爆"},
    {S.InnerFocus, "macro", "/startattack\n/cqs\n/cast [nochanneling] 心灵专注\n/cast [nochanneling] 暗言术：灭"},
    {S.ShadowWordDeath, "macro", "/startattack\n/cqs\n/cast [nochanneling] 暗言术：灭"},
    {S.ShadowWordPain, "macro", "/startattack\n/cast [nochanneling] 暗言术：痛"},
    {S.ShadowFiend, "macro", "/startattack\n/cast [nochanneling] 暗影魔"},
    {S.ShadowWordAbyss, "macro", "/startattack\n/cast [nochanneling] 暗言术：渊"},
    -- 断鞭版（允许打断鞭笞，但不打断渊）
    {S.VampiricTouch + CLIP_OFFSET, "macro", "/cast [nochanneling:暗言术：渊] 吸血鬼之触"},
    {S.DevouringPlague + CLIP_OFFSET, "macro", "/cqs\n/cast [nochanneling:暗言术：渊] 噬灵疫病"},
    {S.MindBlast + CLIP_OFFSET,     "macro", "/cast [nochanneling:暗言术：渊] 心灵震爆"},
    {S.InnerFocus + CLIP_OFFSET,    "macro", "/cqs\n/cast [nochanneling:暗言术：渊] 心灵专注\n/cast [nochanneling:暗言术：渊] 暗言术：灭"},
    {S.ShadowWordDeath + CLIP_OFFSET, "macro", "/cqs\n/cast [nochanneling:暗言术：渊] 暗言术：灭"},
    {S.ShadowWordPain + CLIP_OFFSET, "macro", "/cast [nochanneling:暗言术：渊] 暗言术：痛"},
    {S.ShadowFiend + CLIP_OFFSET,   "macro", "/cast [nochanneling:暗言术：渊] 暗影魔"},
    {S.ShadowWordAbyss + CLIP_OFFSET, "macro", "/cast 暗言术：渊"},
    -- 焦点鞭笞/焦点痛/焦点触（nochanneling版 + 断鞭版）
    {S.MindFlay + FOCUS_OFFSET,     "macro", "/cast [target=focus,nochanneling] 精神鞭笞"},
    {S.ShadowWordPain + FOCUS_OFFSET, "macro", "/cast [target=focus,nochanneling] 暗言术：痛"},
    {S.ShadowWordPain + FOCUS_OFFSET + CLIP_OFFSET, "macro", "/cast [target=focus,nochanneling:暗言术：渊] 暗言术：痛"},
    {S.VampiricTouch + FOCUS_OFFSET, "macro", "/cast [target=focus,nochanneling] 吸血鬼之触"},
    {S.VampiricTouch + FOCUS_OFFSET + CLIP_OFFSET, "macro", "/cast [target=focus,nochanneling:暗言术：渊] 吸血鬼之触"},
    -- 已学习的种族爆发宏（nochanneling版 + 断鞭版）
    {BURST_MACRO,                   "macro", "/cqs\n/cast [nochanneling] 狮心(种族特长)\n/cast [nochanneling] 石像形态(种族特长)\n/cast [nochanneling] 血性狂怒(种族特长)\n/cast [nochanneling] 狂暴(种族特长)\n/cqs"},
    {BURST_MACRO + CLIP_OFFSET,     "macro", "/cqs\n/cast 狮心(种族特长)\n/cast 石像形态(种族特长)\n/cast 血性狂怒(种族特长)\n/cast 狂暴(种族特长)\n/cqs"},
    -- 升空窗口不用常规疫病宏的 /cqs，保留目标和引导保护。
    {Flow.GAP_PAIN, "macro", "/cast [@target,harm,nodead,nochanneling] 暗言术：痛"},
    {Flow.GAP_PLAGUE, "macro", "/cast [@target,harm,nodead,nochanneling] 噬灵疫病"},
    {Flow.GAP_DEATH, "macro", "/cast [@target,harm,nodead,nochanneling] 暗言术：灭"},
    {S.Dispersion, "macro", "/cast [nochanneling] 消散"},
    -- 补buff
    {S.Shadowform,                  "spell", "暗影形态"},
    {S.InnerFire,                   "spell", "心灵之火"},
    {S.VampiricEmbrace,             "spell", "吸血鬼的拥抱"},
    {S.Spirit,                      "spell", "神圣之灵"},
}

for i, unit in ipairs(shadowDotUnits) do
    SHADOW_ACTIONS[#SHADOW_ACTIONS + 1] = {
        SANCTUM_TOUCH_BASE - i, "macro", "/cast [@" .. unit .. ",harm,nodead,nochanneling] 吸血鬼之触",
    }
    if unit~="focus" then
        SHADOW_ACTIONS[#SHADOW_ACTIONS+1] = {
            Flow.ADD_PAIN-i, "macro", "/cast [@" .. unit .. ",harm,nodead,nochanneling] 暗言术：痛",
        }
    end
end

-- ============================================================
-- 注册
-- ============================================================
LiuyueChrono:RegisterRotation("shadow", {
    meta = {
        class = "PRIEST", tab = 3, order = 1, label = "暗牧",
        sqw = 400, sqwLabel = "法系400",
        keyTalents = {
            -- 暗言术：渊(自定义天赋，实测 IsSpellKnown 返回 true)
            { tab = 3, spellID = 1299469, name = "暗言术：渊" },
            -- 吸血鬼之触(41点天赋解锁技能，实测部分点法未学仅辅助)
            -- 注：痛苦压制33206是戒律系天赋，不可用于暗影识别
            { tab = 3, spellID = 34914, name = "吸血鬼之触" },
        },
    },
    ActionEntries = SHADOW_ACTIONS,
    AllowFallback = function(id) return id~=S.MindBlast or not Flow.HasteOverlap() end,
    name = "小六月（牧师-暗影）",

    GetDefaultConfig = function()
        return {
            autoBurst = true,
            autoShadowFiend = true,
            smartMultiDot = true,
            useOpener = false,
            autoSWD = true,   -- 暗言术：灭自动推荐（关闭则起手/常规均不推灭，需手动）
            autoMindSear = true,
            shadowWeave = true,
            p7SmartSear = false,
            gruulDispersion = false,
            shadowTrace = false,
            preferMindFlay = false,
            clipDelay = 0,         -- 二段鞭断鞭延迟（0~0.4秒，0=现行手感，改动二）
            moveFiller = true,     -- 移动填充（移动中推瞬发疫病/痛/灭，改动三）
            yuanBlacklist = "",    -- 渊目标黑名单（逗号分隔目标名，命中跳过渊，改动四）
        }
    end,

    GetOptions = function()
        return {
            shadowWeave = {
                type = "toggle", name = "渊升空衔接", order = 8.6,
                desc = "优先级模式下，首领战痛和触时长足够，疫病即将结束时留到渊升空再补。P7 另可衔接五层痛或安全的灭。引导开始即停止衔接。",
                get = function() return LiuyueChrono:GetSpecConfig("shadowWeave") == true end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("shadowWeave", v) end,
            },
            p7SmartSear = {
                type = "toggle", name = "P7 智能灼烧", order = 8.7,
                desc = "仅在指定战斗中尝试群攻。强制单体时停用，无法确认怪物之间的距离，控场场合建议手动。",
                get = function() return LiuyueChrono:GetSpecConfig("p7SmartSear") == true end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("p7SmartSear", v) end,
            },
            gruulDispersion = {
                type = "toggle", name = "格鲁尔碎裂前推荐消散", order = 8.8,
                desc = "本人中石化之握且消散可用时推荐。需要手动安排减伤时请关闭。",
                get = function() return LiuyueChrono:GetSpecConfig("gruulDispersion") == true end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("gruulDispersion", v) end,
            },
            shadowTrace = {
                type = "toggle", name = "暗牧衔接诊断", order = 8.9,
                desc = "记录鞭笞、渊、手套推荐和成功事件，供对照按键日志使用。",
                get = function() return LiuyueChrono:GetSpecConfig("shadowTrace") == true end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("shadowTrace", v) end,
            },
            preferMindFlay = {
                type = "toggle",
                name = "回蓝增益持续时优先鞭笞",
                desc = "开启后回蓝增益剩余超过 3 秒时用鞭笞填充。嗜血或英勇与奏响战歌同时生效时，无论此项是否开启，可用鞭笞时都暂缓震爆。",
                order = 8.5,
                get = function() return LiuyueChrono:GetSpecConfig("preferMindFlay") == true end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("preferMindFlay", v) end,
            },
            shadowHeader = {
                type = "header",
                name = "【暗牧专精设置】",
                order = 1,
            },
            autoBurst = {
                type = "toggle",
                name = "自动爆发",
                desc = "开启后按首领窗口安排已学种族技能和手套，饰品与戒指各自遵循智能、卡 CD 或手动。关闭后不自动使用这些装备。",
                order = 2,
                get = function() return LiuyueChrono:GetSpecConfig("autoBurst") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoBurst", v) end,
            },
            autoShadowFiend = {
                type = "toggle",
                name = "自动暗影魔",
                desc = "Boss战中卡CD自动施放暗影魔",
                order = 3,
                get = function() return LiuyueChrono:GetSpecConfig("autoShadowFiend") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoShadowFiend", v) end,
            },
            smartMultiDot = {
                type = "toggle",
                name = "多目标DOT维护",
                desc = "独立维护已接战敌对焦点的痛和触，按场景给副目标补触，基尔里克和罗密欧、朱丽叶预计存活较久时再补痛，不改当前目标。强制单体时暂停。",
                order = 4,
                get = function() return LiuyueChrono:GetSpecConfig("smartMultiDot") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("smartMultiDot", v) end,
            },
            useOpener = {
                type = "toggle",
                name = "暗牧起手序列",
                desc = "进战按固定序列起手：心灵震爆→暗影魔→可用种族技能→触→灭→疫病→渊→痛→震爆→鞭笞收灭。嗜血或英勇与奏响战歌重叠且鞭笞可用时跳过震爆。关闭后走常规优先级",
                order = 5,
                get = function() return LiuyueChrono:GetSpecConfig("useOpener") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("useOpener", v) end,
            },
            autoSWD = {
                type = "toggle",
                name = "自动暗言术：灭",
                desc = "在起手、死神慈悲、渊后、移动和收尾时推荐灭，指定套装按冷却使用。关闭后需手动施放。",
                order = 6,
                get = function() return LiuyueChrono:GetSpecConfig("autoSWD") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoSWD", v) end,
            },
            clipDelay = {
                type = "range",
                name = "二段鞭断鞭延迟",
                desc = "鞭笞读满2跳后，允许提前多少秒断鞭去放高优先级技能（触/疫病/灭/震爆/渊等）。0=读满即断（现行手感）；越大越早断鞭、可能牺牲更多末跳伤害。上限0.4秒",
                min = 0, max = 0.4, step = 0.05,
                order = 7,
                get = function() return LiuyueChrono:GetSpecConfig("clipDelay") or 0 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("clipDelay", v) end,
            },
            moveFiller = {
                type = "toggle",
                name = "移动填充",
                desc = "移动中无法读条(触)/引导(鞭笞)时，自动改推可瞬发的疫病/痛/灭续期，避免按钮变死；关闭后移动中不特别处理",
                order = 8,
                get = function() return LiuyueChrono:GetSpecConfig("moveFiller") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("moveFiller", v) end,
            },
            yuanBlacklist = {
                type = "input",
                name = "渊目标黑名单",
                desc = "逗号分隔的目标名（不区分大小写）；命中时不对该目标施放暗言术：渊（起手序列与常规优先级均跳过）。留空=不禁用",
                order = 9,
                width = "full",
                get = function() return LiuyueChrono:GetSpecConfig("yuanBlacklist") or "" end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("yuanBlacklist", v or "") end,
            },
        }
    end,

    GetNextSpell = GetNextSpell,
    ProtectedCast = ProtectedCast,
    CastPreview = Flow.Preview,

    -- 生命周期钩子（Phase 1 试点）：专精切换时休眠/唤醒事件帧，
    -- 非激活专精不再吃 CLEU/引导监听；重复注册/注销无副作用（幂等）
    OnActivate = function()
        EnableShadowEvents()
    end,
    OnDeactivate = function()
        Flow.Reset()
        EventFrame:UnregisterAllEvents()
    end,
})

-- ============================================================
-- 测试模式：强制模拟太阳井2件套（对齐敏锐 SetForceBoss 范式）
-- /lyc test2pc on|off 调用；09-16 起固定起手对暗牧恒定生效（不再看2件套），本开关
-- 只切换 2 件套的两处差异：尾段断鞭收灭（2pc读满2跳即断鞭/无2pc读满3跳再收灭）与 P2.5
-- 卡CD灭。方便没有2件套装备时对比尾段行为。仅测试用，默认关闭。
-- ============================================================
function LiuyueChrono.Rotations.shadow:SetForceP5Suit(on)
    debugForceP5Suit = on and true or false
    if debugForceP5Suit then
        -- 固定起手已恒武装，这里只补 P5SuitActive 标记（供尾段断鞭 / P2.5卡CD灭判定），
        -- 战斗中途开启也立即生效；OpenerArm 幂等，已武装则无副作用
        P5SuitActive = true
        if UnitAffectingCombat("player") then OpenerArm(GetTime()) end
    end
end

function LiuyueChrono.Rotations.shadow:GetForceP5Suit()
    return debugForceP5Suit
end
