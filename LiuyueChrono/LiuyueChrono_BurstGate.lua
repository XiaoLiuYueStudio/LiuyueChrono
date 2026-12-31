-- ============================================================
-- 爆发门控（BurstGate）· 2026-11-02
--
-- 目的：把「哪些时候不爆发」收敛成一个查询，各职业爆发技能出手前查一次即可，
--       不用每个职业自己写 boss 规则。
--
-- 数据源：LiuyueChrono_BossAbilities 里带 burstBlock = N 的技能（圣光之花 1.03 明文）
--   · burstBlock = N 表示「这个技能开始/生效后 N 秒内不要爆发」
--   · 目前明文数据里共 9 条，属于少而致命的场景（免疫期/强制移动/护盾）
--
-- 用法：
--   local ok, remain, note = LiuyueChrono.BurstGate:ShouldBlock()
--   ok = true  → 现在别爆发；remain = 还要等几秒；note = 原因（中文技能备注）
--
-- 设计取舍：
--   · 只做**读取**，不改任何循环；接与不接由各职业自己决定
--   · 不猜冷却：只看"技能已经放出/正在读"这个事实 + burstBlock 秒数
--   · 未命中任何技能 → 立即返回 false（零开销，不缓存、不轮询）
-- ============================================================
local _, LiuyueChrono = ...

local G = {}
LiuyueChrono.BurstGate = G

local META = { source = "FOHL 1.03 burstBlock", version = 1 }
G.meta = META

-- spellID → { block = 秒数, note = 说明, boss = boss 名 }
local bySpell = {}
G.bySpell = bySpell

-- 当前生效中的窗口：spellID → 到期时间戳
local activeUntil = {}
-- 最近一次触发（给调试/UI 用）
local lastTrigger = { spellID = nil, name = nil, at = 0, block = 0 }

local built = false
local function Build()
    if built then return end
    built = true
    local D = LiuyueChrono.BossAbilities
    if not D or not D.bosses then return end
    for bossName, boss in pairs(D.bosses) do
        local abilities = boss.abilities
        if type(abilities) == "table" then
            for _, ab in ipairs(abilities) do
                local block = tonumber(ab.burstBlock)
                if block and block > 0 and ab.id then
                    bySpell[ab.id] = {
                        block = block,
                        note  = ab.note or ab.cat or "",
                        boss  = bossName,
                        cat   = ab.cat,
                    }
                end
            end
        end
    end
end

--- 是否有生效中的爆发禁止窗口
-- 返回：blocked(boolean), remain(秒), note(原因)
function G:ShouldBlock()
    Build()
    local now = GetTime and GetTime() or 0
    local worst, worstID = 0, nil
    for id, exp in pairs(activeUntil) do
        if exp > now then
            local remain = exp - now
            if remain > worst then worst, worstID = remain, id end
        elseif exp <= now then
            activeUntil[id] = nil          -- 顺手清理过期项（不额外占内存）
        end
    end
    if worst > 0 and worstID then
        local info = bySpell[worstID]
        return true, worst, info and info.note or nil
    end
    return false, 0, nil
end

--- 手动登记一次触发（供稀有事件或调试用）
function G:Mark(spellID, seconds)
    if not spellID then return end
    local info = bySpell[spellID]
    local block = tonumber(seconds) or (info and info.block) or 0
    if block <= 0 then return end
    local now = GetTime and GetTime() or 0
    local exp = now + block
    if not activeUntil[spellID] or activeUntil[spellID] < exp then
        activeUntil[spellID] = exp
        lastTrigger = { spellID = spellID, name = info and info.note or tostring(spellID), at = now, block = block }
    end
end

--- 命中判定：从事件里的 spellID 或技能名反查
local function ResolveSpell(spellID, spellName)
    if spellID and bySpell[spellID] then return spellID end
    if spellName then
        -- 明文只给 ID，兜底用 GetSpellInfo 反查名字→ID
        local name, _, id = GetSpellInfo(spellName)
        if id and bySpell[id] then return id end
        if name and bySpell[name] then return name end
    end
    return nil
end

local f = CreateFrame("Frame")
f:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
f:RegisterEvent("UNIT_SPELLCAST_START")
f:RegisterEvent("UNIT_SPELLCAST_CHANNEL_START")

f:SetScript("OnEvent", function(_, event, unit, arg1, arg2)
    if built == false then Build() end
    if not unit or not bySpell then return end
    -- 只关心 boss / 目标单位
    if unit ~= "target" and not unit:match("^boss%d") then return end

    local spellID, spellName
    if type(arg1) == "number" then
        spellID, spellName = arg1, arg2
    elseif type(arg1) == "string" then
        spellName = arg1
        local _, _, id = GetSpellInfo(spellName)
        spellID = id
    end

    local id = ResolveSpell(spellID, spellName)
    if id then G:Mark(id) end
end)

--- 调试：/run LiuyueChrono.BurstGate:Debug()
function G:Debug()
    Build()
    local n = 0
    for _ in pairs(bySpell) do n = n + 1 end
    local blocked, remain, note = self:ShouldBlock()
    print(("[BurstGate] 登记技能 %d 条 | 当前 %s%s"):format(
        n,
        blocked and ("禁止爆发 " .. string.format("%.1f", remain) .. "s") or "允许爆发",
        (blocked and note) and ("（" .. note .. "）") or ""))
    if lastTrigger.spellID then
        print(("[BurstGate] 最近触发：%s（block %ss，%s 前）"):format(
            tostring(lastTrigger.name), tostring(lastTrigger.block),
            string.format("%.0f", (GetTime() - lastTrigger.at))))
    end
    for id, info in pairs(bySpell) do
        print(("  %d  %s  block=%ss  boss=%s"):format(id, info.note, info.block, info.boss))
    end
end
