-- ============================================================
-- 毁灭术输出循环（10-06 重写：多轮测试定稿优先级与条件）
-- 核心：混沌流星(1295386) 消耗 暗影之拥(1295140)/灰烬风暴(1295144) 双层数；
-- 燃烧双时机（双燃烧预铺 + 单燃烧攒灰）、暗灼开窗用「总层数 5/6/7」门槛、
-- 填缝带「赶在 CD 回来前」时间 clause。
-- 环境适配保留：GetDebuffMine 空源口径 / -1 哨兵 / GetSpellInfo nil 兜底 /
-- 宏席位下发 / 生命分流雕文探测 / 腐蚀之种引导保护 / 配置开关。
-- ============================================================
local _, LiuyueChrono = ...
LiuyueChrono.Rotations = LiuyueChrono.Rotations or {}

local CS = LiuyueChrono.CombatState
local APL = LiuyueChrono.APL
local Util = LiuyueChrono.Util
local Dots = LiuyueChrono.WarlockDots

-- ============================================================
-- 法术 ID 表
-- ============================================================
local S = {
    Corruption     = 47813,
    ShadowBolt     = 47809,  -- 暗影箭
    Immolate       = 47811,  -- 献祭
    ChaosBolt      = 59172,  -- 混乱之箭
    Incinerate     = 47838,  -- 烧尽
    Conflagrate    = 17962,  -- 燃烧
    Shadowfury     = 47847,  -- 暗影之怒（CD查询用；实际下发走指向宏席位）
    ShadowfuryCursorMacro = -1003, -- 鼠标指向暗影之怒（[@cursor] 免点地板）
    Shadowburn     = 47827,  -- 暗影灼烧
    Shadowflame    = 61290,  -- 暗影烈焰
    ChaosMeteor    = 1295386,-- 混沌流星
    CurseOfDoom    = 47867,  -- 厄运诅咒
    FelArmor       = 47893,  -- 邪甲术
    LifeTap        = 57946,  -- 生命分流
    SummonImp      = 688,    -- 召唤小鬼
    Inferno        = 1122,   -- 地狱火
    InfernoStone   = 5565,   -- 地狱火石（物品）
    RainOfFire     = 47820,  -- 火焰之雨
    RainOfFireCursor = -1004, -- 鼠标指向火焰之雨（[@cursor] 免点地板，2026-10-30 毁灭@cursor 修复）
    Seed           = 47836,  -- 腐蚀之种（AOE融合：多目标铺种子）
    FocusImmolateMacro = 147811, -- 焦点献祭宏席位（47811+100000，席位合并写法）
    GCD            = 61304,
    -- 宏占位（席位表按宏席位下发，勿返回真实技能ID，否则 UI 查不到席位兜底攻击）
    ChaosMeteorMacro = -1001,
    -- 爆发收拢（定稿：种族/手套/双饰品只跟流星那一下）
    ChaosMeteorBurstMacro = -1002, -- 混沌流星+种族/手套/饰品爆发版（autoBurst 开时每发流星都走它）
}

local B = {
    LifeTapBuff    = 63321,  -- 生命分流 buff
    FelArmor       = 47893,  -- 邪甲术 buff
}

-- 生命分流雕文 spellID（GetGlyphSocketInfo 第4返回值）
local GLYPH_LIFETAP = 63320

-- 腐蚀之种引导保护名称集（GetSpellInfo 不可靠，多候选+字面兜底）：
-- 种子引导中不推荐任何技能，防止读条被打断
local seedNames = {
    [Util.SpellName(47836) or "\0"] = true,
    ["腐蚀之种"] = true,
}
local function IsChannelingSeed()
    local channelName = UnitChannelInfo("player")
    if not channelName then return false end
    return seedNames[channelName] == true
end

-- 雕文探测：buff 恒不存在时无法反推是无雕文还是 buff 断档，
-- 须查雕文槽区分「有雕文无 buff → 立刻分流」与「无雕文 → 蓝量阈值兜底」
local hasLifeTapGlyph = nil
local lastGlyphCheck = 0
local function HasLifeTapGlyph()
    if hasLifeTapGlyph == true then return true end
    local now = GetTime()
    if hasLifeTapGlyph == false and now - lastGlyphCheck < 5 then
        return false
    end
    lastGlyphCheck = now
    if GetGlyphSocketInfo then
        for i = 1, 6 do
            local ok, enabled, _, _, glyphSpell = pcall(GetGlyphSocketInfo, i)
            if ok and enabled and glyphSpell == GLYPH_LIFETAP then
                hasLifeTapGlyph = true
                return true
            end
        end
    end
    hasLifeTapGlyph = false
    return false
end

local D = {
    ShadowEmbrace  = 1295140,-- 暗影之拥（暗影计数）
    Emberstorm     = 1295144,-- 灰烬风暴（灰烬计数）
    Immolate       = 47811,  -- 献祭 debuff
    Shadowburn     = 29341,  -- 暗影灼烧 debuff（暗灼增伤窗口）
    CurseOfDoom    = 47867,  -- 厄运诅咒 debuff
    Shadowflame    = 61291,  -- 暗影烈焰 debuff
}

-- ============================================================
-- 辅助函数（通用判定见 Util 公共工具层）
-- ============================================================

-- 检查是否在 10 码内（暗影烈焰射程）
local function IsShortRange()
    if not UnitExists("target") then return false end
    return CheckInteractDistance("target", 3) -- 10码
end

-- 追踪上次献祭施放时间（弹道预测）
local lastImmCastTime = 0

-- 生命分流雕文 buff 兜底追踪：-1 哨兵（buff在身但时间解析失败）时，
-- 用"距上次分流的时间"估算剩余
local LT_FALLBACK_DURATION = 40
local lastLifeTapTime = 0

-- 献祭刷新节流（-1 哨兵专用）：debuff 在身但时间解析失败时 immDuration 恒 0，
-- 「剩余<读条时间」那道门会恒真→无脑重读锁死；折中：哨兵时按节流单发
local IMM_SENTINEL_REFRESH = 10
local lastImmRefreshAt = 0

-- 阈值常量
local HASTE_THRESHOLD   = 14  -- 高急速阈值
local METEOR_STACK      = 6   -- 流星满层：两种印记各 6
local CLOSING_TOTAL     = 10  -- 窗口将关时「能倒都倒」的总层数下限
local NEARDOWN_TOTAL    = 4   -- Boss 临死流星总层数下限

-- ============================================================
-- 输出循环
-- ============================================================
local function GetNextSpell()
    local CastWindow = Util.CastWindow()
    local now = GetTime()
    local inCombat = UnitAffectingCombat("player")
    local isMoving = GetUnitSpeed("player") > 0
    local manaPercent = Util.ManaPercent()
    local targetDeadTime = Util.TargetDeadTime()
    local isBoss = APL:IsBossFight()
    local aoeThreshold = LiuyueChrono:GetSpecConfig("aoeThreshold") or 3
    local enableRainOfFire = LiuyueChrono:GetSpecConfig("enableRainOfFire")
    local enableSeedAOE = LiuyueChrono:GetSpecConfig("enableSeedAOE")
    local focusImmolate = LiuyueChrono:GetSpecConfig("focusImmolate")
    local lifeTapThreshold = LiuyueChrono:GetSpecConfig("lifeTapThreshold") or 10
    local autoBurst = LiuyueChrono:GetSpecConfig("autoBurst")
    local autoInferno = LiuyueChrono:GetSpecConfig("autoInferno")

    -- GCD：真实 GCD 法术(61304) 与读条剩余取大
    local GCD = Util.GCDCover(CS:GetSpellCD(S.GCD) or 0)
    local castingSpellName = UnitCastingInfo("player")

    -- 读条时间（当前环境自定义技能没学时 GetSpellInfo 返 nil，全套兜底防 nil/1000 报错）
    local immCT = (select(4, GetSpellInfo(S.Immolate)) or 1500) / 1000
    local chaosMeteorCT = (select(4, GetSpellInfo(S.ChaosMeteor)) or 3000) / 1000 + 0.1
    local shadowBoltCT = (select(4, GetSpellInfo(S.ShadowBolt)) or 3000) / 1000
    local incinerateCT = (select(4, GetSpellInfo(S.Incinerate)) or 2500) / 1000

    -- 生命分流 buff（雕文向）：有雕文才有 63321 buff；-1 哨兵用上次分流时间估算
    local ltRaw = CS:GetBuff("player", B.LifeTapBuff)
    local hasLtBuff = (ltRaw > 0 or ltRaw == -1)
    local hasLtGlyph = hasLtBuff or HasLifeTapGlyph()
    local ltDuration
    if ltRaw > 0 then
        ltDuration = ltRaw - GCD
    elseif ltRaw == -1 then
        ltDuration = LT_FALLBACK_DURATION - (GetTime() - lastLifeTapTime)
    else
        ltDuration = 0
    end

    -- 射程检查
    local isSFRange = IsShortRange()
    local isCoDRange = IsSpellInRange(Util.SpellName(S.CurseOfDoom) or "厄运诅咒", "target") == 1
    local isNearDown = isBoss and targetDeadTime > 0 and targetDeadTime < 5

    -- Debuff 时长：自发 DoT/印记一律走 CS:GetDebuffMine（自定义光环施法者字段为空，
    -- 带 |PLAYER 一条都枚举不到 → 恒读0 → 循环卡死；GetDebuffMine 空源默认算自己的）
    local immRaw = CS:GetDebuffMine("target", D.Immolate)
    local immDuration = math.max(0, immRaw - GCD)
    local sbRaw = CS:GetDebuffMine("target", D.Shadowburn)
    local sbDuration = math.max(0, sbRaw - GCD)
    if sbRaw == -1 then sbDuration = chaosMeteorCT + 2 end  -- 哨兵：窗口在身但时间解析失败
    local codRaw = CS:GetDebuffMine("target", D.CurseOfDoom)
    local codPresent = (codRaw > 0 or codRaw == -1)
    local sfDuration = math.max(0, CS:GetDebuffMine("target", D.Shadowflame) - GCD)
    local _, shadowCount = CS:GetDebuffMine("target", D.ShadowEmbrace)
    local _, ashCount = CS:GetDebuffMine("target", D.Emberstorm)
    shadowCount = shadowCount or 0
    ashCount = ashCount or 0

    -- 技能 CD（Util.CD 已扣 GCD）
    local sbCD = Util.CD(S.Shadowburn, GCD)
    local chaosMeteorCD = Util.CD(S.ChaosMeteor, GCD)
    local conflagrateCD = Util.CD(S.Conflagrate, GCD)
    local chaosBoltCD = Util.CD(S.ChaosBolt, GCD)
    local codCD = Util.CD(S.CurseOfDoom, GCD)
    local sfCD = Util.CD(S.Shadowflame, GCD)
    local shadowfuryCD = Util.CD(S.Shadowfury, GCD)
    local infernoCD = Util.CD(S.Inferno, GCD)
    local hastePercent = UnitSpellHaste("player") or 0

    -- 爆燃(54277)给30%施法急速：把两发填充读条还原成不吃爆燃的值，
    -- 否则「窗口关掉前还塞得下几发填充」的估算集体偏短 → 层数没攒满就提前砸流星
    local backdraftDur, backdraftCount = CS:GetBuff("player", 54277, "HELPFUL|PLAYER")
    local backdraft = backdraftDur > 0
    if backdraft and (ashCount + shadowCount + (backdraftCount or 0) < 12) then
        shadowBoltCT = shadowBoltCT / 0.7
        incinerateCT = incinerateCT / 0.7
    end

    -- 施法中的预测修正（读条即预支层数/CD/献祭时长）
    if castingSpellName == Util.SpellName(S.ChaosMeteor) then
        shadowCount = 0
        ashCount = 0
        chaosMeteorCD = 8
    elseif castingSpellName == Util.SpellName(S.Immolate) and not Dots.IsSecondaryImmolate() then
        inCombat = true
        ashCount = math.min(6, ashCount + 1)
        immDuration = 15
        if lastImmCastTime == 0 then
            lastImmCastTime = now + Util.CastingRemain()
        end
    elseif castingSpellName == Util.SpellName(S.ChaosBolt) then
        inCombat = true
        ashCount = math.min(6, ashCount + 1)
        chaosBoltCD = 12
    elseif castingSpellName == Util.SpellName(S.ShadowBolt) then
        inCombat = true
        shadowCount = math.min(6, shadowCount + 1)
    elseif castingSpellName == Util.SpellName(S.Incinerate) then
        inCombat = true
        ashCount = math.min(6, ashCount + 1)
    end
    -- 读条中则暗影烈焰至少还能叠 1 层
    if castingSpellName ~= nil and sfDuration > 0 then
        shadowCount = math.min(6, shadowCount + 1)
    end

    -- 献祭弹道预测：飞行中的献祭视为已在身，避免连放两发/直接燃烧
    if lastImmCastTime > 0 and (now - lastImmCastTime) < 0.3 then
        immDuration = 15
    else
        lastImmCastTime = 0
    end
    local immPresent = (immDuration > 0) or (immRaw == -1)
    -- 哨兵时把「献祭剩余」当充足处理，供各道献祭覆盖门使用
    local immGate = (immRaw == -1) and 999 or immDuration

    -- 便捷别名：流星爆发宏
    local meteorSpell = autoBurst and S.ChaosMeteorBurstMacro or S.ChaosMeteorMacro

    -- ── 脱战/无目标 ──────────────────────────────────
    if not inCombat or not UnitExists("target") or not UnitCanAttack("player", "target") or UnitIsDead("target") then
        local felArmorBuff = CS:GetBuff("player", B.FelArmor)
        if felArmorBuff >= 0 and felArmorBuff < 300 and not (LiuyueChrono.Preparation and LiuyueChrono.Preparation:OtherArmor(true)) then
            return S.FelArmor
        end
        if not inCombat and not (IsMounted and IsMounted()) and (not UnitExists("pet") or UnitIsDead("pet")) then
            return S.SummonImp
        end
        if (ltDuration <= 15 or manaPercent <= 85) then
            lastLifeTapTime = GetTime()
            return S.LifeTap
        end
        if not isMoving then
            return S.ShadowBolt
        end
        return 6603
    end

    -- ── 腐蚀之种引导保护：种子引导中不打断 ──
    if IsChannelingSeed() then
        return nil
    end

    -- ── 战斗蓝量维护（雕文感知）──
    -- 有雕文：buff 完全缺失立即补；否则按「剩余≤max(3,流星CD)」续补。
    -- 无雕文：降级蓝量阈值。窗口 clause 防止分流抢暗灼开窗那格 GCD。
    if hasLtGlyph and not hasLtBuff and targetDeadTime > 10 then
        lastLifeTapTime = now
        return S.LifeTap
    end
    local ltNeed = (hasLtGlyph and ltDuration <= math.max(3, chaosMeteorCD))
        or (manaPercent <= lifeTapThreshold)
    if ltNeed and targetDeadTime > 10
        and (sbDuration <= chaosMeteorCD or sbDuration > chaosMeteorCT + 3) then
        lastLifeTapTime = now
        return S.LifeTap
    end

    -- ── 双燃烧：急速够或近战位能喷 + 流星刚出手(CD 6~8) + 暗灼CD 3~7 ──
    if immPresent and (hastePercent >= HASTE_THRESHOLD or (isSFRange and sfCD < 5))
        and chaosMeteorCD > 6 and chaosMeteorCD <= 8
        and conflagrateCD <= CastWindow and sbCD > 3 and sbCD < 7 then
        return S.Conflagrate
    end

    -- ── 单燃烧：献祭在身 + 转好就放 + 灰烬没满 ──
    if immPresent and conflagrateCD <= CastWindow and ashCount < METEOR_STACK then
        return S.Conflagrate
    end

    -- ── 厄运诅咒：Boss + TTD>70 + 缺失 + 射程；站桩避开流星就绪帧 ──
    if isBoss and targetDeadTime > 70 and not codPresent and codCD <= CastWindow and isCoDRange
        and (isMoving or chaosMeteorCD > 0) then
        return S.CurseOfDoom
    end

    -- ── 移动中：暗灼(总层≥6) → 暗影烈焰(猪头喷) → 分流 ──
    -- 修复(10-06 回归)：「腐蚀术」那行是死代码（CorrDuration 经 max(0,..) 恒≥0，
    -- 判 <0 永不成立），上一版重写误将其「修活」为 corrRaw<=0 → 毁灭术一移动就无脑放腐蚀术，
    -- 把跑动期优先级带偏（用户反馈）。毁灭术本就不该放腐蚀术，此处彻底移除。
    if isMoving then
        if sbCD <= CastWindow and (ashCount + shadowCount >= 6) then
            return S.Shadowburn
        end
        if sfCD <= CastWindow and isSFRange then
            return S.Shadowflame
        end
        if manaPercent <= 85 and targetDeadTime > 10 then
            lastLifeTapTime = now
            return S.LifeTap
        end
    end

    -- 收尾只放宽层数、暗灼增伤窗口。移动读条、目标、场景和落地时间与常规流星共用。
    local meteorReady = isBoss and chaosMeteorCD <= CastWindow and (not isMoving or chaosMeteorCT <= 0.1)
        and targetDeadTime > GCD + chaosMeteorCT and Util.SceneBurstOK()
        and IsSpellInRange(Util.SpellName(S.ChaosMeteor) or "混沌流星", "target") ~= 0
    -- ── BOSS临死：能倒的都倒 ──
    if isNearDown then
        if sbCD <= CastWindow then
            return S.Shadowburn
        end
        if meteorReady and (sbDuration >= chaosMeteorCT or targetDeadTime < 3)
            and shadowCount + ashCount >= NEARDOWN_TOTAL then
            return meteorSpell
        end
        if sfCD <= CastWindow and isSFRange and targetDeadTime < 1 then
            return S.Shadowflame
        end
    end

    -- ── 混沌流星：暗灼窗口撑过读条 + 流星转好 + 层数门 ──
    -- 流星是大招（meteorSpell 捆绑种族/手套/饰品爆发），只对 Boss 使用：小怪阶段完全憋住，杜绝
    -- 「托里姆进门打小怪，饰品绑流星开了」。isBoss 挡非Boss战；SceneBurstOK 再挡 BurstHoldAddNames
    -- 点名怪 + burstNeedsBossTarget（托里姆752 小怪期目标非Boss级 → 憋住），本体接手才放行。对齐地狱火门控。
    if meteorReady and sbDuration > chaosMeteorCT then
        if (shadowCount >= METEOR_STACK and ashCount >= METEOR_STACK)
            or (shadowCount + ashCount >= CLOSING_TOTAL and sbDuration < chaosMeteorCT + 1) then
            -- 只在两段读条都来得及时补断掉的献祭。暗灼快结束、收尾或补施失败时直接出流星。
            local prepTime = math.max(immCT, 1.5) + chaosMeteorCT + CastWindow
            if not isNearDown and not isMoving and immRaw == 0 and not immPresent
                and sbDuration > prepTime and targetDeadTime > GCD + prepTime
                and now - lastImmRefreshAt > 3 and Dots.Direct("destruction", S.Immolate, "target") then
                lastImmRefreshAt = now
                return S.Immolate
            end
            return meteorSpell
        end
    end

    -- ── 地狱火（场景门控）──
    if autoInferno and isBoss and Util.SceneBurstOK()
        and targetDeadTime > 20 and targetDeadTime < 65
        and infernoCD <= CastWindow and GetItemCount(S.InfernoStone) > 0 then
        return S.Inferno
    end

    -- ── 火焰之雨 AOE（开关+目标数阈值；多目标才触发，不影响单体）──
    local rainCT = (select(4, GetSpellInfo(S.RainOfFire)) or 8000) / 1000
    if enableRainOfFire and not isMoving
        and (LiuyueChrono:IsManualAOE() or APL:GetEnemyCount(10) >= aoeThreshold)
        and not LiuyueChrono:IsForceSingle()
        and immDuration > rainCT then
        -- 【2026-10-30 毁灭@cursor】火焰之雨是地板技能，裸 spell 席位需手动点地板→
        -- 一键流断在选点。改走 [@cursor] 宏席位，在鼠标位置直接落地。
        return S.RainOfFireCursor
    end

    -- ── 腐蚀之种 AOE（≥4目标铺种子；引导保护见函数顶部）──
    local seedCT = (select(4, GetSpellInfo(S.Seed)) or 6000) / 1000
    if enableSeedAOE and not isMoving
        and (LiuyueChrono:IsManualAOE() or APL:GetEnemyCount(10) >= math.max(aoeThreshold, 4))
        and not LiuyueChrono:IsForceSingle()
        and immDuration > seedCT then
        return S.Seed
    end

    -- ── 补献祭（常规刷新位）：缺失即补 / 剩余<读条即续 / 哨兵走节流 ──
    -- 修复(10-06 回归)：旧写法多了一道 `immRaw ~= 0` 门，把「献祭完全不在身(immRaw==0)」的
    -- 开局/掉光场景整段跳过 → 全程永不献祭（靠 ImmDuration=0 时 0+0.05<ImmCT 恒真来补，
    -- 本就没有这道门）。飞行中/读条中 immDuration 已被预测为 15 → 不会连放。
    if not isMoving and targetDeadTime >= 5 then
        if immRaw == -1 then
            -- 哨兵：debuff 在身但时间解析失败，immDuration 恒 0，按节流单发防无脑重读锁死
            if now - lastImmRefreshAt > IMM_SENTINEL_REFRESH then
                lastImmRefreshAt = now
                return S.Immolate
            end
        elseif immDuration + 0.05 < immCT then
            -- immRaw>=0：缺失(immDuration=0)立即补；在身将过期(剩余<读条)续
            lastImmRefreshAt = now
            return S.Immolate
        end
    end

    -- ── 暗影烈焰（开局/救场）──
    if sfCD <= CastWindow and isSFRange
        and (((ashCount <= 4 or shadowCount <= 4)
              and sbDuration > chaosMeteorCD
              and sbDuration <= ((METEOR_STACK - ashCount) * incinerateCT
                                 + (METEOR_STACK - shadowCount) * shadowBoltCT + chaosMeteorCT))
             or (ashCount <= 4 and shadowCount <= 4 and hastePercent < HASTE_THRESHOLD)
             or (ashCount <= 3 and shadowCount <= 3 and sbCD <= CastWindow and chaosMeteorCD <= 0)) then
        return S.Shadowflame
    end

    -- ── 混乱之箭：灰烬没满就补 1 层 ──
    -- 移除旧加的 immGate>chaosBoltCT 门——
    -- 该门会在献祭剩 1.5~2.5s 窗口白白跳过混乱之箭（大伤害+攒灰）落入暗影箭填缝；
    -- 献祭临掉已由前面「补献祭常规」节点兜住，此处无需再拦（10-14 优化）
    if chaosBoltCD <= CastWindow and ashCount < METEOR_STACK and not isMoving then
        return S.ChaosBolt
    end

    -- ── 暗影之怒（救场）：0.3秒GCD换2层暗影 ──
    if shadowfuryCD <= CastWindow and shadowCount <= 4 and sbDuration > chaosMeteorCD
        and (sbDuration <= ((METEOR_STACK - ashCount) * incinerateCT
                            + (METEOR_STACK - shadowCount) * shadowBoltCT + chaosMeteorCT + 1.5)
             or hastePercent < HASTE_THRESHOLD) then
        return S.ShadowfuryCursorMacro
    end

    -- ── 暗影灼烧（开窗口/节拍器）：总层数 5/6/7 三档门槛 ──
    if sbCD <= CastWindow and immGate >= immCT + chaosMeteorCT + 0.5
        and ((ashCount + shadowCount >= 5
              and ((hastePercent > HASTE_THRESHOLD + 8) or conflagrateCD < 4 or shadowfuryCD < 4))
             or (ashCount + shadowCount >= 6 and hastePercent > HASTE_THRESHOLD)
             or (ashCount + shadowCount >= 7)) then
        return S.Shadowburn
    end

    -- 主目标献祭稳定、暗灼窗口关闭且主要冷却有余量时，才让副目标抢在填充前。
    if immPresent and immDuration > math.max(immCT + 0.5, 2)
        and sbDuration <= 0 and (ashCount < METEOR_STACK or shadowCount < METEOR_STACK)
        and conflagrateCD > 1.5 and (ashCount >= METEOR_STACK or chaosBoltCD > 1.5) and targetDeadTime > 5 then
        local dot = Dots.Secondary("destruction", GCD, isMoving, castingSpellName, focusImmolate, isMoving)
        if dot then return dot end
    end
    if isMoving and targetDeadTime >= 7 and not APL:IsDotIgnoredUnit("target")
        and (CS:GetDebuffMine("target", S.Corruption) or 0) == 0
        and Dots.Direct("destruction", S.Corruption, "target") then return S.Corruption end

    -- 主力技能差不到 0.3 秒时留一个短窗口，避免按入整段填充。
    if not isMoving and ashCount < METEOR_STACK then
        local function nearlyReady(cd, id)
            return cd > CastWindow and cd <= CastWindow + 0.3 and Dots.Direct("destruction", id, "target")
        end
        if (immPresent and nearlyReady(conflagrateCD, S.Conflagrate))
            or nearlyReady(chaosBoltCD, S.ChaosBolt) then return -761 end
    end

    -- ── 暗影箭填缝：暗影不多于灰烬且赶在暗灼回来前 ──
    if not isMoving and targetDeadTime > 2 and Dots.Direct("destruction", S.ShadowBolt, "target")
        and shadowCount <= ashCount and shadowCount <= 5
        and (shadowCount <= 3
             or (METEOR_STACK - shadowCount) * shadowBoltCT < sbCD + (150 / (100 + hastePercent))) then
        return S.ShadowBolt
    end

    -- ── 火不够，提前补献祭 ──
    if immRaw > 0 and not isMoving and shadowCount >= 4
        and immDuration - immCT < (chaosMeteorCT + (METEOR_STACK - shadowCount) * shadowBoltCT)
        and (ashCount >= 5 or (ashCount == 3 and conflagrateCD < immCT))  -- ==5 放宽为 >=5，灰烬满层(6)也要提前续献祭，否则落入暗影箭兜底让献祭在流星窗掉档
        and targetDeadTime >= 5 then
        lastImmRefreshAt = now
        return S.Immolate
    end

    -- ── 烧尽填缝：赶在燃烧回来前 ──
    if not isMoving and targetDeadTime > 2 and Dots.Direct("destruction", S.Incinerate, "target")
        and ashCount <= 5
        and (ashCount <= 3
             or (METEOR_STACK - ashCount) * incinerateCT < conflagrateCD + (150 / (100 + hastePercent))) then
        return S.Incinerate
    end

    if not isMoving and targetDeadTime > 2 and Dots.Direct("destruction", S.ShadowBolt, "target") then
        return S.ShadowBolt
    end
    return -761
end

-- ============================================================
-- 毁灭术专精动作席位表（按专精独立组表，索引从公共席位之后开始）
-- 注意：本表条数 + 公共席位必须 ≤ 2^BITWIRE_BIT_LEN - 1，否则超界技能无法下发
-- ============================================================
local DESTRUCTION_ACTIONS = {
    {47813, "macro", "/cast 腐蚀术"},
    {47809, "macro", "/startattack\n/cast 暗影箭\n/petattack [combat]"},
    {47811, "macro", "/startattack\n/cast 献祭"},
    {59172, "macro", "/startattack\n/cast 混乱之箭"},
    {47838, "macro", "/startattack\n/cast 烧尽"},
    {17962, "macro", "/startattack\n/cast 燃烧"},
    {-1003, "macro", "/startattack\n/cast [@cursor] 暗影之怒"},
    {47827, "macro", "/startattack\n/cast 暗影灼烧"},
    {61290, "macro", "/startattack\n/cast 暗影烈焰"},
    {47820, "macro", "/startattack\n/cast 火焰之雨"},
    {-1004, "macro", "/startattack\n/cast [@cursor] 火焰之雨"},
    {47836, "macro", "/startattack\n/cast 腐蚀之种"},
    {147811, "macro", "/cast [target=focus,harm,nodead] 献祭", 47811},
    {1122, "macro", "/startattack\n/cast 地狱火"},
    {6353, "macro", "/startattack\n/cast 灵魂之火"},
    {50769, "macro", "/startattack\n/cast 末日仪式"},
    {47867, "macro", "/startattack\n/cast 厄运诅咒"},
    {47893, "macro", "/startattack\n/cast 邪甲术"},
    {688, "macro", "/startattack\n/cast 召唤小鬼"},
    {57946, "macro", "/startattack\n/cast 生命分流"},
    {-1001, "macro", "/startattack\n/cqs\n/cast 混沌流星\n/petattack [combat]\n/cqs"},
    {-1002, "macro", "/startattack\n/cqs\n/cast 狮心(种族特长)\n/cast 石像形态(种族特长)\n/cast 血性狂怒(种族特长)\n/cast 狂暴(种族特长)\n/use 10\n/use 13\n/use 14\n/cast 混沌流星\n/cqs"},
}

-- ============================================================
-- 宠物技能链注入：让宠物释放特有技能而非仅普攻
-- 给含 /petattack 的伤害宏追加
-- 宠物技能指令。/cast [@pettarget,exists] 火焰箭 强制小鬼对宠物目标补一发火焰箭；
-- /petautocaston 开启主要伤害宠物自动施放，覆盖 小鬼(火焰箭)/虚空行者(折磨)/
-- 魅魔(剧痛鞭笞)/恶魔卫士(顺劈斩)；宠物没有的技能该指令静默无效、无害。
-- 爆发/指向宏不含 /petattack，不被追加；petStance=被动/跟随时中央已将 /petattack 改写为
-- /petpassive|/petfollow，宠物不获取目标，上述指令因 [@pettarget,exists] 不成立自然失效。
-- ============================================================
local WARLOCK_PET_ABILITY = "\n/cast [@pettarget,exists] 火焰箭\n/petautocaston 火焰箭\n/petautocaston 折磨\n/petautocaston 剧痛鞭笞\n/petautocaston 顺劈斩"
for _, a in ipairs(DESTRUCTION_ACTIONS) do
    if a[2] == "macro" and type(a[3]) == "string" and a[3]:find("/petattack", 1, true) then
        a[3] = a[3] .. WARLOCK_PET_ABILITY
    end
end

-- ============================================================
-- 注册
-- ============================================================
Dots.AddActions(DESTRUCTION_ACTIONS)
LiuyueChrono:RegisterRotation("destruction", {
    meta = {
        class = "WARLOCK", tab = 3, order = 1, label = "毁灭术",
        sqw = 400, sqwLabel = "法系400",
        keyTalents = {
            -- 混乱之箭(51点天赋)——注意游戏内天赋名是「混乱之箭」非「混沌箭」；IsSpellKnown 实测误报 false
            { tab = 3, spellID = 50796, name = "混乱之箭" },
            -- 混沌流星(自定义天赋，2026-08-14 术士用户实测提供)
            { tab = 3, spellID = 1295358, name = "混沌流星" },
        },
    },
    ActionEntries = DESTRUCTION_ACTIONS,
    name = "小六月（术士-毁灭）",

    GetDefaultConfig = function()
        return {
            autoInferno = true,
            autoBurst = true,
            enableRainOfFire = true,
            aoeThreshold = 3,
            lifeTapThreshold = 10,
            focusImmolate = true,
            enableSeedAOE = true,
            petStance = "smart",   -- 宠物姿态：智能(默认)/主动/被动/跟随/手动
        }
    end,

    GetOptions = function()
        return {
            warlockBossDots = Dots.Option(),
            destroHeader = {
                type = "header",
                name = "【毁灭术专精设置】",
                order = 1,
            },
            autoInferno = {
                type = "toggle",
                name = "自动地狱火",
                desc = "Boss 战 20-65 秒窗口自动施放地狱火",
                order = 2,
                get = function() return LiuyueChrono:GetSpecConfig("autoInferno") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoInferno", v) end,
            },
            autoBurst = {
                type = "toggle",
                name = "自动爆发",
                desc = "种族/手套/双饰品捆绑在混沌流星前那一下同放（不拆独立席位）",
                order = 3,
                get = function() return LiuyueChrono:GetSpecConfig("autoBurst") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoBurst", v) end,
            },
            enableRainOfFire = {
                type = "toggle",
                name = "火焰之雨AOE",
                desc = "达到目标数阈值且站立不动时读条火焰之雨，关闭则始终按单目标循环",
                order = 4,
                get = function() return LiuyueChrono:GetSpecConfig("enableRainOfFire") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("enableRainOfFire", v) end,
            },
            aoeThreshold = {
                type = "range",
                name = "AOE目标数阈值",
                desc = "≥该目标数时读条火焰之雨（默认3）",
                min = 2, max = 6, step = 1,
                order = 5,
                get = function() return LiuyueChrono:GetSpecConfig("aoeThreshold") or 3 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("aoeThreshold", v) end,
            },
            lifeTapThreshold = {
                type = "range",
                name = "生命分流蓝量阈值",
                desc = "未镶生命分流雕文时，战斗中蓝量低于该百分比自动分流（默认10）",
                min = 0, max = 50, step = 5,
                order = 6,
                get = function() return LiuyueChrono:GetSpecConfig("lifeTapThreshold") or 10 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("lifeTapThreshold", v) end,
            },
            focusImmolate = {
                type = "toggle",
                name = "焦点献祭",
                desc = "焦点目标献祭掉完时推荐焦点献祭宏（不占用主目标循环节奏）",
                order = 7,
                get = function() return LiuyueChrono:GetSpecConfig("focusImmolate") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("focusImmolate", v) end,
            },
            enableSeedAOE = {
                type = "toggle",
                name = "腐蚀之种AOE",
                desc = "≥4目标时推荐腐蚀之种铺AOE（引导中不打断），关闭则只用火焰之雨",
                order = 8,
                get = function() return LiuyueChrono:GetSpecConfig("enableSeedAOE") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("enableSeedAOE", v) end,
            },
            hPet = { type = "header", name = "— 宠物 —", order = 9 },
            petStance = {
                type = "select",
                name = "宠物姿态",
                desc = "智能（默认）：完全不改写输出宏，宠物指令按循环原样执行（宝宝随猎人正常攻击、自动放技能），即宠物控制器加入前的原始行为，最省心也最安全；主动：宠物（小鬼/魅魔等）随猎人攻击而攻击（点击不立即扑目标）；被动：宠物不主动攻击（姿态设为被动，宏内 /petattack 改写为 /petpassive）；跟随：宠物跟随你不攻击；手动：插件完全不干预宠物（输出宏剥离全部 /petattack、/petautocast 等宠物指令），姿态与攻击全由你自己控制。被动/跟随只停自动攻击，玩家输出技能照常。战斗中可点独立「宠物姿态」面板的智/主/被/跟/手按钮即时切换（面板可拖拽）；此处下拉修改脱战后生效",
                order = 10,
                width = "normal",
                values = { smart = "智能", aggressive = "主动", passive = "被动", follow = "跟随", manual = "手动" },
                sorting = { "smart", "aggressive", "passive", "follow", "manual" },
                get = function() return LiuyueChrono:GetSpecConfig("petStance") or "smart" end,
                set = function(_, v)
                    LiuyueChrono:SetSpecConfig("petStance", v)
                    if LiuyueChrono.RotationButton and LiuyueChrono.RotationButton.RequestMacroReinject then
                        LiuyueChrono.RotationButton.RequestMacroReinject()
                    end
                end,
            },
        }
    end,

    GetNextSpell = GetNextSpell,
})
