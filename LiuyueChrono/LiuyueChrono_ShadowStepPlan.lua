-- ============================================================
-- 敏锐贼 暗影步排程器（2026-11-04）
--
-- 把暗影步当有限资源统一排程。四条时间线：
--   暗影步 20s / 嫁祸 20s / 暗影舞 60s / 消失 120s（伺机重置 60s）
--
-- 分级：
--   P0 爆发（消失连招、舞+锁喉）—— 必须保留，不可让位
--   P1 嫁祸窗口（+15%）        —— 可让给 P0
--   P2 普通刺骨加速            —— 最先让位
--
-- 规则：
--   ① 未来 HORIZON(20s) 内有 P0 需求 → 保留
--   ② 保留超过 HOLD_CAP(25s) 仍没等到 → 放行（防判断失误白留）
--   ③ 临死倾泻（TTD≤15 或 HP<15%）→ 全部取消防保留
--   ④ 饰品 proc 只作加分，绝不为它等待
-- ============================================================
local _, LiuyueChrono = ...

local P = {}
LiuyueChrono.ShadowStepPlan = P

local HORIZON = 20
local HOLD_CAP = 25
local DANCE_PRE = 7
local TOD_PRE = 3          -- 嫁祸：暗影步 CD ≤3s 时可延后嫁祸对齐

local holdSince = nil

function P:Reset()
    holdSince = nil
end

-- p = { combatTime, VanishCD, vanishReachable, DanceCD, DanceDur, ssCD,
--       ToTCD, ToTDur, ttd, hpPct, hasDance }
-- 返回：是否保留（true = 刺骨不许消耗暗影步）, 原因
function P:ReservedNow(p)
    if not p then return false, nil end

    -- ③ 临死倾泻优先
    local dump = ((p.ttd or 999) <= 15) or ((p.hpPct or 100) > 0 and (p.hpPct or 100) < 15)
    if dump then holdSince = nil; return false, "临死倾泻" end

    local reason = nil

    -- ① P0：暗影舞在窗口内
    if p.hasDance and (p.DanceDur or 0) <= 0 and p.DanceCD and p.DanceCD <= DANCE_PRE then
        if (p.ssCD or 0) <= (p.DanceCD + 2) then
            reason = "暗影舞待开"
        end
    end
    -- ① P0：消失连招窗口
    if not reason and p.vanishReachable then
        reason = "消失连招待打"
    end

    if not reason then holdSince = nil; return false, nil end

    -- ② 保护期上限
    local now = p.combatTime or GetTime()
    if not holdSince then holdSince = now end
    if (now - holdSince) > HOLD_CAP then
        holdSince = nil
        return false, "保留超时放行"
    end
    return true, reason
end

-- 嫁祸同步建议：返回建议延后嫁祸的秒数（0 = 不用延后）
--   暗影步还差 ≤3 秒就好 → 等它，让嫁祸和暗影步同时就绪，避免错位
function P:ToTDelay(p)
    if not p then return 0 end
    local ssCD = p.ssCD or 0
    if ssCD <= 0 then return 0 end          -- 暗影步已好，无需延后
    if ssCD > TOD_PRE then return 0 end     -- 差太远，不值得等
    if (p.ToTDur or 0) > 0 then return 0 end -- 嫁祸 buff 还在，不用延
    return ssCD
end

-- 诊断文本（/lyc ssp）
function P:Report(p)
    p = p or {}
    local r, why = self:ReservedNow(p)
    LiuyueChrono:Print(string.format(
        "|cff00adf0【暗影步排程】|r 暗影步CD=%.1fs 嫁祸CD=%.1fs 舞CD=%s 舞buff=%s 消失CD=%.1fs",
        p.ssCD or 0, p.ToTCD or 0,
        p.DanceCD and string.format("%.1fs", p.DanceCD) or "无",
        string.format("%.0fs", p.DanceDur or 0), p.VanishCD or 0))
    LiuyueChrono:Print(string.format("  保留=%s（%s）｜嫁祸建议延后 %.1fs｜临死=%s",
        tostring(r), tostring(why or "-"), self:ToTDelay(p),
        tostring(((p.ttd or 999) <= 15) or ((p.hpPct or 100) < 15))))
end
