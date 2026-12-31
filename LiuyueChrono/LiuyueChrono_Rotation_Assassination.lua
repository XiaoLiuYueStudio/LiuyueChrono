-- ============================================================
-- 刺杀贼（毁伤）输出循环
-- 现行装备逻辑见 AssaEquipment。工程炸弹走 APL 公共入口。
-- 10-04 核心决策定稿回顾（逐条定稿 st/cleave/aoe + init 变量 + prev_gcd）：
--   · init 变量层（N3-N51）：裸能量/断档预测/成本模型/割裂价值组/菊花茶模型/嫁祸能量/消失可用
--   · prev_gcd CLEU 追踪器：PrevGcdIs/TimeSinceCast（prev_gcd.1.mutilate / action.X.time_since）
--   · st 单体列表（N11-N23）：缺流血割裂→冷血双毁伤→高能割裂→满能毒伤(CP>=4)→双毁伤→溢出/高星/平稳期/爆发期毒伤→低星/高能毁伤
--   · cleave(2-4)/aoe(5+) 群体路径：BF激活期按敌人数分流，5+走刀扇群A(aoe列表无群体毒伤)，2-4走毒伤循环(cleave，BF顺劈第2目标)
--   · cds 时序：冷血(N9/N10)、消失补灭绝(N5-7)、嫁祸(default N9 tott_energy)、菊花茶(cds N7 tea_usable)
--   核心哲学：宁可毒伤buff短暂断档0.5-1s，绝不提前覆盖还剩>3s的buff（WotLK无pandemic，提前放=重置覆盖=净亏）
--   时光服近似：天赋rank不可读→二元IsKnown+满级常量；proc类/套装/雕文无ID→默认分支；满能量强制毒伤口径 CP>=4（用户确认，推翻旧CP>=5）
--   保留：BossStrats场景门控/XT-002心脏/锋鳞躲击飞/雷纳塔基饰品时序/毒爆宏-217/乱舞宏-201/-218/防御打断破甲转嫁潜行/smartAOE决议/自动割裂开关
--   10-14 全部口径定稿（用户确认，替换此前多处「有意分歧/近似」）：
--     · BF 开启：单体(<=1目标)走 st N8「slice.up 即开」（70秒内boss乱舞天赋打单体收益大-橙弓，BF单体非无收益）；2-4目标走 cleave N9「slice.up & 高星门控」；>3目标/场景强制仍裸开（替换旧「切割>=17s+能量>=90」）
--     · 冷血：st N9 真实 tricks_buff.up 门控（tricksBuffUp，替换旧 burstOK 近似）+ solo 兜底（not inGroup 豁免，木桩/单刷冷血能pop；有队伍严格跟嫁祸buff走）
--     · 消失：按天赋分流——BF天赋 st N7（bf.up|group&tricks.cd<=5|fight<=25，不含bloodlust/solo）；非BF天赋 st N5（group&tricks.cd<=5|bloodlust|fight<=25）+ N6 solo（not inGroup & 无流血 & CP<2 & 能量>=50 & hfb<=15）
--     · 毒伤续切割：st/cleave N4（slice.remains<0.5 & CP>=1，切割将掉时毒伤续切割）——同时置于 BF 开启前（列表序 N4 在 N8/N9 前）与通用段补切割/冷血前
--     · 破潜：st N1「stealthed & !hfb天赋 & vanish后5s内 → 平A破潜」——消失补灭绝后立即 auto_attack 破潜，避免潜行空转GCD、灭绝窗口不空耗（TimeSinceCast(26889) 判消失后5s，CLEU 已硬编码追踪消失）；hfb天赋不走此（潜行交 N2 锁喉破潜）
--     · 锁喉：st N2/cleave N2「bf.down & hfb.remains<=15」（stealth 隐式）——潜行主动锁喉续流血养血之饥渴；门控用 isBleeding 自适应（用户定案，替代旧 !group 与 enableSelfGarrote 开关设计）：目标无流血才锁喉，队友(猫德/武器战等)已上流血则不锁喉，零配置自适应队伍构成；通用段以 IsKnown(血之饥渴) 门控覆盖 BF+hfb 混合流
--     · sinister_strike 变体（N24-26）不采纳：配套 init N12 mut_usable 双匕首检测的兜底，毁伤贼必双匕首→mutUsable 恒真→变体永不触发
--     · 消失 aoe N4（10-14 #1 补齐）：5+目标群A期 overkill.down & energy>=50 即消失刷灭绝（aoe N4，比 st N7 宽松、无 boss/嫁祸/临死门控，覆盖非Boss小怪战；保留 sceneBurstOK/!sceneHoldVanish 场景安全门不回退 XT-002心脏/锋鳞躲击飞）
--   10-14 #3 cds 逐个计时定稿（用户确认，沿用敏锐贼成熟做法而非朴素独立席位——规避冰法 FrostMage L497 已验证的独立席位图标卡住坑）：
--     · 速度药水 N8（此前完全缺失）：接入 PotionManager 独立状态机——战前偷药(CheckPreCombatPotion) + 战斗内第二瓶(CheckCombatPotion 复用通用爆发同步口径，ShadowDance* 锚灭绝/乱舞/消失CD)，防卡死全交 PM（combatPotionUsed 闩定+GateRecommend 熔断）
--     · 种族/饰品/手套 N2-N5/N11/N12：保留 -201/-217 捆绑宏（off-GCD 与伤害同步 stacking），给 -217 加 cdsBurstWindow 门控（overkill.up|bf.up|ttd<15 才用捆绑宏、窗外裸毒伤 ID.Envenom）——「种族/饰品只在爆发窗交」，伤害照常不丢
--     · 炸弹 N9/N10 随 -217 捆绑触发（原本 ASAP，灭绝覆盖战斗绝大部分→近似 ASAP）；雷纳塔基 N6/菊花茶 N7 已独立实现不动
--     · 【工程手套/炸弹卡CD重构】手套(N12)/炸弹(N9/N10)已从 -201/-217/-218 等爆发宏剥离，改走共享死席位 -112 独立「有了就用」卡CD（不再等灭绝/乱舞窗）；useGloves/useBombs 双开关 + 动态宏按开关拼接（详见 Subtlety.lua RebuildRogueGloveBombMacro）
--   10-16 N13 高能割裂收紧（用户确认毒伤覆盖优先，收紧 allowedGap；实测「毒伤马上断却打割裂致毒伤断很久」）：
--     · 价值判断从「预计断档<=allowedGap（N38 动态 0.5~1s）」收到「<=0」——毒伤 buff 必须完全撑到割裂后下次毒伤(envenomRemains>=ruptureNextEnvenomTime，零断档)才打割裂
--     · 根因：割裂是终结技、消耗全部 CP，毒伤不够充足时打割裂→CP 清零→buff 自然掉→重新攒星数秒才补毒伤=毒伤断档；N13 又排在 N14 满能毒伤/N16 溢出毒伤之前，抢先打割裂就跳过补毒伤
--     · 收紧后毒伤快断时 N13 不触发，自动让位下方 N14/N16 补毒伤；N38 allowedGap 价值组保留计算供回退。症状2(N18 平稳期毒伤高能门槛)按用户确认保持不动
--   10-16 #2 爆发时序三修（用户确认：冷血爆发窗pop + 职业饰品/菊花茶灭绝窗独立开）：
--     · 冷血补齐 st N9 pop 节点：此前全项目只有「乱舞激活期」pop(L839)，通用段/深毁伤贼/乱舞CD期完全不pop→「5星不放冷血、饰品快结束才放冷血」。新增通用段 pop：灭绝/嫁祸/嗜血/乱舞任一在身 + CP>=4 + 毒伤可放(envenomDown|deficit<=5) → off-GCD 单独pop，下帧 N14 毒伤吃必暴；N13 高能割裂加 not coldBloodEnvenom（冷血在身不让割裂偷必暴）
--     · 职业饰品(雷纳塔基)独立到灭绝窗：-217 毒爆宏剥离 /use 13/14（RotationButton 条件剥离，仅装雷纳塔基生效、不影响其他主动饰品用户）；0.6 独立席位窗口从「乱舞期」扩到「灭绝窗(overkill>0) 或 乱舞期」+ 能量<=30 不溢出 + XT002心脏前压制
--     · 菊花茶默认开启(enableThistleTea true)，灭绝窗内 teaUsable(模型:爆发窗覆盖下次毒伤+能量差茶越槛)触发；与饰品8秒互斥(teaLocked/renatakiRecent)防双回能溢出——沿用08-31互斥架构
-- ============================================================
local _, LiuyueChrono = ...
LiuyueChrono.Rotations = LiuyueChrono.Rotations or {}

-- 【11-06】激进模式(3 星)毁伤能量门槛：50 能量就打（默认 80 维持原行为）。
--   放在文件级作用域：之前误插在 tick 内的嵌套 if 块里，块外读到 nil → APL 报“compare number with nil”。
local ASSA_AGGRESSIVE_MUT_ENERGY = 55   -- 【11-15】毁伤实际成本 53~55，按 55 算（够一次就放）

local CS = LiuyueChrono.CombatState
local APL = LiuyueChrono.APL
local PM = LiuyueChrono.PotionManager   -- 药水管理器（速度药水 N8：战前偷药 + 战斗内第二瓶，10-14 接入，沿用敏锐/猫德成熟做法）

-- 3.3.5 兼容：IsPlayerSpell 在 MoP 才引入，3.3.5 仅 IsSpellKnown
local function IsKnown(spellID)
    if IsPlayerSpell and IsPlayerSpell(spellID) then return true end
    if IsSpellKnown and IsSpellKnown(spellID) then return true end
    return false
end

-- 冷血是独立动作。只在施放成功或看到增益后保护毒伤，给增益同步留一个短窗口。
local coldBloodAt, coldBloodSpentAt, coldBloodSpentOn = -100, -100, nil
local function TrackColdBlood(sid)
    if sid == 14177 then
        coldBloodAt = GetTime()
        coldBloodSpentAt, coldBloodSpentOn = -100, nil
    elseif coldBloodAt > coldBloodSpentAt and (sid == 57993 or sid == 48666 or sid == 51723 or sid == 48672 or sid == 48668) then
        coldBloodSpentAt, coldBloodSpentOn = GetTime(), sid
    end
end

local function EnvenomEnabled(ID)
    local skills = LiuyueChrono.RotationSkills
    if skills and (not skills.Allowed("assassination", ID.Envenom)
        or not skills.Allowed("assassination", -217)) then return false end
    return IsKnown(ID.Envenom) or (skills and skills.Learned and skills.Learned("毒伤", ID.Envenom))
end

-- 只决定高星毒伤是否值得现在配冷血。各个时间窗口均不能绕过施法前提。
local function ColdBloodTiming(CS, APL, elapsed, cp, window, poisonWindow, grouped)
    local ttd = CS:GetTargetDeadTime() or 0
    local dying = ttd > 0 and ttd <= 5
    if not (poisonWindow or dying) then return false end
    if dying then return true end
    if grouped and not window then return false end
    local plan = LiuyueChrono.ColdBloodPlan
    local must = plan and plan.MustUseNow and plan:MustUseNow(elapsed)
    local proc = CS.GetTrinketProcRemain and (CS:GetTrinketProcRemain() or 0) > 0
    local hp = APL:GetHPPercent("target") or 100
    local ending = hp > 0 and hp < 15
    if must or ending then return true end
    if proc and plan and plan.SliverHoldNow and plan:SliverHoldNow() then return false end
    if proc or elapsed <= 12 then return true end
    if CS.IsProcRecentlyEnded and CS:IsProcRecentlyEnded(25) then return false end
    if plan and plan.CanWait and (not plan.Info or plan:Info()) and plan:CanWait(elapsed) then return false end
    return cp >= 5 or window
end

-- 临死倾泻药水直推节流（DirectPotionGate 要求调用方保证3秒间隔，否则再次进入即被判为上次未消耗=失败触发熔断）
local lastPotionDumpAt = 0

-- [临时诊断日志节流] 毒伤覆盖/高能割裂/消失决策追踪（1s节流防刷屏；分析完移除）
local lastDiagEnvAt = 0
local lastDiagVanAt = 0

-- 自动保命：被近战物理攻击时间追踪（供闪避判断，同敏锐）
-- 双时间戳：倒数第二次被打也在2秒内 = 2秒内挨了2次以上（持续挨打）
local lastPhysicalHitTime = 0
local prevPhysicalHitTime = 0
-- 玩家GUID登录内不变，缓存后CLEU直接比对，免每条日志重复调UnitGUID("player")
local playerGUID
-- 装备起手以本人对当前目标的有效伤害计时。复用已有战斗日志回调，白字和技能伤害不建事件表。
local items = {}
local directHits = {
    [48666]=true, [48665]=true, [57993]=true, [48668]=true, [48691]=true,
    [51723]=true, [52874]=true, [52875]=true, [52876]=true, [52877]=true,
}
local defenseFrame = CreateFrame("Frame")
defenseFrame:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")
defenseFrame:SetScript("OnEvent", function(self, event, ...)
    if not LiuyueChrono:IsSpecListening("assassination") then return end   -- 关闭态/非刺杀：静默短路（CLEU 高频）
    if not CombatLogGetCurrentEventInfo then return end
    local _, kind, _, source, _, _, _, dest, _, _, _, spellOrAmount, _, _, amount = CombatLogGetCurrentEventInfo()
    if kind ~= "SWING_DAMAGE" and kind ~= "SWING_MISSED" and kind ~= "SPELL_DAMAGE" then return end
    playerGUID = playerGUID or UnitGUID("player")
    if not playerGUID then return end
    if source == playerGUID and dest and dest == UnitGUID("target") then
        local damage = kind == "SWING_DAMAGE" and spellOrAmount
            or (kind == "SPELL_DAMAGE" and directHits[spellOrAmount] and amount)
        if type(damage) == "number" and damage > 0 then
            items.guid, items.hit = dest, GetTime()
        end
    end
    if dest ~= playerGUID or kind == "SPELL_DAMAGE" then return end
    prevPhysicalHitTime = lastPhysicalHitTime
    lastPhysicalHitTime = GetTime()
end)

-- ==================== prev_gcd 追踪器（N17高星毒伤/N12冷血/N23防双毁伤依赖 prev_gcd.1.mutilate）====================
-- 时光服无原生 prev_gcd API，用本地 CLEU SPELL_CAST_SUCCESS 记录最近成功施放的 GCD 技能。
-- 沿用 CombatState teaFrame 同款「零分配快路径 + 防御化字段扫描」范式（魔改服 CLEU 字段可能位移）：
-- 先 pcall 取前3字段判 SPELL_CAST_SUCCESS，命中才建整表；来源扫[2..6]确认本人，spellId 扫[8..14]。
local TRACKED_GCD_SPELLS = {
    [48666] = true,  -- 毁伤 Mutilate
    [57993] = true,  -- 毒伤 Envenom
    [48672] = true,  -- 割裂 Rupture
    [6774]  = true,  -- 切割 Slice and Dice
    [48676] = true,  -- 老锁喉 Garrote
    [51723] = true,  -- 刀扇 Fan of Knives
    [51662] = true,  -- 血之饥渴 Hunger for Blood
    [48667] = true,  -- 邪恶攻击 Sinister Strike
    [48668] = true,  -- 剔骨 Eviscerate
}
local lastGcdCastID, prevGcdCastID, lastGcdCastTime = 0, 0, 0   -- prev_gcd.1（最近/上上次 GCD 技能）
local lastCastTimeOf = {}   -- [spellID]=GetTime()，供 action.X.time_since（消失/毒伤/嫁祸）
-- 【Q4修复 2026-10-30】消失墙钟时戳，独立于 lastCastTimeOf：脱战清空(L432)会抹掉 lastCastTimeOf，
--   而「消失清仇恨→短暂脱战」正是收口最该生效的场景，故单存一份不随脱战清空的墙钟时戳供收口判据。
local lastVanishWallTime
local castTrackFrame = CreateFrame("Frame")
castTrackFrame:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")
castTrackFrame:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
castTrackFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
castTrackFrame:RegisterEvent("PLAYER_TARGET_CHANGED")
castTrackFrame:RegisterEvent("ENCOUNTER_START")
castTrackFrame:RegisterEvent("ENCOUNTER_END")
castTrackFrame:SetScript("OnEvent", function(self, event, unit, castGUID, sid)
    if event == "ENCOUNTER_START" then
        items.start, items.flurryAt = nil, nil
        items.guid, items.hit, items.contact = nil, nil, nil
        return
    end
    if event == "PLAYER_TARGET_CHANGED" then
        items.guid, items.hit, items.contact = nil, nil, nil
        return
    end
    if event == "PLAYER_REGEN_ENABLED" or event == "ENCOUNTER_END" then
        items.guid, items.hit, items.contact = nil, nil, nil
        -- 消失可短暂脱战。保留本场首击时间，重新贴身后仍按后续轮次处理。
        if event == "ENCOUNTER_END" or not lastVanishWallTime or GetTime()-lastVanishWallTime > 3 then
            items.start, items.flurryAt = nil, nil
        end
        coldBloodAt, coldBloodSpentAt, coldBloodSpentOn = -100, -100, nil
        return
    end
    if event == "UNIT_SPELLCAST_SUCCEEDED" then
        if unit == "player" and LiuyueChrono:IsSpecListening("assassination") then
            TrackColdBlood(sid)
            if sid == 13877 then items.flurryAt = GetTime() end
            if sid == 26889 then lastVanishWallTime = GetTime() end
        end
        return
    end
    if not LiuyueChrono:IsSpecListening("assassination") then return end   -- 关闭态/非刺杀：静默短路（CLEU 高频）
    if not CombatLogGetCurrentEventInfo then return end
    local ok, a, b, c = pcall(CombatLogGetCurrentEventInfo)
    if not ok then return end
    if a ~= "SPELL_CAST_SUCCESS" and b ~= "SPELL_CAST_SUCCESS" and c ~= "SPELL_CAST_SUCCESS" then return end
    local info = { CombatLogGetCurrentEventInfo() }
    local pguid, pname = UnitGUID("player"), UnitName("player")
    local mine = false
    for i = 2, 6 do
        local v = info[i]
        if v == pguid or v == pname then mine = true break end
    end
    if not mine then return end
    -- spellId 扫[8..14]（实测在[12]，防御覆盖位移）：命中 GCD 技能则推进 prev_gcd 链
    for i = 8, 14 do
        local sid = info[i]
        if sid == 13877 then items.flurryAt = GetTime() return end
        if sid == 14177 then TrackColdBlood(sid) return end
        if type(sid) == "number" and (TRACKED_GCD_SPELLS[sid] or sid == 26889 or sid == 57934) then
            TrackColdBlood(sid)
            lastCastTimeOf[sid] = GetTime()
            if sid == 26889 then lastVanishWallTime = GetTime() end   -- 消失墙钟（脱战不清，供 Q4 收口）
            if TRACKED_GCD_SPELLS[sid] then
                prevGcdCastID = lastGcdCastID
                lastGcdCastID = sid
                lastGcdCastTime = GetTime()
            end
            return
        end
    end
end)
-- prev_gcd.1 是否为某技能（prev_gcd.1.mutilate / prev_gcd.1.envenom）
local function PrevGcdIs(spellID)
    return lastGcdCastID == spellID
end
-- 某技能距上次成功施放的秒数（action.X.time_since；从未施放返回 999）
local function TimeSinceCast(spellID)
    local t = lastCastTimeOf[spellID]
    return t and (GetTime() - t) or 999
end
-- 【Q4修复 2026-10-30】消失后 sec 秒内（墙钟，独立于脱战清空 lastCastTimeOf）：
--   消失清仇恨会使玩家短暂脱战(UnitAffectingCombat=false，即使Boss仍在与坦克战斗)，
--   此时 inCombat 门控的潜行死键收口会失效 → StartAttack 死键 → 「消失后不动」。
local function VanishedRecently(sec)
    return lastVanishWallTime ~= nil and (GetTime() - lastVanishWallTime) <= sec
end

-- 战斗时间追踪（延迟BF场景门控用：进战记录，脱战清空）
local combatStartTime

-- 躲技能链：大爆炸「消失后补闪避」跨帧状态（敏锐/刺杀同款；闪避会破潜行，故等消失无敌帧躲完命中后约3秒再交）
-- pendingDodgeEvasion=已武装待触发；dodgeEvasionArmTime=消失推荐时刻(墙钟,推荐≈实际施放)；dodgeEvasionDelay=消失后延迟秒数(取自 BossStrats 窗口 evasionAfter)
local pendingDodgeEvasion = false
local dodgeEvasionArmTime = 0
local dodgeEvasionDelay = 3

-- 流血 DEBUFF 列表（用于血之饥渴检测，深毁伤专属）
local bleedingDebuffs = {
    48574,  -- 斜掠
    49800,  -- 猫割裂
    413763, -- 重伤
    47465,  -- 撕裂
    48672,  -- 贼割裂
    48676,  -- 老锁喉
    1284409,-- 新锁喉
}

-- 统计近战范围内敌人数量（用毁伤射程判断，遍历活跃姓名板）
local function countMeleeEnemies(mutilateSpellName)
    local count = 0
    local counted = {}
    for u in pairs(APL.activePlates) do
        if UnitExists(u) and UnitCanAttack("player", u) and not UnitIsDead(u) then
            if IsSpellInRange(mutilateSpellName, u) == 1 then
                if not APL:IsAOEIgnoredUnit(u) then
                    local guid = UnitGUID(u)
                    if guid and not counted[guid] then
                        counted[guid] = true
                        count = count + 1
                    end
                end
            end
        end
    end
    return count
end

-- 卡拉赞的刀扇特例也遵守单体键、半自动开关和人数设置。只计本场可参与群攻的目标。
local function AssaFanMode(encounterID, targetName)
    local fan, onAdd, adds, boss = LiuyueChrono.BossStrats:KarazhanFanMode(encounterID, targetName)
    if not fan then
        if fan == false and LiuyueChrono:IsManualAOE() then return nil, false end
        return fan, onAdd
    end
    if not adds then return false, false end  -- 兼容仅返回两个值的旧场景模块
    if LiuyueChrono:IsForceSingle() then return false, false end
    if LiuyueChrono:IsManualAOE() then return true, onAdd end
    if not LiuyueChrono:GetSpecConfig("smartAOE") then return false, false end
    local count = adds + (boss and 1 or 0)
    if count < (LiuyueChrono:GetSpecConfig("aoeThreshold") or 2) then return false, false end
    -- 邪蹄优先救人和压本体，零散小鬼留给顺劈。夜之魇由当前目标区分清怪和压本体。
    if encounterID == 657 and (targetName == "恶魔之链" or adds < 3) then return false, false end
    if encounterID == 662 and not onAdd and adds < 3 then return false, false end
    return true, onAdd
end

-- ==================== 躲技能框架 + XT-002心脏检测（复用敏锐贼躲技能框架；2026-10-13 用户定案：只加刺杀贼、不公共化）====================
-- 按名称查找单位帧：target/focus/boss1-4/姓名板（复用敏锐贼 TocFindUnit，姓名板走本文件级 APL local）
local function TocFindUnit(name)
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

-- 通用读条检测（复用敏锐贼 GetBossCastElapsed，含魔改服 UnitCastingInfo 签名自适应实测修复）：
-- 按 boss 名找单位帧，UnitCastingInfo 匹配读条名（不需 spellId，魔改服改名只调配置），返回「已进行秒数, 总时长」
local dodgeCastLoggedStart = nil   -- DODGE-CAST 首帧日志去重（按 startTime，一次读条只记一条）
local function GetBossCastElapsed(bossName, castName)
    if not bossName or not castName then return nil end
    local u = TocFindUnit(bossName)
    if not u then return nil end
    local name, _, _, r4, r5, r6 = UnitCastingInfo(u)
    if name ~= castName then return nil end
    -- 签名自适应：魔改客户端 UnitCastingInfo 为零售布局 startTime(4)/endTime(5)；3.3.5 原生布局 startTime(5)/endTime(6)。
    -- 判定口径：相邻两位均为数字且差值在(0,60秒)内才认定为时间戳对（castID小整数、texture字符串天然区分，两布局都免疫）。
    local startTime, endTime
    if type(r4) == "number" and type(r5) == "number" and r5 > r4 and (r5 - r4) < 60000 then
        startTime, endTime = r4, r5   -- 零售布局（魔改客户端实测）
    elseif type(r5) == "number" and type(r6) == "number" and r6 > r5 and (r6 - r5) < 60000 then
        startTime, endTime = r5, r6   -- 3.3.5 原生布局（含 rank 列）
    end
    if not startTime then return nil end
    local elapsed = GetTime() - startTime / 1000
    local total = (endTime - startTime) / 1000
    if elapsed < 0 or elapsed > total then return nil end
    if LiuyueChrono.DebugLog and dodgeCastLoggedStart ~= startTime then
        dodgeCastLoggedStart = startTime
        LiuyueChrono:DebugLog("DODGE-CAST", "检测读条 %s@%s elapsed=%.2f total=%.2f 布局=%s",
            tostring(castName), tostring(bossName), elapsed, total, tostring(type(r4) == "number" and "retail" or "335"))
    end
    return elapsed, total
end

-- ==================== XT-002拆解者心脏锁存（简化版：刺杀贼只需 seen 压制爆发，无敏锐的消失/舞/伏击/嫁祸连招编排）====================
local xtHeartSeen, xtHeartDone = false, false   -- 脱战重置见 combatStartTime 块
local XT_HEART_NAME = "拆解者之心"
-- 心脏unit「拆解者之心」出现→seen（心脏前压制消失/冷血/菊花茶，心脏期放行）；seen后消失→done（心脏被打爆，切常规）
local function XtDetectHeart()
    local heartUnit = TocFindUnit(XT_HEART_NAME)
    if heartUnit then xtHeartSeen = true
    elseif xtHeartSeen then xtHeartDone = true end
end

-- 首轮对齐毒伤或乱舞。后续从装备实际就绪算起，只为即将出现的窗口短等。
local function ShouldUseRing(mode, now, ready, finish, remaining, period, usedAt)
    if not items.contact then return false end
    if mode == "cd" or finish then return true end
    local elapsed = now - items.start
    local repeatUse = usedAt and usedAt >= items.start
    local wait = items.flurry and 3 or 2
    local cd = period or 120
    if remaining and remaining > 0 then
        if remaining <= 20 or (remaining >= cd and remaining % cd <= (repeatUse and wait or 10)) then
            return true
        end
    end
    local poisonSoon = not items.flurry and items.poisonSoon and EnvenomEnabled(APL.ID)
    if repeatUse then
        if not remaining or remaining <= 0 or now-ready >= wait then return true end
        if items.flurry then
            return items.active or not items.planned or items.bfCD <= 0.2 or items.bfCD > wait
        end
        return items.poison or not poisonSoon
    end
    if elapsed >= 8 then return true end
    if items.flurry then
        return elapsed >= 3.5 and (items.active or (items.planned and items.bfCD <= 0.2))
    end
    return elapsed >= 5.5 and items.built and (items.poison or poisonSoon)
end

local function AssaEquipment(aux, melee, stealth, isBF, sceneBFOK, bfCD, bfUp, slice, hunger, poison, poisonSoon)
    local now = GetTime()
    -- 转嫁、切割、嫁祸、友方伤害及旧目标的 DoT 不能代替首击。离开近战后须重新命中。
    if not melee or stealth > 0 then items.hit, items.guid = nil, nil end
    items.contact = items.hit and now-items.hit <= 3 and items.guid == UnitGUID("target")
    if items.contact then
        items.start = items.start or items.hit
        items.flurry, items.bfCD = isBF, bfCD
        items.active = bfUp or (items.flurryAt and now-items.flurryAt < 1)
        items.planned = isBF and sceneBFOK and slice and LiuyueChrono:GetSpecConfig("enableBladeFlurry") ~= false
        items.built, items.poison, items.poisonSoon = slice and hunger, poison, poisonSoon
    end
    -- 保留原来的饰品判定，橙戒单独按天赋处理。装备等待中交还正常循环。
    local item = aux:CheckEquipment("assassination")
    if item then return item end
    if not items.contact or not aux.CheckGloves then return end
    local elapsed = now - items.start
    local aligned = elapsed >= 3.5 and ((isBF and (items.active or (items.planned and bfCD <= 0.2)))
        or (not isBF and items.built))
    -- 首轮至多等六秒，之后按真实 CD 用，包括两枚戒指之间的第二双手套。
    if aligned or elapsed >= 6 or (aux.BossFinish and LiuyueChrono:IsGlovesEnabled() and aux:BossFinish()) then
        return aux:CheckGloves(false, true)
    end
end

LiuyueChrono:RegisterRotation("assassination", {
    ShouldUseRing = ShouldUseRing,
    meta = {
        class = "ROGUE", tab = 1, order = 2, label = "刺杀",
        keyTalents = {
            -- 血之饥渴(51点天赋，深毁伤)、毁伤(刺杀系31点，剑舞毁伤也必点)
            { tab = 1, spellID = 51662, name = "血之饥渴" },
            { tab = 1, spellID = 48666, name = "毁伤" },
        },
    },
    -- 盗贼三系共用敏锐循环定义的共享席位表（TOC 中 Subtlety 先加载）
    ActionEntries = LiuyueChrono.RogueSharedActions,
    name = "小六月（盗贼-刺杀）",

    GetDefaultConfig = function()
        return {
            autoTricksTrade = true,
            autoVanish = true,
            -- 【11-09】消失躲一切：开=有躲技能机制的首领保留消失给躲；关=正常用消失打灭绝爆发
            vanishReserveAll = true,
            autoExposeArmor = false,
            autoKick = false,
            -- 自动保命（闪避/佯攻，含祖尔金旋风斩→闪避）
            autoDefense = false,
            enableThistleTea = true,     -- 10-16 默认开（灭绝窗内 teaUsable 触发；与饰品8秒互斥防溢出）
            enableBladeFlurry = true,    -- 自动剑刃乱舞（仅乱舞毁伤流派生效；关闭后手动开乱舞，激活期循环照常）
            enableRupture = true,        -- 自动割裂（关闭后两处割裂入口都不推荐；注：深毁伤流血靠割裂维持，关闭会影响血之饥渴）
            enableAggressiveEnvenom = false,  -- 激进毒伤：只打4星+毒伤，3星改毁伤攒星再毒（默认关＝原3星高能毒伤行为）
            smartAOE = true,
            aoeThreshold = 2,
            enableColdBlood = true,
            autoBurstNonBoss = false,
            useGloves = true,            -- 工程手套首轮对齐，后续卡 CD
            useBombs = true,             -- 工程炸弹卡CD（有了就用，独立开关，需学工程）
        }
    end,

    GetOptions = function()
        return {
            assaHeader = {
                type = "header",
                name = "【刺杀贼（毁伤）专精设置】",
                order = 1,
            },
            autoTricksTrade = {
                type = "toggle",
                name = "自动嫁祸",
                desc = "勾选后会自动施放嫁祸（优先焦点，其次目标的目标）",
                order = 2,
                get = function() return LiuyueChrono:GetSpecConfig("autoTricksTrade") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoTricksTrade", v) end,
            },
            autoVanish = {
                type = "toggle",
                name = "自动消失",
                desc = "勾选后会自动施放消失（用于灭绝 buff）",
                order = 3,
                get = function() return LiuyueChrono:GetSpecConfig("autoVanish") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoVanish", v) end,
            },
            vanishReserveAll = {
                type = "toggle",
                name = "消失躲一切",
                desc = "开启后预留消失，在埃兰之影魔爆术、玛克扎尔王子暗影新星或格鲁尔碎裂读条最后 0.35 秒推荐。关闭后不为这三招保留消失。",
                order = 3.5,
                get = function() return LiuyueChrono:GetSpecConfig("vanishReserveAll") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("vanishReserveAll", v) end,
            },
            autoExposeArmor = {
                type = "toggle",
                name = "自动保持破甲",
                desc = "勾选后自动检测目标破甲(8647)，无破甲时优先补破甲；战士破甲存在时不重复补",
                order = 4,
                get = function() return LiuyueChrono:GetSpecConfig("autoExposeArmor") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoExposeArmor", v) end,
            },
            autoKick = {
                type = "toggle",
                name = "自动打断",
                desc = "勾选后自动打断目标施法（脚踢），需要能量>25",
                order = 5,
                get = function() return LiuyueChrono:GetSpecConfig("autoKick") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoKick", v) end,
            },
            autoDefense = {
                type = "toggle",
                name = "自动保命",
                desc = "勾选后：祖尔金旋风斩自动开闪避；持续挨打且血量<60%开闪避；血量<25%对目标打佯攻降仇恨",
                order = 5.5,
                get = function() return LiuyueChrono:GetSpecConfig("autoDefense") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoDefense", v) end,
            },
            enableThistleTea = {
                type = "toggle",
                name = "菊花茶",
                desc = "勾选后能量不足40时自动吃菊花茶（身上没有则自动跳过）",
                order = 6,
                get = function() return LiuyueChrono:GetSpecConfig("enableThistleTea") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("enableThistleTea", v) end,
            },
            enableBladeFlurry = {
                type = "toggle",
                name = "自动剑刃乱舞",
                desc = "仅「乱舞毁伤」流派（点出剑刃乱舞13877）生效：Boss战/爆发窗口自动开乱舞（捆绑种族宏/饰品；手套和炸弹独立判断）。关闭后助手不自动开乱舞，由你手动施放；手动开后乱舞激活期的多目标循环照常运行",
                order = 6.5,
                get = function() return LiuyueChrono:GetSpecConfig("enableBladeFlurry") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("enableBladeFlurry", v) end,
            },
            enableRupture = {
                type = "toggle",
                name = "自动割裂",
                desc = "勾选后才会推荐割裂（含深毁伤补流血割裂与高能割裂两处）。关闭后完全不推荐割裂。注：深毁伤流派的流血靠割裂维持，关闭会影响血之饥渴的触发（仅剩潜行锁喉提供流血）",
                order = 6.7,
                get = function() return LiuyueChrono:GetSpecConfig("enableRupture") ~= false end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("enableRupture", v) end,
            },
            enableAggressiveEnvenom = {
                type = "toggle",
                name = "激进毒伤(只打4星+)",
                desc = "勾选后只打4星及以上毒伤：3星时不再等 70/爆发60 能量的毒伤，改由毁伤攒到4星以上再毒伤（3星毁伤能量门槛 50，到 50 就打）。\n未勾选＝老逻辑不变：3星仍是等 70/爆发60 能量直接毒伤，极少在 3 星打毁伤（仅毒伤buff还在、无法刷新时按 80 能量兜底攒星）。（N16溢出/N18平稳期/N19-21爆发期毒伤门槛 CP≥3→CP≥4，含乱舞cleave）。会尽量保持毒伤覆盖，但宁可短暂断档也不打3星毒伤。默认关闭＝保持原有3星高能毒伤行为",
                order = 6.8,
                get = function() return LiuyueChrono:GetSpecConfig("enableAggressiveEnvenom") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("enableAggressiveEnvenom", v) end,
            },
            smartAOE = {
                type = "toggle",
                name = "半自动AOE",
                desc = "≥目标数阈值时自动切换多目标策略（乱舞分支优先群体毒伤/毁伤），关闭则始终按单目标循环",
                order = 7,
                get = function() return LiuyueChrono:GetSpecConfig("smartAOE") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("smartAOE", v) end,
            },
            aoeThreshold = {
                type = "range",
                name = "AOE目标数阈值",
                desc = "近战范围内敌人数≥该值才切换多目标策略（默认2）",
                min = 2, max = 6, step = 1,
                order = 8,
                get = function() return LiuyueChrono:GetSpecConfig("aoeThreshold") or 2 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("aoeThreshold", v) end,
            },
            enableColdBlood = {
                type = "toggle",
                name = "自动冷血",
                desc = "仅在4至5星且能立即接毒伤时开启冷血，关闭后不自动开冷血",
                order = 9,
                get = function() return LiuyueChrono:GetSpecConfig("enableColdBlood") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("enableColdBlood", v) end,
            },
            autoBurstNonBoss = {
                type = "toggle",
                name = "非Boss战也爆发",
                desc = "默认消失/冷血/剑刃乱舞仅Boss战使用；勾选后小怪战也会自动爆发",
                order = 10,
                get = function() return LiuyueChrono:GetSpecConfigRaw("autoBurstNonBoss") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoBurstNonBoss", v) end,
            },
            -- 手套与炸弹使用独立开关和宏。
            useGloves = {
                type = "toggle",
                name = "工程手套",
                desc = "本人命中首领后，起手配合血之饥渴或剑刃乱舞，后续冷却转好即用。关闭后手动使用。",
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
            assaNote = {
                type = "description",
                name = "|cFF888888说明：刺杀贼分「深毁伤」（点出血之饥渴51662）与「乱舞毁伤」（点出剑刃乱舞13877）两种分支，自动识别。其余通用项请在「通用设置」中配置。|r",
                order = 11,
                fontSize = "medium",
            },
        }
    end,

    GetNextSpell = function(dodgeReserve)
        local APL = LiuyueChrono.APL
        local ID = APL.ID

        local CastWindow = APL:GetCastWindow()
        local NextSpellID = ID.StartAttack

        local mutilateName = LiuyueChrono.Util.SpellName(ID.Mutilate)

        for i = 1, 1 do
            local isDeepAssa = IsKnown(ID.HungerForBlood)
            local isBladeFlurry = IsKnown(ID.BladeFlurry)
            local GCD = CS:GetSpellCD(ID.GCD)
            local Energy = math.min(UnitPowerMax("player", 3), UnitPower("player", 3) + math.ceil(GCD * 10))
            local CP = GetComboPoints("player", "target")
            local inMeleeRange = (IsSpellInRange(mutilateName, "target") == 1)
            local inCombat = UnitAffectingCombat("player")
            local inBossFight = APL:IsBossFight()

            -- 战斗时间追踪（进战记录/脱战清空，供延迟BF场景门控使用）
            if inCombat and not combatStartTime then
                combatStartTime = GetTime()
            elseif not inCombat then
                combatStartTime = nil
                xtHeartSeen, xtHeartDone = false, false   -- 重置XT-002心脏锁存（脱战再进战重新走 本体→心脏）
                lastGcdCastID, prevGcdCastID, lastGcdCastTime = 0, 0, 0   -- 脱战清空 prev_gcd 链
                for k in pairs(lastCastTimeOf) do lastCastTimeOf[k] = nil end
                pendingDodgeEvasion = false   -- 脱战清空躲技能补闪避状态（防跨战斗残留误触发）
            end
            local combatTime = combatStartTime and (GetTime() - combatStartTime) or 0
            -- XT-002拆解者(747)心脏场景：encounterID判定（不依赖strategy，XT-002走单体毒伤流派isBladeFlurry=false取不到strategy）
            local isXT002 = ((LiuyueChrono.currentEncounterID or 0) == 747)
                or ((UnitName("target") or ""):find("XT-002", 1, true) ~= nil)
            if isXT002 then XtDetectHeart() end   -- 每帧更新心脏锁存（仅XT-002战斗扫描）
            -- Boss战中小怪过滤：目标是Boss级单位才允许开爆发（防止狗头人/虫群甲虫误触发）
            local targetIsBossUnit = APL:IsTargetBossUnit()
            -- 爆发窗口：默认仅Boss战；勾选「非Boss战也爆发」后小怪战同样生效
            -- 场景门控：策略表按目标名直压（SWP1外场卡雷苟斯压爆发只给内场萨索瓦尔，2026-09-08）
            local sceneBurstOK = LiuyueChrono.Util.SceneBurstOK()
            -- XT-002心脏前压制爆发：消失+冷血都走 sceneBurstOK/burstOK，心脏未见→一并压住，心脏出现→放行（憋到心脏期一起交，最大化心脏伤害）
            if isXT002 and not xtHeartSeen then sceneBurstOK = false end
            -- XT-002心脏期(2026-10-13用户补)：心脏阶段打「拆解者之心」/周围小怪(均非Boss级分类)，targetIsBossUnit=false
            --   会压 burstOK，导致剑刃乱舞就绪段(L726)/消失/冷血在心脏爆发窗全被挡。心脏期(seen未done)视为Boss级放行，
            --   让剑刃乱舞天赋(isBladeFlurry)开乱舞AOE清心脏周围小怪、消失+冷血对齐心脏爆发。
            --   心脏前仍被上行 sceneBurstOK=false 压制；心脏打爆(done)后恢复常规 targetIsBossUnit 门控。
            local xtHeartBurst = isXT002 and xtHeartSeen and not xtHeartDone
            local burstOK = ((inBossFight and (targetIsBossUnit or xtHeartBurst)) or (not inBossFight and LiuyueChrono:GetSpecConfig("autoBurstNonBoss"))) and sceneBurstOK
            local useColdBlood = LiuyueChrono:GetSpecConfig("enableColdBlood")

            -- 技能冷却
            local StealthCD = CS:GetSpellCD(ID.Stealth)
            local SliceAndDiceCD = math.max(0, CS:GetSpellCD(ID.SliceAndDice) - GCD)
            local VanishCD = math.max(0, CS:GetSpellCD(ID.Vanish) - GCD)
            local ColdBloodCD = math.max(0, CS:GetSpellCD(ID.ColdBlood) - GCD)
            useColdBlood = useColdBlood and ColdBloodCD <= CastWindow and IsKnown(ID.ColdBlood)
                and LiuyueChrono.RotationSkills.Allowed("assassination", ID.ColdBlood) and EnvenomEnabled(ID)
            -- 毒伤无需检测CD（毒爆宏内部技能好了自然会被用）
            local MutilateCD = math.max(0, CS:GetSpellCD(ID.Mutilate) - GCD)
            local TrickOfTheTradeCD = math.max(0, CS:GetSpellCD(ID.TricksOfTrade) - GCD)
            local KickCD = CS:GetSpellCD(ID.Kick)
            local EvasionCD = CS:GetSpellCD(ID.Evasion)
            local FeintCD = CS:GetSpellCD(ID.Feint)
            local BladeFlurryCD = math.max(0, CS:GetSpellCD(ID.BladeFlurry) - GCD)
            local ThistleTeaOK = LiuyueChrono:GetSpecConfig("enableThistleTea")
                                and (CS:GetBagItemCD(7676) or 0) <= 0 and (GetItemCount(7676) > 0)
            -- 能量回复互斥轮询（菊花茶×职业饰品，08-31）：每帧推进跳变侦测，侦测实现见CombatState
            local renatakiRecent = CS:RenatakiUsedRecent(8)
            local teaRecent = CS:TeaUsedRecent(8)
            -- 茶锁定只在能量仍高时有效（08-31回调）：能量≤30说明茶的+60已消耗，否则8秒锁会盖住整个乱舞窗口，饰品变迟钝
            -- 装了雷纳塔基：乱舞宏改无饰品版-218，饰品改在乱舞期间低能量单独开（防高能量溢出）08-31
            local hasRenataki = CS:GetRenatakiSlot() ~= nil
            local teaLocked = teaRecent and Energy > 30
            local HungerForBloodCD = math.max(0, CS:GetSpellCD(ID.HungerForBlood) - GCD)
            local RuptureCD = math.max(0, CS:GetSpellCD(ID.Rupture) - GCD)
            local GarroteCD = math.max(0, CS:GetSpellCD(ID.GarroteOld) - GCD)

            -- BUFF持续时间
            local StealthDuration = CS:GetBuff("player", ID.Stealth, "HELPFUL|PLAYER")
            -- 潜行是无限期buff：时间字段错位时GetBuff返-1哨兵，-1<=0会让下方"进潜行"分支
            -- 在已潜行时仍推荐潜行；与敏锐同款用IsStealthed覆写为正数标记（各调用点仅做>0/==0/<=0判断）
            if IsStealthed and IsStealthed() then StealthDuration = 999 end
            local SliceAndDiceDuration = math.max(0, CS:GetBuff("player", ID.SliceAndDice, "HELPFUL|PLAYER") - GCD)
            local EnvenomDuration = math.max(0, CS:GetBuff("player", ID.Envenom, "HELPFUL|PLAYER") - GCD)
            -- 冷血 buff 特殊处理：GetBuff 对存在但时间字段错位的 buff 返回 -1 哨兵，
            -- 若用 math.max(0, ...) 会把 -1 钳成 0 → 误判 buff 不存在 → 已开冷血仍反复推荐
            local rawColdBloodBuff = CS:GetBuff("player", ID.ColdBlood, "HELPFUL|PLAYER")
            local ColdBloodBuff = rawColdBloodBuff or 0
            -- 灭绝 buff 同样防 -1 哨兵（与上方冷血同款）：20秒自定义buff时间字段偶发错位
            -- 返回-1，裸 math.max(0,...) 会钳成0 → 误判灭绝不在身 → 消失门控(==0)恒真 → 灭绝没结束就又消失
            local rawExtinction = CS:GetBuff("player", ID.Extinction, "HELPFUL|PLAYER")
            local ExtinctionDuration = (rawExtinction == -1) and -1 or math.max(0, rawExtinction - GCD)
            local BladeFlurryDuration = math.max(0, CS:GetBuff("player", ID.BladeFlurry, "HELPFUL|PLAYER") - GCD)
            local HungerForBloodDuration = math.max(0, CS:GetBuff("player", ID.HungerForBloodBuff, "HELPFUL|PLAYER") - GCD)
            local _, RedirectCount = CS:GetBuff("player", ID.RedirectCharge, "HELPFUL|PLAYER")
            RedirectCount = RedirectCount or 0

            -- 英勇/嗜血急速窗口（喂给 bloodlustRemains → burst_buff / high_energy / 消失时序判定）
            local HeroismDuration = math.max(0, CS:GetBuff("player", ID.Heroism, "HELPFUL") - GCD)
            local BloodlustDuration = math.max(0, CS:GetBuff("player", ID.Bloodlust, "HELPFUL") - GCD)

            -- BurstMacroReady 删除，爆发内容并入毒伤宏（-217）一起放

            -- 目标DEBUFF
            local DeadlyPoisonDuration = math.max(0, CS:GetDebuff("target", ID.DeadlyPoison, "HARMFUL|PLAYER") - GCD)

            -- ==================== 模型变量层（init N3-N25；时光服不可得状态按注释近似）====================
            -- 能量口径：energy.current 是裸值；现有 Energy(上方) 含 GCD 补偿，毒伤/毁伤决策统一改用 rawEnergy
            local rawEnergy = UnitPower("player", 3)
            local energyMax = UnitPowerMax("player", 3)
            local energyDeficit = math.max(0, energyMax - rawEnergy)   -- energy.deficit
            local _, regen = GetPowerRegen()                           -- energy.regen（select(2)=实际回能）
            if not regen or regen <= 0 then regen = 10 end
            local gcdMax = math.max(GCD, 1.0)                          -- gcd.max，兼作 mutilate.execute_time 近似
            -- 毒伤 buff（buff.envenom.remains/up/down；EnvenomDuration 已扣 GCD）
            local envenomRemains = EnvenomDuration
            local envenomUp = EnvenomDuration > 0
            local envenomDown = EnvenomDuration <= 0
            -- proc/套装 buff：
--   · coup_de_grace=37171 毁伤后毒伤免费（已确证）
--   · 十字军试炼(T9) 两件套（时光服原文）：「你的割裂技能每次造成伤害时会有一定几率使你
--     下一个技能所消耗的能量值减少 40 点。」——只影响"下个技能成本"，故仅接进成本模型。
--     【已确认 11-06】触发光环名「节能」，ID 67210，IconID 136116，持续 15 秒；
--     与德鲁伊天赋「清晰预兆 16870」无关（暴雪复用了 Clearcasting 光环模板，名字容易混）。
--     4 件套是割裂/出血/影袭/背刺/毁伤暴击+5%，纯客户端结算，循环无需判定。
            local coupDeGraceUp = CS:GetBuff("player", ID.CoupDeGrace, "HELPFUL") > 0
            -- 有「节能」时毁伤成本 55 → 15（15 秒窗口，足以打 2~3 次毁伤）
local t9CostProcUp = CS:GetBuff("player", ID.T9Buff, "HELPFUL") > 0
            -- 灭绝（buff.overkill=58427=Extinction；-1 哨兵按满 20s 处理）
            local overkillRemains = (ExtinctionDuration < 0) and 20 or ExtinctionDuration
            -- 嫁祸 buff（buff.tricks_of_the_trade_buff；沿用现有 ToTDur 检测口径）
            local rawTricksBuff = CS:GetBuff("player", ID.TricksOfTrade, "HELPFUL|PLAYER")
            local tricksBuffRemains = (rawTricksBuff == -1) and 30 or math.max(0, rawTricksBuff - GCD)
            local tricksBuffUp = tricksBuffRemains > 0
            -- 英勇/嗜血（buff.bloodlust；proc_ap/blood_fury/burst_of_energy 时光服无 ID → 近似 false）
            local bloodlustRemains = math.max(HeroismDuration, BloodlustDuration)
            local bloodlustUp = bloodlustRemains > 0
            local bladeFlurryUp = BladeFlurryDuration > 0
            local sliceUp = SliceAndDiceDuration > 0
            -- 冷血毒伤刚出手时，回星可能先于切割刷新。下一公共冷却内不拿这 1 星再打毒伤。
            local canRefreshSliceWithEnvenom = CP >= 1 and not (CP == 1
                and coldBloodSpentOn == ID.Envenom and GetTime() - coldBloodSpentAt <= 1.5)
            local hfbRemains = HungerForBloodDuration
            -- 流血检测（variable.is_bleeding；深毁伤割裂/血之饥渴判据，提到顶层供 st N11 复用）
            local isBleeding = false
            for _, debuffID in ipairs(bleedingDebuffs) do
                if CS:GetDebuff("target", debuffID, "HARMFUL") > 0 then isBleeding = true break end
            end
            -- 爆发窗（N6 burst_buff：proc_ap/blood_fury/burst_of_energy 近似 false，保留可确证三项）
            local burstBuff = bloodlustUp or (overkillRemains > 2.5) or tricksBuffUp
            -- 毒伤宏附带种族和饰品。橙戒、手套及工程炸弹各自独立判断。
            local cdsBurstWindow = (overkillRemains > 0) or bladeFlurryUp or ((CS:GetTargetDeadTime() or 99) < 15)
            -- 临死倾泻死亡窗（对齐敏锐 L4216 临死倾泻块 + 现有 cdsBurstWindow TTD<15）：Boss级目标 + TTD<=15 + 场景安全(sceneBurstOK 已含 XT-002 心脏前压制)
            --   → 雷纳塔基饰品/菊花茶/药水 绕过「灭绝/乱舞爆发窗」锚定强制倾倒不浪费（用户反馈：第二次饰品迟迟不用 + 无临死倾泻）；
            local deathDump = inBossFight and targetIsBossUnit and sceneBurstOK and ((CS:GetTargetDeadTime() or 99) <= 15)
            -- 冷血 pop 爆发窗（10-16 补齐st N9 用）：灭绝/嫁祸/嗜血/乱舞任一在身——对齐「伤害最大化时释放冷血」，
            --   与饰品(灭绝窗独立开)同窗；通用段冷血 pop 节点以此门控，避免像旧 L839 只看 burstOK(Boss战恒真)而与爆发窗错位
            local coldBloodWindow = (overkillRemains > 0) or tricksBuffUp or bloodlustUp or bladeFlurryUp
            -- 成本模型（N15-17：set_bonus.tier1h 无 API → envenom 基础 35；T9 节能 proc 减毁伤 40）
            local envenomBaseCost = 35
            local mutilateBaseCost = 55
            local mutilateCost = t9CostProcUp and math.max(0, mutilateBaseCost - 40) or mutilateBaseCost
            local envenomAfterMutilateCost = coupDeGraceUp and 0 or envenomBaseCost
            -- 激进毒伤模式（enableAggressiveEnvenom，默认关）：开启后只打 CP>=4 毒伤——把 N16 溢出/
            -- N18 平稳期/N19-21 爆发期（含 cleave N19/N20）四处毒伤门槛由 CP>=3 抬到 CP>=4；
            -- 3星时不再攒到高能门槛就毒伤，改由毁伤(N15双毁伤/N22低星/N23高能)攒到4星以上再毒伤（用户10-28需求）。
            -- 关＝原3星高能毒伤行为不变；config 每 tick 只读一次缓存为局部，避免四处分叉各读一次。
            local aggressiveMode = LiuyueChrono:GetSpecConfig("enableAggressiveEnvenom")
            local envenomMinCP = aggressiveMode and 4 or 3
            -- 高能门槛（N7-8：爆发窗 60、平时 70；coup_de_grace 在身毒伤免费，门槛 -35）
            local highEnergy = burstBuff and 60 or 70
            -- 激进模式（用户10-29）：4星+毒伤门槛由高能(70/爆发60)降到 50——「4星毒伤50就打」。
            --   envenomHighEnergy 仅 N18(平稳期毒伤)用；highEnergy 本身仍供 tottEnergy(L591)用，
            --   故只按 aggressiveMode 收紧 envenomHighThreshold、不动 highEnergy，避免波及嫁祸能量判定。
            local envenomHighThreshold = aggressiveMode and math.min(highEnergy, 50) or highEnergy
-- 【11-06 用户需求】激进模式(3 星)：毁伤能量门槛从 80（旧）/55（可负担）降到 **50** ——
--   「3 星时不用等到 70/80 能量，50 能量就打毁伤，快速攒到 4 星再毒伤」。
--   仅激进模式生效；关＝原 energy>=80 行为不变。
            local envenomHighEnergy = rawEnergy >= (coupDeGraceUp and (envenomHighThreshold - 35) or envenomHighThreshold)
            -- 溢出投影（N9-10：无情打击期望回能 rank 不可读 → 满级 CP×5 封顶 25）
            local finisherExpectedRefund = math.min(25, CP * 5)
            local energyOvf = (rawEnergy + envenomRemains * regen + finisherExpectedRefund) >= energyMax
            -- 毒伤时长与断档预测（N11/N19-25：envenom_duration=CP+1；双毁伤攒能是否落在 buff 剩余内）
            local envenomDurationCalc = CP + 1
            local secondMutilateWait = math.max(0, (mutilateCost - rawEnergy) / regen)
            local nextEnvenomEnergyTime = math.max(0, (mutilateCost + envenomAfterMutilateCost - rawEnergy) / regen)
            local nextEnvenomTime = math.max(secondMutilateWait + gcdMax, nextEnvenomEnergyTime)
            local projectedEnvenomGap = math.max(0, nextEnvenomTime - envenomRemains)
            local envenomBurstWindow = (overkillRemains >= nextEnvenomTime) or (bloodlustRemains >= nextEnvenomTime) or (tricksBuffRemains >= nextEnvenomTime)
            local envenomGapLimit = envenomBurstWindow and 1 or 0.5
            local secondMutilateUsable = (CP == 3) and envenomUp and (secondMutilateWait < envenomRemains) and (projectedEnvenomGap <= envenomGapLimit)
            local mutUsable = true   -- N12 mut_usable=主副手匕首；时光服默认 true（毁伤贼必匕首）

            -- 目标名：供 BossStrats 场景规则(GetStrategy)与祖尔金旋风斩保命判定复用
            -- （原消失黑名单已移除：一刀切禁消失在 9 个 Boss 上白损灭绝爆发，且刺杀消失仅为常规刷灭绝、
            --   无敏锐「临死倾泻/TTL 档位爆发」的激进风险；机制类约束交由 BossStrats 独立场景规则处理）
            local targetName = UnitName("target")

            -- ==================== cds 时序变量（init N44-51：菊花茶模型 / 嫁祸能量 / 消失可用）====================
            local inGroup = APL:IsInGroup()
            -- N50 tott_energy：嫁祸即将好(CD<=3s)且能量足以在嫁祸窗口打出高能毒伤（coup_de_grace 在身门槛-25）
            local tottEnergy = inGroup and (TrickOfTheTradeCD <= 3)
                and ((coupDeGraceUp and (rawEnergy >= highEnergy - 25)) or ((not coupDeGraceUp) and (rawEnergy >= highEnergy)))
            -- N44-49 菊花茶模型：茶=+20能量，只在「能改变高星毒伤或双毁伤爆发序列」时喝（否则省着不浪费）
            local teaSecondMutilateWait = math.max(0, (mutilateCost - (rawEnergy + 20)) / regen)
            local teaNextEnvenomEnergyTime = math.max(0, (mutilateCost + envenomAfterMutilateCost - (rawEnergy + 20)) / regen)
            local teaNextEnvenomTime = math.max(teaSecondMutilateWait + gcdMax, teaNextEnvenomEnergyTime)
            local teaProjectedEnvenomGap = math.max(0, teaNextEnvenomTime - envenomRemains)
            -- N48 tea_burst_window：增伤/急速 buff 能覆盖到喝茶后的下一次毒伤（proc类无ID→近似false；group分支=嫁祸即将好）
            local teaBurstWindow = (overkillRemains >= teaNextEnvenomTime) or (bloodlustRemains >= teaNextEnvenomTime)
                or (tricksBuffRemains >= teaNextEnvenomTime) or (inGroup and (TrickOfTheTradeCD <= gcdMax * 1.5))
            -- N49 tea_usable：爆发窗内，且喝茶恰好能①CP>=4毒伤断档时越过毒伤能量门槛，或②CP=3毒伤在身在茶后能补第二毁伤
            local envenomCostForTea = coupDeGraceUp and 0 or envenomBaseCost
            local teaUsable = teaBurstWindow and (
                ((CP >= 4) and envenomDown and (rawEnergy < envenomCostForTea) and (rawEnergy + 20 >= envenomCostForTea))
                or ((CP == 3) and envenomUp and (not secondMutilateUsable) and (teaSecondMutilateWait < envenomRemains) and (teaProjectedEnvenomGap <= envenomGapLimit))
            )
            -- N51 vanish_usable：迈克斯纳(npcid15952)禁用消失（web wrap 机制会因消失异常）；boss 门控由下方 inBossFight/autoBurstNonBoss 承担
            local vanishUsable = (targetName ~= "迈克斯纳")

            -- ==================== Boss场景延迟BF约束（与敏锐同源：BossStrats.delayedBF）====================
            -- 加亚莱1191：≥36秒且≥3目标（龙鹰小怪）；哈尔拉兹1192：≥10秒且≥2目标（本体+灵体）
            -- 与敏锐差异：刺杀无伺机待发 → 砍掉「BF结束伺机待发→第二个BF」链，第二轮BF等CD自然转好按常规条件开
            -- 起手禁BF等效于sceneBFOK门控（刺杀无起手序列，开战裸开BF被门控拦住）
            local sceneBFOK = true       -- BF窗口门控（非延迟BF Boss恒true）
            local sceneHoldVanish = dodgeReserve or false -- 首轮BF前保留消失给BF窗口（BF分支内部消失不受影响）
            -- 【11-01】米米尔隆P3(打头/小怪)禁消失：常规消失出口均查 not sceneHoldVanish，置 true 即全压
            local p3NoVanish = LiuyueChrono.BossStrats:IsVanishSuppressed(targetName)
            if p3NoVanish then sceneHoldVanish = true end
            local sceneDelayedBF = false  -- 延迟BF场景命中（未命中=无场景约束，多目标可裸开BF）
            -- 奥杜尔刺杀专属场景标记（2026-10-12 用户定案，复用 BossStrats 的 kologarnScene/auriayaScene）
            local sceneForceEarlyBF = false -- 起手就绪即开剑刃乱舞（绕过切割>=17s/能量>=90前置门控）
            local sceneForceSingle = false  -- 强制单体循环（科隆加恩：左右臂交BF顺劈，无视目标数）
            local sceneFoKSpam = false      -- ≥2目标一直刀扇（欧尔莉亚：add阶段FoK群A最优，<2转单体）
            local sceneForceVanish = false  -- 锋鳞龙翼打击读条→强制消失躲击飞（dodgeCasts消费置位，下方消失出口消费）
            local sceneForceCloak = false   -- 躲技能框架：暗影斗篷（奥尔加隆大爆炸进行3-5秒，魔法免疫5秒覆盖命中；斗篷优先）
            local sceneForceFeint = false   -- 躲技能框架：佯攻（奥尔加隆大爆炸进行3-5秒减50%范围伤害；斗篷已开后补）
            if isBladeFlurry and inCombat and inBossFight and combatTime > 0
                and LiuyueChrono:GetConfig("bossStratsEnabled") then
                local strategy = LiuyueChrono.BossStrats:GetStrategy(targetName or "", LiuyueChrono.currentEncounterID or 0)
                if strategy and strategy.delayedBF then
                    sceneDelayedBF = true
                    local dBFTime = strategy.delayedBF.time or 25
                    local dBFMinAOE = strategy.delayedBF.minAOE or 3
                    -- 场景机制计数用 Raw（09-29）：BF 窗口门控是 Boss 时序不是 AOE 循环决策，
                    -- 不该被单体输出键掐成 0（否则整场只能等 time+40秒 / TTD≤30 兜底放行）
                    local AOECount = APL:GetEnemyCountRaw(5)
                    local TargetDeadTime = CS:GetTargetDeadTime()
                    if not TargetDeadTime or TargetDeadTime <= 0 then TargetDeadTime = 999 end
                    local dBFNotUsed = BladeFlurryDuration <= 0 and BladeFlurryCD <= CastWindow
                    -- 兜底（08-31收紧：原+60秒/≤20秒太晚，常见击杀时长内BF整场白留）：
                    -- BF长时间未触发（time+40秒）或Boss将死（≤30秒）→ 单体也放行，宁晚开不空留
                    -- 【11-03 用户要求】钢铁议会(748)：BF 必须等「能量符文」蓝圈增伤出现再开，
                    --   否则开太早白白浪费窗口。25 秒后仍没蓝圈则兜底放行（防整场憋死）。
                    local runeWait = false
                    if (LiuyueChrono.currentEncounterID or 0) == 748 then
                        local hasRune = false
                        if LiuyueChrono.Util and LiuyueChrono.Util.HasEnergyRuneBuff then
                            hasRune = LiuyueChrono.Util.HasEnergyRuneBuff()
                        end
                        runeWait = (not hasRune) and combatTime < (dBFTime + 25)
                    end
                    local dBFFallback = combatTime >= dBFTime + 40 or TargetDeadTime <= 30
                    -- BF窗口门控：≥time秒且≥minAOE目标；兜底放行
                    sceneBFOK = ((combatTime >= dBFTime and AOECount >= dBFMinAOE) or dBFFallback)
                        and not (runeWait and BladeFlurryDuration <= 0 and BladeFlurryCD <= CastWindow)
                    -- 首轮BF未开前（保护期=time+25秒内）：保留消失给BF窗口（BF分支内部消失不受影响）
                    if dBFNotUsed and combatTime < dBFTime + 25 then
                        sceneHoldVanish = true
                    end
                    if LiuyueChrono.DebugLog then
                        LiuyueChrono:DebugLog("SCENE-DBF", "boss=%s @%.1fs AOE=%d bfOK=%s BF_Dur=%.1f BF_CD=%.1f holdVan=%s",
                            tostring(strategy.name), combatTime, AOECount, tostring(sceneBFOK), BladeFlurryDuration, BladeFlurryCD, tostring(sceneHoldVanish))
                    end
                end
                -- 科隆加恩(749 左右手)/欧尔莉亚(750 猫女) 刺杀专属场景（2026-10-12 用户定案）：
                -- 敏锐的 kologarnScene/auriayaScene 走消失时间轴+伺机待发；刺杀无这些机制，这里只取
                -- 「起手就绪即开BF + 单体(科隆加恩)/刀扇群A(欧尔莉亚)」两条，与敏锐互不影响。
                if strategy and strategy.kologarnScene then
                    sceneForceEarlyBF = true   -- 起手就开剑刃乱舞（左右臂交给BF顺劈）
                    sceneForceSingle = true    -- 打单体循环即可（无视boss令牌3目标，不切群体）
                elseif strategy and strategy.auriayaScene then
                    sceneForceEarlyBF = true   -- 起手就开剑刃乱舞
                    sceneFoKSpam = true        -- ≥2目标一直刀扇，add死光(<2)自动转单体
                end
            end

            local karaFan
            if inCombat then
                local encounterID = LiuyueChrono.currentEncounterID
                if encounterID and encounterID >= 100000 then encounterID = encounterID - 100000 end
                karaFan = AssaFanMode(encounterID, targetName)
                if isBladeFlurry and encounterID ~= 662 and BladeFlurryCD <= CastWindow
                    and LiuyueChrono.BossStrats:KarazhanHasBladeFlurryRule(encounterID) then
                    sceneBFOK = sceneBFOK and LiuyueChrono.BossStrats:KarazhanBladeFlurryAllowed(
                        encounterID, targetName, APL:GetHPPercent("target") or 100, CS:GetTargetDeadTime() or 999)
                    sceneForceEarlyBF = sceneBFOK and sliceUp and rawEnergy >= 25
                end
            end

            -- 【11-09】按名字找单位（判断躲技能机制的施法者是否在场）：
            --   米米尔隆的「震荡冲击」只在脚部件「巨兽二型」在场时才有（P1/P4），
            --   不在场（P2/P3）时不该白压消失。
            local function AssaUnitByNameExists(name)
                if not name or name == "" then return true end   -- 没配名字 = 不限制
                local units = { "target", "focus", "boss1", "boss2", "boss3", "boss4", "boss5", "pettarget" }
                for k = 1, #units do
                    local u = units[k]
                    if UnitExists(u) and CS:UnitNameCached(u) == name then return true end
                end
                local plates = LiuyueChrono.APL and LiuyueChrono.APL.activePlates
                if plates then
                    for u in pairs(plates) do
                        if UnitExists(u) and CS:UnitNameCached(u) == name then return true end
                    end
                end
                return false
            end
            
            -- ==================== 通用躲技能框架：dodgeCasts 消费（独立于 isBladeFlurry，深毁伤/乱舞毁伤都生效）====================
            -- 覆盖所有配了 dodgeCasts 的 boss：锋鳞(746)龙翼打击躲击飞 / 奥尔加隆(757)大爆炸消失躲 / 欧尔莉亚(750)惊骇尖啸躲恐惧 等
            -- 根因修复：原逻辑在上方 if isBladeFlurry 块内，深毁伤 isBladeFlurry=false 进不去 → 躲技能+压制消失全失效
            --   （用户实测锋鳞"龙翼打击前消失就被用了"）。改用 encounterID/AliasIndex 取当前 boss strategy（同 XT-002 独立判定口径，脱离天赋门控）。
            -- 消费 act=="vanish"(消失躲) + act=="feintCloak"(佯攻+暗影斗篷) 两类窗口（10-19 补齐：刺杀贼大爆炸躲避与敏锐贼同款全防链——斗篷优先魔法免疫覆盖命中、斗篷在身后补佯攻减50%范围伤害、消失无敌帧躲命中、消失后3秒补闪避）。
            if inCombat and LiuyueChrono:GetConfig("bossStratsEnabled") then
                local dodgeStrat = LiuyueChrono.BossStrats and LiuyueChrono.BossStrats:GetStrategy(targetName or "", LiuyueChrono.currentEncounterID or 0)
                if dodgeStrat and dodgeStrat.dodgeCasts then
                    -- 【11-01】dodgeHoldMode="cast"(米米尔隆周期性读条)仅读条期间动态压消失；默认(奥尔加隆一次性)整场静态压
                    local reserveAll = LiuyueChrono:GetSpecConfig("vanishReserveAll") ~= false   -- 【11-09】「消失躲一切」开关
                        -- 【11-09 修正】原来 cast 模式（米米尔隆震荡冲击）只在读条那 4 秒才压，
                        --   结果消失早在读条之前就被灭绝爆发用掉了，震荡来了没技能躲（用户实测）。
                        --   现在：只要「消失躲一切」开着且该 boss 有 vanish 躲技能窗口，就按住常规消失；
                        --   cast 模式额外要求施法者单位在场（米米尔隆=巨兽二型在场，即 P1/P4），P2/P3 照常爆发。
                        if reserveAll then
                            local hasVanishDodge = false
                            for _, dc0 in ipairs(dodgeStrat.dodgeCasts) do
                                for _, w0 in ipairs(dc0.windows or {}) do
                                    if w0.act == "vanish" then hasVanishDodge = true end
                                end
                            end
                            if hasVanishDodge then
                                if dodgeStrat.dodgeHoldMode == "cast" then
                                    local casterPresent = false
                                    for _, dc0 in ipairs(dodgeStrat.dodgeCasts) do
                                        if AssaUnitByNameExists(dc0.bossName) then casterPresent = true end
                                    end
                                    if casterPresent then sceneHoldVanish = true end
                                else
                                    sceneHoldVanish = true   -- 一次性机制（锋鳞/欧尔莉亚/奥尔加隆）：整场按住
                                end
                            end
                        end
                    for _, dc in ipairs(dodgeStrat.dodgeCasts) do
                        local elapsed, total = GetBossCastElapsed(dc.bossName or targetName, dc.castName)
                        if elapsed then
                            -- 【11-01】cast模式动态压：读条中且未到vanish窗→压常规消失留给躲避窗（窗口外解除，爆发消失照放）
                            if dodgeStrat.dodgeHoldMode == "cast" then
                                local hasVW, vwNow = false, false
                                for _, w in ipairs(dc.windows or {}) do
                                    if w.act == "vanish" then
                                        hasVW = true
                                        local inW
                                        if w.preHit and total then inW = elapsed >= (total - w.preHit)
                                        else inW = elapsed >= (w.eMin or 0) and elapsed <= (w.eMax or 999) end
                                        if inW then vwNow = true end
                                    end
                                end
                                if reserveAll and hasVW and not vwNow then sceneHoldVanish = true end
                            end
                            if LiuyueChrono.ClassVoice and LiuyueChrono.ClassVoice.SpeakCastWarning then
                                LiuyueChrono.ClassVoice:SpeakCastWarning(dc.warn or dc.castName)
                            end
                            for _, w in ipairs(dc.windows or {}) do
                                -- preHit=命中前N秒（相对读条总时长 total，读条时长漂移也精准命中）；无 preHit 时退回绝对 eMin~eMax 窗口
                                local inWin
                                if w.preHit and total then
                                    inWin = elapsed >= (total - w.preHit)
                                else
                                    inWin = elapsed >= w.eMin and elapsed <= (w.eMax or 999)
                                end
                                if inWin then
                                    if w.act == "feintCloak" then
                                        -- 斗篷优先：魔法免疫5秒覆盖大爆炸命中；斗篷已在身(CD中)则补佯攻减50%范围伤害（同敏锐贼消费逻辑）
                                        local cloakDur = CS:GetBuff("player", ID.CloakOfShadows, "HELPFUL|PLAYER") or 0
                                        if IsKnown(ID.CloakOfShadows) and CS:GetSpellCD(ID.CloakOfShadows) <= CastWindow and cloakDur <= 0 then
                                            sceneForceCloak = true
                                        elseif FeintCD <= CastWindow and Energy >= 20 and inMeleeRange then
                                            sceneForceFeint = true
                                        end
                                    elseif w.act == "cloak" then
                                        -- 【11-01】纯斗篷(米米尔隆震荡冲击剩2秒)：不补佯攻
                                        local cloakDur = CS:GetBuff("player", ID.CloakOfShadows, "HELPFUL|PLAYER") or 0
                                        if IsKnown(ID.CloakOfShadows) and CS:GetSpellCD(ID.CloakOfShadows) <= CastWindow and cloakDur <= 0 then
                                            sceneForceCloak = true
                                        end
                                    elseif w.act == "vanish" then
                                        if VanishCD <= CastWindow and StealthDuration <= 0 and inMeleeRange and not p3NoVanish
                                            and LiuyueChrono:GetSpecConfig("autoVanish") and IsKnown(ID.Vanish) then
                                            sceneForceVanish = true  -- 命中前无敌帧躲（下方消失出口消费）
                        LiuyueChrono._dodgeVanishAt = GetTime()   -- 【11-09】标记本次消失是“躲技能”
                                            -- 消失后补闪避武装（仅配了 evasionAfter 的窗口=大爆炸；闪避破潜行,故延迟到消失无敌帧躲完命中后再交）
                                            if w.evasionAfter then
                                                pendingDodgeEvasion = true
                                                dodgeEvasionArmTime = GetTime()
                                                dodgeEvasionDelay = w.evasionAfter
                                            end
                                        end
                                    end
                                    break
                                end
                            end
                        end
                    end
                    if LiuyueChrono.DebugLog and (sceneForceVanish or sceneForceCloak or sceneForceFeint) then
                        LiuyueChrono:DebugLog("SCENE-DODGE", "%s 读条→躲技能置位 cloak=%s feint=%s vanish=%s @%.1fs vanCD=%.1f",
                            tostring(dodgeStrat.name), tostring(sceneForceCloak), tostring(sceneForceFeint), tostring(sceneForceVanish), combatTime, VanishCD)
                    end
                end
            end

            -- 潜行
            if (not inCombat) and (StealthDuration <= 0) and (StealthCD <= CastWindow) then
                NextSpellID = ID.Stealth
                break
            end

            -- 无目标
            if not UnitExists("target") or not UnitCanAttack("player", "target") or UnitIsDead("target") then
                NextSpellID = ID.StartAttack
                break
            end

            -- 战前偷药（原模型无独立 pre-pot 条目，此为敏锐/猫德成熟做法补齐：脱战贴 Boss 起手药水）
            -- 接入 PotionManager 独立状态机：PM 内部门控 设置未开/已偷过/buff在身/背包无药/预估战斗<30s 均返 nil（fail-safe）
            -- PrePotGate 只做真实CD硬门控+背包消耗闩（不做超时熔断，偷药等待期由玩家自定），可每帧安全调用
            if (not inCombat) and inBossFight and PM then
                local prePotSeat = PM:CheckPreCombatPotion({
                    potionType = LiuyueChrono:GetConfig("preCombatPotion"),
                    inCombat = false,
                    EstTotalT = LiuyueChrono:GetConfig("manualBossTime") or 999,
                })
                if prePotSeat then
                    NextSpellID = prePotSeat
                    break
                end
            end

            -- 0. 自动保命（最高优先级，保命优先于打断，同敏锐）
            if LiuyueChrono:GetSpecConfig("autoDefense") and inCombat then
                local playerHp = APL:GetHPPercent("player")
                -- 祖尔金旋风斩 → 无条件开闪避（读条/引导/挂buff三口径侦测；旋风斩高伤窗口不等血量门槛）
                if targetName == "祖尔金" and CS:TargetHasNamedSpell("旋风斩")
                    and EvasionCD <= CastWindow
                    and CS:GetBuff("player", ID.Evasion, "HELPFUL|PLAYER") <= 0 then
                    LiuyueChrono:DebugLog("DEF", "祖尔金旋风斩 → 推荐闪避")
                    NextSpellID = ID.Evasion
                    break
                end
                -- 2秒内被近战打了2次以上 + 自身血量<60% → 开闪避（闪避buff未激活时）
                -- 双门槛防止偶尔挨一下就交掉5分钟CD
                if (GetTime() - prevPhysicalHitTime) <= 2
                    and playerHp > 0 and playerHp < 60
                    and EvasionCD <= CastWindow
                    and CS:GetBuff("player", ID.Evasion, "HELPFUL|PLAYER") <= 0 then
                    LiuyueChrono:DebugLog("DEF", "持续挨打+血量%.0f%% → 推荐闪避", playerHp)
                    NextSpellID = ID.Evasion
                    break
                end
                -- 自身血量<25% → 对目标打佯攻降仇恨（需近战距离+20能量）
                if playerHp > 0 and playerHp < 25
                    and FeintCD <= CastWindow
                    and Energy >= 20 and inMeleeRange then
                    LiuyueChrono:DebugLog("DEF", "血量%.0f%% → 推荐佯攻", playerHp)
                    NextSpellID = ID.Feint
                    break
                end
            end

            -- 0. 自动打断
            if (LiuyueChrono:GetSpecConfig("autoKick")) and (inCombat) and (Energy >= 25) and (KickCD <= CastWindow) then
                -- 离目标打断优先：目标不是读条 boss 时，[@boss1..5]/[@focus] 直接打断白名单可打断法术（不换当前目标）
                local otSeat = APL:GetOffTargetKickSeat(inBossFight)
                if otSeat then
                    NextSpellID = otSeat
                    break
                end
                -- 3.3.5：UnitCastingInfo返回8个值（notInterruptible第8位）
                --        UnitChannelInfo返回7个值（notInterruptible第7位，无castID）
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

            local coldBloodEnvenom = (GetTime() - coldBloodSpentAt > 0.35) and
                (ColdBloodBuff ~= 0 or (coldBloodAt > coldBloodSpentAt and GetTime() - coldBloodAt < 0.75))
            -- 躲技能、打断仍优先。换目标可先转嫁星数，不能让破甲、刀扇或毁伤插队。
            if (not coldBloodEnvenom or CP < 4) and LiuyueChrono.Util.SpellName(1282538) == "转嫁" and RedirectCount > CP then
                NextSpellID = ID.Redirect
                break
            end

            -- 0. 自动破甲（兼容战士破甲：7386 中文名同为“破甲”，Boss 身上有任一破甲效果即不重复补，避免卡循环）
            -- 2026-10 收紧：破甲仅对 Boss 本体，删 TTD>=10 兜底（旧兜底会让耐活小怪也被破甲）
            if not coldBloodEnvenom and LiuyueChrono:GetSpecConfig("autoExposeArmor") and targetIsBossUnit then
                local ExposeArmorDuration = math.max(
                    math.max(0, CS:GetDebuff("target", ID.ExposeArmor, "HARMFUL") - GCD),
                    math.max(0, CS:GetDebuff("target", ID.SunderArmor, "HARMFUL") - GCD)
                )
                if (inCombat) and (inMeleeRange) and (ExposeArmorDuration <= 3) and (CS:GetSpellCD(ID.ExposeArmor) <= CastWindow) then
                    if CP >= 1 then
                        NextSpellID = ID.ExposeArmor
                        break
                    elseif (CP == 0) and (Energy > 55) and (MutilateCD <= CastWindow) then
                        NextSpellID = ID.Mutilate
                        break
                    end
                end
            end

            -- ==================== 躲技能框架出口（优先级高于常规循环）：斗篷→佯攻→消失→消失后闪避 ====================
            -- 暗影斗篷（魔法免疫5秒，奥尔加隆大爆炸进行3-5秒，免疫覆盖命中）
            if sceneForceCloak then
                NextSpellID = ID.CloakOfShadows
                break
            end
            -- 佯攻（减50%范围伤害，奥尔加隆大爆炸进行3-5秒，斗篷已开后补）
            if sceneForceFeint then
                NextSpellID = ID.Feint
                break
            end
            -- 消失（锋鳞龙翼打击读条→消失躲击飞；奥尔加隆大爆炸命中前无敌帧躲）
            if sceneForceVanish then
                NextSpellID = ID.Vanish
                break
            end
            -- 消失后补闪避（仅大爆炸：闪避会破潜行，故等消失无敌帧躲完命中后约3秒再交；独立于「自动保命」开关，躲技能链必开）
            if pendingDodgeEvasion then
                local dt = GetTime() - dodgeEvasionArmTime
                if dt >= dodgeEvasionDelay then
                    if EvasionCD <= CastWindow and CS:GetBuff("player", ID.Evasion, "HELPFUL|PLAYER") <= 0 then
                        pendingDodgeEvasion = false
                        if LiuyueChrono.DebugLog then
                            LiuyueChrono:DebugLog("SCENE-DODGE", "大爆炸消失后%.1fs → 补闪避", dt)
                        end
                        NextSpellID = ID.Evasion
                        break
                    elseif dt >= dodgeEvasionDelay + 3 then
                        pendingDodgeEvasion = false   -- 3秒宽限内闪避没就绪→放弃（安全阀）
                    end
                end
            end
            -- 确认冷血后直接衔接毒伤。目标变化或丢星时只等一个短窗口，避免卡死。
            if coldBloodEnvenom and inCombat and StealthDuration == 0 then
                if CP >= 4 and inMeleeRange and DeadlyPoisonDuration > 0 and EnvenomEnabled(ID) then
                    if rawEnergy >= envenomAfterMutilateCost then
                        return inBossFight and -217 or ID.Envenom
                    end
                    return ID.StartAttack
                end
                if coldBloodAt > coldBloodSpentAt and GetTime() - coldBloodAt < 1.2 then return ID.StartAttack end
            end
            local coldBloodReadyNow = useColdBlood and burstOK and inCombat and sliceUp and CP >= 4
                and ColdBloodBuff == 0 and GetTime() - coldBloodAt >= 1.2
                and StealthDuration == 0 and inMeleeRange and DeadlyPoisonDuration > 0
                and rawEnergy >= envenomAfterMutilateCost and GCD <= CastWindow
                and CS:GetSpellCD(ID.Envenom) <= CastWindow
                and ColdBloodTiming(CS, APL, combatTime, CP, coldBloodWindow, envenomDown or energyDeficit <= 5, inGroup)
            -- 0.5. 菊花茶（cds N7 tea_usable 模型：只在能改变高星毒伤/双毁伤爆发序列时喝，否则省着）
            -- 互斥：刚开过职业饰品不喝茶；无雷纳塔基时乱舞宏(-201含双饰品)临近3秒内不喝茶，
            -- 装了雷纳塔基则宏已剔饰品(-218)无冲突不拦截；避免茶+饰品瞬时双回能溢出
            -- teaUsable(init N44-49)=爆发窗覆盖下次毒伤 且 (CP>=4毒伤断档刚好差茶越过能量门槛 | CP=3毒伤在身在茶后能补第二毁伤)
            -- 临死倾泻(deathDump)：绕过 tea_usable 爆发窗模型 + 茶×饰品互斥，Boss快死(TTD<=15)CD好即喝不浪费
            if inCombat and inBossFight and ThistleTeaOK
                and (deathDump or (teaUsable and not renatakiRecent and (hasRenataki or BladeFlurryCD > 3)))
                and not (isXT002 and not xtHeartSeen) then  -- XT-002心脏前不喝菊花茶（憋到心脏期配合消失+冷血爆发）
                if deathDump and LiuyueChrono.DebugLog then
                    LiuyueChrono:DebugLog("BURST-DUMP", "临死倾泻→菊花茶 TTD=%.1f", (CS:GetTargetDeadTime() or 99))
                end
                NextSpellID = -200
                break
            end

            -- 0.6. 职业饰品（雷纳塔基）：灭绝窗 或 乱舞期 + 能量≤30 单独开（10-16 从「乱舞期」扩到「灭绝窗」，用户确认灭绝阶段用掉最大化）
            -- 装雷纳塔基时乱舞宏(-218)与毒爆宏(-217)均已剔掉饰品(/use13/14)，改在此低能量单独开；-217剥离见 RotationButton InjectActionListToSecure
            -- 能量>30时不开，先打毁伤/毒伤泄能，降下来再开（灭绝20秒/乱舞15秒内等得起，防瞬时回能溢出）；茶能量仍在身不开（teaLocked，能量≤30茶已消耗自动放行）
            -- XT-002心脏前压制（同冷血/菊花茶/消失，憋到心脏期一起爆发）
            -- 中途放松(用户Q2)：灭绝窗内能量门槛<=45(对齐敏锐舞内死印<=45——灭绝回能+30%能量常年>30致第二次饰品迟迟不开)，乱舞期仍<=30
            -- 临死倾泻(deathDump)：绕过灭绝/乱舞窗 + 能量门 + 茶锁，Boss快死(TTD<=15)CD好即开不浪费
            if ((overkillRemains > 0 or BladeFlurryDuration > 0) or deathDump)
                and (deathDump or (Energy <= (overkillRemains > 0 and 45 or 30) and not teaLocked))
                and not (isXT002 and not xtHeartSeen) then
                local renatakiSlot = CS:GetRenatakiSlot()
                if renatakiSlot and LiuyueChrono:IsTrinketEnabled() and CS:GetRenatakiCD() <= CastWindow then
                    if deathDump and LiuyueChrono.DebugLog then
                        LiuyueChrono:DebugLog("BURST-DUMP", "临死倾泻→雷纳塔基饰品 TTD=%.1f E=%.0f", (CS:GetTargetDeadTime() or 99), Energy)
                    end
                    NextSpellID = renatakiSlot
                    break
                end
            end

            -- 防御、打断、已开冷血的高星毒伤和雷纳塔基优先。此处为刺杀唯一自动手套入口。
            if inCombat and inBossFight and sceneBurstOK and LiuyueChrono.AuxManager then
                local item = AssaEquipment(LiuyueChrono.AuxManager, inMeleeRange, StealthDuration,
                    isBladeFlurry, sceneBFOK, BladeFlurryCD, bladeFlurryUp, sliceUp, hfbRemains > 0,
                    envenomUp, CP >= envenomMinCP and DeadlyPoisonDuration > 0
                        and rawEnergy + 2 * regen >= envenomAfterMutilateCost)
                if item then return item end
            end

            -- 0.7. 速度药水（cds N8：战斗内第二瓶，10-14 接入 PotionManager——沿用猫德锚狂暴/惩戒锚翅膀/敏锐成熟做法）
            -- 时序：锚定刺杀爆发窗（灭绝[消失刷新]/剑刃乱舞）——复用 PM 通用爆发同步口径（ShadowDance* 参数即「主爆发CD/buff」，非字面暗影之舞）：
            --   ShadowDanceDur=爆发buff剩余(灭绝/乱舞取大) 或 ShadowDanceCD<=3s(乱舞天赋取乱舞CD、否则取消失CD) → 贴爆发窗喝，对齐vanish.remains<=2 / bf.remains<=2
            --   (N8 另有 &tricks.remains<=2 门控；PM 通用状态机无嫁祸锚点，此处从简——爆发窗内喝已净收益，嫁祸另由 default N9 独立时序处理)
            -- 防卡死全交 PM：combatPotionUsed 闩定(本场仅一次)+GateRecommend 真实CD硬门控/背包消耗验证/2.5s无消耗停推60s自愈；药水席位是物品宏不占GCD
            if inBossFight and PM then
                -- 临死倾泻直推药水(deathDump TTD<=15)：绕过 CheckCombatPotion 的爆发窗锚定(灭绝/乱舞)，镜像敏锐 L4325 DirectPotionGate
                --   背包有药 + 本场未喝 + 3秒间隔(DirectPotionGate 要求调用方保证) + 熔断 → Boss快死强制喝掉不浪费
                if deathDump and LiuyueChrono:IsPotionEnabled() then
                    local dumpPotCfg = LiuyueChrono:GetConfig("combatPotion")
                    local dumpPotSeat = PM:GetPotionSeat(dumpPotCfg)
                    local dumpPotID = PM:GetPotionItemID(dumpPotCfg)
                    if dumpPotSeat and GetItemCount(dumpPotID) > 0 and not PM:IsCombatPotionUsed()
                        and (GetTime() - lastPotionDumpAt >= (LiuyueChrono._rotConst and LiuyueChrono._rotConst.POTION_INTERNAL_CD or 3))
                        and PM:DirectPotionGate(dumpPotID) then
                        lastPotionDumpAt = GetTime()
                        if LiuyueChrono.DebugLog then
                            LiuyueChrono:DebugLog("BURST-DUMP", "临死倾泻→药水 TTD=%.1f", (CS:GetTargetDeadTime() or 99))
                        end
                        NextSpellID = dumpPotSeat
                        break
                    end
                end
                local combatPotion = PM:CheckCombatPotion({
                    potionType = LiuyueChrono:GetConfig("combatPotion"),
                    inBossFight = inBossFight,
                    combatTime = combatTime,
                    ShadowDanceDur = math.max(overkillRemains, BladeFlurryDuration),
                    ShadowDanceCD = isBladeFlurry and BladeFlurryCD or VanishCD,
                    ShadowDanceAllowed = burstOK,
                    TrinketCD = 999,   -- 雷纳塔基饰品已独立时序(0.6)，药水不再锚饰品
                    TrinketDur = 0,
                    HpPct = APL:GetHPPercent("target"),
                    CastWindow = CastWindow,
                    EstTotalT = LiuyueChrono:GetConfig("manualBossTime") or 999,
                    EstExecuteTime = 999,   -- 刺杀无斩杀期
                })
                if combatPotion then
                    NextSpellID = combatPotion
                    break
                end
            end

            -- 卡拉赞特殊刀扇优先级高于两个天赋的常规切割维护，先给续切割留星和能量。
            if karaFan and inMeleeRange and StealthDuration == 0 then
                if CP >= 1 and SliceAndDiceDuration <= 1.5 then
                    if canRefreshSliceWithEnvenom and sliceUp and DeadlyPoisonDuration > 0
                        and (coupDeGraceUp or rawEnergy >= envenomBaseCost)
                        and IsKnown(ID.Envenom) and LiuyueChrono.RotationSkills.Allowed("assassination", ID.Envenom) then
                        NextSpellID = ID.Envenom
                        break
                    end
                    if SliceAndDiceCD <= CastWindow and Energy >= 25 and IsKnown(ID.SliceAndDice)
                        and LiuyueChrono.RotationSkills.Allowed("assassination", ID.SliceAndDice) then
                        NextSpellID = ID.SliceAndDice
                        break
                    end
                    karaFan = false
                elseif CP < 1 and SliceAndDiceDuration <= 3 then
                    if MutilateCD <= CastWindow and rawEnergy >= mutilateCost and IsKnown(ID.Mutilate)
                        and LiuyueChrono.RotationSkills.Allowed("assassination", ID.Mutilate) then
                        NextSpellID = ID.Mutilate
                        break
                    end
                    karaFan = false
                elseif rawEnergy - 35 + math.max(0, SliceAndDiceDuration - CastWindow) * regen
                    < (CP < 1 and mutilateCost + 25 or 25) then
                    karaFan = false
                end
            end
            if karaFan and not LiuyueChrono:IsForceSingle() and sliceUp and inMeleeRange
                and rawEnergy >= 35 and LiuyueChrono.RotationSkills.Allowed("assassination", ID.FanOfKnives)
                and IsKnown(ID.FanOfKnives)
                and (not isBladeFlurry or BladeFlurryDuration > 0 or BladeFlurryCD > CastWindow
                    or not (burstOK and sceneBFOK and LiuyueChrono:GetSpecConfig("enableBladeFlurry") ~= false)) then
                NextSpellID = ID.FanOfKnives
                break
            end

            if isBladeFlurry then
                -- ==========================================
                -- 剑刃乱舞流分支
                -- ==========================================
                if (BladeFlurryDuration > 0) then
                    local meleeEnemyCount = countMeleeEnemies(mutilateName)
                    if meleeEnemyCount == 0 then meleeEnemyCount = 1 end

                    -- 1. 切割补1星
                    if (SliceAndDiceDuration <= 1) and (CP >= 1) and (SliceAndDiceCD <= CastWindow) and (Energy > 25) then
                        NextSpellID = ID.SliceAndDice
                        break
                    end

                    -- 2. 消失（st N7 补灭绝-aoe天赋：bf.up 恒真；sceneHoldVanish：锋鳞场景压制常规消失，只留给dodgeCasts躲龙翼打击击飞）
                    if LiuyueChrono:GetSpecConfig("autoVanish") and (ExtinctionDuration == 0) and (VanishCD <= CastWindow) and burstOK and (not sceneHoldVanish)
                        and vanishUsable and (StealthDuration <= 0) then
                        NextSpellID = ID.Vanish
                        break
                    end

                    -- 2.5. 潜行起手补流血（消失后潜行期/战前潜行：深毁伤分支同款门控镜像）
                    -- BF分支原缺失：潜行+无流血时直接落自动攻击兜底席位，脱战下被渲染成无目标待机
                    -- isBleeding 已在模型变量层（顶层）统一计算，此处直接复用
                    if (StealthDuration > 0) and (Energy >= 50) and (GarroteCD <= CastWindow) and (inMeleeRange) and (not isBleeding) then
                        NextSpellID = ID.GarroteOld
                        break
                    end

                    -- ==================== BF激活期共享变量（毒伤/毁伤可负担 + 冷血并入）====================
                    local envenomCostBF = coupDeGraceUp and 0 or envenomBaseCost
                    local canAffordEnvenomBF = rawEnergy >= envenomCostBF
                    local canAffordMutilateBF = rawEnergy >= mutilateCost
                    if coldBloodReadyNow then
                        NextSpellID = ID.ColdBlood
                        break
                    end

                    -- 6. 毒伤/毁伤 — 单目标与多目标策略不同（smartAOE 关闭时始终按单目标；目标数阈值可配置）
                    -- ============ 模式决议（09-29 三键并联，本分支唯一入口）============
                    -- aoe=群体按键按次强制 / single=单体按键按次强制 / smart=半自动AOE开关 且 目标数达标；
                    -- 与改前 (M or (G and C)) and not F 逐条等价。meleeEnemyCount 是本文件手写计数，
                    -- 不受按次模式门控，无需拆 Raw。场景强制（2026-10-12 奥杜尔）：科隆加恩强制单体、
                    -- 欧尔莉亚≥2目标群体/<2单体，经 GetAOEMode(sceneOverride) 走「场景>按键>智能」优先级。
                    local aoeThreshold = LiuyueChrono:GetSpecConfig("aoeThreshold") or 2
                    local sceneOverride = nil
                    if sceneForceSingle or (karaFan == false and not LiuyueChrono:IsManualAOE()) then
                        sceneOverride = "single"
                    elseif sceneFoKSpam then
                        sceneOverride = (meleeEnemyCount >= 2) and "aoe" or "single"
                    end
                    local aoMode = LiuyueChrono:GetAOEMode(sceneOverride)
                    local inAOE = false
                    if aoMode == "aoe" then
                        inAOE = true
                    elseif aoMode == "smart" then
                        inAOE = (LiuyueChrono:GetSpecConfig("smartAOE") and (meleeEnemyCount >= aoeThreshold)) or false
                    end
                    -- 场景强制刀扇（欧尔莉亚猫女add阶段≥2目标一直刀扇）：保留场景门控，优先于群体/单体路径；
                    -- add死光后 meleeEnemyCount<2 → sceneOverride自动转单体（走下方 cleave 路径）
                    if inAOE and sceneFoKSpam and (Energy >= 35) and (inMeleeRange) and IsKnown(ID.FanOfKnives) then
                        NextSpellID = ID.FanOfKnives
                        break
                    end
                    if inAOE and (meleeEnemyCount >= 5) and (karaFan == nil or
                        (karaFan and LiuyueChrono.RotationSkills.Allowed("assassination", ID.FanOfKnives))) then
                        -- ==================== aoe 列表（5+目标）：刀扇群A为主，无群体毒伤 ====================
                        -- N4 消失补灭绝（aoe N4：overkill.down & energy>=50，比 st N7 更宽松——无 boss/嫁祸/临死门控，只看灭绝掉了+能量够）
                        --   10-14全部定稿：5+目标群A期只要灭绝掉了+能量>=50 就消失刷灭绝，覆盖上方 L742「burstOK」未放行的非Boss小怪战（清小怪也吃灭绝回能/增伤）
                        --   保留 sceneBurstOK/!sceneHoldVanish 场景安全门（XT-002心脏憋爆发/锋鳞躲击飞不回退）+ autoVanish/vanishUsable/!stealthed/VanishCD 公共前置
                        if (LiuyueChrono:GetSpecConfig("autoVanish")) and (not sceneHoldVanish) and sceneBurstOK
                            and (ExtinctionDuration == 0) and (VanishCD <= CastWindow) and vanishUsable
                            and (StealthDuration <= 0) and (rawEnergy >= 50) then
                            NextSpellID = ID.Vanish
                            break
                        end
                        -- aoe 列表不含 envenom：5+目标时 BF顺劈+刀扇群A收益最高，毒伤是单体终结技不划算（CP溢出无妨）
                        -- 切割维护(N2)/乱舞(N5)/割裂(N3 bf.down门控) 已分别在上方 L737/此分支前置/不触发，消失(N4)已上行补齐，此处补 N6/N8
                        -- N6 低星毁伤（CP<1 & slice_and_dice.remains<=3 & mut_usable）：切割将掉且无星→毁伤攒1星补切割
                        if (inMeleeRange) and (MutilateCD <= CastWindow) and (CP < 1) and (SliceAndDiceDuration <= 3) and mutUsable and canAffordMutilateBF then
                            NextSpellID = ID.Mutilate
                            break
                        end
                        -- N8 刀扇（energy.current>=60）：能量够即刀扇群A（主输出）
                        if (inMeleeRange) and (rawEnergy >= 60) and IsKnown(ID.FanOfKnives) then
                            NextSpellID = ID.FanOfKnives
                            break
                        end
                        NextSpellID = ID.StartAttack
                    else
                        -- ==================== cleave bf.up 单体+2-4目标（N12/N13/N14/N19/N20/N22）====================
                        -- 2-4目标时 blade_flurry 顺劈第2目标 → 沿用单体毒伤循环即 cleave 列表；bf.down 门控条目(N15/N16/N17/N18)乱舞期不触发；主诉修复：buff 不临期不毒伤
                        -- N12 满能毒伤（CP>=4 & energy.deficit<=5）
                        if (DeadlyPoisonDuration > 0) and (inMeleeRange) and (StealthDuration == 0) and (CP >= 4) and canAffordEnvenomBF and (energyDeficit <= 5) then
                            NextSpellID = (inBossFight and cdsBurstWindow) and -217 or ID.Envenom
                            break
                        end
                        -- N13 乱舞期毒伤（cleave N13：CP>=4 & envenom.remains<0.2 & blade_flurry.up）：乱舞爆发期高星毒伤，buff 将掉才刷新
                        if (DeadlyPoisonDuration > 0) and (inMeleeRange) and (CP >= 4) and canAffordEnvenomBF and (envenomRemains < 0.2) and bladeFlurryUp then
                            NextSpellID = (inBossFight and cdsBurstWindow) and -217 or ID.Envenom
                            break
                        end
                        -- N14 冷血双毁伤（cleave N14：CP<4 & burst_buff & envenom.up & (cold_blood.ready|cold_blood.up) & (bf.up|CP<3|second_mutilate_usable) & mut_usable）
                        -- 冷血尚未施放时可以用毁伤攒星。
                        if (inCombat) and (inMeleeRange) and (MutilateCD <= CastWindow) and (CP < 4) and burstBuff and envenomUp
                            and useColdBlood and not coldBloodEnvenom
                            and mutUsable and canAffordMutilateBF then
                            NextSpellID = ID.Mutilate
                            break
                        end
                        -- N19/N20 爆发期毒伤（CP>=envenomMinCP & envenom.down & burst_buff & 能量投影）：group 分支以嫁祸CD近似路由
                        --   激进毒伤模式(envenomMinCP=4)：cleave 爆发期同样只打4星+，3星让位下方 N22 乱舞期毁伤攒星（用户10-28）
                        if (DeadlyPoisonDuration > 0) and (inMeleeRange) and (CP >= envenomMinCP) and canAffordEnvenomBF and envenomDown and burstBuff then
                            local castEnvenomBF = false
                            if TrickOfTheTradeCD <= 3 then
                                local proj2 = rawEnergy + (envenomDurationCalc + TrickOfTheTradeCD) * regen
                                castEnvenomBF = (energyDeficit <= 25) or (coupDeGraceUp and proj2 > 70) or ((not coupDeGraceUp) and proj2 > 110)
                            else
                                local envenomProj = rawEnergy + envenomDurationCalc * regen
                                castEnvenomBF = (coupDeGraceUp and envenomProj >= 55) or ((not coupDeGraceUp) and envenomProj >= 90)
                            end
                            if castEnvenomBF then
                                NextSpellID = (inBossFight and cdsBurstWindow) and -217 or ID.Envenom
                                break
                            end
                        end
                        -- N22 乱舞期毁伤（cleave N22：CP<4 & blade_flurry.up & mut_usable）：乱舞期攒星到 CP4（N21低星 CP<=2 亦被此覆盖）
                        if (inMeleeRange) and (MutilateCD <= CastWindow) and (CP < 4) and mutUsable and canAffordMutilateBF then
                            NextSpellID = ID.Mutilate
                            break
                        end

                        NextSpellID = ID.StartAttack
                    end

                    -- 【10-22】潜行死键收口（与末端 return 前同款）：6603 宏 /startattack [nostealth]
                    -- 潜行中是死键，消失后BF激活期漏出 StartAttack 即「消失后不接技能」，
                    -- 改毁伤破潜开打（毁伤不查潜行、施放即破潜，灭绝窗口不空耗）
                    -- 【Q2/Q4 交互 2026-10-30】补 not pendingDodgeEvasion：大爆炸躲技能链武装期间(消失已交、
                    --   待补闪避)必须保持潜行让消失无敌帧盖住命中，此时不可破潜；闪避交出后自动恢复破潜。
                    -- 【11-21 修复「消失后偶发僵住」】窗口 8s→30s，且潜行态本身即算证据（IsStealthed 兜底，
                    --   不依赖 CLEU 是否记到消失）：消失常伴随短暂脱战，若低能量再等 >8s，旧收口失效→落 StartAttack 死键。
                    local stealthMid = ((StealthDuration or 0) > 0) or (IsStealthed and IsStealthed())
                    if (NextSpellID == ID.StartAttack) and (inCombat or VanishedRecently(30) or stealthMid)
                        and stealthMid
                        and (not pendingDodgeEvasion) and UnitCanAttack("player", "target") then
                        -- 【11-16 修复「消失后发呆」·用户反馈】原来这里**无条件**改毁伤：能量不够毁伤(55)时
                        --   毁伤根本放不出来 → 按钮挂着毁伤、按了没反应 = 用户说的"发呆/僵住"。
                        --   现在按能量分档，保证"按下去一定有反应"：
                        --     ① 够毁伤 + 近战            → 毁伤（原口径）
                        --     ② 够锁喉(50) + 目标无流血  → 锁喉（潜行起手，比毁伤便宜）
                        --     ③ 其余（战斗内/刚消失）    → 平A破潜 -6603（宏 /startattack，零能量也能挥出）
                        --     ④ 脱战且没消失过（开怪前）  → 毁伤，避免提前破潜
                        if inMeleeRange and (MutilateCD <= CastWindow) and ((rawEnergy or 0) >= (mutilateCost or 55)) then
                            NextSpellID = ID.Mutilate
                        elseif inMeleeRange and (GarroteCD <= CastWindow) and ((Energy or 0) >= 50) and (not isBleeding) then
                            NextSpellID = ID.GarroteOld
                        elseif inCombat or VanishedRecently(30) then
                            NextSpellID = -6603   -- 平A破潜（潜行中按下去照样挥砍，零能量）
                        else
                            NextSpellID = ID.Mutilate
                        end
                    end
                    return NextSpellID
                end

                -- 乱舞就绪 — cleave N9 开启判据：slice.up & ((CP=5 & cold_blood.ready)|(CP>=4 & !cold_blood.ready))（高星才开BF，不空耗顺劈窗口）
                --   冷血就绪时等满5星（配合冷血爆发），冷血不就绪时4星即开（10-14用户确认时序改动，替换旧「切割>=17s+能量>=90」时序）
                --   切割不再预拉满17s：BF激活期 L730「切割补1星」会维护切割（对齐aoe N2），符合设计
                -- 场景门控（延迟BF：加亚莱/哈尔拉兹）：sceneBFOK未放行时不开乱舞，延后到多目标窗口
                -- 开乱舞用种族与饰品宏；装雷纳塔基时用无饰品版-218（饰品低能量单独开防溢出）
                -- enableBladeFlurry 开关（09-24）：关闭后助手不自动开乱舞，交用户手动施放；
                -- 仅门控「开乱舞」这一段，乱舞激活期循环（上方 BladeFlurryDuration>0 分支）不受影响，手动开乱舞照常多目标优化
                local bfMacroSeat = hasRenataki and -218 or -201
                local bfMeleeCount = countMeleeEnemies(mutilateName)
                if LiuyueChrono:GetSpecConfig("enableBladeFlurry") ~= false
                    and (BladeFlurryCD <= CastWindow) and (inMeleeRange) and burstOK and sceneBFOK then
                    -- 场景强制起手BF（科隆加恩/欧尔莉亚）：就绪即开，不等 N9 高星门控
                    -- （这两boss战斗短[30s/49s]、BF 30sCD，早开=整场多覆盖一轮；高星门控反而拖慢起手）
                    if sceneForceEarlyBF then
                        NextSpellID = bfMacroSeat  -- 剑刃乱舞宏（装雷纳塔基时无饰品）
                        break
                    end
                    -- 无场景约束且近战目标>3个（玛拉卡斯/小怪战）：第一时间裸开，不等 N9 高星门控
                    if (not sceneDelayedBF) and (bfMeleeCount > 3) then
                        NextSpellID = bfMacroSeat  -- 剑刃乱舞宏（装雷纳塔基时无饰品）
                        break
                    end
                    -- st/cleave N4 续切割（在 N8/N9 BF开启前）：切割将掉(<0.5s)先毒伤续切割（本服毒伤刷新切割，打伤害+续切割双收益），再开BF
                    --   列表序（N4 在 N8/N9 前）；单体/2-3目标走此路径，>3目标裸开已在上方优先（小怪战BF价值高于续切割）
                    if (StealthDuration == 0) and (DeadlyPoisonDuration > 0)
                        and (SliceAndDiceDuration > 0) and (SliceAndDiceDuration < 0.5) and canRefreshSliceWithEnvenom
                        and (rawEnergy >= (coupDeGraceUp and 0 or envenomBaseCost)) then
                        NextSpellID = (inBossFight and cdsBurstWindow) and -217 or ID.Envenom
                        break
                    end
                    -- st N8 单体开BF：slice.up 即开（70秒内boss乱舞天赋打单体收益大-橙弓；用户10-14纠正：BF单体有收益，非"纯顺劈无收益"）
                    --   单体(<=1目标)切割在身即开BF不等高星；2-4目标才走下方 cleave N9 高星门控
                    if (bfMeleeCount <= 1) and sliceUp then
                        NextSpellID = bfMacroSeat  -- 剑刃乱舞宏（装雷纳塔基时无饰品）
                        break
                    end
                    -- cleave N9（2-4目标）：slice.up & ((CP=5 & cold_blood.ready)|(CP>=4 & !cold_blood.ready))
                    --   cold_blood.ready=点了冷血+CD就绪+buff未激活；就绪时攒满5星配合冷血，不就绪时4星即开
                    local coldBloodReady = useColdBlood and (ColdBloodCD <= CastWindow) and (ColdBloodBuff == 0)
                    if sliceUp and (((CP == 5) and coldBloodReady) or ((CP >= 4) and (not coldBloodReady))) then
                        NextSpellID = bfMacroSeat  -- 剑刃乱舞宏（装雷纳塔基时无饰品）
                        break
                    end
                    -- N9 未满足：切割掉了先补切割（N9 要求 slice.up），否则毁伤攒星到开启阈值（冷血就绪=5星/不就绪=4星），能量不足落 StartAttack 等回能
                    local bfOpenCP = coldBloodReady and 5 or 4
                    if (not sliceUp) and (CP >= 1) and (SliceAndDiceCD <= CastWindow) and (Energy > 25) then
                        NextSpellID = ID.SliceAndDice
                        break
                    elseif (CP < bfOpenCP) and (MutilateCD <= CastWindow) and (Energy > 55) then
                        NextSpellID = ID.Mutilate
                        break
                    else
                        NextSpellID = ID.StartAttack
                        break
                    end
                end
            elseif isDeepAssa then
                -- ==========================================
                -- 深毁伤分支
                -- ==========================================
                -- 潜行转嫁切割
                if (StealthDuration > 0) and (Energy > 25) and (SliceAndDiceDuration <= 0) and (CP >= 1) and (SliceAndDiceCD <= CastWindow) then
                    NextSpellID = ID.SliceAndDice
                    break
                end
                -- isBleeding 已在模型变量层（顶层）统一计算，此处直接复用

                -- 锁喉（st N2/cleave N2：bf.down & hfb.remains<=15；stealth 隐式，深毁伤=非BF天赋故 bf.down 恒真）
                --   10-14 isBleeding 自适应（用户定案，替代旧 !group 与 enableSelfGarrote 开关设计）：目标身上无流血才锁喉续流血养血之饥渴——不管 solo/组队，队友(猫德斜掠48574/割裂49800、武器战重伤413763/撕裂47465 等)已上流血则不锁喉，无流血职业或流血临时断档则自动补锁喉
                --   比 !group 更精准且零配置：bleedingDebuffs 实时检测目标流血(顶层 isBleeding 已算)，无需检测队友天赋；hfb<=15 保留提前量
                if (StealthDuration > 0) and (not isBleeding) and (hfbRemains <= 15) and (Energy >= 50) and (GarroteCD <= CastWindow) and (inMeleeRange) then
                    NextSpellID = ID.GarroteOld
                    break
                end

                -- 血之饥渴
                if (inCombat) and (isBleeding) and (Energy > 15) and (HungerForBloodDuration < 5) and (HungerForBloodCD <= CastWindow) then
                    NextSpellID = ID.HungerForBlood
                    break
                end

                -- 割裂 N11（st N11 缺流血割裂）：无流血 + 血之饥渴将掉(<=8s) + 非潜行 + 非乱舞 + CP>=1 + TTD>15 → 补割裂触发血之饥渴
                if (LiuyueChrono:GetSpecConfig("enableRupture") ~= false) and
                        (inCombat) and (inMeleeRange) and (RuptureCD <= CastWindow) and (Energy >= 25) and
                        (CP >= 1) and (not isBleeding) and (not bladeFlurryUp) and (StealthDuration <= 0) and
                        (HungerForBloodDuration <= 8) and ((CS:GetTargetDeadTime() or 99) > 15) then
                    -- [诊断日志] N11缺流血割裂触发（无流血+HFB<=8补割裂养血之饥渴）
                    if LiuyueChrono.DebugLog then
                        LiuyueChrono:DebugLog("ASSA-RUP", "N11缺流血割裂FIRE CP=%d hfb=%.1f bleed=%s", CP, HungerForBloodDuration, tostring(isBleeding))
                    end
                    NextSpellID = ID.Rupture
                    break
                end
            end

            -- ==========================================
            -- 毁伤通用逻辑
            -- ==========================================
            -- 0.7 破潜（st N1：stealthed & !hfb天赋 & vanish后5s内 → auto_attack）：消失补灭绝后立即平A破潜，避免潜行空转GCD、确保灭绝窗口不空耗
            --   【10-22】实际推荐 StartAttack 会被末端「潜行死键收口」转成毁伤破潜：
            --   6603 宏带 [nostealth]，潜行中平A根本按不出来（旧实现=消失后5秒死键窗口，正是「消失后不接技能」主因）；
            --   毁伤施放即破潜，「立即破潜开打、不空耗灭绝」的本意不变且真正可执行
            --   仅 !hfb 天赋（hfb天赋潜行走下方 0.8 锁喉破潜，N1 限 !hfb）；消失后5s内用 TimeSinceCast(26889) 判（CLEU L93 已硬编码追踪消失）
            --   覆盖 BF天赋(BF未激活掉通用段)/纯单体毒伤流派；group+hfb贼不走此（靠后续毁伤/毒伤自然破潜，同N1限!hfb、N2限!group）
            if (inCombat) and ((StealthDuration or 0) > 0) and (not IsKnown(ID.HungerForBlood))
                and (TimeSinceCast(ID.Vanish) <= 5) and (not pendingDodgeEvasion) then
                NextSpellID = ID.StartAttack
                break
            end
            -- 0.8 锁喉（st N2：bf.down & hfb.remains<=15；stealth 隐式）：目标无流血时潜行主动锁喉续流血养血之饥渴
            --   仅 hfb 天赋（IsKnown 血之饥渴）：!hfb 天赋由上方 0.7 显式平A破潜（对齐st N1），不锁喉
            --   置于消失前（N2 在 N5-7 前）：已潜行先锁喉，未潜行才轮到下方消失补灭绝；bf.down 恒真（BF激活期已在上方分支 return）
            --   覆盖 BF天赋+血之饥渴混合流（isBladeFlurry 分支不走深毁伤锁喉）；深毁伤分支已在上方就近处理，此处兜底
            --   isBleeding 自适应（用户定案，替代 !group/开关）：目标无流血才锁喉，队友已上流血则不锁喉，零配置自适应队伍构成（同 isDeepAssa 分支）
            if (StealthDuration > 0) and (not isBleeding) and (not bladeFlurryUp) and IsKnown(ID.HungerForBlood)
                and (hfbRemains <= 15) and (Energy >= 50) and (GarroteCD <= CastWindow) and (inMeleeRange) then
                NextSpellID = ID.GarroteOld
                break
            end

            -- 1. 消失（灭绝 buff 爆发）：与嫁祸彻底解耦，并提到嫁祸之前——灭绝时长 > 嫁祸增伤时长，
            --    先消失（长窗口先铺）再嫁祸（短窗口叠进灭绝内），两者都盖住随后的高能毒伤输出。
            --    无嫁祸目标 / 嫁祸CD中 / 关闭自动嫁祸 都不再阻塞消失；消失CD中或条件不满足才轮到下方嫁祸，
            --    互不影响（用户方案：先消失后嫁祸，嫁祸放不出也不影响消失）。
            --    sceneHoldVanish：延迟BF场景保护期内保留消失给BF窗口
            -- 消失按天赋分流（10-14全部定稿，替换旧 Energy>60 粗判 + 此前未分天赋的合并门控）：
            --   消失本身0能量且灭绝提升回能，低能量消失反而更划算；vanish_usable & !stealthed & overkill.down 为公共前置（上方 if）
            --   · BF天赋 st N7：bf.up | (group & tricks.cd<=5) | fight<=25（N7 不含 bloodlust、不含 solo_N6）
            --   · 非BF天赋 st N5：(group & tricks.cd<=5) | bloodlust | fight<=25
            --   · 非BF天赋 st N6 solo：!group & !is_bleeding & CP<2 & energy>=50 & hfb<=15（独狼补灭绝+潜行重上流血）
            -- [诊断日志] 消失决策追踪：灭绝==0才是消失候选，1s节流打印前置门+时机门全貌，定位「灭绝掉了为何不消失」
            if LiuyueChrono.DebugLog and inCombat and (ExtinctionDuration == 0) and (GetTime() - lastDiagVanAt >= 1.0) then
                lastDiagVanAt = GetTime()
                LiuyueChrono:DebugLog("ASSA-VAN",
                    "灭绝=0候选 autoVan=%s vanCD=%.1f holdVan=%s usable=%s stealth=%.0f boss=%s nonBoss=%s burstOK=%s || bf=%s group=%s tottCD=%.1f bl=%s ttd=%.0f soloOK=%s",
                    tostring(LiuyueChrono:GetSpecConfig("autoVanish")), VanishCD, tostring(sceneHoldVanish),
                    tostring(vanishUsable), StealthDuration, tostring(inBossFight),
                    tostring(LiuyueChrono:GetSpecConfig("autoBurstNonBoss")), tostring(sceneBurstOK),
                    tostring(isBladeFlurry), tostring(inGroup), TrickOfTheTradeCD, tostring(bloodlustUp),
                    (CS:GetTargetDeadTime() or 99),
                    tostring((not inGroup) and (not isBleeding) and (CP < 2) and (rawEnergy >= 50) and (hfbRemains <= 15)))
            end
            if (LiuyueChrono:GetSpecConfig("autoVanish")) and (inCombat) and (not sceneHoldVanish) and (ExtinctionDuration == 0) and (VanishCD <= CastWindow)
                and vanishUsable and (StealthDuration <= 0) and (inBossFight or LiuyueChrono:GetSpecConfig("autoBurstNonBoss")) and sceneBurstOK then
                local vanishTiming
                if isBladeFlurry then
                    -- st N7（BF天赋）：bf.up（通用段恒false，BF激活期L740另触发）| 队伍嫁祸将好 | 临死
                    vanishTiming = bladeFlurryUp or (inGroup and (TrickOfTheTradeCD <= 5)) or ((CS:GetTargetDeadTime() or 99) <= 25)
                else
                    -- st N5（非BF天赋）+ N6 solo 补灭绝
                    vanishTiming = (inGroup and (TrickOfTheTradeCD <= 5)) or bloodlustUp or ((CS:GetTargetDeadTime() or 99) <= 25)
                        or ((not inGroup) and (not isBleeding) and (CP < 2) and (rawEnergy >= 50) and (hfbRemains <= 15))
                end
                if vanishTiming then
                    if LiuyueChrono.DebugLog then
                        LiuyueChrono:DebugLog("ASSA-VAN", "消失 FIRE → 刷灭绝")
                    end
                    NextSpellID = ID.Vanish
                    break
                end
            end

            -- 2. 嫁祸诀窍（default N9；宏回退链：鼠标指向→当前目标(友方)→目标的目标，施放失败时静默跳过）
            -- HasTricksTarget 已按宏链逐段校验（含射程硬性门控），不可施放时快速跳过，
            -- 避免宏静默失败不进CD导致每GCD重复推荐卡死在嫁祸（旧版漏检鼠标指向，打小怪时卡嫁祸）
            if (LiuyueChrono:GetSpecConfig("autoTricksTrade")) and (TrickOfTheTradeCD <= CastWindow) and (inCombat) and inGroup then
                local rawToTDur = CS:GetBuff("player", ID.TricksOfTrade, "HELPFUL|PLAYER")
                local ToTDur = rawToTDur == -1 and -1 or math.max(0, rawToTDur - GCD)
                -- default N9：tricks.down & (消失还远>10s | 消失不可用 | 灭绝已在身) & (tott_energy | 刚毒伤<=2s | 能量投影)
                --   消失优先：消失CD<=10s且可用且灭绝down时先消失铺灭绝，嫁祸延后叠进灭绝窗口（避免嫁祸被消失顶掉节奏）
                local vanishFirst = not dodgeReserve and LiuyueChrono:GetSpecConfig("autoVanish") and (VanishCD <= 10) and vanishUsable and (ExtinctionDuration <= 0)
                if ToTDur <= 0 and (not vanishFirst) and APL:HasTricksTarget() then
                    local tricksProj = rawEnergy + (envenomDurationCalc + TrickOfTheTradeCD) * regen
                    local tricksEnergyOK = tottEnergy or (TimeSinceCast(ID.Envenom) <= 2)
                        or ((not coupDeGraceUp) and (tricksProj > 110)) or (coupDeGraceUp and (tricksProj > 70))
                    if tricksEnergyOK then
                        NextSpellID = -208  -- 嫁祸宏
                        break
                    end
                end
            end

            -- 2.5 毒伤续切割（st/cleave N4：slice.remains<0.5 & CP>=1）：切割将掉时主动毒伤续切割（本服毒伤刷新切割），
            --   打伤害+续切割双收益，优于花GCD补切割技能；优先级在补切割/冷血前（N4在消失/冷血前）
            if (inCombat) and (inMeleeRange) and (StealthDuration == 0) and (DeadlyPoisonDuration > 0)
                and (SliceAndDiceDuration > 0) and (SliceAndDiceDuration < 0.5) and canRefreshSliceWithEnvenom
                and (rawEnergy >= (coupDeGraceUp and 0 or envenomBaseCost)) then
                NextSpellID = (inBossFight and cdsBurstWindow) and -217 or ID.Envenom
                break
            end

            -- 3. 切割
            if (Energy > 25) and (SliceAndDiceDuration <= 1) and (CP >= 1) and (SliceAndDiceCD <= CastWindow) then
                NextSpellID = ID.SliceAndDice
                break
            end

            -- 深毁伤与非乱舞期共用同一条件。嫁祸之后重新核对星数、毒药和能量。
            if coldBloodReadyNow then
                if LiuyueChrono:GetSpecConfig("autoTricksTrade") and inGroup and not tricksBuffUp
                    and TrickOfTheTradeCD <= CastWindow and APL:HasTricksTarget() then
                    NextSpellID = -208
                else
                    NextSpellID = ID.ColdBlood
                end
                break
            end
            -- ==================== st 单体核心 DPS（N13-N23；命令式按序 break）====================
            -- 承接：N11缺流血割裂在深毁伤分支、N9/N12冷血在上方冷血段；此处为 st 列表 N13 起的毒伤/毁伤优先级。
            -- 时光服近似：proc_arpen/proc_ap/blood_fury/burst_of_energy 无 ID → 相关分支按 down；能量口径统一用 rawEnergy。
            -- 资源可负担校验（原模型隐式，本插件须显式）：毒伤/毁伤不足能量时落到收尾 StartAttack 等回能。
            local envenomCost = coupDeGraceUp and 0 or envenomBaseCost   -- N16 envenom_after_mutilate_cost
            local canAffordEnvenom = rawEnergy >= envenomCost
            local canAffordMutilate = rawEnergy >= mutilateCost

            -- [诊断日志] 毒伤覆盖时间轴（1s节流）：CP/毒伤buff剩余/能量/溢出/割裂剩余/流血/HFB，定位「3星打割裂→毒伤断档」
            if LiuyueChrono.DebugLog and inCombat and (GetTime() - lastDiagEnvAt >= 1.0) then
                lastDiagEnvAt = GetTime()
                local rawRupDiag = CS:GetDebuff("target", ID.Rupture, "HARMFUL")
                local rupRemDiag = (rawRupDiag == -1) and 99 or math.max(0, rawRupDiag - GCD)
                LiuyueChrono:DebugLog("ASSA-ENV",
                    "CP=%d envRem=%.1f envUp=%s rawE=%.0f deficit=%.0f ovf=%s rupRem=%.1f bleed=%s hfb=%.1f 2mut=%s",
                    CP, envenomRemains, tostring(envenomUp), rawEnergy, energyDeficit, tostring(energyOvf),
                    rupRemDiag, tostring(isBleeding), HungerForBloodDuration, tostring(secondMutilateUsable))
            end

            -- N12 冷血双毁伤（st N12：CP<4 & burst_buff & envenom.up & (cold_blood.ready & (tricks_buff.up|tricks.cd<=3)) & (CP<3|second_mutilate_usable) & mut_usable）
            --   冷血就绪+爆发窗+毒伤在身但星<4：先毁伤攒星到CP4，再冷血+满星毒伤吃必暴（冷血单独pop，不放毒爆宏，不触发无视buff缺陷）
            if (inCombat) and (inMeleeRange) and (MutilateCD <= CastWindow) and (CP < 4) and burstBuff and envenomUp
                and useColdBlood and (ColdBloodCD <= CastWindow) and (tricksBuffUp or (TrickOfTheTradeCD <= 3))
                and ((CP < 3) or secondMutilateUsable) and mutUsable and canAffordMutilate then
                NextSpellID = ID.Mutilate
                break
            end

            -- N13 高能割裂（high_energy_rupture_usable & blade_flurry.down & envenom.remains>1）：
            --   能量将溢出时把富余能量转割裂伤害；割裂价值组(N27-39)惰性计算（仅前置门控全过才展开，省每帧开销）
            if (LiuyueChrono:GetSpecConfig("enableRupture") ~= false)
                and (inCombat) and (inMeleeRange) and (RuptureCD <= CastWindow)
                and (CP >= 3) and envenomUp and energyOvf and (not bladeFlurryUp) and (envenomRemains > 1)
                and (not coldBloodEnvenom) then   -- 冷血衔接期间不割裂，把必暴留给毒伤（防割裂偷冷血暴击）
                local rawRup = CS:GetDebuff("target", ID.Rupture, "HARMFUL")
                local ruptureRemain = (rawRup == -1) and 99 or math.max(0, rawRup - GCD)
                if ruptureRemain <= 0 then   -- debuff.rupture.down（目标无割裂才补）
                    local ttd = CS:GetTargetDeadTime() or 99
                    -- 割裂价值组（N27-39；rank 不可读→满级常量近似，glyph.rupture/set_bonus/mangle 无 API→默认无）
                    local ruptureDuration = 6 + 2 * CP                                  -- N27 无割裂雕文
                    local ruptureEffectiveTime = math.min(ruptureDuration, ttd)          -- N28
                    local ruptureEffectiveRatio = ruptureEffectiveTime / ruptureDuration -- N29
                    local bloodSpatterKnown = IsKnown(ID.BloodSpatter) or IsKnown(ID.BloodSpatter2)
                    local ruptureBleedMultiplier = bloodSpatterKnown and 1.3 or 1.0      -- N30 鲜血飞溅 rank 不可读→已知按满级2/2=1.3
                    local ruptureTeamBleedMultiplier = 1.0                               -- N31 mangle_cat/trauma 默认无
                    local ruptureBurstActive = tricksBuffUp or (overkillRemains >= 2.5) or (bloodlustRemains >= 2.5)  -- N32 proc类近似false
                    local ruptureAfterEnvenomCost = envenomBaseCost                      -- N18
                    local mutilateAfterRuptureCost = t9CostProcUp and (mutilateCost + 40) or mutilateCost  -- N17
                    -- N34 割裂后下一毒伤时间（seal_fate rank/crit 不可读→取非暴击保守路径；rupture.cost=25）
                    local ruptureNextEnvenomTime = math.max(3 * gcdMax,
                        (25 + 2 * mutilateAfterRuptureCost + ruptureAfterEnvenomCost - finisherExpectedRefund - rawEnergy) / regen)
                    local ruptureProjectedEnvenomGap = math.max(0, ruptureNextEnvenomTime - envenomRemains)  -- N36
                    local ruptureBurstCovers = (tricksBuffRemains >= ruptureNextEnvenomTime)
                        or (overkillRemains >= ruptureNextEnvenomTime) or (bloodlustRemains >= ruptureNextEnvenomTime)  -- N37
                    local gapBase = ruptureBurstActive and 1 or 0.5                      -- N38 gap_burst/gap_normal
                    -- N38 允许断档上限（割裂价值×爆发覆盖动态放宽到 0.5~1s）；本项目收紧判断到 gap<=0（下方 N39），
                    --   此值保留计算供回退参考，实际不再参与判断
                    local ruptureAllowedGap = math.min(gapBase * ruptureEffectiveRatio * ruptureBleedMultiplier * ruptureTeamBleedMultiplier, gapBase)
                    -- N39 联合盈亏判断（本项目收紧·用户确认毒伤覆盖优先）：割裂有效时间>=8 & 目标存活够久 &
                    --   预计断档<=0（毒伤 buff 必须完全撑到割裂后下次毒伤，即 envenomRemains>=ruptureNextEnvenomTime，零断档才打割裂）&
                    --   (非爆发窗 或 爆发窗覆盖到下次毒伤)。偏离allowedGap(容忍 0.5~1s 断档)：割裂消耗全部 CP，
                    --   毒伤不够充足时打割裂会致毒伤断档数秒；收紧后毒伤快断时 N13 不触发，自动让位下方 N14 满能毒伤/N16 溢出毒伤补上
                    if (ruptureEffectiveTime >= 8) and (ttd > ruptureNextEnvenomTime + gcdMax)
                        and (ruptureProjectedEnvenomGap <= 0)
                        and ((not ruptureBurstActive) or ruptureBurstCovers) then
                        -- [诊断日志] N13高能割裂触发瞬间的全量决策值：定位「3星打割裂砸毒伤覆盖」
                        if LiuyueChrono.DebugLog then
                            LiuyueChrono:DebugLog("ASSA-RUP",
                                "N13高能割裂FIRE CP=%d envRem=%.1f envOvf=%s rawE=%.0f rupNextEnv=%.1f gap=%.1f rupEff=%.0f ttd=%.0f hfb=%.1f bleed=%s burst=%s",
                                CP, envenomRemains, tostring(energyOvf), rawEnergy, ruptureNextEnvenomTime,
                                ruptureProjectedEnvenomGap, ruptureEffectiveTime, ttd, HungerForBloodDuration,
                                tostring(isBleeding), tostring(ruptureBurstActive))
                        end
                        NextSpellID = ID.Rupture
                        break
                    end
                end
            end

            -- N14 满能毒伤（CP>=4 & energy.deficit<=5）+ 冷血激活并入（冷血在身且 buff 已掉时立即毒伤消费暴击）
            --   修复(记忆907973e2)：删除旧「ColdBloodCD>CastWindow」整场恒真兜底；冷血只在 buff 真实在身/刚推荐窗口内且 envenomDown 时触发，不再无视毒伤buff每GCD放毒爆宏
            if (inCombat) and (inMeleeRange) and (StealthDuration == 0) and (DeadlyPoisonDuration > 0)
                and (CP >= 4) and canAffordEnvenom and ((energyDeficit <= 5) or (coldBloodEnvenom and envenomDown)) then
                NextSpellID = inBossFight and -217 or ID.Envenom  -- 首领用毒伤宏，冷血独立推荐
                break
            end

            -- N15 双毁伤（second_mutilate_usable & mut_usable）：3星第二个毁伤攒能落在毒伤buff内、断档<=上限才追打
            if (inCombat) and (inMeleeRange) and (MutilateCD <= CastWindow) and secondMutilateUsable and mutUsable and canAffordMutilate then
                NextSpellID = ID.Mutilate
                break
            end

            -- N16 高能溢出毒伤（CP>=envenomMinCP & 溢出投影 & !blood_spatter & envenom.remains<=3）：能量将溢出且毒伤buff<=3s才泄能（>3s转割裂/攒星，不覆盖）
            --   激进毒伤模式(envenomMinCP=4)：3星不泄能毒伤，让位 N23 高能毁伤(CP<4&能量>=80)攒到4星再毒（用户10-28）
            if (inCombat) and (inMeleeRange) and (DeadlyPoisonDuration > 0) and (CP >= envenomMinCP) and canAffordEnvenom
                and (envenomRemains <= 3) and (not (IsKnown(ID.BloodSpatter) or IsKnown(ID.BloodSpatter2))) then
                local envenomOvfProj
                if coupDeGraceUp then
                    envenomOvfProj = (rawEnergy + (envenomRemains + gcdMax) * regen + finisherExpectedRefund) >= energyMax
                else
                    envenomOvfProj = (rawEnergy + (envenomRemains + gcdMax) * regen) >= energyMax
                end
                if envenomOvfProj then
                    NextSpellID = (inBossFight and cdsBurstWindow) and -217 or ID.Envenom
                    break
                end
            end

            -- N17 高星毒伤（CP>=4 & envenom.down & prev_gcd.1.mutilate）：双毁伤后毒伤断档立即补，不等高能门槛
            if (inCombat) and (inMeleeRange) and (DeadlyPoisonDuration > 0) and (CP >= 4) and canAffordEnvenom
                and envenomDown and PrevGcdIs(ID.Mutilate) then
                NextSpellID = (inBossFight and cdsBurstWindow) and -217 or ID.Envenom
                break
            end

            -- N18 平稳期毒伤（CP>=envenomMinCP & envenom.down & envenom_high_energy & !burst_buff）：buff自然到期后攒到高能门槛再毒（主诉修复核心）
            --   激进毒伤模式(envenomMinCP=4)：3星不再「等70能量打毒伤」，改由毁伤攒到4星以上再毒（用户10-28核心诉求）
            if (inCombat) and (inMeleeRange) and (DeadlyPoisonDuration > 0) and (CP >= envenomMinCP) and canAffordEnvenom
                and envenomDown and envenomHighEnergy and (not burstBuff) then
                NextSpellID = (inBossFight and cdsBurstWindow) and -217 or ID.Envenom
                break
            end

            -- N19/N20/N21 爆发期毒伤（CP>=envenomMinCP & envenom.down & burst_buff/tricks_buff & 各自能量投影）
            --   group 分支近似：以嫁祸CD路由 N20(<=3s)/N19(>3s)；N21 嫁祸buff在身毒伤百分百覆盖
            --   激进毒伤模式(envenomMinCP=4)：爆发期同样只打4星+毒伤，3星先毁伤攒星（用户10-28）
            if (inCombat) and (inMeleeRange) and (DeadlyPoisonDuration > 0) and (CP >= envenomMinCP) and canAffordEnvenom and envenomDown then
                local castEnvenom = false
                if tricksBuffUp then
                    castEnvenom = true   -- N21 嫁祸期
                elseif burstBuff then
                    if TrickOfTheTradeCD <= 3 then
                        -- N20 嫁祸前：等嫁祸即将好，能量投影过阈值
                        local proj2 = rawEnergy + (envenomDurationCalc + TrickOfTheTradeCD) * regen
                        castEnvenom = (energyDeficit <= 25) or (coupDeGraceUp and proj2 > 70) or ((not coupDeGraceUp) and proj2 > 110)
                    else
                        -- N19 AP/爆发期：毒伤时长内回能投影过阈值
                        local envenomProj = rawEnergy + envenomDurationCalc * regen
                        castEnvenom = (coupDeGraceUp and envenomProj >= 55) or ((not coupDeGraceUp) and envenomProj >= 90)
                    end
                end
                if castEnvenom then
                    NextSpellID = (inBossFight and cdsBurstWindow) and -217 or ID.Envenom
                    break
                end
            end

            -- N22 低星毁伤（CP<=2 & mut_usable）：毒伤后2星打1毁伤攒星
            if (inCombat) and (inMeleeRange) and (MutilateCD <= CastWindow) and (CP <= 2) and mutUsable and canAffordMutilate then
                NextSpellID = ID.Mutilate
                break
            end

            -- N23 高能毁伤（CP<4 & energy>=80 & (!prev_gcd.1.mutilate | (envenom.down & deficit<=20)) & mut_usable）
            --   proc_arpen 无 ID → 只走 energy>=80 分支；防连续两个毁伤卡星（除非毒伤已断且能量将满）
            --   激进模式（用户11-15 定稿）：3星「够一次毁伤就打」——门槛 = max(55, 毁伤实际成本)，
            --   快速攒到4星再毒、不再干等80能量；关＝原 energy>=80 行为不变（3星且毒伤可就绪时，
--   N18 毒伤节点在前、能量 70 就先推毒伤，本条只在毒伤 buff 仍在时兜底攒星）。
            if (inCombat) and (inMeleeRange) and (MutilateCD <= CastWindow) and (CP < 4)
                and (aggressiveMode and (rawEnergy >= math.max(ASSA_AGGRESSIVE_MUT_ENERGY, mutilateCost)) or rawEnergy >= 80) and mutUsable
                and ((not PrevGcdIs(ID.Mutilate))
                     -- 【11-15】激进模式放开「不能连打毁伤」：3 星及以下只要够一次毁伤就继续打，
                     --   不再等 energyDeficit<=20（那等于要等到 ~80 能量，实测表现为「等到 90」）
                     or (aggressiveMode and CP < 4 and rawEnergy >= mutilateCost)
                     or (envenomDown and energyDeficit <= 20)) then
                NextSpellID = ID.Mutilate
                break
            end

            -- 收尾：自动攻击（能量不足/高星等buff到期时平A回能，不空转GCD）
            NextSpellID = ID.StartAttack
        end

        -- 【10-22】潜行死键统一收口（参照 Hekili simc stealth 列表「条件锁喉+无条件伏击兜底」：
        -- 潜行中恒有真正可按的技能，不可放自动落到下一优先级，永不卡死）：
        -- 6603 宏 = /startattack [nostealth]，潜行中按了没有任何动作。0.7 破潜窗推荐的 StartAttack、
        -- BF分支等能量漏出、目标已有流血(0.8锁喉不出)时潜行中收尾的 StartAttack，
        -- 全部表现为「消失后不接技能」。单点收口：战斗中潜行里一律改毁伤破潜开打
        -- （毁伤不查潜行、施放即破潜，灭绝窗口不空耗；刺杀必匕首主手 mutUsable 恒真；
        --   能量不足时图标即毁伤、按键自然等回能，不再是死键；潜行锁喉起手(2.5)与
        --   深毁伤潜行转嫁切割席位不是 StartAttack，不受影响）
        -- 【Q4修复 2026-10-30】门控由 (inCombat) 放宽为 (inCombat or VanishedRecently(8))：
        --   消失清仇恨会使玩家短暂脱战（即使Boss仍在与坦克战斗），inCombat=false 时本收口被跳过
        --   → 落默认 StartAttack 死键 →「消失后不动、不推荐技能」。补“刚消失8秒内”口径覆盖脱战缝隙。
        -- 【11-21 同上】窗口 8→30 秒 + 潜行态兜底，覆盖「消失脱战 + 等能量超过 8 秒」的空窗
        local stealthEnd = ((StealthDuration or 0) > 0) or (IsStealthed and IsStealthed())
        if (NextSpellID == ID.StartAttack) and (inCombat or VanishedRecently(30) or stealthEnd)
            and stealthEnd
            and (not pendingDodgeEvasion) and UnitCanAttack("player", "target") then
            if inMeleeRange and (MutilateCD <= CastWindow) and ((rawEnergy or 0) >= (mutilateCost or 55)) then
                NextSpellID = ID.Mutilate
            elseif inMeleeRange and (GarroteCD <= CastWindow) and ((Energy or 0) >= 50) and (not isBleeding) then
                NextSpellID = ID.GarroteOld
            elseif inCombat or VanishedRecently(30) then
                NextSpellID = -6603   -- 平A破潜（潜行中按下去照样挥砍，零能量）
            else
                NextSpellID = ID.Mutilate
            end
            if LiuyueChrono.DebugLog then
                LiuyueChrono:DebugLog("ASSA-STEALTH", "潜行死键收口 → %s (e=%d mutCost=%d 近战=%s 流血=%s inCombat=%s vanish30=%s)",
                    tostring(NextSpellID), rawEnergy or 0, mutilateCost or 0,
                    tostring(inMeleeRange), tostring(isBleeding), tostring(inCombat), tostring(VanishedRecently(30)))
        end
        end   -- 闭合「潜行死键收口」外层 if（上一次替换误删）

        return NextSpellID
    end,
})
