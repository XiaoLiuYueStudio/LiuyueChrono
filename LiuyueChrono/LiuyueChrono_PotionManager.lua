-- ============================================================
-- 药水管理器（PotionManager）
-- 带35秒熔断的贪心调度算法，全职业通用
-- ============================================================
local _, LiuyueChrono = ...
LiuyueChrono.PotionManager = LiuyueChrono.PotionManager or {}
local PM = LiuyueChrono.PotionManager

local CS = LiuyueChrono.CombatState

-- ============================================================
-- 常量
-- ============================================================
local EMERGENCY_HP_THRESHOLD = 15
-- 【11-14 用户定案】临死倾泻：Boss 血量 ≤30% 而第二瓶药还没喝 → 直接喝掉（不等爆发/斩杀）
local DUMP_HP_THRESHOLD = 30   -- 紧急兜底血量阈值（%）：Boss≤15%无视舞立即喝（兜底保留）
local COMBAT_POTION_HP = 40         -- 【已废弃】旧主规则血量阈值；09-20 用户再简化后不再作血量门槛（保留常量避免其他引用报错）
local POTION_DANCE_CD = 3           -- 主规则：暗影之舞CD剩余≤此秒数（或舞已激活）就随舞喝第二瓶（用户定案09-20）
-- 【11-14】斩杀留药门槛：预估战斗 ≥ 这个秒数才"留药等斩杀"，否则直接跟第二轮爆发喝
--   原来写死 150（2分半），但现在的 BOSS 普遍 60~90 秒 → 改成可配置、默认 90 秒
local EXEC_HOLD_MIN_T_FALLBACK = 90
local function ExecHoldMinT()
    local v = LiuyueChrono:GetConfig("potionExecHoldT")
    if type(v) == "number" and v > 0 then return v end
    return EXEC_HOLD_MIN_T_FALLBACK
end
local REC_VERIFY_SEC = 2.5          -- 推荐验证窗口（秒）：超时背包无消耗判为推荐失败
local REC_SKIP_SEC = 60             -- 推荐失败后停推时长（秒）：物品在CD/宏空转，等待共享CD转好后自愈

-- ============================================================
-- 消耗品 ID 表（对齐 FOHL，全等级覆盖，供背包检测/紧急使用）
-- ============================================================
-- 治疗石全等级（从高到低，优先用高级）
PM.HealthstoneItems = {
    { name = "邪能治疗石", id = 36892 },
    { name = "恶魔治疗石", id = 22103 },
    { name = "超级治疗石", id = 19005 },
    { name = "特效治疗石", id = 19004 },
    { name = "极效治疗石", id = 9421 },
    { name = "强效治疗石", id = 5510 },
    { name = "治疗石",     id = 5509 },
    { name = "次级治疗石", id = 5511 },
    { name = "初级治疗石", id = 5512 },
}
-- 法力宝石全等级（法师专用，从高到低）
PM.ManaGemItems = {
    { name = "法力青玉",   id = 33312 },
    { name = "法力刚玉",   id = 22044 },
    { name = "法力红宝石", id = 8008 },
    { name = "法力黄水晶", id = 8007 },
    { name = "法力翡翠",   id = 5513 },
    { name = "法力玛瑙",   id = 5514 },
}

-- ============================================================
-- 状态变量
-- ============================================================
local potionBuffActive = false       -- 速度药水buff是否激活（权威来源）
local potionBuffGainTime = 0         -- 获得buff的时间
local combatPotionUsed = false       -- 战斗中药水已使用
local prePotUsed = false             -- 战前偷药已使用
local prePotTime = 0                 -- 战前偷药时间
local lastCombatTime = -1            -- 上次战斗时间（检测脱战重置）
local combatStartPotionCount = nil   -- 进战时背包药水数量快照（背包消耗检测用）
local lastOocTime = 0                -- 脱战时刻（区分消失短暂脱战 vs 真正战斗结束）
local OOC_NEW_FIGHT_SEC = 8          -- 脱战超过此时长再进战才算新一场（消失脱战仅约2秒）

-- ============================================================
-- 推荐失败熔断 + 真实CD硬门控：
-- 2026-08-18 v6探测实锤 C_Container.GetItemCooldown(itemID) 可用，
-- 药在CD中直接拒推（跨/reload、覆盖共享冷却类别）；
-- 背包消耗验证熔断保留作为API缺失/宏失效时的兜底。
-- ============================================================
local recSeat = nil                  -- 当前待验证推荐的席位
local recTime = 0
local recLast = 0                    -- 本次推荐时间
local recBag = 0                     -- 推荐时背包数量快照
local recSkipUntil = 0               -- 失败后停推截止时间
local bagUsedSeen = false            -- 背包消耗兑底闩：确认喝过但buff检测错乱时防重复推荐
-- 临死倾泻直推路径（绕过状态机）独立熔断
local directRecTime = 0
local directRecBag = 0
local directSkipUntil = 0

--- 推荐闸门：真实CD硬门控优先；首次调用记录快照并返席位；验证窗口内持续返席位；
--- 超时仍未消耗判为宏空转，停推 REC_SKIP_SEC 后自愈
local function GateRecommend(seat, itemID)
    if (CS:ItemCountCached(itemID) or 0)<=0 then PM.combatReason="背包无药" return nil end
    if bagUsedSeen or combatPotionUsed then PM.combatReason="已使用" return nil end
    local now = GetTime()
    if now < recSkipUntil then PM.combatReason="暂缓重试" return nil end
    -- 真实CD硬门控：药在CD中直接拒推，不消耗跟踪状态（API缺失时返nil自动跳过）
    local realCD = CS and CS.GetBagItemCD and CS:GetBagItemCD(itemID)
    if realCD and realCD > 0 then
        PM.combatReason="冷却中"
        if recSeat==seat and realCD>2 then combatPotionUsed=true end
        recSeat = nil
        return nil
    end
    if recSeat == seat then
        if (CS:ItemCountCached(itemID) or 0) < recBag then
            -- 已消耗：闩定交给 buff/背包检测，这里清跟踪并记兑底闩
            recSeat = nil
            bagUsedSeen,combatPotionUsed = true,true
            return nil
        end
        -- 只累计连续推荐时间。角色离开近战、切换时机或跨过爆发窗后可重新尝试。
        if now-recLast>1 then recTime=now end
        recLast=now
        if now - recTime >= REC_VERIFY_SEC then
            recSeat = nil
            recSkipUntil = now + REC_SKIP_SEC
            if LiuyueChrono.DebugLog then
                LiuyueChrono:DebugLog("POTION", "药水推荐失败(背包无消耗,物品可能在CD) → 停推%.0fs", REC_SKIP_SEC)
            end
            return nil
        end
        return seat  -- 验证窗口内继续展示，等玩家按键
    end
    recSeat = seat
    recTime,recLast = now,now
    PM.combatReason="可按键喝药"
    recBag = CS:ItemCountCached(itemID) or 0
    return seat
end

-- Buff事件追踪（权威判定药水使用状态）
-- ============================================================
-- 速度药水 spellID: 33902 (WLK速度药水) / 2379 (旧版)
-- 使用多个ID兼容不同版本（实测：buff效果ID速度药水=53908/狂野魔法=53909/狂野魔精=1282971/不灭=53762；
-- 旧值33902/2379是物品ID不是buff效果ID，导致buff永远检测不到、闩定失效）
-- 不灭药水 buff=坚不可摧(53762)已实测补入（OSHCDM BuffData 亦登记 53762=坚不可摧药水，佐证）；
-- 背包消耗检测(IsCombatPotionUsed 比对进战快照)仍保留作 UnitAura 字段错乱时的兜底
local SPEED_POTION_IDS = {53908, 53909, 33902, 2379, 1282971, 53762}

-- WLK药水物品ID（当前环境实测确认）：速度40211/狂野魔法40212/不灭40093/狂野魔精药水20007
local POTION_ITEM_IDS = { speed = 40211, wild_magic = 40212, indestructible = 40093, wild_elixir = 20007 }
-- 药水推荐席位：按配置选对应宏席位（宏已不绑药水，席位即喝药动作本身）
-- 席位号：速度-205/狂野魔法-219/不灭-221/狂野魔精-222（-206暗影步锁喉、-220冲动宏已占用，避开）
local POTION_SEATS = { speed = -205, wild_magic = -219, indestructible = -221, wild_elixir = -222 }
-- 按当前「战斗中药水」配置返回对应物品ID（未配置时默认速度药水）
local function GetConfiguredPotionID()
    return POTION_ITEM_IDS[LiuyueChrono:GetConfig("combatPotion") or ""] or 40211
end

--- 按配置返回喝药席位（白名单：无效/未配置返 nil 不喝，fail-safe）
function PM:GetPotionSeat(potionType)
    return POTION_SEATS[potionType]
end

--- 按药水类型返回物品ID（供各专精查表，替代硬编码二元判断；未知类型默认速度40211）
function PM:GetPotionItemID(potionType)
    return POTION_ITEM_IDS[potionType] or 40211
end

-- 战前的物品确认独立于战斗药水。没有看到实际消耗时，不把图标出现视为已喝。
local prepItem, prepCount, prepAt, lastFlaskCheck, flaskActive
local flaskIDs = { [53760]=true, [53758]=true, [54212]=true, [53752]=true }
function PM:FlaskReady()
    if not LiuyueChrono:GetConfig("potionRequireFlask") then return true end
    local now = GetTime()
    if not lastFlaskCheck or now-lastFlaskCheck >= 2 then
        lastFlaskCheck, flaskActive = now, false
        if UnitBuff then
            for i=1,40 do
                local name,_,_,_,_,_,_,_,_,id=UnitBuff("player",i)
                if not name then break end
                if flaskIDs[id] or name:find("合剂",1,true) or name:find("^Flask of ") then
                    flaskActive = true
                    break
                end
            end
        end
    end
    return flaskActive
end

local function preMode()
    local mode=LiuyueChrono:GetConfig("prepPotionMode")
    return (mode=="late" or mode=="window") and mode or "target"
end

function PM:PullTime()
    local pp=LiuyueChrono.Prepull
    if not pp or not pp.Remain or preMode()=="target" or LiuyueChrono:GetConfig("autoCombatPotion")==false
        or not self:GetPotionSeat(LiuyueChrono:GetConfig("preCombatPotion")) then return 0 end
    return pp:Remain()
end

function PM:UntargetedPull()
    if not LiuyueChrono:GetConfig("prepPotionNoTarget") or UnitExists("target")
        or self:PullTime()<=0 or UnitAffectingCombat("player") then return false end
    local source=LiuyueChrono.Prepull:Source()
    if source~="countdown" and source~="manual" then return false end
    if LiuyueChrono._currentSpecKey=="subtlety" and LiuyueChrono.currentEncounterID==749 then return false end
    if not (IsInRaid and IsInRaid() and IsInInstance and IsInInstance()) then return false end
    return select(2,IsInInstance())=="raid" and not (IsEncounterInProgress and IsEncounterInProgress())
end

local function confirmPrep()
    if not prepItem then return end
    local cd=CS.GetBagItemCD and CS:GetBagItemCD(prepItem)
    if (cd and cd>2) or (CS:ItemCountCached(prepItem) or 0)<prepCount then
        prePotUsed, prePotTime, prepItem=true, GetTime(), nil
    end
end

local function skipPull(reason)
    PM.preSeat,PM.preReason=nil,reason
    return nil
end

function PM:StatusLine()
    local mode=preMode()
    local left=self:PullTime()
    local pre=LiuyueChrono:GetConfig("preCombatPotion")
    local combat=LiuyueChrono:GetConfig("combatPotion")
    local function item(k)
        local id=POTION_ITEM_IDS[k]
        if not id then return "关闭" end
        return string.format("%s×%d 冷却%.1f秒",GetItemInfo(id) or id,CS:ItemCountCached(id) or 0,
            CS:GetBagItemCD(id) or 0)
    end
    return string.format("战前 %s  %s  倒数%.1f秒  %s  |  战斗 %s  %s",
        item(pre),mode=="target" and "按目标" or mode=="late" and "末段" or "倒数期间",left,
        prePotUsed and "已使用" or self.preReason or "未检查",item(combat),
        combatPotionUsed and "已使用" or self.combatReason or "未检查")
end

local potionFrame = CreateFrame("Frame")
potionFrame:RegisterEvent("UNIT_AURA")
potionFrame:RegisterEvent("PLAYER_REGEN_ENABLED")   -- 脱战
potionFrame:RegisterEvent("PLAYER_REGEN_DISABLED")  -- 进战
potionFrame:SetScript("OnEvent", function(self, event, unit)
    if event == "PLAYER_REGEN_ENABLED" then
        -- 脱战：只记时刻，不清药水闩定——消失会导致短暂脱战，
        -- 若在此清空 combatPotionUsed/快照，闩定会丢失导致药水宏反复推荐卡死
        lastCombatTime = -1
        lastOocTime = GetTime()
    elseif event == "PLAYER_REGEN_DISABLED" then
        -- 进战：脱战时长区分新战斗与消失连招续战
        confirmPrep()
        -- 进战前的药水增益可能晚一帧才到，不能占掉战斗药水。
        PM.pullEdge=prepAt and GetTime()-prepAt<1.5 and GetTime()+1 or nil
        PM.edgeItem=PM.pullEdge and prepItem or nil
        prepItem,prepAt=nil,nil
        PM.preSeat,PM.combatReason=nil,nil
        if lastOocTime == 0 or (GetTime() - lastOocTime) > OOC_NEW_FIGHT_SEC then
            -- 真正新战斗：重置闩定，重拍快照（战前偷药已扣除，不会误判）
            combatPotionUsed = false
            potionBuffActive = prePotUsed and potionBuffActive or false
            prePotUsed = false          -- 新战斗允许再次战前偷药（偷药发生在进战前，此处清不影响本场）
            bagUsedSeen = false
            recSeat = nil               -- 清推荐熔断：新战斗共享CD大概率已转好
            recSkipUntil = 0
            directRecTime = 0
            directSkipUntil = 0
            combatStartPotionCount = CS:ItemCountCached(GetConfiguredPotionID()) or 0
        elseif not combatStartPotionCount then
            -- 短暂脱战续战：保留闩定，仅补快照
            combatStartPotionCount = CS:ItemCountCached(GetConfiguredPotionID()) or 0
        end
        lastOocTime = 0
    elseif event == "UNIT_AURA" and unit == "player" then
        lastFlaskCheck=nil
        -- 检测速度药水buff
        local found = false
        for _, spellID in ipairs(SPEED_POTION_IDS) do
            local name = GetSpellInfo(spellID)
            if name then
                local dur = CS:GetBuff("player", spellID, "HELPFUL|PLAYER")
                if dur and dur > 0 then
                    found = true
                    if not potionBuffActive then
                        potionBuffGainTime = GetTime()
                    end
                    break
                end
            end
        end
        -- buff出现 → 标记已使用
        if found and not potionBuffActive then
            potionBuffActive = true
            if UnitAffectingCombat("player") and not (PM.pullEdge and GetTime()<=PM.pullEdge and not recSeat) then
                combatPotionUsed = true
            else
                prePotUsed = true
                prePotTime = GetTime()
            end
        elseif not found and potionBuffActive then
            potionBuffActive = false
        end
    end
end)

-- ============================================================
-- 公开API
-- ============================================================

--- 是否有速度药水buff
function PM:HasPotionBuff()
    return potionBuffActive
end

--- 战斗中药水是否已使用
-- 双来源：buff检测（UNIT_AURA）+ 背包消耗检测（数量比进战快照少=真喝过，
-- UnitAura字段错乱时buff检测失效，背包计数兜底）
-- 等待开怪前最后一按的背包更新，避免延迟扣除占掉战斗药水名额。
function PM:OnPullEdge()
    if not self.pullEdge then return false end
    if GetTime()<=self.pullEdge+1 and self.edgeItem and self.edgeItem==GetConfiguredPotionID() and not recSeat and combatStartPotionCount then
        combatStartPotionCount=math.min(combatStartPotionCount,CS:ItemCountCached(self.edgeItem) or combatStartPotionCount)
    end
    if GetTime()<=self.pullEdge then return true end
    self.pullEdge,self.edgeItem=nil,nil
    return false
end

function PM:IsCombatPotionUsed()
    if self:OnPullEdge() then return combatPotionUsed end
    if not combatPotionUsed and combatStartPotionCount then
        local now = CS:ItemCountCached(GetConfiguredPotionID()) or 0
        if now < combatStartPotionCount then
            combatPotionUsed = true
            potionBuffActive = true
        end
    end
    return combatPotionUsed
end

--- 外部标记本场已喝战斗药水（Rotation通过背包数量变化判定消耗后调用；
--- UnitAura字段位置错乱时buff检测可能失效，此接口作为权威闩定来源）
function PM:MarkCombatPotionUsed()
    potionBuffActive = true
    combatPotionUsed = true
end

--- 战前偷药是否已使用
function PM:IsPrePotUsed()
    return prePotUsed
end

--- 完全重置（切换专精/重载时调用）
function PM:ResetAll()
    potionBuffActive = false
    potionBuffGainTime = 0
    combatPotionUsed = false
    prePotUsed = false
    prePotTime = 0
    prepItem,prepAt,combatStartPotionCount=nil,nil,nil
    self.preReason,self.combatReason,self.pullEdge,self.preSeat,self.edgeItem=nil,nil,nil,nil,nil
    lastCombatTime = -1
    recSeat = nil
    recSkipUntil = 0
    bagUsedSeen = false
    directRecTime = 0
    directSkipUntil = 0
end

-- ============================================================
-- 战前偷药判定（脱战阶段，战斗t<0）
-- ============================================================
-- 规则：
--   选了起手药水 → 无论几星/是否潜行起手都推荐（用户确认：0星没潜行也要偷药）
--   已喝过 → 不推荐
--   EstTotalT < 30s → 不偷（战斗太短不划算）
-- ============================================================
function PM:CheckPreCombatPotion(params)
    local seat=POTION_SEATS[params.potionType]
    if not seat or LiuyueChrono:GetConfig("autoCombatPotion")==false then return skipPull("已关闭") end
    if params.inCombat or UnitAffectingCombat("player") then return skipPull("已进战") end
    if (params.EstTotalT or 999)<30 then return skipPull("预计战斗过短") end
    local now=GetTime()
    local mode=preMode()
    if mode~="target" then
        local left=self:PullTime()
        if left<=0 then return skipPull("等待倒数") end
        local lead=math.max(0.5,math.min(5,tonumber(LiuyueChrono:GetConfig("prepPotionLead")) or 1.2))
        if mode=="late" and left>lead then return skipPull("尚未到喝药时间") end
        if (UnitCastingInfo and UnitCastingInfo("player")) or (UnitChannelInfo and UnitChannelInfo("player")) then
            return skipPull("正在预读或引导")
        end
    end
    local burst=LiuyueChrono.V2 and LiuyueChrono.V2.Burst
    if burst and not burst:AllowedOnTarget() and not self:UntargetedPull() then return skipPull("目标限制") end
    if not self:FlaskReady() then return skipPull("没有合剂") end
    confirmPrep()
    if prePotUsed and now-prePotTime>=60 and not potionBuffActive then prePotUsed=false end
    if prePotUsed or potionBuffActive then return skipPull("药水已使用或增益仍在") end
    local item=POTION_ITEM_IDS[params.potionType]
    local count=CS:ItemCountCached(item) or 0
    if count<=0 then return skipPull("背包没有该药水") end
    if CS.GetBagItemCD and (CS:GetBagItemCD(item) or 0)>0 then return skipPull("药水冷却中") end
    prepItem,prepCount,prepAt=item,count,now
    self.preSeat,self.preReason=seat,"可按键喝药"
    return seat
end

--- 临死倾泻直推药水闸门（该路径绕过状态机，需独立熔断；调用方已保证3秒间隔，
--- 故再次进入即代表上次推荐未消耗=失败）
function PM:DirectPotionGate(itemID)
    if LiuyueChrono:GetConfig("autoCombatPotion")==false or LiuyueChrono:GetConfig("potion2Mode")=="none"
        or not self:FlaskReady() or self:OnPullEdge() then return false end
    local burst = LiuyueChrono.V2 and LiuyueChrono.V2.Burst
    if burst and not burst:AllowedOnTarget() then return false end
    local now = GetTime()
    if now < directSkipUntil then return false end
    -- 真实CD硬门控：药在CD中直接拒绝直推（API缺失时返nil自动跳过）
    local realCD = CS and CS.GetBagItemCD and CS:GetBagItemCD(itemID)
    if realCD and realCD > 0 then return false end
    if directRecTime > 0 and (CS:ItemCountCached(itemID) or 0) >= directRecBag then
        -- 上次推荐未消耗 → 物品在CD → 停推自愈
        directRecTime = 0
        directSkipUntil = now + REC_SKIP_SEC
        if LiuyueChrono.DebugLog then
            LiuyueChrono:DebugLog("POTION", "临死倾泻药水推荐失败(背包无消耗,物品可能在CD) → 停推%.0fs", REC_SKIP_SEC)
        end
        return false
    end
    directRecTime = now
    directRecBag = CS:ItemCountCached(itemID) or 0
    return true
end

-- ============================================================
-- 战斗内第二瓶药水（简化规则，用户定案）
-- ============================================================
-- 前置：Boss战 + 本场未喝过 + 身上无药水效果（combatPotionUsed / potionBuffActive）
-- 兜底：Boss血量≤15% → 无视舞立即喝（保留）；临死倾泻直推另走 DirectPotionGate
-- 主规则：Boss血量≤40% + 和暗影之舞一起开——舞CD好即将开(领先一瞬)或舞已激活中即喝，
--         不做提前预判，贴着舞喝；速度药水15秒完整覆盖舞8秒。
-- 已移除：饰品同步 / 斩杀同步 / 触发buff加速 / 多级等待熔断 / 时间溢出兜底。
-- 返回药水席位（速度-205 / 狂野魔法-219 等）或 nil（不喝）
-- ============================================================

function PM:CheckCombatPotion(params)
    self.combatReason="等待时机"
    if not POTION_SEATS[params.potionType] or LiuyueChrono:GetConfig("potion2Mode")=="none"
        or LiuyueChrono:GetConfig("autoCombatPotion")==false then self.combatReason="已关闭" return nil end
    if self:OnPullEdge() then self.combatReason="确认战前药水" return nil end
    -- 外部总开关（快捷设置「自动药水」）：关闭时战斗内药水停推
    local potionType = params.potionType         -- 通用设置：combatPotion
    local inBossFight = params.inBossFight
    local combatTime = params.combatTime
    local ShadowDanceCD = params.ShadowDanceCD
    local ShadowDanceDur = params.ShadowDanceDur
    local ShadowDanceAllowed = params.ShadowDanceAllowed
    local TrinketCD = params.TrinketCD           -- 主动饰品最短CD
    local TrinketDur = params.TrinketDur          -- 饰品buff剩余
    local HpPct = params.HpPct
    local CastWindow = params.CastWindow or 0.4
    local EstTotalT = params.EstTotalT or 999
    local F = params.EstExecuteTime or 999        -- 预估进斩杀剩余时间
    local seat = POTION_SEATS[potionType]          -- 席位按配置选，nil 时基础校验直接拦下
    local itemID = POTION_ITEM_IDS[potionType] or 40211  -- 推荐熔断的背包验证对象

    -- ===== 基础前置校验 =====
    if not seat then return nil end
    if not inBossFight then return nil end
    local burst = LiuyueChrono.V2 and LiuyueChrono.V2.Burst
    if burst and not burst:AllowedOnTarget() then return nil end
    -- 【11-14】只对首领目标用：打小怪不喝战斗药
    local APLx = LiuyueChrono.APL
    if APLx and APLx.IsTargetBossUnit then
        local okx, isBoss = pcall(APLx.IsTargetBossUnit, APLx)
        if okx and isBoss == false then return nil end
    end
    if combatPotionUsed then return nil end
    if potionBuffActive then return nil end

    -- 【11-14 用户定案】临死倾泻：Boss ≤30% 且第二瓶还没喝 → 立刻喝（优先于所有时机选项，除"不喝"）
    if not self:FlaskReady() then self.combatReason="没有合剂" return nil end
    local p2mPre = LiuyueChrono:GetConfig("potion2Mode") or "auto"
    -- 元素萨的火山窗口只影响智能档，实际冷却、背包与失败重试仍走统一校验。
    if params.elementalWindow and p2mPre=="auto" then return GateRecommend(seat,itemID) end
    if params.fireRacial then
        if p2mPre=="auto" or p2mPre=="burst" or (p2mPre=="open" and (combatTime or 0)>=1.5) then
            return GateRecommend(seat,itemID)
        end
        return nil
    end
    -- 冰 DK 的战斗药水不再塞进开墙宏。手动时机不受通用 30% 倾泻覆盖。
    if params.frostDK then
        local use = p2mPre=="open" and (combatTime or 0)>=1.5
            or p2mPre=="execute" and HpPct<=20
            or p2mPre=="burst" and (ShadowDanceDur or 0)>0
            or p2mPre=="auto" and ((ShadowDanceDur or 0)>0 or params.finish or HpPct<=DUMP_HP_THRESHOLD)
        if use then return GateRecommend(seat,itemID) end
        return nil
    end
    if p2mPre ~= "none" and HpPct and HpPct <= DUMP_HP_THRESHOLD then
        if LiuyueChrono.DebugLog then
            LiuyueChrono:DebugLog("POTION", "临死倾泻：Boss %.1f%% ≤ %d%% → 喝掉第二瓶", HpPct, DUMP_HP_THRESHOLD)
        end
        return GateRecommend(seat, itemID)
    end

    -- ===== 【11-14】用户可选「第二瓶时机」（通用设置 → 消耗品）=====
    --   auto     智能（默认，参考插件口径）：短战跟第二轮爆发 / 长战留斩杀 / ≤15% 紧急
    --   burst    只跟爆发：第二轮爆发就喝，不等斩杀
    --   execute  只等斩杀：留到斩杀线（无斩杀线的专精等同 burst）
    --   open     起手就喝：进战后立刻喝（不等窗口，适合短轴/竞速）
    --   none     不喝战斗药
    local p2m = LiuyueChrono:GetConfig("potion2Mode") or "auto"
    if p2m == "none" then return nil end
    local bAllowed0 = (ShadowDanceAllowed == true) or (params.bfSync == true)
    local bActive0  = (ShadowDanceDur or 0) > 0 or (params.BladeFlurryDur or 0) > 0
    local bReady0   = (ShadowDanceCD or 999) <= POTION_DANCE_CD or (params.BladeFlurryCD or 999) <= POTION_DANCE_CD
    local B0 = bAllowed0 and (bActive0 or bReady0)
    if p2m == "open" then
        -- 起手就喝：进战 1.5 秒内（避开开怪瞬间的读条/位移）
        if (combatTime or 0) >= 1.5 or combatTime == nil then return GateRecommend(seat, itemID) end
        return nil
    end
    if p2m == "burst" then
        if B0 then return GateRecommend(seat, itemID) end
        return nil
    end
    if p2m == "execute" then
        local ep = params.executePct
        if ep and HpPct <= ep then return GateRecommend(seat, itemID) end
        if B0 then return GateRecommend(seat, itemID) end
        return nil
    end

    -- ===== 兜底：Boss血量≤15% 紧急喝（最高优先级，无视舞，保留）=====
    if HpPct <= EMERGENCY_HP_THRESHOLD then
        if LiuyueChrono.DebugLog then
            LiuyueChrono:DebugLog("POTION", "兜底：Boss血量%.1f%% ≤ 15%% → 紧急喝药", HpPct)
        end
        return GateRecommend(seat, itemID)
    end

    -- ===== 通用爆发锚 B：各专精把"主爆发窗"映射到 ShadowDance*/BladeFlurry* 参数 =====
    -- （元素萨/恶魔术/惩戒骑等已把各自爆发CD/持续塞进 ShadowDance*，剑舞敏用 BladeFlurry*，口径统一）
    local bAllowed = (ShadowDanceAllowed == true) or (params.bfSync == true)
    local bActive  = (ShadowDanceDur or 0) > 0 or (params.BladeFlurryDur or 0) > 0
    local bReady   = (ShadowDanceCD or 999) <= POTION_DANCE_CD or (params.BladeFlurryCD or 999) <= POTION_DANCE_CD
    local B = bAllowed and (bActive or bReady)

    local executePct  = params.executePct    -- 斩杀线%(nil=无斩杀专精)：武器/狂暴/冰/邪DK=20、痛苦/恶魔=25、敏锐=35
    local executeGate = params.executeGate   -- 斩杀窗额外门控(敏锐贼=伺机待发&影舞就绪)；nil=无门控

    -- ===== 形状N(无斩杀)：跟第二轮爆发喝 =====
    if not executePct then
        if B then
            if LiuyueChrono.DebugLog then
                LiuyueChrono:DebugLog("POTION", "无斩杀：跟第二轮爆发喝药")
            end
            return GateRecommend(seat, itemID)
        end
        return nil
    end

    -- ===== 有斩杀专精 =====
    if HpPct <= executePct then
        -- 进斩杀即喝(用户定案)；有门控则门控满足才喝，门控未满足但爆发窗在也喝(兜底不憋死)
        if executeGate == nil or executeGate == true or B then
            if LiuyueChrono.DebugLog then
                LiuyueChrono:DebugLog("POTION", "斩杀阶段：HP%.1f%%<=%.0f%% → 喝药 (gate=%s B=%s)", HpPct, executePct, tostring(executeGate), tostring(B))
            end
            return GateRecommend(seat, itemID)
        end
        return nil  -- 斩杀内但门控未就绪且无爆发窗：等门控
    else
        -- 未进斩杀：长战斗(预估>=2分半)留药等斩杀；短战斗跟第二轮爆发
        if EstTotalT >= ExecHoldMinT() then return nil end
        if B then
            if LiuyueChrono.DebugLog then
                LiuyueChrono:DebugLog("POTION", "短战斗打不到斩杀：跟第二轮爆发喝药 (EstTotalT=%.0f<%.0f)", EstTotalT, ExecHoldMinT())
            end
            return GateRecommend(seat, itemID)
        end
        return nil
    end
end
