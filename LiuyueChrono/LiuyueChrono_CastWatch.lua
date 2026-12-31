-- ============================================================
-- 读条观察（CastWatch，2026-11-03）
--
-- 借鉴「维扎克斯离目标打断」的经验（APL:GetVezaxNameKickSeat / vezaxFlameCastTime）：
--   靠 COMBAT_LOG_EVENT_UNFILTERED 的 SPELL_CAST_START 感知读条——**与当前目标、
--   boss 令牌、姓名板都无关**（维扎克斯不在任何单位帧也能抓到它读条）。
--
-- 用途：米米尔隆 P4 三部件合体，玩家目标在胸部 VX-001，脚部（巨兽二型）读「震荡冲击」，
--   UnitCastingInfo 扫不到时，靠本模块的 CLEU 时间戳仍能算出剩余读条时间，
--   让「剩 2 秒斗篷 / 剩 1 秒消失」的躲避窗口照常触发。
--
-- API：
--   CW:Register(name, castTime)        登记关心的技能名（BossStrats.dodgeCasts 自动登记）
--   CW:Remain(name)                    剩余秒数（未在读条返回 0）
--   CW:Elapsed(name)                   已进行秒数
--   CW:Total(name)                     读条总时长（登记的 castTime，缺省 3 秒）
--   CW:IsCasting(name, minRemain)      是否在读条（可要求剩余 >= 阈值）
--   CW:Diagnose()                      诊断列表
--
-- 说明：3.3.5 的 CLEU 不提供读条时长，所以时长来自「登记表」；同一技能不同 BOSS
--   读条长短差别大时，按名字登记不同 castTime 即可（后登记覆盖先登记）。
-- ============================================================
local _, LiuyueChrono = ...

local CW = {}
LiuyueChrono.CastWatch = CW

local DEFAULT_CAST_TIME = 3.0
local STALE_SECONDS = 30

local reg = {}       -- name -> castTime
local seen = {}      -- name -> { start = GetTime(), dur = castTime }

-- ============================================================
-- 玩家施法成功计数（2026-11-03）
--   用途：冰法 2+1 的「垫箭计数」改成事件驱动——轮询 casting 边沿会因
--   施法队列（两发之间没有可观测空闲）、技能名不匹配、掉帧而漏计，
--   一漏就晚一步插 +1，表现为偶发 3+1。
--   这里用 CLEU 的 SPELL_CAST_SUCCESS（source = 玩家）精确计数。
-- ============================================================
local playerCasts = {}   -- spellID -> 累计成功次数

function CW:PlayerCastCount(spellID)
    if not spellID then return 0 end
    return playerCasts[spellID] or 0
end

function CW:PlayerCastReset(spellID)
    if spellID then playerCasts[spellID] = 0 else playerCasts = {} end
end

function CW:Register(name, castTime)
    if type(name) ~= "string" or name == "" then return end
    reg[name] = tonumber(castTime) or reg[name] or DEFAULT_CAST_TIME
end

function CW:RegisterAll(list, castTime)
    if type(list) ~= "table" then return end
    for _, n in ipairs(list) do self:Register(n, castTime) end
end

-- 从 BossStrats 的 dodgeCasts 自动登记（幂等；BossStrats 在本文件之后加载，登录时调用）
function CW:SyncFromBossStrats()
    local BS = LiuyueChrono.BossStrats
    local all = BS and BS.Strategies
    if type(all) ~= "table" then return 0 end
    local n = 0
    for _, st in pairs(all) do
        if type(st) == "table" and type(st.dodgeCasts) == "table" then
            for _, dc in ipairs(st.dodgeCasts) do
                if type(dc) == "table" and dc.castName then
                    self:Register(dc.castName, dc.castTime or st.dodgeCastTime)
                    n = n + 1
                end
            end
        end
    end
    return n
end

function CW:IsWatched(name)
    return reg[name] ~= nil
end

local function prune(now)
    for k, v in pairs(seen) do
        if (now - v.start) > STALE_SECONDS then seen[k] = nil end
    end
end

function CW:Elapsed(name)
    local s = seen[name]
    if not s then return 0 end
    local now = GetTime()
    if (now - s.start) > STALE_SECONDS then seen[name] = nil; return 0 end
    return now - s.start
end

function CW:Total(name)
    local s = seen[name]
    if s then return s.dur end
    return reg[name] or DEFAULT_CAST_TIME
end

function CW:Remain(name)
    local s = seen[name]
    if not s then return 0 end
    local left = s.dur - (GetTime() - s.start)
    return left > 0 and left or 0
end

function CW:IsCasting(name, minRemain)
    local r = self:Remain(name)
    if r <= 0 then return false end
    return r >= (tonumber(minRemain) or 0)
end

function CW:Clear(name)
    if name then seen[name] = nil else seen = {} end
end

function CW:Diagnose()
    local lines = {}
    local nReg, nAct = 0, 0
    for _ in pairs(reg) do nReg = nReg + 1 end
    local now = GetTime()
    for name, s in pairs(seen) do
        if (now - s.start) <= STALE_SECONDS then
            nAct = nAct + 1
            lines[#lines + 1] = string.format("· %s　进行 %.1fs / 共 %.1fs（剩 %.1fs）",
                name, now - s.start, s.dur, math.max(0, s.dur - (now - s.start)))
        end
    end
    if #lines == 0 then lines[#lines + 1] = "当前没有登记的技能在读条" end
    table.insert(lines, 1, string.format("登记 %d 个技能名，正在读条 %d 个", nReg, nAct))
    return lines
end

-- ============================================================
-- CLEU 监听：只认「已登记」的技能名，零分配快速路径
-- ============================================================
-- 只处理可观测的机制，未启用计时条时不创建额外提示或刷新任务。
local signals={
    [30115]={657,15688,"牺牲 · 留意恶魔之链",4},
    [30004]={658,16524,"烈焰花环 · 准备停步",5},
    [29973]={658,16524,"奥爆 · 远离首领",10},
    [30616]={651,17257,"冲击新星 · 注意点盒",6},
    [36922]={662,17225,"低沉咆哮 · 注意恐惧",4},
    [33654]={650,19044,"碎裂 · 分散",1},
    [30852]={661,15690,"暗影新星 · 远离王子",2},
}
local function signal(enc, event, src, dst, spell, extra)
    if event=="SPELL_INTERRUPT" then
        if CW.hintSpell==extra and CW.hintSource==dst then CW.hintText=nil end
        return
    end
    if event=="SPELL_AURA_REMOVED" then
        if CW.hintSpell==spell and CW.hintTarget==dst then CW.hintText=nil end
        return
    end
    if enc and enc>=100000 then enc=enc-100000 end
    local text,seconds
    if event=="SPELL_AURA_APPLIED" then
        if spell==29946 and enc==658 and dst==UnitGUID("player") then
            text,seconds="烈焰花环 · 不要移动",20
        elseif spell==30115 and enc==657 and src and src:match("%-15688%-%x+$") then
            text,seconds="牺牲 · 优先救人",12
        end
    elseif event=="SPELL_CAST_START" then
        local info=signals[spell]
        if not info or info[1]~=enc or not src or not src:match("%-"..info[2].."%-%x+$") then return end
        if CW.hintSpell==29946 and CW.hintText and GetTime()<CW.hintUntil then return end
        text,seconds=info[3],info[4]
    elseif spell==CW.hintSpell and src==CW.hintSource and not CW.hintTarget then
        CW.hintText=nil
    end
    if not text then return end
    local bs=LiuyueChrono.BossStrats
    local rule=bs and bs.GetStrategy and bs:GetStrategy(nil,enc)
    if not rule or not rule.p7Map or (GetInstanceInfo and select(8,GetInstanceInfo())~=rule.p7Map) then return end
    CW.hintSpell,CW.hintSource,CW.hintText,CW.hintUntil=spell,src,text,GetTime()+seconds
    CW.hintTarget=event=="SPELL_AURA_APPLIED" and dst or nil
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")
frame:RegisterEvent("ENCOUNTER_START")
frame:RegisterEvent("ENCOUNTER_END")
frame:RegisterEvent("PLAYER_REGEN_DISABLED")
frame:RegisterEvent("PLAYER_REGEN_ENABLED")
frame:SetScript("OnEvent", function(_, event)
    if event == "ENCOUNTER_START" or event == "ENCOUNTER_END" or event == "PLAYER_REGEN_ENABLED" then
        CW.aranBlastEnd, CW.dodgeVanishAt, CW.aranCaster = nil, nil, nil
        CW.princeNovaEnd, CW.princeCaster, CW.gruulShatterEnd, CW.gruulCaster = nil, nil, nil, nil
        CW.boneRainUntil, CW.attumenMounted, CW.magtheridonActive = nil, nil, nil
        CW.hintText, CW.hintSpell, CW.hintTarget, CW.boneRainSource = nil, nil, nil, nil
        CW.headGUID, CW.headSince = nil, nil
        CW.combatShatterAt, CW.spreeCooldown, CW.mimironAssembled, CW.operaPair = nil, nil, nil, nil
        if event == "ENCOUNTER_END" then return end
        CW:Clear()
        CW:PlayerCastReset()
        return
    end
    if event ~= "COMBAT_LOG_EVENT_UNFILTERED" then return end
    if not CombatLogGetCurrentEventInfo then return end

    local _,subEvent,_,src,_,_,_,dst,_,_,_,sid,_,_,extra=CombatLogGetCurrentEventInfo()
    if CW.boneRainSource and (subEvent=="SWING_DAMAGE" or subEvent=="SWING_MISSED")
        and src==CW.boneRainSource then
        CW.boneRainUntil,CW.boneRainSource=nil,nil
    end
    if (subEvent=="SPELL_AURA_APPLIED" or subEvent=="SPELL_AURA_REMOVED") and (sid==30115 or sid==29946) then
        signal(LiuyueChrono.currentEncounterID,subEvent,src,dst,sid)
        return
    end
    -- 只处理三种：开始 / 成功 / 被打断或失败（后两者用于提前清标记）
    if subEvent ~= "SPELL_CAST_START" and subEvent ~= "SPELL_CAST_SUCCESS"
        and subEvent ~= "SPELL_CAST_FAILED" and subEvent ~= "SPELL_INTERRUPT" then return end
    if signals[sid] or (CW.hintText and subEvent=="SPELL_INTERRUPT") then
        signal(LiuyueChrono.currentEncounterID,subEvent,src,dst,sid,extra)
    end

    local info = { CombatLogGetCurrentEventInfo() }
    -- 只记录首领本人的实际施法。在战斗贼循环中另核验地图、目标和距离。
    if subEvent == "SPELL_CAST_SUCCESS" then
        local source, sid = info[5], info[12]
        if sid == 37098 and (source == "夜之魇" or source == "Nightbane") then
            CW.boneRainUntil = GetTime() + 18
            CW.boneRainSource=src
        elseif sid == 29799 and (source == "午夜" or source == "猎手阿图门") then
            CW.attumenMounted = true
        elseif source == "玛瑟里顿" and (sid == 30619 or sid == 30616) then
            CW.magtheridonActive = true
        end
    end
    -- 没有首领单位帧时用战斗日志补读条。打断事件中施法者在目标栏。
    local bs = LiuyueChrono.BossStrats
    local interrupted = subEvent == "SPELL_INTERRUPT"
    local rule = bs and bs.DodgeBySpell and bs.DodgeBySpell[interrupted and info[15] or info[12]]
    if rule then
        if interrupted then
            if info[8] == CW[rule.casterKey] then CW[rule.endKey], CW[rule.casterKey] = nil, nil end
        elseif rule.sources[info[5]] then
            if subEvent == "SPELL_CAST_START" then
                CW[rule.endKey], CW[rule.casterKey] = GetTime() + rule.seconds, info[4]
            elseif info[4] == CW[rule.casterKey] then
                CW[rule.endKey], CW[rule.casterKey] = nil, nil
            end
        end
    end
    -- 标准零售 CLEU：9=法术名 10=法术ID ... ；兼容两种布局都试一遍
    local spellName = info[10]
    if type(spellName) ~= "string" then spellName = info[9] end

    -- 【A】玩家自身施法成功 → 计数（与 boss 危险读条名单无关，先处理再 return）
    if subEvent == "SPELL_CAST_SUCCESS" then
        local srcGUID = info[4]
        if srcGUID and UnitGUID("player") == srcGUID then
            local sid = tonumber(info[12]) or tonumber(info[11]) or tonumber(info[10]) or tonumber(info[9])
            if sid == 26889 or sid == 1857 or sid == 1856 then CW.dodgeVanishAt = GetTime() end
            if sid then playerCasts[sid] = (playerCasts[sid] or 0) + 1 end
            -- 距离推断（A 路）：对目标施法成功 → 记录"至少在该技能射程内"
            local U = LiuyueChrono.Util
            if U and U.NoteCastResult and sid then
                local _, _, _, _, _, maxR = GetSpellInfo(sid)
                U.NoteCastResult(info[6], true, (tonumber(maxR) or 0))
            end
        end
    elseif subEvent == "SPELL_CAST_FAILED" then
        local history=LiuyueChrono.ActionHistory
        if history and info[4] and info[4]==UnitGUID("player") and type(info[12])=="number" then
            history:Rejected(info[12],info[15])
        end
        -- 失败且原因是距离 → 记录"超出该技能射程"
        local U = LiuyueChrono.Util
        local sid = tonumber(info[12]) or tonumber(info[11]) or tonumber(info[10]) or tonumber(info[9])
        if U and U.NoteCastResult and sid then
            local msg = tostring(info[15] or "")
            if msg:find("距离", 1, true) or msg:find("range", 1, true) then
                U.NoteCastResult(info[6], false, nil)
            end
        end
    end

    if type(spellName) ~= "string" then return end
    if not reg[spellName] then return end

    local now = GetTime()
    if subEvent == "SPELL_CAST_START" then
        local dur = reg[spellName] or DEFAULT_CAST_TIME
        seen[spellName] = { start = now, dur = dur }
        prune(now)
    else
        seen[spellName] = nil
    end
end)

-- 登录后把 BossStrats 的 dodgeCasts 技能名登记进来（BossStrats 可能还没加载完，重试几次）
local tries = 0
local boot = CreateFrame("Frame")
boot:RegisterEvent("PLAYER_LOGIN")
boot:SetScript("OnEvent", function(self)
    local n = CW:SyncFromBossStrats()
    tries = tries + 1
    if n == 0 and tries < 5 then
        C_Timer.After(2, function() CW:SyncFromBossStrats() end)
    end
    self:UnregisterEvent("PLAYER_LOGIN")
end)
