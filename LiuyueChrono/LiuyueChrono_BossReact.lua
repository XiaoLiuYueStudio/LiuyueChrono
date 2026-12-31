-- ============================================================
-- BOSS 规则：奥杜尔 · 掌炉者伊格尼斯「烈焰喷射」
-- ============================================================
-- 规则（2026-11-19 用户口述）：
--   烈焰喷射读条 2.7 秒；**剩余 ≤1.5 秒**时：
--     · 盗贼 → 开【暗影斗篷】(31224)，免疫这次打断/击退
--     · 法系 → 停手（不要在读条里放技能，否则被打断）
--     · 会读条的宝宝（水元素等）→ 让宝宝停止施法
--
-- 实现（2026-11-19 修订 v2）：
--   · 读条检测**自己扫 target/focus/boss1..8**，按 3.3.5 的返回值顺序解析
--     （上一版把 startMS/endMS 拿反了，而且只信 V2.Boss 的 target 快照 →
--       玩家没把 BOSS 设为目标时就完全检测不到，斗篷不开）
--   · 停手复用 V2.Survive.IdleActionID（空席位），不退回平砍
--   · 包裹 APL.GetNextSpell（唯一决策出口），一次覆盖所有专精
--   · 顺带把 烈焰喷射 注册进 V2.Boss 危险名单（爆发门控也会让路）
--   · 诊断：/lyc bossreact（含"最近一次动作"用于排查）
-- ============================================================
local _, LiuyueChrono = ...
if not LiuyueChrono then return end

local BR = {}
LiuyueChrono.BossReact = BR

BR.FLAME_JETS = 63473
BR.FLAME_JETS_NAME = "烈焰喷射"
BR.CLOAK = 31224
BR.CLOAK_NAME = "暗影斗篷"
BR.WINDOW = 1.5
BR.CAST_TIME = 2.7

local CASTER_SPECS = {
    arcane_mage = true, fire_mage = true, frost_mage = true,
    affliction = true, demonology = true, destruction = true,
    shadow = true, discipline = true, holy_priest = true,
    balance = true, elemental = true,
    resto_druid = true, resto_shaman = true, holy_paladin = true,
}

local units = { "target", "focus" }
for i = 1, 8 do units[#units + 1] = "boss" .. i end

-- ------------------------------------------------------------
-- 0. 配置
-- ------------------------------------------------------------
local function CFG()
    LiuyueChronoCommunityDB = LiuyueChronoCommunityDB or {}
    if type(LiuyueChronoCommunityDB.bossReact) ~= "table" then LiuyueChronoCommunityDB.bossReact = {} end
    local c = LiuyueChronoCommunityDB.bossReact
    if c.ignisJets == nil then c.ignisJets = true end
    if c.ignisPets == nil then c.ignisPets = true end
    return c
end
BR.CFG = CFG

local function nowT() return (GetTime and GetTime()) or 0 end

-- ------------------------------------------------------------
-- 1. 读条检测
-- ------------------------------------------------------------
-- 返回 remain（秒；0 = 没在放）, 施法单位, spellID
function BR:FlameJets()
    local t = nowT()
    local bestRemain, bestUnit, bestID = 0, nil, 0

    for _, u in ipairs(units) do
        if UnitExists(u) and UnitCastingInfo then
            -- 3.3.5: name, text, texture, startMS, endMS, isTradeSkill, notInterruptible, spellID
            local ok, name, _, _, a, b, _, _, sid = pcall(UnitCastingInfo, u)
            if ok and name and type(a) == "number" and type(b) == "number" then
                -- 时间戳里大的那个是 endMS（防止不同打包顺序）
                local startMS, endMS = a, b
                if startMS > endMS then startMS, endMS = endMS, startMS end
                local isJets = tostring(name):find(BR.FLAME_JETS_NAME, 1, true) ~= nil
                if not isJets and tonumber(sid) == BR.FLAME_JETS then isJets = true end
                if isJets then
                    local remain = endMS / 1000 - t
                    if remain <= 0 then
                        remain = startMS / 1000 + BR.CAST_TIME - t
                    end
                    if remain > 0 and remain > bestRemain then
                        bestRemain, bestUnit, bestID = remain, u, tonumber(sid) or BR.FLAME_JETS
                    end
                end
            end
        end
    end
    if bestRemain > 0 then return bestRemain, bestUnit, bestID end

    -- 兜底：V2.Boss 的 target 快照（事件更新，比轮询及时）
    local V2 = LiuyueChrono.V2
    if V2 and V2.Boss and V2.Boss.TargetCast then
        local ok, cast = pcall(V2.Boss.TargetCast, V2.Boss)
        if ok and type(cast) == "table" and cast.active then
            local nm = tostring(cast.name or "")
            local id = tonumber(cast.id) or 0
            if id == BR.FLAME_JETS or nm:find(BR.FLAME_JETS_NAME, 1, true) then
                local remain = tonumber(cast.remain) or 0
                if remain > 0 then return remain, "target", id end
            end
        end
    end
    return 0, nil, 0
end

-- 是否在窗口内：返回 inWindow, remain, unit
function BR:InWindow()
    local remain, u, sid = self:FlameJets()
    if remain and remain > 0 and remain <= BR.WINDOW then
        BR._lastRemain, BR._lastUnit = remain, u
        return true, remain, u
    end
    return false, remain or 0, u
end

-- ------------------------------------------------------------
-- 2. 斗篷（盗贼）
-- ------------------------------------------------------------
local function isRogue()
    local _, cls = UnitClass("player")
    return cls == "ROGUE"
end

-- 从 CombatState 取 CD（比 GetSpellCooldown 更准，含 GCD 口径）
local function spellCD(sid)
    local CS = LiuyueChrono.CombatState
    if CS and CS.GetSpellCD then
        local ok, v = pcall(CS.GetSpellCD, CS, sid)
        if ok and type(v) == "number" then return v end
    end
    if GetSpellCooldown then
        local ok, start, dur = pcall(GetSpellCooldown, sid)
        if ok and tonumber(start) and tonumber(dur) then
            if start == 0 then return 0 end
            return math.max(0, (start + dur) - nowT())
        end
    end
    return 0
end
BR.SpellCD = spellCD

local function hasBuff(sid)
    local CS = LiuyueChrono.CombatState
    if CS and CS.GetBuff then
        local ok, v = pcall(CS.GetBuff, CS, "player", sid, "HELPFUL|PLAYER")
        if ok then return (tonumber(v) or 0) > 0 end
    end
    if UnitBuff and AuraUtil and AuraUtil.FindAuraByName then
        local ok, _, _, _, _, _, expires = pcall(AuraUtil.FindAuraByName, BR.CLOAK_NAME, "player")
        if ok and expires then return true end
    end
    return false
end

function BR:ShouldCloak()
    local inWin = self:InWindow()
    if not inWin then return false end
    if not isRogue() then return false end
    if (spellCD(BR.CLOAK) or 0) > 0.2 then return false end
    if hasBuff(BR.CLOAK) then return false end
    return true
end

-- ------------------------------------------------------------
-- 3. 停手（法系）
-- ------------------------------------------------------------
function BR:IsCasterSpec()
    local key
    local reg = LiuyueChrono.Registry
    if reg and reg.ResolveActivePlan then
        local ok, k = pcall(reg.ResolveActivePlan)
        if ok then key = k end
    end
    if not key and LiuyueChronoCommunityDB then key = LiuyueChronoCommunityDB.selectedSpec end
    if key and CASTER_SPECS[key] then return true, key end
    local _, cls = UnitClass("player")
    if cls == "MAGE" or cls == "WARLOCK" or cls == "PRIEST" then return true, "class:" .. cls end
    return false, key
end

function BR:ShouldHold()
    if not self:InWindow() then return false end
    return (self:IsCasterSpec()) and true or false
end

-- ------------------------------------------------------------
-- 4. 宝宝停止施法
-- ------------------------------------------------------------
BR._petStoppedAt = 0

function BR:PetShouldStop()
    if not CFG().ignisPets then return false end
    if not UnitExists("pet") then return false end
    if not UnitCastingInfo then return false end
    local ok, name = pcall(UnitCastingInfo, "pet")
    return (ok and name ~= nil) and true or false
end

function BR:PetStopNow()
    if PetStopAttack then pcall(PetStopAttack) end
    if self:PetShouldStop() and PetFollow then pcall(PetFollow) end
    BR._petStoppedAt = nowT()
end

-- ------------------------------------------------------------
-- 5. 决策出口
-- ------------------------------------------------------------
function BR:Log(kind, fmt, ...)
    local t = nowT()
    BR._logAt = BR._logAt or {}
    if (t - (BR._logAt[kind] or 0)) < 2 then return end
    BR._logAt[kind] = t
    if LiuyueChrono.DebugLog then
        pcall(LiuyueChrono.DebugLog, LiuyueChrono, "BOSSREACT", fmt, ...)
    elseif LiuyueChrono.Print then
        pcall(LiuyueChrono.Print, LiuyueChrono, string.format("[BOSSREACT] " .. fmt, ...))
    end
end

function BR:Action()
    local cfg = CFG()
    if not cfg.ignisJets then return nil end
    if UnitAffectingCombat and not UnitAffectingCombat("player") then return nil end
    local inWin, remain, u = self:InWindow()
    if not inWin then return nil end

    if cfg.ignisPets and self:PetShouldStop() then
        if (nowT() - (BR._petStoppedAt or 0)) > 0.5 then
            self:PetStopNow()
        end
    end

    if self:ShouldCloak() then
        BR._lastAction = { t = nowT(), kind = "cloak", remain = remain, unit = u }
        self:Log("CLOAK", "烈焰喷射剩余 %.2fs → 开暗影斗篷（单位=%s）", remain, tostring(u))
        return BR.CLOAK
    end

    if self:ShouldHold() then
        local V2 = LiuyueChrono.V2
        local idle = V2 and V2.Survive and V2.Survive.IdleActionID
        BR._lastAction = { t = nowT(), kind = "hold", remain = remain, unit = u }
        return idle or -1
    end

    return nil
end

-- ------------------------------------------------------------
-- 6. 安装
-- ------------------------------------------------------------
function BR:Install()
    local APL = LiuyueChrono.APL
    if not APL or type(APL.GetNextSpell) ~= "function" then return false end
    if not APL.__bossReactHooked then
        local orig = APL.GetNextSpell
        APL.GetNextSpell = function(self, ...)
            local okA, act = pcall(BR.Action, BR)
            if okA and act ~= nil then return act end
            return orig(self, ...)
        end
        APL.__bossReactHooked = true
    end
    -- 顺手把烈焰喷射登记成危险读条（V2.Boss 的爆发门控/诊断都会用到）
    local V2 = LiuyueChrono.V2
    if V2 and V2.Boss and V2.Boss.RegisterDanger then
        pcall(V2.Boss.RegisterDanger, V2.Boss, BR.FLAME_JETS, { hold = BR.WINDOW, label = BR.FLAME_JETS_NAME })
        pcall(V2.Boss.RegisterDanger, V2.Boss, BR.FLAME_JETS_NAME, { hold = BR.WINDOW, label = BR.FLAME_JETS_NAME })
    end
    return true
end

-- ------------------------------------------------------------
-- 7. 诊断
-- ------------------------------------------------------------
function BR:Diagnose()
    local cfg = CFG()
    local remain, u, sid = self:FlameJets()
    local inWin = remain > 0 and remain <= BR.WINDOW
    local isCaster, specKey = self:IsCasterSpec()
    local _, cls = UnitClass("player")
    local lines = {}
    lines[#lines + 1] = string.format("开关：烈焰喷射=%s　宝宝停手=%s", cfg.ignisJets and "开" or "关", cfg.ignisPets and "开" or "关")
    lines[#lines + 1] = string.format("烈焰喷射：%s　剩余 %.2fs　单位=%s　spellID=%s",
        remain > 0 and "在读条" or "未读到", remain, tostring(u), tostring(sid))
    lines[#lines + 1] = string.format("窗口：%s（阈值 %.1fs）", inWin and "在窗口内" or "窗口外", BR.WINDOW)
    lines[#lines + 1] = string.format("职业=%s 专精=%s 法系=%s", tostring(cls), tostring(specKey), isCaster and "是" or "否")
    lines[#lines + 1] = string.format("斗篷：CD %.1fs　在身=%s　现在该开=%s",
        spellCD(BR.CLOAK), hasBuff(BR.CLOAK) and "是" or "否", self:ShouldCloak() and "是" or "否")
    lines[#lines + 1] = string.format("宝宝：%s，在读条=%s", UnitExists("pet") and "有" or "无", self:PetShouldStop() and "是" or "否")
    local la = BR._lastAction
    if la then
        lines[#lines + 1] = string.format("最近动作：%s　%.1fs 前　剩余 %.2fs　单位=%s",
            tostring(la.kind), nowT() - (la.t or 0), la.remain or 0, tostring(la.unit))
    else
        lines[#lines + 1] = "最近动作：无（还没触发过）"
    end
    lines[#lines + 1] = string.format("钩子：%s", (LiuyueChrono.APL and LiuyueChrono.APL.__bossReactHooked) and "已装" or "未装")
    return lines
end

if not BR:Install() then
    if C_Timer and C_Timer.After then
        C_Timer.After(1.0, function()
            if not BR:Install() then C_Timer.After(3.0, function() BR:Install() end) end
        end)
    end
end
