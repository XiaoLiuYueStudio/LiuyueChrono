-- ============================================================
-- 血DK坦克循环
-- 思路：双病坦（冰触上冰霜疫病+暗打上血之疫病），单体维持冰霜灵气；
-- 成组循环：冰触+暗打+血沸（冰暗血）定序组释放（组序器，CLEU推进每槽只放一次）；
-- 凋零预留：凋零CD进窗口后每色符文各留1枚（防锁步消耗凑不齐3符文），3符文齐拦截铺下；
-- 枯萎凋零无视天赋恒定进循环（08-27 用户实测双光环仍要2+1，天赋门控已摘除）；
-- 生存优先（吸血鬼之血/冰封之韧/符文分流/灵界打击按血量阈值），符文打击全程绑定。
-- ============================================================
local _, LiuyueChrono = ...
LiuyueChrono.Rotations = LiuyueChrono.Rotations or {}

local CS = LiuyueChrono.CombatState
local APL = LiuyueChrono.APL
local Util = LiuyueChrono.Util

-- ============================================================
-- 法术 ID 表
-- ============================================================
local ID = {
    FrostPresence  = 48263,   -- 冰霜灵气
    BloodPresence  = 48226,   -- 鲜血灵气
    RuneTap        = 48982,   -- 符文分流
    BloodBoil      = 49941,   -- 血沸
    DeathStrike    = 49924,   -- 灵界打击
    IcyTouch       = 49909,   -- 冰冷触摸
    PlagueStrike   = 49921,   -- 暗影打击
    Pestilence     = 50842,   -- 传染（消耗1血符文：刷新主目标双病并扩散到10码内敌人）
    DeathAndDecay  = 49938,   -- 枯萎凋零（AOE地面技：即时伤害+10秒跳伤，30秒CD，耗1血+1冰+1邪共3符文；[@player]自动铺）
    BloodPlague    = 55078,   -- 血之疫病 debuff（08-27 UnitDebuff 实测确认真实，caster=player）
    RuneStrike     = 56815,   -- 符文打击
    DeathCoil      = 49895,   -- 凋零缠绕
    BloodTap       = 45529,   -- 活力分流（真身ID，08-27 用户直接提供；官方55309在这服指向装备、
                              -- 45525实为奥术智慧；施法与CLEU匹配仍走名字通道兜底；
                              -- 效果：1血符→20秒万能死亡符文，起手2冰触后立刻开给第3发冰触充能）
    EmpowerRune    = 47568,   -- 符文武器增效
    WinterHorn     = 57723,   -- 寒冬号角
    MindFreeze     = 47528,   -- 心灵冰冻
    MindFreezeBoss1 = -755,   -- 维扎克斯离目标打断席位（[@boss1] 心灵冰冻，不换当前目标）
    VampBlood      = 55233,   -- 吸血鬼之血（保命牌1：+15%最大生命+治疗加成15秒；该服实测耗1血符文，无层数）
    Icebound       = 48792,   -- 冰封之韧（保命牌2：减伤20%，2分钟CD；该服真实名=冰封之韧，08-27 dknames 实测）
    DancingRuneWeapon = 49028, -- 符文刃舞（坐进输出宏：CD 就绪按键即自动开，08-27）
    FrostFever     = 55095,   -- 冰霜热疫（冰触上的冰病，08-27 UnitDebuff 实测确认真实）
    GCD            = 61304,
    StartAttack    = 6603,
    -- VampBloodBuff 层数通道已删除：08-27 用户实测吸血鬼之血无层数（UnitBuff count 恒 nil），
    -- 且 VampStack 定义后从未被引用（血沸门槛早改纯血量阈值），纯死代码
    -- 宏席位（负ID，GetNextSpell 返回宏席位ID）
    M_BloodBoil    = -7001,   -- 血沸+符文打击
    M_DeathStrike  = -7002,   -- 灵界打击+符文打击
    M_IcyTouch     = -7003,   -- 冰触+符文打击
    M_PlagueStrike = -7004,   -- 暗打+符文打击
    M_Empower      = -7005,   -- 符文武器增效爆发宏（开怪步骤6）
    M_Horn         = -7006,   -- 号角+种族/饰品爆发宏（开怪前预开）
    M_Trinket14    = -7007,   -- 14号主动饰品独立席（10-21 错开交：等13号buff结束再交，不与13号一起）
}

-- ============================================================
-- 开怪起手序列（“起手6冰触”，08-27 用户定案13步，CLEU 驱动推进）
-- 序列：冰触×2→活力分流→冰触→符文武器增效→枯萎凋零→血沸→冰触×3→血沸→暗打×2；
-- 排布原则（08-27 用户拍板）：分流/增效是"开锁技"，必须在冰触放不出来时交、
-- 让冰触能放——等冰触自己能放了再交等于白交。分流=前2冰触吃光冰符的瞬间（步3）；
-- 增效=第4发冰触(死符)后冰触彻底断档的瞬间(步5)，且回符后凋零白嫖3符文即刻铺下、
-- 血沸紧接（旧序"凋零→增效"：凋零先干等冰符回转，增效交时冰符已回＝反了）
-- ============================================================
local OPENER_SEQ = {
    ID.M_IcyTouch,
    ID.M_IcyTouch,
    ID.BloodTap,
    ID.M_IcyTouch,
    ID.M_Empower,
    ID.DeathAndDecay,
    ID.M_BloodBoil,
    ID.M_IcyTouch,
    ID.M_IcyTouch,
    ID.M_IcyTouch,
    ID.M_BloodBoil,
    ID.M_PlagueStrike,
    ID.M_PlagueStrike,
}

-- 宏席位 → 对应真实技能ID（CLEU 识别用）
local MACRO_SPELL = {
    [ID.M_BloodBoil]    = ID.BloodBoil,
    [ID.M_DeathStrike]  = ID.DeathStrike,
    [ID.M_IcyTouch]     = ID.IcyTouch,
    [ID.M_PlagueStrike] = ID.PlagueStrike,
    [ID.M_Empower]      = ID.EmpowerRune,
    [ID.DeathAndDecay]  = ID.DeathAndDecay,  -- 组序器第3槽凋零变体（CLEU 推进识别用）
}

-- CLEU 名字通道覆盖表：真身45529下 GetSpellInfo 已能取对名，保留名字兜底防新漂移；
-- 期望名=技能书真实名，也就是 CLEU 上报的 info[13]（08-27 分流卡步定案）
local SPELL_NAME_OVERRIDE = {
    [ID.BloodTap] = "活力分流",
}

-- 起手步符文消耗表（符文门控用，08-27）：符文不齐的步骤不再硬推（硬推=按钮静默失败
-- →卡满8秒看门狗罚站=用户看到的"起手不严格"）；宏席位映射到真实技能取费色，
-- 增效/分流不耗符文不列（分流步另有CD检查）
local OPENER_RUNE_COST = {
    [ID.M_IcyTouch]     = { "frost" },
    [ID.M_PlagueStrike] = { "unholy" },
    [ID.M_BloodBoil]    = { "blood" },
    [ID.M_DeathStrike]  = { "blood", "unholy" },
    [ID.DeathAndDecay]  = { "blood", "frost", "unholy" },
}

local openerIdx = 0        -- 0 = 起手未开始/已完成
local openerActive = false
local openerStepTime = 0   -- 当前步骤开始推荐的时间戳（看门狗用）
local openerStartTime = 0  -- 起手开始时间（总时长兜底用）
local openerDoneThisCombat = false  -- 本场战斗已武装过起手：防看门狗放弃后同战斗内反复重装→永远闩在第1步冰触（08-27）
local lastRec = {}         -- 推荐锁存：buff 检测失效时防同一无效推荐霸占按钮（08-27）
local lastITCast = 0       -- 冰触自计时补病：debuff 检测失效时的保底口径（08-27）
local lastPSCast = 0       -- 暗打自计时补血病：同口径（08-27 双病扩展）
local presenceCastThisCombat = false  -- 灵气硬门控自记录：CLEU 确认放出过→检测失效也不卡死（08-27）
local playerCastCount = 0   -- 追踪：本会话玩家成功施法次数（CLEU 计数，判定“按了到底放没放”）
local lastPlayerCast = "无" -- 追踪：最后一次成功施法（spellID/名字）
local trBBRaw, trPSRaw = "?", "?" -- 追踪：血沸/暗打 IsSpellInRange 原始返回（1在程/0超距/nil无射程语义）
-- 组序器状态（08-27 定序组释放）：单体按 冰触→暗打→血沸 固定三槽轮转，
-- CLEU 成功施法推进槽位，杜绝优先级引擎同技能连推吃光同类符文的资源错位。
-- 凋零组：第3槽由枯萎凋零替换血沸（深血 + CD就绪 + 血冰邪3符文齐）。
local groupSlot = 1        -- 当前组内槽位：1=冰触 2=暗打 3=血沸/凋零（0=无有效目标时复位）
local groupCount = 0       -- 追踪：已完成组数（dktrace 显示）
local groupRecSlot = 0     -- 本轮实际推荐的槽（回填填充时置0，供 CLEU 推进识别）
local groupRecId = 0       -- 本轮推荐的席位 ID（CLEU 期望匹配用）
local groupSlotAvailTime = 0  -- 当前槽首次“符文+射程+CD全就绪”的时刻（看门狗用）
local decayFailLatch = 0      -- 凋零推荐被看门狗跳过（疑似[@player]静默失败）的锁存时刻，
                              -- 30秒内第3槽强制走血沸，防反复推放不出的凋零卡组序；放出一次即解锁

-- 推荐锁存：同一动作 interval 秒内只推一次。号角/灵气类推荐若按下后
-- buff 检测仍读不到（该客户端 buff 时长解析失效），会每帧重推把按钮霸占，
-- 锁存后回落正常循环，宁可少一次维护不卡按钮（手动补即可）
local function RecGate(key, interval)
    local t = GetTime()
    if lastRec[key] and (t - lastRec[key]) < interval then return false end
    lastRec[key] = t
    return true
end

-- 玩家GUID登录内不变，缓存后CLEU直接比对，免每条日志重复调UnitGUID("player")
local playerGUID
local Manager = CreateFrame("Frame")
Manager:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")
Manager:RegisterEvent("PLAYER_REGEN_ENABLED")
Manager:SetScript("OnEvent", function(_, evt)
    if not LiuyueChrono:IsSpecListening("blood_dk") then return end   -- 关闭态/非血DK：静默短路
    if evt == "COMBAT_LOG_EVENT_UNFILTERED" then
        local ok, _, sub, _, src = pcall(CombatLogGetCurrentEventInfo)
        if not ok then return end
        playerGUID = playerGUID or UnitGUID("player")   -- 惰性缓存
        if sub == "SPELL_CAST_SUCCESS" and src == playerGUID then
            local info = { CombatLogGetCurrentEventInfo() }
            local castId = info[12]
            -- 追踪：累计玩家成功施法（dktrace 用，实锤“按键到底有没有真放出技能”）
            playerCastCount = playerCastCount + 1
            lastPlayerCast = tostring(castId) .. "/" .. tostring(info[13])
            -- 起手推进：匹配当前正在推荐的步（08-27 修复错位：旧代码期望取 openerIdx+1，
            -- 第2个冰触放出后期望变活力分流→永远卡第2步反复推冰触）；
            -- ID/技能名双通道，防该客户端 CLEU 法术 ID 漂移（同冰DK起手器口径）
            if openerActive and openerIdx >= 1 and openerIdx <= #OPENER_SEQ then
                local expect = OPENER_SEQ[openerIdx]
                local expectSpell = MACRO_SPELL[expect] or expect
                -- ID漂移技能（活力分流）GetSpellInfo返回错名，走覆盖表拿真实名匹配（08-27）
                local expectName = SPELL_NAME_OVERRIDE[expectSpell] or Util.SpellName(expectSpell)
                if castId == expectSpell or (expectName and info[13] == expectName) then
                    openerIdx = openerIdx + 1
                    openerStepTime = GetTime()
                    if openerIdx > #OPENER_SEQ then
                        openerActive = false
                    end
                end
            end
            -- 组序器推进：只匹配“本轮实际推荐的槽位技能”（回填缠绕/远程冰触不推进），
            -- ID/技能名双通道同起手器口径；第3槽放完回绕下一组并计组数（08-27）
            if not openerActive and groupRecSlot > 0 then
                local gsExpect = MACRO_SPELL[groupRecId] or groupRecId
                local gsName = Util.SpellName(gsExpect)
                if castId == gsExpect or (gsName and info[13] == gsName) then
                    if groupRecSlot >= 3 then
                        groupSlot = 1
                        groupCount = groupCount + 1
                    else
                        groupSlot = groupRecSlot + 1
                    end
                    groupSlotAvailTime = 0
                    groupRecSlot = 0
                    groupRecId = 0
                    if gsExpect == ID.DeathAndDecay then decayFailLatch = 0 end  -- 真放出来了解锁
                end
            end
            -- 冰触自计时：debuff 检测失效时靠它定补病节奏（见循环内冰触分支）
            if castId == ID.IcyTouch or castId == Util.SpellName(ID.IcyTouch) then
                lastITCast = GetTime()
            end
            if castId == ID.PlagueStrike or castId == Util.SpellName(ID.PlagueStrike) then
                lastPSCast = GetTime()
            end
            if castId == ID.FrostPresence or castId == Util.SpellName(ID.FrostPresence) then
                presenceCastThisCombat = true
            end
        end
    elseif evt == "PLAYER_REGEN_ENABLED" then
        openerIdx = 0
        openerActive = false
        openerStepTime = 0
        openerDoneThisCombat = false
        presenceCastThisCombat = false
        groupSlot, groupRecSlot, groupRecId, groupSlotAvailTime = 1, 0, 0, 0
    end
end)

-- ============================================================
-- 辅助函数
-- ============================================================

-- 符文冷却（就绪0，冷却中返回剩余秒数）
local function getRuneCD(index)
    local start, dur, isReady = GetRuneCooldown(index)
    if isReady then
        return 0
    elseif start and start > 0 then
        return math.max(0, (start + dur - GetTime()))
    end
    return 1
end

-- 符文计数：剩余CD≤施法窗口也算可用（统一口径），死亡符文单独计数
local function CountRunes(window)
    local b, f, u, d = 0, 0, 0, 0
    for i = 1, 6 do
        if getRuneCD(i) <= window then
            local t = GetRuneType(i)
            -- 官方枚举：1=血 2=邪 3=冰 4=死
            if t == 1 then b = b + 1
            elseif t == 3 then f = f + 1
            elseif t == 2 then u = u + 1
            elseif t == 4 then d = d + 1
            end
        end
    end
    return b, f, u, d
end

-- 需要 need 个某色符文：本色+死亡符文够数即可
local function RuneOK(own, death, need)
    return own + death >= need
end

-- 天赋习得判定（项目统一口径：IsPlayerSpell 先行，落空回落 IsSpellKnown；
-- 该客户端 GetTalentInfo rank 恒 0 不可用）。未点出的天赋技能
-- GetSpellCooldown 恒返 0，推荐前必须先过天赋门控，否则永远占用按钮（08-27）
local function IsKnown(spellID)
    if IsPlayerSpell and IsPlayerSpell(spellID) then return true end
    if IsSpellKnown and IsSpellKnown(spellID) then return true end
    return false
end

-- ============================================================
-- 主动饰品检测（10-21 错开交用）：按槽位(13/14)取饰品的"使用"法术名与CD/buff状态。
-- 通用口径——GetInventoryItemLink 解析 itemID → GetItemSpell 取使用法术名(主动饰品才有)；
-- GetInventoryItemCooldown 取CD(start>0=已交/冷却中)；buff 走 UnitBuff 按使用法术名扫描
-- (免疫时光服改名：GetItemSpell 与 UnitBuff 同源服务器名)。饰品名按 itemID 缓存，换装才重算。
-- ============================================================
local trinketNameCache = {}
local function TrinketUseSpellName(slot)
    local link = GetInventoryItemLink and GetInventoryItemLink("player", slot)
    local idStr = link and link:match("item:(%-?%d+)")
    local id = idStr and tonumber(idStr)
    local c = trinketNameCache[slot]
    if c and c.id == id then return c.name end
    local name = nil
    if id and type(GetItemSpell) == "function" then
        local n = GetItemSpell(id)
        if n and n ~= "" then name = n end
    end
    trinketNameCache[slot] = { id = id, name = name }
    return name
end

-- 槽位是否主动饰品（有"使用"效果）
local function TrinketHasUse(slot)
    return TrinketUseSpellName(slot) ~= nil
end

-- 槽位饰品是否在冷却中(true=已交/冷却中；无CD查询API或空槽按false)
local function TrinketOnCD(slot)
    if not GetInventoryItemCooldown then return false end
    local start, duration, enable = GetInventoryItemCooldown("player", slot)
    if enable == 0 then return false end
    start = tonumber(start) or 0
    duration = tonumber(duration) or 0
    return start > 0 and duration > 0 and (start + duration - GetTime()) > 0
end

-- 槽位主动饰品是否就绪（有使用效果 + 不在CD）
local function TrinketReady(slot)
    return TrinketHasUse(slot) and not TrinketOnCD(slot)
end

-- 槽位主动饰品的使用buff是否仍在身（按使用法术名扫 UnitBuff；名字不匹配任何buff则false）
local function TrinketBuffActive(slot)
    local name = TrinketUseSpellName(slot)
    if not name then return false end
    local i = 1
    while true do
        local bname = UnitBuff("player", i)
        if not bname then break end
        if bname == name then return true end
        i = i + 1
    end
    return false
end

-- 主动饰品错开交（10-21 用户定案：两个主动饰品不一起交，13号buff结束再交14号）：
-- 13号随爆发宏(M_Empower)先交；本函数判定14号何时补交——13号是主动饰品时，必须
-- 13号已交(在CD)且其使用buff已从身上消失(=这一波结束)才交14号，双倍覆盖不重叠浪费；
-- 13号非主动饰品(被动/空槽)则无需错开，14号就绪即交。off-GCD，返回席位ID或nil。
-- 退化保护：若13号buff名与UnitBuff对不上(检测不到)，13号一交(在CD)即放行14号→退回紧邻交，
-- 仍好过旧的同一宏 /use 13+/use 14 同帧齐交。
local function Trinket14StaggerSeat()
    if not TrinketReady(14) then return nil end
    if TrinketHasUse(13) and not (TrinketOnCD(13) and not TrinketBuffActive(13)) then
        return nil
    end
    return ID.M_Trinket14
end

-- ============================================================
-- 输出循环（lastBranch 供追踪包装器记录每次推荐走的分支）
-- ============================================================
local lastBranch = "?"
local function GetNextSpellCore()
    local CastWindow = Util.CastWindow()
    local GCD = CS:GetSpellCD(ID.GCD) or 0
    local RunicPower = UnitPower("player", 6) or 0
    local AOECount = APL:GetEnemyCount(10)
    local inBossFight = APL:IsBossFight()
    local hpPct = Util.HPPercent("player")

    local autoInterrupt = LiuyueChrono:GetSpecConfig("autoInterrupt")
    local autoOpener = LiuyueChrono:GetSpecConfig("autoOpener")
    local runeTapThreshold = LiuyueChrono:GetSpecConfig("runeTapThreshold") or 40
    local deathStrikeThreshold = LiuyueChrono:GetSpecConfig("deathStrikeThreshold") or 50
    local vampBloodThreshold = LiuyueChrono:GetSpecConfig("vampBloodThreshold") or 30
    local iceboundThreshold = LiuyueChrono:GetSpecConfig("iceboundThreshold") or 25
    local aoeThreshold = LiuyueChrono:GetSpecConfig("aoeThreshold") or 3
    -- 起手增效和 14 号饰品都检查首领目标。
    local burstOK = LiuyueChrono:GetSpecConfig("autoBurst")
        and inBossFight and Util.SceneBurstOK()

    local function cd(id)
        return Util.CD(id, GCD)
    end

    local bRune, fRune, uRune, dRune = CountRunes(CastWindow)

    -- 天赋门控摘除（08-27 用户 /run 实测：刃舞 false false=双光环，但明确要双光环也放凋零2+1）。
    -- 保留变量名，深血/双光环现行为完全一致：凋零进循环、进起手、进AOE。
    local deepBlood = true

    -- 凋零预留（08-27 用户实测"凋零放不出来"定案）：组序器"符文一好就吃"的锁步节奏下，
    -- 血冰邪三色错开回错开吃，任意时刻最多攒出1颗闲符→凋零要的"3色同时各1颗"除开怪外
    -- 永不出现（同冰DK湮没口径：组合符文不齐就先填充、把要的符文留出来等）。
    -- 凋零CD进入预留窗口(≤12秒，覆盖一轮符文恢复)后，槽位技能只花"该色≥2"的富余符文，
    -- 每色各留1枚给凋零；预留期内缠绕回填不耗符，循环降速不空转。
    local decayCD = cd(ID.DeathAndDecay)
    local decayReserving = deepBlood and decayCD <= 12
    local function slotRuneOK(own, death)
        if decayReserving then return own + death >= 2 end  -- 留1枚给凋零，只花富余
        return own + death >= 1
    end

    local FrostPresDur = Util.Remain(CS:GetBuff("player", ID.FrostPresence, "HELPFUL|PLAYER"), 60)
    local HornDur = Util.Remain(CS:GetBuff("player", ID.WinterHorn, "HELPFUL"), 120)
    -- 冰病时长：哨兵口径同冰DK——存在但时间未知按 5 秒算，不在按 0 算（触发补病）
    local FrostFeverDur = math.max(0, Util.Remain(CS:GetDebuff("target", ID.FrostFever, "HARMFUL|PLAYER"), 5) - GCD)
    -- 血病剩余（暗打上）：哨兵口径同冰病，存在但时间未知按 5 秒算（08-27 双病扩展）
    local BloodPlagueDur = math.max(0, Util.Remain(CS:GetDebuff("target", ID.BloodPlague, "HARMFUL|PLAYER"), 5) - GCD)
    -- 吸血鬼之血层数扫描已删除（08-27 实测无层数且 VampStack 无引用），生存层纯血量阈值+CD

    -- 脱战/无目标：重置起手器与组序器
    if not UnitExists("target") or not UnitCanAttack("player", "target") or UnitIsDeadOrGhost("target") then
        openerIdx = 0
        openerActive = false
        openerStepTime = 0
        openerDoneThisCombat = false
        groupSlot, groupRecSlot, groupRecId, groupSlotAvailTime = 1, 0, 0, 0
        lastBranch = "脱战-待命"
        return ID.StartAttack
    end

    -- 打断（与盗贼同源 APL:ShouldKick）：Boss战仅白名单法术，非Boss战全打，
    -- 维扎克斯灼热烈焰按打断号轮流；取名走 UnitCastingInfo/UnitChannelInfo
    -- （Util.TargetIsCasting 只返 bool 拿不到法术名，无法喂白名单）
    if autoInterrupt and CS:GetSpellCD(ID.MindFreeze) <= 0 then
        -- 离目标打断优先：目标不是读条 boss 时，[@boss1..5]/[@focus] 直接打断白名单可打断法术（不换当前目标）
        local otSeat = APL:GetOffTargetKickSeat(inBossFight)
        if otSeat then
            lastBranch = "打断"
            return otSeat
        end
        local casting, _, _, _, _, _, _, notInterruptible = UnitCastingInfo("target")
        if not casting then
            casting, _, _, _, _, _, notInterruptible = UnitChannelInfo("target")
        end
        if casting and (not notInterruptible) and APL:ShouldKick(casting, inBossFight) then
            lastBranch = "打断"
            return ID.MindFreeze
        end
    end

    -- 冰霜灵气硬门控（08-27 用户定案）：没有灵气就只推灵气，其它一切让路。
    -- 防检测失效卡死：CLEU 确认本场放过灵气后视为在身（灵气无时限，不会自己掉）
    local presenceOK = FrostPresDur > 0 or presenceCastThisCombat
    if not presenceOK then
        lastBranch = "灵气硬门控"
        return ID.FrostPresence
    end

    -- 寒冬号角已停用（08-27 用户定案：不使用号角，推荐分支已删）

    -- 射程门控（08-27 dktrace 定案：推荐血沸但符文恒不消耗＝按了没打出去；
    -- 目标在冰触射程但不在血沸10码内时 /cast 静默失败，推荐成了死按钮）。
    -- 血沸是自中心10码AOE：IsSpellInRange 对这类技能常返回 nil（无射程语义）而非1，
    -- 旧写法 `== 1` 把 nil 判成超距→血沸永不推荐、血符文烂手里（08-27 木桩实测符2200）。
    -- 兜底：贴到暗打(近战5码)范围内必然在血沸10码内，用暗打在范围内放行血沸。
    local bbName = Util.SpellName(ID.BloodBoil) or "血沸"
    local bbRaw = IsSpellInRange(bbName, "target")
    local psName = Util.SpellName(ID.PlagueStrike) or "暗影打击"
    local psRaw = IsSpellInRange(psName, "target")
    local psInRange = psRaw == 1
    local bbInRange = (bbRaw == 1) or psInRange
    trBBRaw, trPSRaw = tostring(bbRaw), tostring(psRaw)

    -- 开怪起手（“起手6冰触”）：灵气硬门控已过才轮到它。
    -- 08-27 修复“勾选不生效”：旧逻辑限 Boss 战才武装，木桩/小怪战永远不触发；
    -- 现改为勾选即生效（不限Boss），每场战斗只武装一次防看门狗放弃后重装死循环。
    -- 08-27 再修“第一个技能是暗打”：武装不再等 InCombat——锁定可攻击目标即武装，
    -- 开怪第一键就是起手第1步冰触（旧口径进战首帧组序器急救病分支会抢跑暗打）；
    -- 放弃目标/脱战的复位块会把 openerDoneThisCombat 一起清，误武装自愈。
    if autoOpener and not openerActive and openerIdx == 0
    and not openerDoneThisCombat then
        openerIdx = 1
        openerActive = true
        openerStepTime = GetTime()
        openerStartTime = GetTime()
        openerDoneThisCombat = true
    end
    -- 起手看门狗（08-27 改单步跳步，同冰DK“单步超时自动跳步”口径）：同一步骤推荐超 8 秒
    -- 仍未推进（按钮静默失败如乱码名技能/符文未回/日志事件异常）就跳过当前步继续，
    -- 防单个异常步（如活力分流）拖死整套序列；整套超 40 秒（推进完全失效）才放弃回落普通循环。
    -- 看门狗只在战斗中计时（预武装后站着不开怪不跳步，08-27）
    if openerActive and Util.InCombat() then
        if openerIdx <= #OPENER_SEQ and GetTime() - (openerStepTime or 0) > 8 then
            openerIdx = openerIdx + 1
            openerStepTime = GetTime()
            if openerIdx > #OPENER_SEQ then
                openerIdx = 0
                openerActive = false
            end
        end
        if openerActive and GetTime() - (openerStartTime or 0) > 40 then
            openerIdx = 0
            openerActive = false
            openerStepTime = 0
        end
    end
    if openerActive and openerIdx >= 1 and openerIdx <= #OPENER_SEQ then
        local step = OPENER_SEQ[openerIdx]
        -- 枯萎凋零步：天赋门控摘除后恒不跳（保留分支，未来要恢复双光环不放凋零直接改回 not deepBlood）
        if step == ID.DeathAndDecay and not deepBlood then
            openerIdx = openerIdx + 1
            openerStepTime = GetTime()
            if openerIdx > #OPENER_SEQ then openerActive = false end
            step = OPENER_SEQ[openerIdx]
        end
        -- 活力分流步：CD 未就绪则跳过（60秒CD）。真身45529已可查仍按技能书名"活力分流"查（防再漂移）；
        -- 未知名返回nil时按就绪处理不卡序列（08-27）
        if openerActive and step == ID.BloodTap then
            local btS, btD = GetSpellCooldown("活力分流")
            if btS and btS > 0 and btD and btS + btD - GetTime() > 0 then
                openerIdx = openerIdx + 1
                openerStepTime = GetTime()
                if openerIdx > #OPENER_SEQ then openerActive = false end
                step = OPENER_SEQ[openerIdx]
            end
        end
        -- 增效步骤（08-27 用户定案：增效就是为了让冰触快速打出，不等符文）：
        -- 仅在允许爆发且 CD 就绪时推荐。推荐持续每帧重推直到放出（CLEU 确认推进）；
        -- 旧口径 RecGate 15秒只准推一次，用户慢一拍没按到→下帧锁存命中直接跳过增效步，
        -- 造成"增效又不用了"（08-27 实测）；静默失败由看门狗8秒兜底跳步，不拖死序列。
        -- CD 未就绪（上场刚用过，5分钟CD）则跳过不硬等。
        if openerActive and step == ID.M_Empower then
            if burstOK and CS:GetSpellCD(ID.EmpowerRune) <= 0 then
                lastBranch = "起手" .. openerIdx .. "-增效"
                return ID.M_Empower
            end
            openerIdx = openerIdx + 1
            openerStepTime = GetTime()
            if openerIdx > #OPENER_SEQ then openerActive = false end
        elseif openerActive then
            -- 满能倾泻（08-27 用户定案：起手阶段能量满了也要泄，不许一直满着）：
            -- RP≥85 先丢缠绕再回当前步；缠绕施法 id 与步期望不匹配不会推进起手（同待符口径）
            if RunicPower >= 85 and cd(ID.DeathCoil) <= CastWindow then
                lastBranch = "起手" .. openerIdx .. "-倾泻"
                return ID.DeathCoil
            end
            -- 符文门控（08-27 起手不严格定案）：本步所需符文不齐时不推该步（硬推会静默失败
            -- →卡满8秒看门狗跳步破坏序列），改推缠绕填充等符文回转——缠绕不耗符不推进，
            -- 符文一就绪下帧自然换回本步，序列严格不乱。看门狗8秒只兜真异常不兜等符。
            local cost = OPENER_RUNE_COST[step]
            if cost then
                local runePool = { blood = bRune, frost = fRune, unholy = uRune, death = dRune }
                local avail = 0
                for _, c in ipairs(cost) do avail = avail + runePool[c] end
                if avail + dRune < #cost then
                    -- 等符是合法等待：刷新看门狗计时，防等符超8秒被误判为异常跳步；
                    -- 真异常（符文齐了却放不出）不刷新，看门狗照常兜底（08-27）
                    openerStepTime = GetTime()
                    if RunicPower >= 40 and cd(ID.DeathCoil) <= CastWindow then
                        lastBranch = "起手" .. openerIdx .. "-等符"
                        return ID.DeathCoil
                    end
                    lastBranch = "起手" .. openerIdx .. "-待符"
                    return step  -- 符能也不够：显示本步等符文回转（不推就没人耗符，下帧再判）
                end
            end
            lastBranch = "起手" .. openerIdx
            return step
        end
    end

    -- 疾病需求（单体与 AOE 共用）：检测豁免——debuff 检测完全失效时
    -- 剩余恒 0 会每 GCD 恒真→补病技独吞循环；豁免口径：检测不到病但 12 秒内
    -- 刚打过对应上病技→视为病仍在（疾病时长≥18秒，不会真断档）。
    -- 单体组序器里组序本身每~4.5秒刷新双病，这里只留≤1.5秒的断档急救，
    -- 避免补病分支与槽位抢推荐（旧阈值3秒会把组序节奏拆散，08-27 定序改造）
    local diseaseNeed = FrostFeverDur <= 1.5
    if FrostFeverDur <= 0 and lastITCast > 0 and (GetTime() - lastITCast) <= 12 then
        diseaseNeed = false
    end
    local plagueNeed = BloodPlagueDur <= 1.5
    if BloodPlagueDur <= 0 and lastPSCast > 0 and (GetTime() - lastPSCast) <= 12 then
        plagueNeed = false
    end

    -- AOE 模式（09-29 手动AOE按键 OR 并入）
    if (LiuyueChrono:IsManualAOE() or AOECount >= aoeThreshold) and not LiuyueChrono:IsForceSingle() then
        -- 主动饰品错开交（10-21）：13号已随起手爆发宏交出，13号buff结束后在此补交14号（off-GCD不抢符文）
        local t14 = burstOK and LiuyueChrono:IsTrinketEnabled() and Trinket14StaggerSeat()
        if t14 then lastBranch = "AOE-饰品14错开" return t14 end
        -- 枯萎凋零（AOE第一张牌）：即时伤害+10秒跳伤，30秒CD，耗血冰邪3符文；
        -- 天赋门控已摘除（双光环也放）。[@player] 铺自己脚下——坦克本就在怪堆里，
        -- 零失误，地面技唯一能进推荐链的通道（08-27）
        if deepBlood and RuneOK(bRune, dRune, 1) and RuneOK(fRune, dRune, 1) and RuneOK(uRune, dRune, 1)
        and cd(ID.DeathAndDecay) <= CastWindow then
            lastBranch = "AOE-枯萎凋零"
            return ID.DeathAndDecay
        end
        -- AOE 上病：传染铺病的前提是主目标双病在身，先把主目标病补齐
        if diseaseNeed and RuneOK(fRune, dRune, 1) and cd(ID.IcyTouch) <= CastWindow then
            lastBranch = "AOE-冰触上病"
            return ID.M_IcyTouch
        end
        if plagueNeed and psInRange and RuneOK(uRune, dRune, 1) and cd(ID.PlagueStrike) <= CastWindow then
            lastBranch = "AOE-暗打上病"
            return ID.M_PlagueStrike
        end
        -- 缠绕-满能倾泻（AOE 同单体口径）：符能快满先丢，防血沸等产符能技溢出；
        -- 排在补病之后（断病优先）、传染/血沸之前（缠绕不耗符，不抢血符文）
        if RunicPower >= 85 and cd(ID.DeathCoil) <= CastWindow then
            lastBranch = "AOE-缠绕倾泻"
            return ID.DeathCoil
        end
        -- 传染铺病：主目标双病都在（各>5秒）才花 1 血符文扩散到 10 码内所有敌人；
        -- 12 秒锁存防连续重铺（下次锁存到期时病也该补了，自然形成 上病→铺病 轮转）
        if psInRange and FrostFeverDur > 5 and BloodPlagueDur > 5
        and RuneOK(bRune, dRune, 1) and RecGate("pest", 12) then
            lastBranch = "AOE-传染"
            return ID.Pestilence
        end
        if bbInRange and RuneOK(bRune, dRune, 1) and cd(ID.BloodBoil) <= CastWindow then
            lastBranch = "AOE-血沸"
            return ID.M_BloodBoil
        end
        if RunicPower >= 40 and cd(ID.DeathCoil) <= CastWindow then
            lastBranch = "AOE-缠绕"
            return ID.DeathCoil
        end
        -- 血沸无血符文可用时回落冰触（上病+产符能），好过空挥自动攻击
        if RuneOK(fRune, dRune, 1) and cd(ID.IcyTouch) <= CastWindow then
            lastBranch = "AOE-冰触回落"
            return ID.M_IcyTouch
        end
        lastBranch = "AOE-待命"
        return ID.StartAttack
    end

    -- 单体：维持冰霜灵气已上提为硬门控（只推灵气，不推荐其它）

    -- 生存：吸血鬼之血（保命牌先出——零符文消耗、不占GCD，+15%最大生命并强化后续自疗）
    if hpPct < vampBloodThreshold and CS:GetSpellCD(ID.VampBlood) <= 0 then
        lastBranch = "保命-吸血鬼"
        return ID.VampBlood
    end

    -- 生存：冰封之韧（血线更低才交，2分钟大减伤）
    if hpPct < iceboundThreshold and CS:GetSpellCD(ID.Icebound) <= 0 then
        lastBranch = "保命-冰封"
        return ID.Icebound
    end

    -- 生存：低血量符文分流（需1血符文）
    if hpPct < runeTapThreshold and RuneOK(bRune, dRune, 1) and cd(ID.RuneTap) <= CastWindow then
        lastBranch = "符分保命"
        return ID.RuneTap
    end

    -- 生存：低血量灵界打击（需1冰+1邪）
    if hpPct < deathStrikeThreshold
    and RuneOK(fRune, dRune, 1) and RuneOK(uRune, dRune, 1) and cd(ID.DeathStrike) <= CastWindow then
        lastBranch = "灵界保命"
        return ID.M_DeathStrike
    end

    -- 主动饰品错开交（10-21 用户定案）：两个主动饰品不一起交——13号已随起手爆发宏(M_Empower)先交，
    -- 此处等13号的使用buff从身上消失(这一波结束)后再补交14号，双倍覆盖时长不重叠浪费。
    -- 排在生存技之后(保命优先)、组序器之前；off-GCD 不抢符文/GCD。13号非主动饰品则14号就绪即交。
    local t14 = burstOK and LiuyueChrono:IsTrinketEnabled() and Trinket14StaggerSeat()
    if t14 then
        lastBranch = "饰品14错开"
        return t14
    end

    -- ============================================================
    -- 组序器（08-27 用户实测定案）：单体按 冰触→暗打→血沸（冰暗血）定序组释放，
    -- 每槽只推一次，CLEU 成功施法才推进——根治优先级引擎把同一技能连推两次、
    -- 吃光同类符文导致 枯萎凋零 3符文永远凑不齐的问题（"符文成组释放"用户定案）。
    -- 凋零组：第3槽由枯萎凋零替换血沸（深血+CD就绪+血冰邪3符文齐），
    -- 双光环（未点符文刃舞）第3槽恒血沸；符文未就绪时缠绕泄能回填不空等。
    -- ============================================================

    -- 断病插队门控：某病只剩≤1.5秒而对应槽位还没轮到→允许越序抢放一次。
    -- 前提=病必须“在档快断”（哨兵：存在但时间未知按5秒，不在按0）：开怪从未上过病时
    -- dur=0 不算急救，交给槽1冰触→槽2暗打按序上病——否则进战首帧双病都=0，
    -- 暗打急救先满足抢跑成第一技能（08-27 用户实测“第一个技能是暗打”定案）
    if diseaseNeed and FrostFeverDur > 0 and groupSlot ~= 1 and RuneOK(fRune, dRune, 1) and cd(ID.IcyTouch) <= CastWindow then
        groupRecSlot, groupRecId = 1, ID.M_IcyTouch
        groupSlotAvailTime = 0
        lastBranch = "冰触-急救病"
        return ID.M_IcyTouch
    end
    if plagueNeed and BloodPlagueDur > 0 and groupSlot ~= 2 and psInRange and RuneOK(uRune, dRune, 1) and cd(ID.PlagueStrike) <= CastWindow then
        groupRecSlot, groupRecId = 2, ID.M_PlagueStrike
        groupSlotAvailTime = 0
        lastBranch = "暗打-急救病"
        return ID.M_PlagueStrike
    end

    -- 缠绕-满能倾泻（08-27 用户定案）：符能快满先丢缠绕，防后续槽位技再加符能溢出；
    -- 排在断病急救之后（断病优先）、凋零/槽位之前（缠绕不耗符不产符，不拆三符同框）
    if RunicPower >= 85 and cd(ID.DeathCoil) <= CastWindow then
        groupRecSlot, groupRecId = 0, 0
        lastBranch = "缠绕-满能倾泻"
        return ID.DeathCoil
    end

    -- 组序看门狗：当前槽技能已就绪（符文+射程+CD全过）超 6 秒仍未推进→静默失败，
    -- 跳过该槽继续（同起手器单步跳步口径，防死按钮）
    local function groupAdvance(slot, id)
        if groupSlotAvailTime == 0 then
            groupSlotAvailTime = GetTime()
        elseif GetTime() - groupSlotAvailTime > 6 then
            groupSlot = (slot >= 3) and 1 or (slot + 1)
            if slot >= 3 then groupCount = groupCount + 1 end
            -- 凋零推荐了6秒没放出：疑似[@player]宏静默失败，锁存30秒改走血沸（防卡组序）
            if slot >= 3 and id == ID.DeathAndDecay then decayFailLatch = GetTime() end
            groupSlotAvailTime = 0
        end
        groupRecSlot, groupRecId = slot, id
    end

    -- 凋零拦截（组序器前置，08-27）：深血+凋零CD就绪+血冰邪3符文同框→不管当前槽位立刻铺。
    -- 锁步节奏下三符文只在预留积攒后短暂同框，必须拦在槽位消耗之前才抢得到；
    -- 放出即算完成一组（CLEU 推进回绕槽1）。锁存期内不推（防[@player]静默失败卡组序）
    if deepBlood and (decayFailLatch == 0 or GetTime() - decayFailLatch > 30)
    and decayCD <= CastWindow
    and RuneOK(bRune, dRune, 1) and RuneOK(fRune, dRune, 1) and RuneOK(uRune, dRune, 1) then
        groupAdvance(3, ID.DeathAndDecay)
        lastBranch = "凋零拦截"
        return ID.DeathAndDecay
    end
    
    if groupSlot == 1 then
        -- 槽1 冰触（花1冰符，上/刷冰霜疫病；20码射程免近战门控；预留期只花富余冰符）
        if slotRuneOK(fRune, dRune) and cd(ID.IcyTouch) <= CastWindow then
            groupAdvance(1, ID.M_IcyTouch)
            lastBranch = "组-冰触"
            return ID.M_IcyTouch
        end
    elseif groupSlot == 2 then
        -- 槽2 暗打（花1邪符，上/刷血之疫病；预留期只花富余邪符）
        if psInRange and slotRuneOK(uRune, dRune) and cd(ID.PlagueStrike) <= CastWindow then
            groupAdvance(2, ID.M_PlagueStrike)
            lastBranch = "组-暗打"
            return ID.M_PlagueStrike
        end
    else
        -- 槽3 凋零组：深血+30秒CD就绪+血冰邪3符文齐→枯萎凋零替换血沸位（单体也放）；
        -- decayFailLatch 锁存期内（上次凋零推荐被看门狗跳过）不再推，防[@player]静默失败卡组序
        if deepBlood and (decayFailLatch == 0 or GetTime() - decayFailLatch > 30)
        and decayCD <= CastWindow
        and RuneOK(bRune, dRune, 1) and RuneOK(fRune, dRune, 1) and RuneOK(uRune, dRune, 1) then
            groupAdvance(3, ID.DeathAndDecay)
            lastBranch = "组-凋零"
            return ID.DeathAndDecay
        end
        -- 槽3 常规：血沸（花1血符；凋零CD未好/双光环都走这里；预留期只花富余血符）
        if bbInRange and slotRuneOK(bRune, dRune) and cd(ID.BloodBoil) <= CastWindow then
            groupAdvance(3, ID.M_BloodBoil)
            lastBranch = "组-血沸"
            return ID.M_BloodBoil
        end
    end

    -- 槽位符文未就绪的回填（不推进组序）：没技能可放时符能≥40丢缠绕填充（用户定案，
    -- 兼远程兜底；缠绕耗40符能，不到40放不出就老实等符）；否则显示当前槽技能等符文自然回转。
    if RunicPower >= 40 and cd(ID.DeathCoil) <= CastWindow then
        groupRecSlot, groupRecId = 0, 0
        lastBranch = "缠绕泄能"
        return ID.DeathCoil
    end
    if groupSlot == 2 then
        groupRecSlot, groupRecId = 2, ID.M_PlagueStrike
        lastBranch = "组-暗打等符"
        return ID.M_PlagueStrike
    elseif groupSlot == 3 then
        groupRecSlot, groupRecId = 3, ID.M_BloodBoil
        lastBranch = "组-血沸等符"
        return ID.M_BloodBoil
    end
    groupRecSlot, groupRecId = 1, ID.M_IcyTouch
    lastBranch = "组-冰触等符"
    return ID.M_IcyTouch
end

-- ============================================================
-- 追踪包装器：记录最近 30 次推荐（分支+关键状态快照），
-- /lyc dktrace 打印（08-27 "还是只打冰触"定位用，定案后可删）
-- ============================================================
local dkTrace = {}
local function GetNextSpell()
    local ret = GetNextSpellCore()
    local b, f, u, d = CountRunes(Util.CastWindow())
    -- 尾追原始 CD 读值（G/冰触/血沸）：08-27 追踪发现冰触分支恒被 cd() 门控拦掉，
    -- 用此列直接看该客户端战斗中给符文技能报的 CD 究竟是多少，定案后可删
    table.insert(dkTrace, string.format("%07.1f %-9s→%-7s 起手%d/%s 组%d 深血%s锁%s 符%d%d%d%d 病%s 瘟%s 号%s 灵%s AOE%s CD:g%.1f/i%.1f/b%.1f/d%.1f 施法%d 末:%s 近:b%s/p%s RP%d",
        GetTime() % 1000, lastBranch, tostring(ret),
        openerIdx, (openerActive and "活" or "停"), groupSlot,
        (IsKnown(ID.DancingRuneWeapon) and "Y" or "n"),
        ((decayFailLatch > 0 and GetTime() - decayFailLatch <= 30) and "Y" or "n"),
        b, f, u, d,
        tostring(CS:GetDebuff("target", ID.FrostFever, "HARMFUL|PLAYER")),
        tostring(CS:GetDebuff("target", ID.BloodPlague, "HARMFUL|PLAYER")),
        tostring(CS:GetBuff("player", ID.WinterHorn, "HELPFUL")),
        tostring(CS:GetBuff("player", ID.FrostPresence, "HELPFUL|PLAYER")),
        tostring(APL:GetEnemyCount(10)),
        CS:GetSpellCD(ID.GCD) or -1,
        CS:GetSpellCD(ID.IcyTouch) or -1,
        CS:GetSpellCD(ID.BloodBoil) or -1,
        CS:GetSpellCD(ID.DeathAndDecay) or -1,
        playerCastCount, lastPlayerCast,
        trBBRaw, trPSRaw, UnitPower("player", 6) or 0))
    if #dkTrace > 30 then table.remove(dkTrace, 1) end
    return ret
end

-- ============================================================
-- 血DK坦动作席位表
-- ============================================================
-- 服务器真实技能名动态获取（08-27 dknames 实测：该服务器把 血沸 改成 血液沸腾，
-- 宏里硬编码 /cast 血沸 静默失败→血符文烂手里、只打得岀远程冰触）。
-- 输出链宏统一用 Util.SpellName(id) 取名保证 /cast 100% 匹配，取不到回落硬编码。
-- 注：活力分流/寒冬号角/鲜血灵气 的 GetSpellInfo 返回乱码名（服务器 ID 数据异常），
-- 不在输出主链，保留硬编码不用 spn，避免被乱码名覆盖。
local function spn(id, fallback)
    local n = Util.SpellName(id)
    if n and n ~= "" then return n end
    return fallback
end
local IT  = spn(ID.IcyTouch, "冰冷触摸")
local BB  = spn(ID.BloodBoil, "血沸")
local PS  = spn(ID.PlagueStrike, "暗影打击")
local DS  = spn(ID.DeathStrike, "灵界打击")
local DC  = spn(ID.DeathCoil, "凋零缠绕")
local RS  = spn(ID.RuneStrike, "符文打击")
local RT  = spn(ID.RuneTap, "符文分流")
local EMP = spn(ID.EmpowerRune, "符文武器增效")
local VB  = spn(ID.VampBlood, "吸血鬼之血")
local IBF = spn(ID.Icebound, "冰封之韧")
local PEST = spn(ID.Pestilence, "传染")
local DRW  = spn(ID.DancingRuneWeapon, "符文刃舞")
local DND  = spn(ID.DeathAndDecay, "枯萎凋零")

-- 攻击宏结构（08-27 用户定案）：#showtooltip 主动技能→/cast 主动技→/cast 符文刃舞（不占GCD，
-- CD就绪自动开）→/cast !符文打击（下次近战型，全程排队触发即自动打出，无需单独推荐）→/startattack。
-- 全部技能名 spn 动态取服务器真实名（免疫自定义改名）。
local BLOOD_DK_ACTIONS = {
    {ID.M_IcyTouch, "macro", "#showtooltip " .. IT .. "\n/cast " .. IT .. "\n/cast " .. DRW .. "\n/cast !" .. RS .. "\n/startattack"},
    {ID.M_PlagueStrike, "macro", "#showtooltip " .. PS .. "\n/cast " .. PS .. "\n/cast " .. DRW .. "\n/cast !" .. RS .. "\n/startattack"},
    {ID.M_BloodBoil, "macro", "#showtooltip " .. BB .. "\n/cast " .. BB .. "\n/cast " .. DRW .. "\n/cast !" .. RS .. "\n/startattack"},
    {ID.M_DeathStrike, "macro", "#showtooltip " .. DS .. "\n/cast " .. DS .. "\n/cast " .. DRW .. "\n/cast !" .. RS .. "\n/startattack"},
    {ID.RuneStrike, "macro", "/cast !" .. RS .. "\n/startattack"},
    {ID.DeathCoil, "macro", "#showtooltip " .. DC .. "\n/cast " .. DC .. "\n/startattack"},
    {ID.RuneTap, "macro", "#showtooltip " .. RT .. "\n/cast " .. RT .. "\n/cast !" .. RS},
    {ID.VampBlood, "macro", "/cast " .. VB},
    {ID.Icebound, "macro", "/cast " .. IBF},
    {ID.Pestilence, "macro", "/cast " .. PEST .. "\n/cast !" .. RS .. "\n/startattack"},
    {ID.DeathAndDecay, "macro", "#showtooltip " .. DND .. "\n/cast [@player] " .. DND},
    {ID.WinterHorn, "macro", "/cast 寒冬号角"},  -- 战斗中维护用干净宏；乱码名不用 spn
    {ID.BloodTap, "spell", "活力分流"},
    -- 10-21 饰品错开交：13号留在爆发宏先交，14号拆成独立席(M_Trinket14)等13号buff结束再交，不再同帧齐交
    {ID.M_Empower, "macro", "/use 10\n/use 13\n/cast 石像形态(种族特长)\n/cast " .. EMP, 47568},
    {ID.M_Trinket14, "macro", "/use 14"},
    {ID.M_Horn, "macro", "/use 10\n/use 13\n/cast 石像形态(种族特长)\n/cast 寒冬号角", 57723},
    {ID.FrostPresence, "spell", "冰霜灵气"},
    {ID.BloodPresence, "spell", "鲜血灵气"},
    {ID.MindFreeze, "spell", "心灵冰冻"},
    {ID.MindFreezeBoss1, "macro", "#showtooltip 心灵冰冻\n/cast [@boss1] 心灵冰冻"},
    -- 离目标打断扩展席位（boss2-5 + focus）：APL:GetOffTargetKickSeat 按命中令牌返回对应席位
    {-756, "macro", "#showtooltip 心灵冰冻\n/cast [@boss2] 心灵冰冻"},
    {-757, "macro", "#showtooltip 心灵冰冻\n/cast [@boss3] 心灵冰冻"},
    {-758, "macro", "#showtooltip 心灵冰冻\n/cast [@boss4] 心灵冰冻"},
    {-759, "macro", "#showtooltip 心灵冰冻\n/cast [@boss5] 心灵冰冻"},
    {-760, "macro", "#showtooltip 心灵冰冻\n/cast [@focus] 心灵冰冻"},
    {-762, "macro", "#showtooltip 心灵冰冻\n/target 维扎克斯将军\n/cast 心灵冰冻\n/targetlasttarget"},   -- 无焦点打断兜底(-762)：维扎克斯不在 boss 帧/焦点时按名字切目标打断、打完 /targetlasttarget 切回
}

-- ============================================================
-- 注册
-- ============================================================
LiuyueChrono:RegisterRotation("blood_dk", {
    meta = {
        class = "DEATHKNIGHT", tab = 1, order = 2, label = "血DK坦",
        keyTalents = {
            -- 符文刃舞(41点天赋)、吸血鬼之血(51点天赋)
            { tab = 1, spellID = 49028, name = "符文刃舞" },
            { tab = 1, spellID = 55233, name = "吸血鬼之血" },
        },
    },
    ActionEntries = BLOOD_DK_ACTIONS,
    name = "小六月（死亡骑士-鲜血坦）",

    GetDefaultConfig = function()
        return {
            autoBurst = true,
            autoBurstNonBoss = false,
            autoInterrupt = true,
            autoOpener = true,
            runeTapThreshold = 40,
            deathStrikeThreshold = 50,
            vampBloodThreshold = 30,
            iceboundThreshold = 25,
            aoeThreshold = 3,
        }
    end,

    GetOptions = function()
        return {
            header = {
                type = "header",
                name = "【血DK坦专精设置】",
                order = 1,
            },
            autoOpener = {
                type = "toggle",
                name = "起手6冰触",
                desc = "进战斗按预置序列开怪：冰触×2→分流→冰触→符文武器增效→枯萎凋零→血沸→冰触×3→血沸→暗打×2（分流/增效都在冰触断档的瞬间交，开锁让冰触接着打）",
                order = 2,
                get = function() return LiuyueChrono:GetSpecConfig("autoOpener") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoOpener", v) end,
            },
            autoBurst = {
                type = "toggle",
                name = "自动爆发",
                desc = "仅在首领战起手使用符文武器增效宏，打小怪时跳过此步",
                order = 3,
                get = function() return LiuyueChrono:GetSpecConfig("autoBurst") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoBurst", v) end,
            },
            autoBurstNonBoss = {
                type = "toggle",
                name = "非Boss战也爆发",
                desc = "小怪战也允许符文武器增效/爆发宏",
                order = 4,
                get = function() return LiuyueChrono:GetSpecConfigRaw("autoBurstNonBoss") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoBurstNonBoss", v) end,
            },
            autoInterrupt = {
                type = "toggle",
                name = "自动打断",
                desc = "目标施法时自动心灵冰冻打断",
                order = 5,
                get = function() return LiuyueChrono:GetSpecConfig("autoInterrupt") end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("autoInterrupt", v) end,
            },
            runeTapThreshold = {
                type = "range",
                name = "符文分流血量阈值",
                desc = "血量低于该百分比时优先符文分流（默认40）",
                min = 20, max = 80, step = 5,
                order = 6,
                get = function() return LiuyueChrono:GetSpecConfig("runeTapThreshold") or 40 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("runeTapThreshold", v) end,
            },
            deathStrikeThreshold = {
                type = "range",
                name = "灵界打击血量阈值",
                desc = "血量低于该百分比时优先灵界打击自疗（默认50）",
                min = 20, max = 90, step = 5,
                order = 7,
                get = function() return LiuyueChrono:GetSpecConfig("deathStrikeThreshold") or 50 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("deathStrikeThreshold", v) end,
            },
            aoeThreshold = {
                type = "range",
                name = "AOE目标数阈值",
                desc = "≥该数量敌人时切换血沸AOE模式（默认3）",
                min = 2, max = 6, step = 1,
                order = 8,
                get = function() return LiuyueChrono:GetSpecConfig("aoeThreshold") or 3 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("aoeThreshold", v) end,
            },
            vampBloodThreshold = {
                type = "range",
                name = "吸血鬼之血血量阈值",
                desc = "血量低于该百分比时优先开吸血鬼之血（默认30）",
                min = 20, max = 60, step = 5,
                order = 9,
                get = function() return LiuyueChrono:GetSpecConfig("vampBloodThreshold") or 30 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("vampBloodThreshold", v) end,
            },
            iceboundThreshold = {
                type = "range",
                name = "冰封之韧血量阈值",
                desc = "血量低于该百分比时优先开冰封之韧减伤（默认25，2分钟CD）",
                min = 10, max = 50, step = 5,
                order = 10,
                get = function() return LiuyueChrono:GetSpecConfig("iceboundThreshold") or 25 end,
                set = function(_, v) LiuyueChrono:SetSpecConfig("iceboundThreshold", v) end,
            },
        }
    end,

    GetNextSpell = GetNextSpell,
    -- 追踪转储（/lyc dktrace）：返回最近 30 条推荐记录，定案后可删
    GetTrace = function() return dkTrace end,
})
