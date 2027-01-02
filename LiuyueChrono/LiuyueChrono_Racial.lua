-- ============================================================
-- 种族技能统一入口（2026-11-19 用户定案，第 2 版）
-- ============================================================
-- 用户口径：
--   ① 治疗、坦克**不用**自动放种族技能（只 DPS）；
--   ② **奥术洪流永远不管**（去掉独立席位，宏里也已剥离）；
--   ③ 增强萨默认开种族爆发；平衡德要加上；
--   ④ 要解决「第二次种族技能什么时候开」+ 加「临死倾泻」。
--
-- 设计：
--   · 非 GCD 种族技（血性狂怒/狂暴/石像形态/纳鲁之赐/自利…）用统一席位 -114
--     （该席位宏只有种族行，不占 GCD，按一下不掉输出）
--   · 时机三档（LiuyueChronoCommunityDB.racial.mode）：
--       "smart"（默认）：第一次交给爆发宏（不抢），CD 转好后第二次起**卡 CD 用**，
--                        并在「临死倾泻」时无条件用掉
--       "cd"          ：全程卡 CD（不看爆发）
--       "burst"       ：只用爆发宏里的那一次（本模块不推）
--       "off"         ：关
--   · 临死倾泻：目标血量 ≤15% 或 预计剩余战斗 ≤20 秒 → 立刻推一次
--   · 「第几次」怎么判：盯着种族技 CD，从"就绪"变成"转 CD"就说明刚放出去过一次
--     （不依赖自己推荐与否——爆发宏里放出去的也算），计数 ≥1 之后的就绪就是第二次
--
-- 诊断：/lyc racial
-- ============================================================
local _, LiuyueChrono = ...
if not LiuyueChrono then return end

local R = {}
LiuyueChrono.Racial = R

R.SEAT_RACIAL = -114

-- 已知的种族爆发技（非 GCD 类；奥术洪流已按用户要求永久排除）
R.RACIAL_IDS = {
    20572,   -- 兽人 血性狂怒（近战/攻强）
    33697,   -- 兽人 血性狂怒（法强版）
    26297,   -- 巨魔 狂暴（急速）
    20594,   -- 矮人 石像形态
    20599,   -- 德莱尼 纳鲁之赐
    59752,   -- 人类 自利（有人写进宏，同样非 GCD）
    7744,    -- 亡灵 亡灵意志
}

-- 治疗 / 坦克专精（用户：不自动放）
local NON_DPS_SPECS = {
    holy_paladin = true, discipline = true, holy_priest = true,
    resto_druid = true, resto_shaman = true,
    protection = true, protection_warrior = true, feral_bear = true,
}

-- 这些推荐优先，不让位给种族技
local NEVER_OVERRIDE = {
    [31224] = true,   -- 暗影斗篷
    [26889] = true,   -- 消失
    [51713] = true,   -- 暗影之舞
    [14185] = true,   -- 伺机待发
    [-31101] = true, [-31102] = true, [-31103] = true, -- 渊升空衔接痛、疫病、灭
    [-761] = true,    -- 空席位（停手）
}

R.MODES = { "smart", "cd", "burst", "off" }

local function nowT() return (GetTime and GetTime()) or 0 end

local function CFG()
    LiuyueChronoCommunityDB = LiuyueChronoCommunityDB or {}
    if type(LiuyueChronoCommunityDB.racial) ~= "table" then LiuyueChronoCommunityDB.racial = {} end
    local c = LiuyueChronoCommunityDB.racial
    if c.mode == nil then c.mode = "smart" end
    if c.slamHp == nil then c.slamHp = 15 end      -- 临死倾泻血量阈值 %
    if c.delay2 ~= nil then c.delay2 = nil end     -- 旧字段清理
    return c
end
R.CFG = CFG

local function activeSpec()
    local reg = LiuyueChrono.Registry
    if reg and reg.ResolveActivePlan then
        local ok, k = pcall(reg.ResolveActivePlan)
        if ok and k then return k end
    end
    if LiuyueChronoCommunityDB then return LiuyueChronoCommunityDB.selectedSpec end
    return nil
end
R.ActiveSpec = activeSpec

function R:IsDPS()
    local key = activeSpec()
    if not key then return false, "unknown" end
    if NON_DPS_SPECS[key] then return false, key end
    return true, key
end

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
R.SpellCD = spellCD

local function isKnown(sid)
    if IsSpellKnown then
        local ok, v = pcall(IsSpellKnown, sid)
        if ok and v then return true end
    end
    if IsPlayerSpell then
        local ok, v = pcall(IsPlayerSpell, sid)
        if ok and v then return true end
    end
    return false
end

-- 当前玩家拥有的种族爆发技：返回 id, cd
function R:Picked()
    -- 火法只追踪其实际宏能释放的种族技能，避免把同 ID 的被动或解控技能当爆发。
    if LiuyueChrono._currentSpecKey == "fire_mage" then
        local rot = LiuyueChrono.Rotations and LiuyueChrono.Rotations.fire_mage
        local id = rot and rot.RacialSpell and rot.RacialSpell()
        return id, id and spellCD(id) or 0
    end
    if R._picked and isKnown(R._picked) then
        return R._picked, spellCD(R._picked)
    end
    for _, id in ipairs(R.RACIAL_IDS) do
        if isKnown(id) then
            R._picked = id
            return id, spellCD(id)
        end
    end
    return nil, 0
end

-- 「第几次」判定：观察到 CD 从就绪 → 转 CD 就记一次已用
function R:TrackUse()
    local sid, cd = self:Picked()
    if not sid then return end
    local prev = R._prevCD or 0
    if prev <= 0.5 and cd > 1.0 then
        R._usedCount = (R._usedCount or 0) + 1
        R._lastUseAt = nowT()
        if cd > 30 then R._cdFull = cd end      -- 记录整段 CD（血怒/狂暴=120s，纳鲁=180s）
    end
    R._prevCD = cd
end

-- 临死倾泻判据
function R:IsSlam()
    local cfg = CFG()
    local thr = tonumber(cfg.slamHp) or 15
    if UnitExists and UnitExists("target") and UnitHealth and UnitHealthMax then
        local mx = UnitHealthMax("target") or 0
        local cur = UnitHealth("target") or 0
        if mx > 0 and (cur / mx * 100) <= thr then return true, "目标血量低" end
    end
    -- 预计剩余战斗时间（BossTimer 有就用）
    local BT = LiuyueChrono.BossTimer
    if BT and BT.GetRemainTime then
        local ok, t = pcall(BT.GetRemainTime, BT)
        if ok and tonumber(t) and t > 0 and t <= 20 then return true, "剩余≤20秒" end
    end
    return false, nil
end


-- ------------------------------------------------------------
-- 「等第二次爆发」还是「卡 CD」的判据
-- ------------------------------------------------------------
-- 剩余战斗时间（秒；0=未知）：优先 GetDeathPredictTime（按掉血外推）
function R:FightRemain()
    if LiuyueChrono.GetDeathPredictTime then
        local ok, v = pcall(LiuyueChrono.GetDeathPredictTime, LiuyueChrono)
        if ok and tonumber(v) and v > 0 then return v, "掉血外推" end
    end
    local BT = LiuyueChrono.BossTimer
    if BT and BT.GetRemainTime then
        local ok, v = pcall(BT.GetRemainTime, BT)
        if ok and tonumber(v) and v > 0 then return v, "BossTimer" end
    end
    return 0, nil
end

-- 距下次爆发还有多久（秒；999=未知/无定义）
function R:NextBurstIn()
    local P = LiuyueChrono.CDPlan
    if P and P.GetBurstWindowForPotion then
        local ok, left = pcall(P.GetBurstWindowForPotion, P)
        if ok and tonumber(left) then return left end
    end
    return 999
end

-- 在 remain 秒内、t0 秒后开始按 cd 周期使用，能放几次
local function usesIn(remain, t0, cd)
    if cd <= 1 then return 1 end
    local left = remain - t0
    if left <= 0 then return 0 end
    return 1 + math.floor(left / cd)
end
R.UsesIn = usesIn

-- 第二次以后该不该等爆发：返回 true=等, 说明
function R:PlanSecond()
    local cfg = CFG()
    local racialCD = R._cdFull or 120
    local remain, src = self:FightRemain()
    local nb = self:NextBurstIn()

    if cfg.mode == "cd" then return false, "模式=卡CD" end
    if cfg.mode == "burst" then return true, "模式=只跟爆发" end

    -- 剩余时间已知：比"现在放"和"等下次爆发放"哪个次数多；一样多就对齐爆发
    if remain > 0 then
        local nNow = usesIn(remain, 0, racialCD)
        local nWait = (nb <= remain) and usesIn(remain, nb, racialCD) or 0
        if nNow > nWait then
            return false, string.format("现在放能多一次(%d>%d，剩%.0fs 下次爆发%.0fs 后)",
                nNow, nWait, remain, nb)
        end
        return true, string.format("等爆发不亏(%d vs %d，剩%.0fs 下次爆发%.0fs 后)",
            nWait, nNow, remain, nb) .. "（" .. tostring(src) .. "）"
    end

    -- 剩余时间未知：靠"下次爆发是否在 CD 之内"判
    if nb < 900 and nb <= racialCD + 5 then
        return true, string.format("下次爆发%.0fs 后，在 CD 周期内 → 对齐", nb)
    end
    return false, string.format("下次爆发太远(%.0fs)，卡 CD 放", nb)
end

-- 是否现在推荐种族技：返回 true, 原因
function R:ShouldFire(normalSpell)
    local cfg = CFG()
    local mode = cfg.mode or "smart"
    if mode == "off" then return false, "模式=关闭" end
    if LiuyueChrono:GetConfig("auxRacial") == false then return false, "总开关auxRacial关" end
    if not (UnitAffectingCombat and UnitAffectingCombat("player")) then return false, "不在战斗" end
    local burst = LiuyueChrono.V2 and LiuyueChrono.V2.Burst
    if burst and not burst:AllowedOnTarget() then return false, "当前目标禁止爆发" end
    local isDps, key = self:IsDPS()
    if not isDps then return false, "非DPS(" .. tostring(key) .. ")" end
    if key=="elemental" and (LiuyueChrono:GetSpecConfig("autoBurst")==false or normalSpell==49233
        or normalSpell==60043 or normalSpell==2894 or normalSpell==1320276 or normalSpell==57994
        or normalSpell==13 or normalSpell==14) then return false,"保留元素萨施法窗口" end
    if key=="shadow" and LiuyueChrono:GetSpecConfig("autoBurst")==false then return false,"专精关闭种族爆发" end
    -- 冰法自行处理首轮、后续、卡 CD 和收尾，不能让外层推荐覆盖深结或受保护的引导。
    if key == "frost_mage" then return false, "冰法循环独立调度" end
    if key == "fire_mage" then return false, "火法循环独立调度" end
    if key=="beast_mastery" or key=="marksmanship" or key=="survival" then return false,"猎人循环独立调度" end
    local raid=LiuyueChrono.RaidMechanics
    if raid and raid.Protected(normalSpell) then return false,"保留团本应对" end
    local mage=LiuyueChrono.MageMechanics
    if key=="arcane_mage" and mage and (mage.hold or mage.IsAction(normalSpell)) then
        return false,"奥法优先处理首领机制"
    end
    if key=="arms_warrior" and (normalSpell==-423 or normalSpell==-428 or normalSpell==11578
        or normalSpell==20252 or normalSpell==18499 or normalSpell==1719 or normalSpell==-420
        or normalSpell==46924 or normalSpell==-4283 or normalSpell==-4284 or normalSpell==-231 or normalSpell==-115
        or LiuyueChrono:GetSpecConfig("autoBurst")==false or LiuyueChrono:GetSpecConfig("enableAutoBurst")==false
        or not LiuyueChrono.Util.SceneBurstOK() or IsSpellInRange("致死打击","target")~=1) then
        return false,"武器战保留打断、接近与爆发动作"
    end
    local sid, cd = self:Picked()
    if (key=="arcane_mage" or (raid and raid.defense[key] and not (LiuyueChrono.WAHost and LiuyueChrono.WAHost:IsWA()))) and (sid==59752 or sid==7744) then return false,"解控专用" end
    if not sid then return false, "没学会种族爆发技" end
    if (cd or 0) > 0.2 then return false, string.format("CD中(%.0fs)", cd) end
    if NEVER_OVERRIDE[normalSpell] then return false, "让位爆发/保命" end
    if (nowT() - (R._fireAt or 0)) < 1.5 then return false, "刚推过" end

    -- 临死倾泻：任何模式都放
    local slam = self:IsSlam()
    if slam then return true, "临死倾泻" end

    if mode == "burst" then return false, "模式=只跟爆发(交给宏)" end

    local used = R._usedCount or 0
    if mode == "cd" then
        return true, used == 0 and "卡CD(首次)" or ("卡CD(第" .. (used + 1) .. "次)")
    end

    -- smart：第一次让给爆发宏；第二次起按"等爆发 or 卡CD"判据
    if used == 0 then return false, "第一次交给爆发宏" end
    local wait, why = self:PlanSecond()
    if wait then return false, ("第" .. (used + 1) .. "次等爆发：" .. tostring(why)) end
    return true, ("第" .. (used + 1) .. "次卡CD：" .. tostring(why))
end

-- ------------------------------------------------------------
-- 安装
-- ------------------------------------------------------------
function R:Install()
    local APL = LiuyueChrono.APL
    if not APL or type(APL.GetNextSpell) ~= "function" then return false end
    if APL.__racialHooked then return true end
    local orig = APL.GetNextSpell
    APL.GetNextSpell = function(self, ...)
        local normal = orig(self, ...)
        pcall(R.TrackUse, R)
        local okQ, want, why = pcall(R.ShouldFire, R, normal)
        if okQ and want then
            R._fireAt = nowT()
            R._last = { t = R._fireAt, spell = R:Picked(), why = why, normal = normal }
            if LiuyueChrono.DebugLog then
                pcall(LiuyueChrono.DebugLog, LiuyueChrono, "RACIAL",
                    "种族技推荐（%s，替代 %s）", tostring(why), tostring(normal))
            end
            return R.SEAT_RACIAL
        end
        return normal
    end
    APL.__racialHooked = true
    return true
end

function R:Diagnose()
    local cfg = CFG()
    local isDps, key = self:IsDPS()
    local sid, cd = self:Picked()
    local slam, slamWhy = self:IsSlam()
    local lines = {}
    lines[#lines + 1] = string.format("专精=%s　DPS=%s", tostring(key), isDps and "是" or "否（治疗/坦克不自动放）")
    lines[#lines + 1] = string.format("模式=%s（smart=首次跟爆发+之后卡CD / cd / burst / off）　临死阈值=%s%%",
        tostring(cfg.mode), tostring(cfg.slamHp))
    lines[#lines + 1] = string.format("总开关auxRacial=%s", (LiuyueChrono:GetConfig("auxRacial") ~= false) and "开" or "关")
    lines[#lines + 1] = string.format("种族技=%s　CD=%.1fs　已观察到使用 %d 次",
        tostring(sid), tonumber(cd) or -1, R._usedCount or 0)
    lines[#lines + 1] = string.format("临死倾泻：%s（%s）", slam and "条件满足" or "未满足", tostring(slamWhy))
    local remain, src = self:FightRemain()
    local nb = self:NextBurstIn()
    lines[#lines + 1] = string.format("剩余战斗≈%s　下次爆发≈%s　整段CD=%s",
        remain > 0 and string.format("%.0fs(%s)", remain, tostring(src)) or "未知",
        nb < 900 and string.format("%.0fs", nb) or "未知",
        R._cdFull and string.format("%.0fs", R._cdFull) or "未观测")
    local wait2, why2 = self:PlanSecond()
    lines[#lines + 1] = string.format("第二次策略：%s（%s）", wait2 and "等爆发" or "卡CD", tostring(why2))
    local want, why = self:ShouldFire(nil)
    lines[#lines + 1] = string.format("当前是否该放：%s（%s）", want and "是" or "否", tostring(why))
    if R._last then
        lines[#lines + 1] = string.format("上次触发：%.1fs 前　%s　替代=%s",
            nowT() - (R._last.t or 0), tostring(R._last.why), tostring(R._last.normal))
    else
        lines[#lines + 1] = "上次触发：无"
    end
    lines[#lines + 1] = string.format("席位=%d　钩子=%s", R.SEAT_RACIAL,
        (LiuyueChrono.APL and LiuyueChrono.APL.__racialHooked) and "已装" or "未装")
    return lines
end

if not R:Install() then
    if C_Timer and C_Timer.After then
        C_Timer.After(1.0, function()
            if not R:Install() then C_Timer.After(3.0, function() R:Install() end) end
        end)
    end
end
