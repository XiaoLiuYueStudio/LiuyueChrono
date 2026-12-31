-- ============================================================
-- LiuyueChrono V2 · BOSS 危险法术计时
--
-- 用途：
--   1) 爆发门控：危险读条期间禁止开爆发（供给 V2.Burst.dangerProbe）；
--   2) 供循环查询"这发读条什么时候落地"，用于决定是否读条/是否移动；
--   3) 诊断：当前目标在读什么、剩多久、算不算危险。
--
-- 数据来源：UNIT_SPELLCAST_* 事件（target/focus/bossN）+ 0.25s 兜底轮询，
--          读条结束时间用绝对时间存（endAt），剩余时间随 GetTime 自然衰减。
--
-- 危险名单默认空（不臆造职业技能），由数据层/专精按需注册：
--   V2.Boss:RegisterDanger(69076, { hold = 2.0, label = "骨风暴" })
--   V2.Boss:RegisterDanger("骨风暴", { hold = 2.0 })
-- 未注册的读条一律"不危险"，绝不误伤正常爆发。
-- ============================================================
local _, LiuyueChrono = ...

local V2 = LiuyueChrono.V2
if not V2 then return end

local Boss = {}
V2.Boss = Boss

local dangerByID = {}
local dangerByName = {}

-- 当前目标读条快照（复用同一张表，热路径不新建 table）
local cast = {
    active = false,
    name = nil,
    id = 0,
    remain = 0,
    duration = 0,
    interruptible = false,
    channel = false,
    endAt = 0,      -- 绝对结束时间（GetTime 口径）
    updatedAt = 0,
}

local holdUntil = 0     -- 危险窗口延长截止（读条结束后继续压制）
local holdReason = nil

local function now() return GetTime() end

-- ============================================================
-- 数据注册
-- ============================================================
function Boss:RegisterDanger(key, opts)
    if key == nil then return false end
    opts = opts or {}
    local entry = { hold = tonumber(opts.hold) or 2.0, label = opts.label }
    if type(key) == "number" then
        dangerByID[key] = entry
    else
        dangerByName[tostring(key)] = entry
    end
    return true
end

function Boss:UnregisterDanger(key)
    if type(key) == "number" then dangerByID[key] = nil else dangerByName[tostring(key)] = nil end
end

-- 从「BOSS 技能库」数据表注册危险读条（数据源：LiuyueChrono_BossAbilities.lua）
-- 规则：danger >= 2 且 **type == "cast"**（只收有读条动作的；instant/aura 抓不到，注册进去
--       只会把名单撑大、诊断里显示 364 条那种噪音）
-- hold = duration/cd（夹在 1~20 秒）
-- 覆盖：圣光之花明文的 127 个 BOSS 中 111 条可读条技能
function Boss:SyncFromAbilityData()
    local DB = LiuyueChrono.BossAbilities
    if not DB or not DB.bosses then return 0 end
    local cfg = V2:Config()
    if cfg.boss and cfg.boss.useAbilityData == false then return 0 end
    local n = 0
    -- 分类过滤（2026-11-02）：默认只登记「真正该让路」的四类
    local mode = (cfg.boss and cfg.boss.dangerCategories) or "key"
    local minLv = tonumber(cfg.boss and cfg.boss.dangerMinLevel) or 2
    local allow = { interrupt = true }
    if mode ~= "interrupt" then
        allow.movement, allow.tank_buster, allow.add = true, true, true
    end
    if mode == "all" then
        allow.raid_damage, allow.debuff, allow.enrage = true, true, true
    end
    for name, b in pairs(DB.bosses) do
        for _, a in ipairs(b.abilities or {}) do
            if a.id and a.id > 0 and (a.danger or 0) >= minLv and a.type == "cast"
                and allow[tostring(a.cat or "")] then
                -- hold 只取「读条时长」：旧口径 duration or cd 会把 61 秒 CD 当 20 秒压制
                local hold = tonumber(a.duration) or 2.5
                if hold < 1 then hold = 1 elseif hold > 6 then hold = 6 end
                if self:RegisterDanger(a.id, { hold = hold, label = tostring(name) .. ":" .. tostring(a.cat or "") }) then
                    n = n + 1
                end
            end
        end
    end
    if LiuyueChrono.DebugLog then
        LiuyueChrono:DebugLog("V2-BOSS", "从技能库注册危险读条 %d 条", n)
    end
    return n
end

-- 用户自建名单：把 LiuyueChronoCommunityDB.v2.boss.dangerNames 灌进危险表（幂等）
-- 交互入口：/lyc v2 danger <技能名>
function Boss:LoadUserDangerNames()
    local V2cfg = V2:Config()
    local list = V2cfg.boss and V2cfg.boss.dangerNames
    if type(list) ~= "table" then return 0 end
    local n = 0
    for i = 1, #list do
        local nm = list[i]
        if type(nm) == "string" and nm ~= "" and not dangerByName[nm] then
            self:RegisterDanger(nm, { hold = tonumber(V2cfg.boss.holdSeconds) or 1.5, label = "自定义" })
            n = n + 1
        end
    end
    return n
end

-- 新增/删除用户危险名单（返回 true=列表有变化）
function Boss:AddUserDanger(name)
    name = tostring(name or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if name == "" then return false end
    local cfg = V2:Config()
    cfg.boss.dangerNames = cfg.boss.dangerNames or {}
    for i = 1, #cfg.boss.dangerNames do
        if cfg.boss.dangerNames[i] == name then return false end
    end
    cfg.boss.dangerNames[#cfg.boss.dangerNames + 1] = name
    self:RegisterDanger(name, { hold = tonumber(cfg.boss.holdSeconds) or 1.5, label = "自定义" })
    return true
end

function Boss:RemoveUserDanger(name)
    name = tostring(name or ""):gsub("^%s+", ""):gsub("%s+$", "")
    local cfg = V2:Config()
    local list = cfg.boss.dangerNames
    if type(list) ~= "table" then return false end
    for i = #list, 1, -1 do
        if list[i] == name then
            table.remove(list, i)
            dangerByName[name] = nil
            return true
        end
    end
    return false
end

function Boss:UserDangerNames()
    local cfg = V2:Config()
    return cfg.boss and cfg.boss.dangerNames or {}
end

-- 从 BossStrats 的 dodgeCasts 派生危险名单（"读条即要躲"的技能天然就是危险法术）。
-- BossStrats 在本文件之后加载，所以调用点放在 PLAYER_LOGIN / ENCOUNTER_START（幂等）。
function Boss:SyncAll()
    local a = self:SyncFromBossStrats()
    return a
end

function Boss:SyncAll()
    local BS = LiuyueChrono.BossStrats
    local all = BS and BS.Strategies
    if type(all) ~= "table" then return 0 end
    local n = 0
    for _, st in pairs(all) do
        if type(st) == "table" and type(st.dodgeCasts) == "table" then
            for _, dc in ipairs(st.dodgeCasts) do
                if type(dc) == "table" and dc.castName and not dangerByName[dc.castName] then
                    self:RegisterDanger(dc.castName, {
                        hold = tonumber(dc.hold) or 1.5,
                        label = dc.bossName or st.name,
                    })
                    n = n + 1
                end
            end
        end
    end
    return n
end

local function lookupDanger(name, id)
    if id and id > 0 and dangerByID[id] then return dangerByID[id] end
    if name and dangerByName[name] then return dangerByName[name] end
    return nil
end

-- ============================================================
-- 读条读取
-- ============================================================
local function clearCast()
    cast.active = false
    cast.name = nil
    cast.id = 0
    cast.duration = 0
    cast.remain = 0
    cast.interruptible = false
    cast.channel = false
    cast.endAt = 0
    cast.updatedAt = now()
end

local function readCast(unit)
    local name, _, _, startTime, endTime, _, _, notInt = UnitCastingInfo(unit)
    if name and endTime then
        cast.active = true
        cast.channel = false
        cast.name = name
        cast.id = 0
        cast.duration = (endTime - startTime) / 1000
        cast.endAt = endTime / 1000
        cast.interruptible = (notInt ~= true)
        cast.updatedAt = now()
        return
    end
    local cname, _, _, cstart, cend, _, _, cnotInt = UnitChannelInfo(unit)
    if cname and cend then
        cast.active = true
        cast.channel = true
        cast.name = cname
        cast.id = 0
        cast.duration = (cend - cstart) / 1000
        cast.endAt = cend / 1000
        cast.interruptible = (cnotInt ~= true)
        cast.updatedAt = now()
        return
    end
    clearCast()
end

-- 供外部读（返回复用表，只读不要改）
function Boss:TargetCast()
    local t = now()
    -- 事件后超过 0.25s 再兜底轮询一次：捕捉"被打断/提前结束"以及换目标
    if (not cast.active) or (t - cast.updatedAt) > 0.25 then
        readCast("target")
    end
    if cast.active then
        local left = cast.endAt - t
        cast.remain = left > 0 and left or 0
        if left <= 0 then
            -- 读条窗口已过（引导/读条都算结束）
            clearCast()
        end
    end
    return cast
end

-- 目标读条剩余秒数（无读条返回 0）
function Boss:TargetCastRemain()
    local c = self:TargetCast()
    return c.active and c.remain or 0
end

-- ============================================================
-- 危险判定
-- ============================================================
function Boss:DangerRemain()
    local c = self:TargetCast()
    local t = now()
    if c.active and c.remain > 0.15 then
        local entry = lookupDanger(c.name, c.id)
        if entry then
            local left = c.remain + (entry.hold or 0)
            if t + left > holdUntil then
                holdUntil = t + left
                holdReason = entry.label or c.name
            end
            return left
        end
    end
    local left = holdUntil - t
    if left > 0 then return left end
    if holdUntil ~= 0 then holdUntil = 0; holdReason = nil end
    return 0
end

function Boss:IsDanger()
    return self:DangerRemain() > 0.5
end

function Boss:DangerReason()
    return holdReason
end

-- ============================================================
-- 事件
-- ============================================================
local CAST_EVENTS = {
    UNIT_SPELLCAST_START = true,
    UNIT_SPELLCAST_STOP = true,
    UNIT_SPELLCAST_FAILED = true,
    UNIT_SPELLCAST_INTERRUPTED = true,
    UNIT_SPELLCAST_CHANNEL_START = true,
    UNIT_SPELLCAST_CHANNEL_STOP = true,
}

local frame = CreateFrame("Frame")
frame:RegisterEvent("UNIT_SPELLCAST_START")
frame:RegisterEvent("UNIT_SPELLCAST_STOP")
frame:RegisterEvent("UNIT_SPELLCAST_FAILED")
frame:RegisterEvent("UNIT_SPELLCAST_INTERRUPTED")
frame:RegisterEvent("UNIT_SPELLCAST_CHANNEL_START")
frame:RegisterEvent("UNIT_SPELLCAST_CHANNEL_STOP")
frame:RegisterEvent("PLAYER_TARGET_CHANGED")
frame:RegisterEvent("ENCOUNTER_START")
frame:RegisterEvent("ENCOUNTER_END")
frame:RegisterEvent("PLAYER_LOGIN")
frame:SetScript("OnEvent", function(_, event, unit)
    if event == "PLAYER_LOGIN" then
        Boss:SyncAll()
        Boss:SyncFromAbilityData()
        Boss:LoadUserDangerNames()
        return
    end
    if event == "PLAYER_TARGET_CHANGED" then
        holdUntil = 0
        holdReason = nil
        readCast("target")
        if V2.Burst then V2.Burst:Invalidate() end
        return
    end
    if event == "ENCOUNTER_START" or event == "ENCOUNTER_END" then
        holdUntil = 0
        holdReason = nil
        clearCast()
        return
    end
    if not CAST_EVENTS[event] then return end
    local u = tostring(unit or "")
    if u == "target" or u == "focus" or u:find("^boss%d") then
        readCast("target")
        if V2.Burst then V2.Burst:Invalidate() end
    end
end)

-- 接到爆发门控：危险窗口内禁爆发
if V2.Burst then
    V2.Burst.dangerProbe = function() return Boss:IsDanger() end
end

-- ============================================================
-- 诊断
-- ============================================================
function Boss:Diagnose()
    local c = self:TargetCast()
    local lines = {}
    if c.active then
        lines[#lines + 1] = string.format("目标%s：%s（剩 %.1fs / 共 %.1fs，%s）",
            c.channel and "引导" or "读条", tostring(c.name), c.remain, c.duration,
            c.interruptible and "可打断" or "不可打断")
    else
        lines[#lines + 1] = "目标当前没有读条/引导"
    end
    local n = 0
    local names = {}
    for k in pairs(dangerByName) do
        n = n + 1
        if #names < 12 then names[#names + 1] = tostring(k) end
    end
    for _ in pairs(dangerByID) do n = n + 1 end
    lines[#lines + 1] = string.format("危险名单 %d 条；当前危险窗口：%s", n,
        self:IsDanger() and string.format("是（剩 %.1fs，%s）", self:DangerRemain(), tostring(self:DangerReason()))
        or "否")
    if #names > 0 then
        lines[#lines + 1] = "名单：" .. table.concat(names, "、") .. (n > #names and "…" or "")
    end
    -- 阶段推测（只读，数据来自 BOSS 技能库；没有数据就跳过）
    local P = LiuyueChrono.BossPhase
    if P and P.Diagnose then
        local ok, line = pcall(P.Diagnose, P)
        if ok and line then
            lines[#lines + 1] = line
        else
            lines[#lines + 1] = "阶段推测：调用失败"
        end
    else
        lines[#lines + 1] = "阶段推测：模块未加载（检查 TOC 是否含 LiuyueChrono_BossPhases.lua）"
    end
    return lines
end
