-- ============================================================
-- 折磨火（灼烧火法）输出循环
-- 折磨火完整循环（09-14 定稿，
-- 含 focus 双线炸弹 / focus 法术吸取 / 镜像 / 冰箱 / 熔岩护甲 / 奥智 /
-- 法力宝石 / 独立种族与装备调度 / 萨隆邪铁炸弹，开关项全给）
--
-- 【ID 解码依据】原始 ID 表为 base + n + a(aura_env.id) 三段加密。
-- 定标方法：取其中 10 个能与本项目已实测明文表交叉核对的条目反解出统一偏移
-- 26846，逐项吻合后再解出其余 ID：
--   冰锥术16085→42931、霜火之箭20764→47610、熔岩护甲16200→43046、
--   奥术智慧16149→42995、奥术光辉16156→43002、达拉然光辉34470→61316、
--   镜像28496→55342、制造法力宝石16139→42985（8 项与 FrostMage 明文表逐字一致）
--   燃烧buff 1836→28682、法术连击21262→48108（与 WLK 官方 ID 一致）
-- 明文无偏移项（萨隆邪铁炸弹41119、GCD 61304）反证了该加密机制。
-- 据此解出：火球42833 / 炎爆42891 / 火焰冲击42873 / 灼烧42859 / 活动炸弹55360 /
--   炸弹爆炸55362 / 燃烧11129 / 法术吸取30449 / 寒冰屏障45438 / 达拉然智慧61024 /
--   强化灼烧22959 / 暗影掌握17800 / 筋疲力尽57723 / 心满意足57724 / 高热45230
-- 其中「高热45230」未注明出处（应为可被法术吸取偷走的 Boss 自身增益），
-- 已在 VerifySpellIDs 做名称自检，实测不符会打 FIREMAGE 诊断日志。
--
-- 【三条核心手法】
-- ① Hot Streak 暴击计数 hotStreakArmed：法术连击(48108) 需连续两次火焰法术暴击。
--    ==1 表示已暴一次、下一发火焰法术若暴击即出连击。自行用 CLEU 推演而不等
--    buff 落地——buff 出现时那发连击已经打完了，靠它决策燃烧时机永远慢一拍。
--    计数集合 = 火球/火焰冲击/灼烧/活动炸弹爆炸/霜火之箭（炎爆术**不在集合内**，
--    原口径如此：炎爆的暴击由 Hot Streak 自身保证，不参与计数推演）。
-- ② 燃烧双炎爆：火球飞行中对同一目标补出炎爆，优先在两发落地前交燃烧。
--    再叠加 hotStreakArmed==1，炎爆落地极可能触发 Hot Streak，白得第三发吃
--    燃烧的瞬发炎爆。这是「折磨火」整个爆发窗口的价值所在，优先双飞行，连续等不到时按本轮就绪时长放宽。
-- ③ 灼烧智能豁免：强化灼烧(22959) 与 SS 强化暗影箭 debuff（暗影掌握 17800，时光服
--    显示名「法术易爆」）同为「目标受法术伤害/暴击+5%」，同类不叠加。团里有 SS 维持
--    该 debuff 时不再浪费 GCD 补灼烧（17800 ID + 名称双通道检测，防时光服改名漏检）；
--    另加目标血<90%，避免开局那几秒灼烧挤占燃烧/炎爆窗口。
--
-- 【专精处理】（各处均有就地注释）
-- · 冰箱：旧口径在「冰箱 buff 已在身」时也推冰箱宏（宏体含 /cancelaura 寒冰屏障，
--   属单按钮两用设计）。沿用会让推荐器在冰箱那 10 秒里一直卡在「取消冰箱」上，
--   把输出推荐全顶掉。改为只在「中了无敌类 debuff 且冰箱 CD 好」时推开冰箱，
--   宏体去掉 /cancelaura（要提前出冰箱由玩家自己点 buff 图标取消）。
-- · 镜像：旧门控是「筋疲力尽/心满意足在身」（嗜血/英勇结束后的疲劳 debuff），
--   团里没人开嗜血就会导致镜像整场一次不开。改为四通路：嗜血疲劳（保留原意）
--   / 燃烧 buff 在身 / 饰品触发中 / 战斗超 35 秒兜底。
-- · 熔岩护甲：旧版带 `hanbingzhiRank~=1` 条件（寒冰指天赋等级，冰法残留的全局
--   变量；火法不点冰系，该值恒为 nil，nil~=1 恒真），已删除这个死条件。
-- · 燃烧优先于进攻挂件。种族宏只包含已学的本族技能和用户明确选择的药水。
-- ============================================================
local _, LiuyueChrono = ...
LiuyueChrono.Rotations = LiuyueChrono.Rotations or {}

local CS = LiuyueChrono.CombatState
local APL = LiuyueChrono.APL
local Util = LiuyueChrono.Util
local PM = LiuyueChrono.PotionManager

-- ============================================================
-- 法术 ID 表
-- ============================================================
-- 种族技能可选附带战斗药水，每个动作只绑定一种药水。
local racialPotionSeat={[-205]=-303,[-219]=-30311,[-221]=-30312,[-222]=-30313}
local racialPotionText={[-303]="速度药水",[-30311]="狂野魔法药水",[-30312]="不灭药水",[-30313]="狂野魔精药水"}
local S = {
    Fireball         = 42833,  -- 火球术（等级14）
    Pyroblast        = 42891,  -- 炎爆术（等级12）
    FireBlast        = 42873,  -- 火焰冲击（等级9）
    Scorch           = 42859,  -- 灼烧（等级9）
    Flamestrike      = 42926,  -- 烈焰风暴（等级9，09-29 手动AOE按键新增：地面AOE读条3秒）
    LivingBomb       = 55360,  -- 活动炸弹（等级3，火系51点天赋）
    LivingBombBurst  = 55362,  -- 活动炸弹爆炸（仅 CLEU 计数用，非席位）
    Combustion       = 11129,  -- 燃烧（火系21点天赋）
    Frostfire        = 47610,  -- 霜火之箭（仅 CLEU 计数用，非席位）
    MoltenArmor      = 43046,  -- 熔岩护甲
    Spellsteal       = 30449,  -- 法术吸取
    ArcaneIntellect  = 42995,  -- 奥术智慧
    ArcaneBrilliance = 43002,  -- 奥术光辉
    DalaranIntellect = 61024,  -- 达拉然智慧
    DalaranBrilliance = 61316, -- 达拉然光辉
    MirrorImage      = 55342,  -- 镜像
    ManaGem          = 42985,  -- 制造法力宝石
    IceBlock         = 45438,  -- 寒冰屏障
    ManaSapphire     = 33312,  -- 法力青玉（物品）
    SaroniteBomb     = 41119,  -- 萨隆邪铁炸弹（物品）
    GCD              = 61304,
    RacialMacro      = -301,
    RacialPotMacro   = -303,
    FocusBombMacro   = -55360, -- /cast [@focus] 活动炸弹
    FocusStealMacro  = -30449, -- /cast [@focus] 法术吸取
    IceBlockMacro    = -45438, -- /stopcasting + 寒冰屏障
    SaroniteBombMacro = -41119,-- /use [@cursor] 萨隆邪铁炸弹
    FireballGemMacro = -33312, -- 火球术 + 法力青玉
}

local B = {
    HotStreak        = 48108,  -- 法术连击（Hot Streak）
    Combustion       = 28682,  -- 燃烧（3层充能 buff）
    MoltenArmor      = 43046,  -- 熔岩护甲
    ArcaneIntellect  = 42995,
    ArcaneBrilliance = 43002,
    DalaranIntellect = 61024,
    DalaranBrilliance = 61316,
    IceBlock         = 45438,  -- 寒冰屏障
    FeveredStrength  = 45230,  -- 高热（focus 身上可被法术吸取偷走的增益）
    Exhaustion       = 57723,  -- 筋疲力尽（嗜血后疲劳）
    Satisfaction     = 57724,  -- 心满意足（英勇后疲劳）
}

-- 目标 debuff（命名避开 DB：本项目习惯用 DB 指 SavedVariables 数据库）
local DBF = {
    ImprovedScorch   = 22959,  -- 强化灼烧（目标受法术伤害+5%，不限来源）
    ShadowMastery    = 17800,  -- 暗影掌握＝术士强化暗影箭暴击触发的增伤 debuff（时光服
                               --   显示名「法术易爆」，名称/ID 可能与标准不符，另有名称兜底扫描）
}

-- 饰品触发 buff（与 FrostMage 同一份实测名单）：
-- 38348 不稳定急流=逆流六分仪；377749 欢乐时光=哈扎拉尔的魔法护符
local TRINKET_PROC_BUFFS = { 38348, 377749 }

-- 无敌类 debuff 名单（中了就该开冰箱免疫；口径同参考内核 WudiDebuffIDs）
-- 1312621 压缩 / 43437 麻痹 / 43150 利爪之怒
local WUDI_DEBUFF_IDS = { 1312621, 43437, 43150 }

-- ============================================================
-- 辅助函数
-- ============================================================

-- 按索引遍历 UnitBuff/UnitDebuff，用 spellId（魔改客户端砍 rank 列后在第10位，
-- 标准客户端在第11位）或名称匹配。同 FrostMage 的字段错位兼容口径。
local function ScanAuraById(unit, spellId, isDebuff)
    local wantName = Util.SpellName(spellId)
    local fn = isDebuff and UnitDebuff or UnitBuff
    local i = 1
    while i <= 40 do
        local r1, r2, r3, r4, r5, r6, r7, r8, r9, r10, r11 = fn(unit, i)
        if not r1 then break end
        local sid = (type(r10) == "number" and r10) or (type(r11) == "number" and r11) or nil
        if sid == spellId or r1 == wantName then
            local remain = 0
            if type(r7) == "number" and r7 > 0 then
                remain = r7 - GetTime()
            elseif type(r6) == "number" and r6 > 0 then
                remain = r6 - GetTime()
            end
            if remain < 0 then remain = 0 end
            return true, (type(r4) == "number" and r4) or (type(r3) == "number" and r3) or 0, remain
        end
        i = i + 1
    end
    return false, 0, 0
end

-- buff/debuff 剩余时间统一语义：>0 = 在场且有剩余秒数；-1 = 在场但时长解析失败；
-- 0 = 不在场。（同 FrostMage GetMyBuff）
local function AuraRemain(unit, spellId, isDebuff)
    local found, _, remain = ScanAuraById(unit, spellId, isDebuff)
    if found then
        return (remain > 0) and remain or -1
    end
    return 0
end

-- 「快掉了就补」类判据（<=300）用的归一化：-1（在场但读不出时长）必须按「充足」
-- 处理，否则会被读成「马上掉」→ 反复推荐补 buff。冰法侧此坑未修，火法侧修掉。
local function NormRemain(r)
    if r == -1 then return 9999 end
    return r or 0
end

local function GetMyBuff(buffId)      return NormRemain(AuraRemain("player", buffId, false)) end
local function GetMyDebuff(debuffId)  return NormRemain(AuraRemain("player", debuffId, true)) end
local function GetFocusBuff(buffId)   return NormRemain(AuraRemain("focus", buffId, false)) end
-- 强化灼烧/SS 强化暗影箭 debuff 不限来源：别人（术士、另一个火法）挂上的同样给我们增伤
local function GetTargetDebuff(debuffId) return NormRemain(AuraRemain("target", debuffId, true)) end

-- SS 强化暗影箭增伤 debuff 名称兜底扫描（09-18 用户反馈：时光服该 debuff 显示名
-- 为「法术易爆」，与标准服「暗影掌握」(17800) 名称/ID 均可能不符，导致 GetTargetDebuff
-- 双通道漏检 → 火法在 SS 已挂 debuff 时仍白打灼烧）。按名称直扫 target 全量减益兜底，
-- 命中任一候选名即视为在场；与灼烧同为「目标受法术伤害/暴击+5%」，同类不叠加。
local SS_SHADOW_DEBUFF_NAMES = { "法术易爆", "暗影掌握" }
local function TargetHasSSShadowDebuff()
    local i = 1
    while i <= 40 do
        local name = UnitDebuff("target", i)
        if not name then break end
        for _, n in ipairs(SS_SHADOW_DEBUFF_NAMES) do
            if name == n then return true end
        end
        i = i + 1
    end
    return false
end

-- 饰品触发 buff 剩余（任一身上传奇饰品触发即视为爆发窗口）
local function GetTrinketProcRemain()
    for _, id in ipairs(TRINKET_PROC_BUFFS) do
        local r = AuraRemain("player", id, false)
        if r ~= 0 then return r end
    end
    return 0
end

-- 当前正在读的技能**名字**。
-- 参考用 isCastingSpell() 取 spellId 比对，但 CastingInfo 的 spellId 位在魔改
-- 客户端（砍 rank 列）是第9位、标准客户端是第10位，双口径易错；
-- 第1位的 name 不受 rank 列影响，用名字比对最稳。
local function GetCastingSpellName()
    if CastingInfo then
        local ok, name = pcall(CastingInfo)
        if ok and name then return name end
    end
    if UnitCastingInfo then
        local ok, name = pcall(UnitCastingInfo, "player")
        if ok and name then return name end
    end
    return nil
end

-- focus 是否在指定技能射程内（参考 isFocusInRangeById）
local function IsFocusInRangeById(spellId)
    if not UnitExists("focus") then return false end
    local name = Util.SpellName(spellId)
    if not name or not IsSpellInRange then return false end
    local ok, r = pcall(IsSpellInRange, name, "focus")
    return ok and r == 1
end

-- 是否中了无敌类 debuff（压缩/麻痹/利爪之怒）——中了就该开冰箱顶掉。
-- 扫 UnitDebuff 第10位 spellId（魔改客户端砍 rank 列口径，同参考内核 hasWudiDebuff）
local function HasWudiDebuff()
    local i = 1
    while i <= 40 do
        local r1, r2, r3, r4, r5, r6, r7, r8, r9, r10 = UnitDebuff("player", i)
        if not r1 then break end
        local sid = (type(r10) == "number" and r10) or (type(r9) == "number" and r9) or nil
        if sid then
            for _, wid in ipairs(WUDI_DEBUFF_IDS) do
                if sid == wid then return true end
            end
        end
        i = i + 1
    end
    return false
end

-- 只允许火法宏实际支持的种族技能。奥术洪流保留给玩家手动使用。
local racialNames = { Orc="血性狂怒", Troll="狂暴", Human="狮心", Dwarf="石像形态" }
local racialID, racialName
local function RacialSpell()
    -- 只推荐已经组入当前角色动作表的技能。未就绪的法术书不能产生空宏。
    if racialID and (IsSpellKnown(racialID) or LiuyueChrono.RotationSkills.LearnedRacial(racialName) == racialID) then
        return racialID, racialName
    end
end

local function RacialMode()
    if LiuyueChrono:GetConfig("auxRacial") == false then return end
    local cfg = LiuyueChronoCommunityDB and LiuyueChronoCommunityDB.racial
    local mode, timing = cfg and cfg.mode, LiuyueChrono:GetConfig("auxRacialMode")
    if mode == "off" or timing == "manual" then return end
    if mode == "cd" or timing == "cd" then return "cd" end
    return mode or "smart"
end

-- 单次推荐未得到施放确认时先归还输出键，避免无法使用的技能持续挡住火球。
local offers = {}
local function offer(id, now, queue)
    local t = offers[id]
    if not t or now-t >= 4 then
        offers[id] = now + (queue or 0)
        return true
    end
    return now-t < 0.55
end

-- ID 名称自检（惰性跑一次）：反解出来的 ID 若与本服实际法术名不符，
-- 打 FIREMAGE 诊断日志。重点覆盖参考未注明出处的「高热」和全部反解 ID。
local idCheckDone = false
local function VerifySpellIDs()
    if idCheckDone then return end
    idCheckDone = true
    if not LiuyueChrono.DebugLog then return end
    local checks = {
        { S.Fireball, "火球术" }, { S.Pyroblast, "炎爆术" },
        { S.FireBlast, "火焰冲击" }, { S.Scorch, "灼烧" },
        { S.LivingBomb, "活动炸弹" }, { S.LivingBombBurst, "活动炸弹" },
        { S.Combustion, "燃烧" }, { S.Spellsteal, "法术吸取" },
        { S.IceBlock, "寒冰屏障" }, { S.DalaranIntellect, "达拉然智慧" },
        { B.HotStreak, "法术连击" }, { B.Combustion, "燃烧" },
        { B.FeveredStrength, "高热" },
        { DBF.ImprovedScorch, "强化灼烧" }, { DBF.ShadowMastery, "暗影掌握" },
        { B.Exhaustion, "筋疲力尽" }, { B.Satisfaction, "心满意足" },
    }
    for _, c in ipairs(checks) do
        local name = GetSpellInfo(c[1])
        if not name then
            LiuyueChrono:DebugLog("FIREMAGE", "ID自检：%d 查无此法术（期望「%s」）", c[1], c[2])
        elseif name ~= c[2] and not (c[1] == S.LivingBombBurst) then
            -- 炸弹爆炸的伤害事件名可能带后缀，只在完全不符时告警
            LiuyueChrono:DebugLog("FIREMAGE", "ID自检：%d 名称不符，实测「%s」期望「%s」", c[1], name, c[2])
        end
    end
end

-- ============================================================
-- 模块状态 + CLEU 追踪
-- ============================================================
local combatStartTime = nil

-- Hot Streak 暴击计数（参考 XiaokuohaoCount）：0=未武装，1=已暴一次待连击
local hotStreakArmed = 0
-- 只跟踪同一目标上相邻的火球和炎爆。未命中或切目标时不沿用上一组弹道。
local fireballAt, fireballTarget, pyroAt, combustionReadyAt, combustionAt, racialReadyAt
local function resetBurst()
    hotStreakArmed, combatStartTime = 0, nil
    fireballAt, fireballTarget, pyroAt = nil, nil, nil
    combustionReadyAt, combustionAt, racialReadyAt = nil, nil, nil
    for key in pairs(offers) do offers[key] = nil end
end

-- 计入连续暴击的火焰法术集合。炎爆术**不在内**（参考原口径）：
-- 炎爆的暴击由 Hot Streak 自身保证，不参与计数推演。
local CRIT_COUNT_SPELLS = {
    [S.Fireball]        = true,
    [S.FireBlast]       = true,
    [S.Scorch]          = true,
    [S.LivingBombBurst] = true,
    [S.Frostfire]       = true,
}

-- 玩家GUID登录内不变，缓存后CLEU直接比对，免每条日志重复调UnitGUID("player")
local playerGUID
local Manager = CreateFrame("Frame")
Manager:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")
Manager:RegisterEvent("PLAYER_REGEN_ENABLED")
Manager:SetScript("OnEvent", function(_, evt)
    if evt == "PLAYER_REGEN_ENABLED" then resetBurst(); return end
    if not LiuyueChrono:IsSpecListening("fire_mage") then return end
    if evt ~= "COMBAT_LOG_EVENT_UNFILTERED" then return end
    if not CombatLogGetCurrentEventInfo then return end

    -- 只读取一次战斗日志，不为其他玩家或无关事件构造表。
    local ok, _, subEvent, _, srcGUID, _, _, _, dstGUID, _, _, _, spellID,
        _, _, _, _, _, _, _, _, isCrit = pcall(CombatLogGetCurrentEventInfo)
    if not ok then return end
    playerGUID = playerGUID or UnitGUID("player")
    if not playerGUID or srcGUID ~= playerGUID then return end
    if subEvent == "SPELL_DAMAGE" then
        if spellID and CRIT_COUNT_SPELLS[spellID] then
            if isCrit == true or isCrit == 1 then
                -- 暴击：0→1（武装）；1→0（连击链已消耗，服务端此刻触发 Hot Streak）
                hotStreakArmed = (hotStreakArmed == 1) and 0 or 1
            elseif hotStreakArmed == 1 then
                -- 非暴击打断连击链
                hotStreakArmed = 0
            end
        end
    end
    if subEvent == "SPELL_DAMAGE" or subEvent == "SPELL_MISSED" then
        if dstGUID == fireballTarget then
            if spellID == S.Fireball then fireballAt = nil end
            if spellID == S.Pyroblast then pyroAt = nil end
        end
    elseif subEvent == "SPELL_CAST_SUCCESS" then
        if spellID == S.Fireball then
            fireballAt, fireballTarget, pyroAt = GetTime(), dstGUID or UnitGUID("target"), nil
        elseif spellID == S.Pyroblast and fireballAt and (dstGUID or UnitGUID("target")) == fireballTarget
            and GetTime()-fireballAt < 2 then
            pyroAt = GetTime()
        elseif spellID == S.Combustion then
            combustionAt, combustionReadyAt = GetTime(), nil
        end
    elseif subEvent == "SPELL_AURA_APPLIED" and spellID == B.HotStreak then
        hotStreakArmed = 0
    end
end)

-- ============================================================
-- 输出循环（参考 APLCallback_FireMageRotation 的 15 层优先级）
-- ============================================================
local function GetNextSpell()
    VerifySpellIDs()

    -- ===== 基础量 =====
    local GCD = CS:GetSpellCD(S.GCD)
    local CastWindow = Util.CastWindow()
    local inCombat = UnitAffectingCombat("player")          -- 参考 n
    local isBoss = APL:IsBossFight()                        -- 参考 d = isBoss()
    -- 参考 x = isTargetBossOrInNpcList()：当前目标是Boss或在白名单NPC里
    local isBossUnit = APL:IsTargetBossUnit()
    local targetHP = APL:GetHPPercent("target")             -- 参考 f
    local manaPercent = Util.ManaPercent()
    local ttd = (Util.TargetDeadTime and Util.TargetDeadTime()) or 999   -- 参考 t
    local castingRemain = Util.CastingRemain()              -- 参考 r（>0 = 正在读条）
    local castingName = GetCastingSpellName()               -- 参考 b = isCastingSpell()
    local manaGemCount = GetItemCount(S.ManaSapphire, false, false) or 0  -- 参考 O
    local hasFocus = UnitExists("focus") and not UnitIsUnit("focus", "target")
        and not UnitIsDead("focus") and UnitCanAttack("player", "focus")
    -- 参考 S = isTrinketProc()：饰品触发中。我们用剩余时间，>0 或 -1 都算触发
    local trinketProc = GetTrinketProcRemain()
    local trinketProcing = (trinketProc > 0 or trinketProc == -1)
    local hasWudi = not LiuyueChrono.MageMechanics and HasWudiDebuff()                         -- 参考 X
    -- 场景门控（基尔加丹起始小怪期等）：API 缺失时按放行处理
    local sceneOK = (not Util.SceneBurstOK) or Util.SceneBurstOK()

    -- 读条技能名比对（替代参考的 spellId 比对，见 GetCastingSpellName 注释）
    local castingScorch = castingName ~= nil and castingName == Util.SpellName(S.Scorch)
    local castingPyroblast = castingName ~= nil and castingName == Util.SpellName(S.Pyroblast)
    local castingFireball = castingName ~= nil and castingName == Util.SpellName(S.Fireball)

    -- ===== 技能 CD =====
    local fireballCD   = Util.CD(S.Fireball, GCD)           -- 参考 p
    local pyroblastCD  = Util.CD(S.Pyroblast, GCD)          -- 参考 c
    local livingBombCD = Util.CD(S.LivingBomb, GCD)         -- 参考 I
    local combustionCD = Util.CD(S.Combustion, GCD)         -- 参考 D
    local scorchCD     = Util.CD(S.Scorch, GCD)             -- 参考 Z
    local moltenArmorCD = Util.CD(S.MoltenArmor, GCD)       -- 参考 g
    local spellstealCD = Util.CD(S.Spellsteal, GCD)         -- 参考 M
    local mirrorCD     = Util.CD(S.MirrorImage, GCD)        -- 参考 V
    -- 【11-01·用户拍板】加智力改玩家手动，原 arcaneIntCD 查询删除（不再自动推荐）
    local iceBlockCD   = Util.CD(S.IceBlock, GCD)           -- 参考 R
    -- 萨隆邪铁炸弹背包CD（参考 W）。API 不可用返 nil → 按未就绪处理，不推荐
    local saroniteCD = CS:GetBagItemCD(S.SaroniteBomb) or 999

    -- ===== 战斗计时（脱战重置）=====
    if inCombat and not combatStartTime then
        combatStartTime = GetTime()
    elseif not inCombat then
        if combatStartTime then resetBurst() end
    end
    local combatTime = combatStartTime and (GetTime() - combatStartTime) or 0

    -- ===== Buff / Debuff =====
    local hotStreakBuff   = GetMyBuff(B.HotStreak)          -- 参考 h（法术连击在身）
    local combustionBuff  = GetMyBuff(B.Combustion)         -- 参考 u（燃烧 buff，非 IsPlayerMoving）
    local moltenArmorBuff = GetMyBuff(B.MoltenArmor)        -- 参考 m
    local iceBlockBuff    = GetMyBuff(B.IceBlock)           -- 参考 q
    -- 【11-01·用户拍板】补智慧改玩家手动，原四智慧 buff 查询一并删除省每帧扫描
    local exhaustionDebuff = GetMyDebuff(B.Exhaustion)      -- 参考 v（筋疲力尽）
    local satisfactionDebuff = GetMyDebuff(B.Satisfaction)  -- 参考 A（心满意足）
    local improvedScorch  = GetTargetDebuff(DBF.ImprovedScorch)  -- 参考 B（不限来源）
    -- SS 强化暗影箭 debuff（时光服名「法术易爆」，标准名「暗影掌握」17800）：
    -- ID 通道 + 名称兜底，任一命中即视为在场（防时光服改名/改ID漏检，09-18 用户反馈）
    local shadowMastery   = GetTargetDebuff(DBF.ShadowMastery)   -- 参考 E（术士强化暗影箭）
    local ssShadowDebuff  = (shadowMastery > 0) or TargetHasSSShadowDebuff()
    local focusFever      = GetFocusBuff(B.FeveredStrength)     -- 参考 w（focus 高热）
    -- 活动炸弹必须限「我自己上的」（参考 getMySourceDebuff / getFocusDebuffByPlayer
    -- 都带 |PLAYER 过滤）：别人挂的炸弹不算，否则我们会漏补自己的双线。
    -- GetDebuffMine 首返回值即剩余秒数（0=不在身），套 NormRemain 只是防御性归一
    local bombOnTarget = CS:GetDebuffMine("target", S.LivingBomb) or 0   -- 参考 l
    local bombOnFocus  = hasFocus and (CS:GetDebuffMine("focus", S.LivingBomb) or 0) or 0  -- 参考 s
    bombOnTarget = NormRemain(bombOnTarget)
    bombOnFocus = NormRemain(bombOnFocus)
    local focusBombInRange = IsFocusInRangeById(S.LivingBomb)     -- 参考 P
    local focusStealInRange = IsFocusInRangeById(S.Spellsteal)    -- 参考 U

    -- ===== 配置开关 =====
    local cfgIceBlock   = LiuyueChrono:GetSpecConfig("autoIceBlock")
    local cfgBurst      = LiuyueChrono:GetSpecConfig("autoBurst") and LiuyueChrono:GetSpecConfig("enableAutoBurst") ~= false
    local cfgTrollBurst = LiuyueChrono:GetSpecConfig("autoTrollBurst")
    local cfgPotionBurst = LiuyueChrono:GetSpecConfig("autoPotionWithBurst")
    local cfgSaronite   = LiuyueChrono:GetSpecConfig("autoSaroniteBomb")
    local cfgSteal      = LiuyueChrono:GetSpecConfig("autoSpellsteal")
    local cfgMirror     = LiuyueChrono:GetSpecConfig("autoMirror")
    local skills = LiuyueChrono.RotationSkills
    local cfgCombustion = LiuyueChrono:GetSpecConfig("autoCombustion")
        and (not skills or skills.Allowed("fire_mage", S.Combustion))
        and (IsSpellKnown(S.Combustion) or (skills and skills.Learned("燃烧", S.Combustion) ~= nil))
    local cfgScorch     = LiuyueChrono:GetSpecConfig("autoScorch")
    local cfgPreCast    = LiuyueChrono:GetSpecConfig("preCastMode") or 1
    local cfgFocusBomb  = LiuyueChrono:GetSpecConfig("autoFocusBomb")
    local cfgTrinketGate = LiuyueChrono:GetSpecConfig("autoTrinketGate")
    local manaGemThreshold = LiuyueChrono:GetSpecConfig("manaGemThreshold") or 0

    -- 火球推荐封装：战斗中低蓝且包里有青玉时改推「火球+法力青玉」宏。
    -- 物品使用不占 GCD，搭读条顺手吃；青玉在 CD/蓝量将满时宏内 /use 行自动失效
    local function FireballWithGem()
        if inCombat and manaGemThreshold > 0 and manaPercent < manaGemThreshold
            and manaGemCount > 0 then
            return S.FireballGemMacro
        end
        return S.Fireball
    end

    local now = GetTime()
    local mageHold = LiuyueChrono.MageMechanics and LiuyueChrono.MageMechanics.hold
    local canBurst = not mageHold and inCombat and cfgBurst and isBossUnit and targetHP > 0 and sceneOK
        and not UnitChannelInfo("player") and UnitCanAttack("player","target") and not UnitIsDead("target")
    local burning = combustionBuff > 0 or (combustionAt ~= nil and now-combustionAt < 4)
    local onEdge = castingRemain <= CastWindow

    -- ============================================================
    -- ① 【11-01·用户拍板】造宝石改玩家手动，原脱战造青玉推荐已删除
    --    （战斗中吃现有青玉的火球宏不受影响）
    -- ============================================================

    -- ============================================================
    -- ② 战斗中：中了无敌类 debuff 且冰箱 CD 好 → 开冰箱顶掉
    --    偏离说明：旧口径此层还含「冰箱 buff 已在身」分支，配合宏内 /cancelaura
    --    实现单按钮两用；沿用会让推荐器在冰箱那 10 秒里一直卡在「取消冰箱」，
    --    把后面全部输出推荐顶掉。这里只保留「该开冰箱」的方向。
    -- ============================================================
    if inCombat and cfgIceBlock and hasWudi and iceBlockBuff == 0
        and iceBlockCD <= CastWindow and IsSpellKnown(S.IceBlock) then
        return S.IceBlockMacro
    end

    -- ============================================================
    -- ③ 【11-01·用户拍板】补智慧改玩家手动，原脱战补奥术智慧推荐已删除
    -- ============================================================

    -- ============================================================
    -- ④ 熔岩护甲（参考 L46-56）
    --    战斗中掉了才补；脱战按「快掉了就补」。
    --    偏离说明：参考战斗分支带 hanbingzhiRank~=1（寒冰指天赋等级，冰法残留
    --    全局变量，火法恒 nil → 恒真），是死条件，已删。
    -- ============================================================
    if moltenArmorCD <= CastWindow and IsSpellKnown(S.MoltenArmor) and not (LiuyueChrono.Preparation and LiuyueChrono.Preparation:OtherArmor(false)) then
        if inCombat then
            if moltenArmorBuff == 0 then
                return S.MoltenArmor
            end
        elseif moltenArmorBuff < 300 then
            return S.MoltenArmor
        end
    end

    -- ============================================================
    -- ⑤ 燃烧。就绪时间按每一轮单独计算，未命中、切目标、脱战后不复用双飞行。
    local ready = canBurst and cfgCombustion and not burning and combustionCD <= CastWindow
    if not ready then
        combustionReadyAt, offers[S.Combustion] = nil, nil
    else
        combustionReadyAt = combustionReadyAt or now
        local waited = now-combustionReadyAt
        local pair = fireballAt and pyroAt and now-fireballAt < 2 and fireballTarget == UnitGUID("target")
        -- 只有实际存在且即将爆炸的本人炸弹才影响本轮燃烧。
        local bombSoon = (bombOnTarget > 0 and bombOnTarget < 5) or (bombOnFocus > 0 and bombOnFocus < 5)
        local ideal = pair and hotStreakArmed == 1
        local relaxed = waited >= 8 and (pair or hotStreakBuff > 0)
        local finish = (ttd > 0 and ttd <= 6) or targetHP <= 5
        if onEdge and (finish or waited >= 20 or (not bombSoon and (ideal or relaxed or waited >= 12)))
            and (not IsUsableSpell or IsUsableSpell(S.Combustion))
            and offer(S.Combustion, now, castingRemain) then
            return S.Combustion
        end
    end

    -- 主动装备与种族分开推荐。读条尾可以预告，实际使用仍由玩家按键触发。
    local aux = LiuyueChrono.AuxManager
    if canBurst then
        local aligned = burning or trinketProcing or (not cfgTrinketGate and not ready)
        if aux then
            local item = aux:CheckEquipment("fire_mage", aligned)
            if item then return item end
            local glove = aux:CheckGloves(true, aligned)
            if glove and offer(glove, now, castingRemain) then return glove end
        end
        local mode = RacialMode()
        local id, name = RacialSpell()
        if not mode or not id or (name == "狂暴" and not cfgTrollBurst)
            or (CS:GetSpellCD(id) or 999) > CastWindow then
            racialReadyAt, offers[S.RacialMacro] = nil, nil
        else
            racialReadyAt = racialReadyAt or now
            local use = mode == "cd" or burning or (ttd > 0 and ttd < 15) or targetHP <= 5
                or (mode ~= "burst" and (aligned or now-racialReadyAt >= 12))
            if use and onEdge and (not IsUsableSpell or IsUsableSpell(id)) and offer(S.RacialMacro, now, castingRemain) then
                if cfgPotionBurst and PM and PM.CheckCombatPotion then
                    local seat=PM:CheckCombatPotion({
                        potionType=LiuyueChrono:GetConfig("combatPotion"),inBossFight=isBossUnit,
                        combatTime=combatTime,fireRacial=true,HpPct=targetHP,
                    })
                    if seat and racialPotionSeat[seat] then return racialPotionSeat[seat] end
                end
                return S.RacialMacro
            end
        end
    else
        racialReadyAt = nil
    end

    -- ⑥ 公共炸弹检查移到燃烧之后，保留火法原有的鼠标落点。
    if cfgSaronite and canBurst and onEdge and LiuyueChrono:IsBombsEnabled() then
        local bomb = aux and aux:CheckBombs()
        if bomb then return bomb end
        if saroniteCD <= CastWindow and GetItemCount(S.SaroniteBomb) > 0
            and offer(S.SaroniteBombMacro, now, castingRemain) then return S.SaroniteBombMacro end
    end

    -- ============================================================
    -- ⑦ focus 高热 → 法术吸取偷过来（参考 L83-86）
    --    inCombat：宏体是 /cast [@focus] 法术吸取，对 focus 直接施法——
    --    脱战时推它会**把 Boss 引起来**。参考无此门控，属安全加固。
    -- ============================================================
    if cfgSteal and inCombat and hasFocus and focusFever ~= 0
        and spellstealCD <= CastWindow and focusStealInRange and onEdge
        and not UnitChannelInfo("player") and UnitAffectingCombat("focus")
        and UnitCanAttack("player","focus") and not UnitIsDeadOrGhost("focus")
        and LiuyueChrono.RotationSkills.Learned("法术吸取",S.Spellsteal)
        and (not IsUsableSpell or IsUsableSpell(S.Spellsteal))
        and offer(S.FocusStealMacro,now,castingRemain) then
        return S.FocusStealMacro
    end

    -- ============================================================
    -- ⑧ 镜像（参考 L87-90）
    --    镜像只吃召唤瞬间的法强快照，必须有增益窗口才召。
    --    偏离说明：参考门控是「筋疲力尽/心满意足在身」（嗜血后疲劳 debuff，
    --    持续10分钟），团里没人开嗜血 → 镜像整场一次不开。改为四通路：
    --    嗜血疲劳（保留原意）/ 燃烧 buff 在身 / 饰品触发中 / 战斗超35秒兜底。
    --    inCombat：镜像只吃召唤瞬间的法强快照，脱战召了等进战斗早已过期，
    --    白白浪费 2 分钟 CD（参考无此门控，属加固）。
    -- ============================================================
    if cfgMirror and canBurst and isBoss and mirrorCD <= CastWindow and IsSpellKnown(S.MirrorImage)
        and (not cfgTrinketGate or trinketProcing or burning or combatTime > 35 or ttd < 30)
        and (exhaustionDebuff ~= 0 or satisfactionDebuff ~= 0
             or burning or trinketProcing or combatTime > 35) then
        return S.MirrorImage
    end

    -- ============================================================
    -- 脱战战前偷药（PM 统一调度）——必须排在预读**之前**：
    -- 预读条件满足时会持续返回炎爆/火球，把偷药放其后会导致战前药水整场推不出来。
    -- 冰法侧同一顺序（法力宝石→奥智→熔岩护甲→唤醒→偷药→预读→寒冰箭）。
    -- ============================================================
    if not inCombat and PM then
        local prePot = PM:CheckPreCombatPotion({
            potionType = LiuyueChrono:GetConfig("preCombatPotion"),
            inCombat = false,
            EstTotalT = LiuyueChrono:GetConfig("manualBossTime") or 999,
        })
        if prePot then return prePot end
    end

    -- ============================================================
    -- ⑩ 脱战预读（参考 L102-110）
    --    preCastMode：0=不预读（落回默认火球）/ 1=预读炎爆 / 2=预读火球
    --    正在读同一个技能时返回 nil（释放链路支持空推荐，不重复刷屏）
    -- ============================================================
    if not inCombat then
        if cfgPreCast == 1 and pyroblastCD <= CastWindow
            and IsSpellKnown(S.Pyroblast) and not castingPyroblast then
            return S.Pyroblast
        elseif cfgPreCast == 2 and fireballCD <= CastWindow and not castingFireball then
            return S.Fireball
        end
        if castingRemain > 0 then return nil end
        return S.Fireball
    end

    -- ============================================================
    -- 战斗中：药水（PM 状态机，窗口锚定燃烧；参数名沿用 PM 通用接口，
    -- ShadowDance* 语义映射为燃烧）
    -- ============================================================
    if not mageHold and PM then
        local combatPotion = PM:CheckCombatPotion({
            potionType = LiuyueChrono:GetConfig("combatPotion"),
            inBossFight = isBoss,
            combatTime = combatTime,
            ShadowDanceCD = combustionCD,
            ShadowDanceDur = combustionBuff,
            ShadowDanceAllowed = cfgCombustion,
            TrinketCD = trinketProcing and 0 or 999,
            TrinketDur = trinketProc,
            HpPct = targetHP,
            CastWindow = CastWindow,
            EstTotalT = LiuyueChrono:GetConfig("manualBossTime") or 999,
            EstExecuteTime = 999,  -- 法师无斩杀期，层级0/3斩杀窗口不适用
        })
        if combatPotion then return combatPotion end
    end

    -- ============================================================
    -- ⑪ 灼烧（参考 L111-114）——智能豁免是这一层的全部价值
    --    强化灼烧(22959) 与 SS 强化暗影箭 debuff（时光服名「法术易爆」，标准 17800
    --    暗影掌握）同为「目标受法术伤害/暴击+5%」，同类不叠加：团里有 SS 维持该
    --    debuff 时，灼烧的 debuff 就是白给的，不用再花 GCD 补（ID+名称双通道检测）。
    --    另加：目标血<90%（开局让位给燃烧窗口）、燃烧 buff 不在身（燃烧那 3 层
    --    增伤必须喂给火球/炎爆，喂灼烧是浪费）、当前不在读灼烧（防重复推）。
    --    快捷开关 autoScorch：关闭后整层跳过、不再推荐灼烧（纯手动补debuff场景）。
    -- ============================================================
    if cfgScorch and scorchCD <= CastWindow and improvedScorch == 0 and not ssShadowDebuff
        and targetHP < 90 and combustionBuff == 0 and not castingScorch
        and IsSpellKnown(S.Scorch) then
        return S.Scorch
    end

    -- ============================================================
    -- ⑫ 活动炸弹（主目标，参考 L115-118）
    --    r>0（正在读条）：读火球时把炸弹预排进施法队列，零死区衔接。
    --    (无Hot Streak 或 hotStreakArmed==0)：Hot Streak 在身且已武装时
    --    要留着打炎爆连击，不拿炸弹去顶掉这个窗口。
    --    ttd>12：炸弹12秒跳完4次才炸，剩余不足12秒上炸弹亏跳数。
    -- ============================================================
    if livingBombCD <= CastWindow and bombOnTarget <= 0
        and (hotStreakBuff == 0 or hotStreakArmed == 0)
        and ttd > 12 and castingRemain > 0 and combustionBuff == 0
        and IsSpellKnown(S.LivingBomb) then
        return S.LivingBomb
    end

    -- ============================================================
    -- ⑬ 活动炸弹（focus 双线，参考 L119-122）
    --    主目标炸弹已上且剩余≤10秒（说明已经稳定跳了两秒以上）时，
    --    给 focus 也挂一颗，实现双目标炸弹覆盖。
    -- ============================================================
    if cfgFocusBomb and hasFocus and focusBombInRange
        and livingBombCD <= CastWindow
        and bombOnTarget > 0 and bombOnTarget <= 10 and bombOnFocus <= 0
        and (hotStreakBuff == 0 or hotStreakArmed == 0)
        and ttd > 12 and combustionBuff == 0 and castingRemain > 0
        and IsSpellKnown(S.LivingBomb) then
        return S.FocusBombMacro
    end

    -- ============================================================
    -- ⑭ 炎爆术（Hot Streak 消耗，参考 L123-134）
    --    r>0（读条中）才推：Hot Streak 的炎爆是瞬发，读条时预排进队列最省时间。
    --    参考此处写了三个 if/elseif 分支，但三条全部 return 炎爆术，
    --    实际等价于单一条件，已合并（分支里的 bombOnTarget/hotStreakBuff/
    --    bombOnFocus/hasFocus 判据不影响结果）。
    -- ============================================================
    if hotStreakBuff > 0 and castingRemain > 0 and pyroblastCD <= CastWindow
        and IsSpellKnown(S.Pyroblast) then
        return S.Pyroblast
    end

    -- ============================================================
    -- ⑭.5 手动AOE（09-29）：开手动AOE按键且站桩时，烈焰风暴顶替火球填充
    --      （地面AOE读条3秒，包位由用户自己判；Hot Streak炎爆/炸弹/燃烧窗口
    --      优先级全部照旧，只接管最末的火球填充席位；移动中不推，落回火球，
    --      与冰法暴风雪同口径）
    -- ============================================================
    if LiuyueChrono:IsManualAOE() and GetUnitSpeed("player") <= 0
        and IsSpellKnown(S.Flamestrike) then
        return S.Flamestrike
    end

    -- ============================================================
    -- ⑮ 火球术（参考 L135-138 + L139 默认值）
    -- ============================================================
    if fireballCD <= CastWindow then
        return FireballWithGem()
    end
    return FireballWithGem()
end

-- ============================================================
-- 折磨火专精动作席位表（按专精独立组表，索引从公共席位之后开始）
-- 席位索引 = 公共席位条数 + 本表内序号（RotationButton 的 BuildActionListForSpec
-- 拼表，输出通道按位置编码逐席下发）。本表越长，脱战复位的建帧/重装成本越高，
-- 故只登记本循环真会推荐到的条目，不为「将来可能用」留死席位。
-- 手套宏 -112 由 RotationButton 的公共席位提供，本表不重复登记
-- ============================================================
local FIRE_MAGE_ACTIONS = {
{42833, "macro", "/startattack\n/cast 火球术"},
{42891, "macro", "/startattack\n/cast 炎爆术"},
{42873, "macro", "/startattack\n/cast 火焰冲击"},
{42859, "macro", "/startattack\n/cast 灼烧"},
{55360, "macro", "/startattack\n/cast 活动炸弹"},
{42926, "macro", "/startattack\n/cast 烈焰风暴"},
{11129, "macro", "/startattack\n/cast 燃烧"},
{43046, "macro", "/startattack\n/cast 熔岩护甲"},
{55342, "macro", "/startattack\n/cast 镜像"},
{42995, "macro", "/startattack\n/cast 奥术智慧"},
{42985, "macro", "/startattack\n/cast 制造法力宝石"},
{-55360, "macro", "#showtooltip 活动炸弹\n/startattack\n/cast [@focus] 活动炸弹"},
{-30449, "macro", "#showtooltip 法术吸取\n/startattack\n/cast [@focus] 法术吸取"},
{-45438, "macro", "#showtooltip 寒冰屏障\n/startattack\n/stopcasting\n/cast 寒冰屏障"},
{-41119, "macro", "#showtooltip 萨隆邪铁炸弹\n/startattack\n/use [@cursor] 萨隆邪铁炸弹"},
{-33312, "macro", "#showtooltip 火球术\n/startattack\n/cast 火球术\n/use 法力青玉"},
    -- 组表时写入当前角色已学技能，饰品与手套只走各自的独立动作。
    {S.RacialMacro, "macro", "#showtooltip"},
    {S.RacialPotMacro, "macro", "#showtooltip"},
    {-30311, "macro", "#showtooltip"},
    {-30312, "macro", "#showtooltip"},
    {-30313, "macro", "#showtooltip"},
    -- 药水席位（PM 统一调度，四个 ID 必须与 PotionManager 的 POTION_SEATS 一致）
    {-205,   "macro", "/use 速度药水"},
    {-219,   "macro", "/use 狂野魔法药水"},
{-221, "macro", "/startattack\n/use 不灭药水"},
{-222, "macro", "/startattack\n/use 狂野魔精药水"},
-- 【11-14 用户方案】药水 + 火球术合并席位：喝不下去也照样读火球，不空转
{-33406, "macro", "#showtooltip 火球术\n/startattack\n/use 速度药水\n/cast 火球术\n/cqs"},
{-33407, "macro", "#showtooltip 火球术\n/startattack\n/use 狂野魔法药水\n/cast 火球术\n/cqs"},
{-33408, "macro", "#showtooltip 火球术\n/startattack\n/use 不灭药水\n/cast 火球术\n/cqs"},
{-33409, "macro", "#showtooltip 火球术\n/startattack\n/use 狂野魔精药水\n/cast 火球术\n/cqs"},
}

-- ============================================================
local function NormalizeAction(action)
    local seat = action[1]
    if seat ~= S.RacialMacro and not racialPotionText[seat] then return action end
    local race = UnitRace and select(2, UnitRace("player"))
    local name, skills = racialNames[race], LiuyueChrono.RotationSkills
    local id = name and skills and skills.LearnedRacial(name)
    racialID, racialName = nil, nil
    if not id or GetSpellInfo(id) ~= name then return action end
    racialID, racialName = id, name
    local potion = racialPotionText[seat] and ("/use "..racialPotionText[seat].."\n") or ""
    return {seat, "macro", potion.."/cast "..name.."(种族特长)", displaySpell=id}
end

-- ============================================================
-- 注册
-- ============================================================
LiuyueChrono:RegisterRotation("fire_mage", {
    meta = {
        -- tab=2 = 火焰系页签（WLK 法师：奥术1/火焰2/冰霜3）。
        -- 09-14 同日已把 frost_mage 的 tab 从 2 修正为 3（原本填错，导致冰法的
        -- 天赋名扫描兜底一直失效），正是为了给火法腾出 tab=2：
        -- Registry.Rebuild 的 classSpecMap[class][tab] = specKey 是单值覆盖，
        -- 两个法师专精共用 tab=2 会让后注册者顶掉先注册者的自动识别。
        class = "MAGE", tab = 2, order = 2, label = "折磨火",
        sqw = 400, sqwLabel = "法系400",
        keyTalents = {
            -- 活动炸弹（火系51点终极天赋）：冰/奥法绝不点，最强识别特征
            { tab = 2, spellID = 55360, name = "活动炸弹" },
            -- 燃烧（火系21点主动）：折磨火的核心爆发
            { tab = 2, spellID = 11129, name = "燃烧" },
            -- 炎爆术（火系11点）：Hot Streak 的消耗技能
            { tab = 2, spellID = 42891, name = "炎爆术" },
        },
    },
    ActionEntries = FIRE_MAGE_ACTIONS,
    NormalizeAction = NormalizeAction,
    RacialSpell = RacialSpell,
    name = "小六月（法师-折磨火）",

    GetDefaultConfig = function()
        return {
            autoCombustion = true,
            autoBurst = true,
            autoTrollBurst = true,
            autoPotionWithBurst = false,
            autoSaroniteBomb = true,
            autoSpellsteal = true,
            autoScorch = true,
            autoMirror = true,
            autoIceBlock = true,
            autoTrinketGate = true,
            useGloves = true,
            autoFocusBomb = true,
            preCastMode = 1,
            manaGemThreshold = 0,
        }
    end,

    GetOptions = function()
        return {
            fireMageHeader = {
                type = "header",
                name = "【折磨火专精设置】",
                order = 1,
            },
            autoCombustion = {
                type = "toggle",
                name = "自动燃烧",
                desc = "优先火球和炎爆双飞行且前一发暴击。等待 8 秒后放宽，12 秒起避开即将爆炸的活动炸弹施放，20 秒或收尾时不再等待。",
                order = 2,
                get = function()
                    local cfg = LiuyueChrono:GetSpecConfigRaw()
                    return LiuyueChrono:GetSpecConfig("autoCombustion") and (not cfg or cfg["skillEnabled:燃烧"] ~= false)
                end,
                set = function(_, v)
                    LiuyueChrono:SetSpecConfig("autoCombustion", v)
                    LiuyueChrono:SetSpecConfig("skillEnabled:燃烧", nil)
                end,
            },
            autoBurst = {
                type = "toggle",
                name = "自动爆发",
                desc = "控制燃烧、镜像、主动装备、手套和已学种族爆发。装备和种族仍分别遵循通用设置。奥术洪流由玩家手动使用。",
                order = 3,
                get = function() return LiuyueChrono:GetSpecConfig("autoBurst") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoBurst", v) end,
            },
            autoTrollBurst = {
                type = "toggle",
                name = "巨魔狂暴",
                desc = "仅巨魔且已学狂暴时生效。关闭后仍可按设置使用燃烧和主动装备。",
                order = 4,
                get = function() return LiuyueChrono:GetSpecConfig("autoTrollBurst") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoTrollBurst", v) end,
            },
            autoPotionWithBurst = {
                type = "toggle",
                name = "种族爆发附带药水",
                desc = "仅在种族技能宏中附带药水，遵循战斗药水开关。默认关闭，优先使用通用药水设置。",
                order = 5,
                get = function() return LiuyueChrono:GetSpecConfig("autoPotionWithBurst") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoPotionWithBurst", v) end,
            },
            autoTrinketGate = {
                type = "toggle",
                name = "爆发等饰品触发",
                desc = "智能模式优先对齐燃烧或饰品触发，最多短等 12 秒。关闭后无燃烧可等时直接使用。卡 CD 与手动模式独立生效。",
                order = 6,
                get = function() return LiuyueChrono:GetSpecConfig("autoTrinketGate") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoTrinketGate", v) end,
            },
            autoMirror = {
                type = "toggle",
                name = "自动镜像",
                desc = "镜像只吃召唤瞬间的法强快照，需有增益窗口才召：嗜血疲劳在身/燃烧中/饰品触发中/战斗超35秒兜底，四条任一成立即推",
                order = 7,
                get = function() return LiuyueChrono:GetSpecConfig("autoMirror") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoMirror", v) end,
            },
            autoIceBlock = {
                type = "toggle",
                name = "自动寒冰屏障",
                desc = "中了无敌类debuff（压缩/麻痹/利爪之怒）且冰箱CD好时推开冰箱顶掉。要提前出冰箱请自己点buff图标取消",
                order = 8,
                get = function() return LiuyueChrono:GetSpecConfig("autoIceBlock") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoIceBlock", v) end,
            },
            autoFocusBomb = {
                type = "toggle",
                name = "焦点双线活动炸弹",
                desc = "主目标炸弹已上且剩余≤10秒时，给焦点目标也挂一颗（需焦点在活动炸弹射程内）。双目标战斗可显著提升总伤",
                order = 9,
                get = function() return LiuyueChrono:GetSpecConfig("autoFocusBomb") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoFocusBomb", v) end,
            },
            autoSpellsteal = {
                type = "toggle",
                name = "焦点法术吸取",
                desc = "焦点目标身上有「高热」增益时推法术吸取宏偷过来（需在射程内）。ID 由参考反解，若本服不符会打 FIREMAGE 诊断日志",
                order = 10,
                get = function() return LiuyueChrono:GetSpecConfig("autoSpellsteal") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoSpellsteal", v) end,
            },
            autoSaroniteBomb = {
                type = "toggle",
                name = "自动萨隆邪铁炸弹",
                desc = "Boss战背包CD好即推炸弹宏（[@cursor] 光标投掷，扔怪堆里）",
                order = 11,
                get = function() return LiuyueChrono:GetSpecConfig("autoSaroniteBomb") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoSaroniteBomb", v) end,
            },
            preCastMode = {
                type = "range",
                name = "脱战预读技能",
                desc = "0=不预读（推火球）；1=预读炎爆术（开怪第一发吃燃烧暴击加成）；2=预读火球术。正在读同一技能时不重复推",
                min = 0, max = 2, step = 1,
                order = 12,
                get = function() return LiuyueChrono:GetSpecConfig("preCastMode") or 1 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("preCastMode", v) end,
            },
            manaGemThreshold = {
                type = "range",
                name = "法力青玉蓝量阈值",
                desc = "战斗中蓝量低于该百分比时，火球推荐改为火球+法力青玉宏（青玉不占GCD搭读条顺手吃）。默认0=关闭",
                min = 0, max = 100, step = 5,
                order = 13,
                get = function() return LiuyueChrono:GetSpecConfig("manaGemThreshold") or 0 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("manaGemThreshold", v) end,
            },
            autoScorch = {
                type = "toggle",
                name = "自动灼烧（补强化灼烧debuff）",
                desc = "目标身上没有强化灼烧(22959)/术士「法术易爆」等同类+5%法术易伤debuff时，用灼烧补上维持。关闭后循环不再推荐灼烧，改纯手动维持debuff",
                order = 14,
                get = function() return LiuyueChrono:GetSpecConfig("autoScorch") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoScorch", v) end,
            },
            useGloves = {
                type = "toggle",
                name = "工程手套",
                desc = "由公共手套设置与冷却计划调度，不再随种族技能重复使用。",
                order = 15,
                get = function() return LiuyueChrono:GetSpecConfig("useGloves") ~= false end,
                set = function(_, v)
                    LiuyueChrono:SetSpecConfig("useGloves", v)
                    local buttons = LiuyueChrono.RotationButton
                    if buttons and buttons.RequestMacroReinject then buttons.RequestMacroReinject() end
                end,
            },
        }
    end,

    GetNextSpell = GetNextSpell,
})
