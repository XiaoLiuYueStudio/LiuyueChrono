-- ============================================================
-- 战敏（战斗敏锐）独立分支 · 数据层
-- ============================================================
-- 定位：暗影之舞(51713) + 闪电反射(13789) 双天赋的敏锐贼专用分支。
--       敏锐贼三个子类型互不影响：
--         （毒）敏锐   = 只有暗影之舞，沿用原规则
--         （剑舞）敏锐 = 暗影之舞 + 剑刃乱舞(13877)，沿用原规则
--         （战）敏锐   = 暗影之舞 + 闪电反射，走本文件
--       前两者的循环代码一行未动，本文件也不参与它们的判定。
--
-- 形态：只提供数据与常量，不含循环逻辑。所有门控留在 Subtlety.lua 内按
--       LiuyueChrono.subtletyVariant == "combat" 分支，避免复制 3765 行循环。
--
-- 为什么挂全局表而不是 local：
--   Subtlety 主循环函数的 upvalue 已逼近 Lua 5.1 的 60 个上限（该文件的 _rotConst
--   就是为腾余量才挂到 LiuyueChrono 上的）。本文件全部内容走
--   LiuyueChrono._subtletyCombat 一个入口，Subtlety 侧零新增 upvalue。
--
-- 加载时序：TOC 中排在 LiuyueChrono_Rotation_Subtlety.lua 之后。
--           TalentCheck 在全部 Rotation 之后加载，运行期读本表的天赋 ID，无时序问题。
-- ============================================================
local _, LiuyueChrono = ...

local SC = {}

-- ------------------------------------------------------------
-- 天赋判据
-- ------------------------------------------------------------
-- 识别优先级自上而下：闪电反射 → 战敏；否则剑刃乱舞 → 剑舞敏锐；都没有 → 毒敏。
-- 三者都属敏锐系（暗影之舞 51713 已由 AutoDetectSpec 的 tab3 判定覆盖）。
--
-- 必须走 KnowsTalent(id, name) 三层判据，不能裸调 IsPlayerSpell：
-- 闪电反射是多档纯数值被动，玩家习得的 spellID 随档位变化，单查 13789 可能读不到，
-- 需要天赋面板按名扫描兜底（同碎冰法子类型识别六轮收敛的结论）。
SC.TALENT_SHADOW_DANCE   = 51713  -- 暗影之舞：敏锐系 51 点终极天赋，单档，IsPlayerSpell 可靠
SC.TALENT_LIGHT_REFLEXES = 13789  -- 闪电反射：战斗系多档被动，必须带名字兜底
SC.TALENT_BLADE_FLURRY   = 13877  -- 剑刃乱舞：战斗系，解锁主动技能，IsSpellKnown 可靠
SC.TALENT_SHADOW_KILLER  = 51712  -- 暗影杀手：剑舞敏build标记天赋（09-11 用户口径），须与剑刃乱舞同时点才判剑舞敏

SC.TALENT_NAMES = {
    [51713] = "暗影之舞",
    [13789] = "闪电反射",
    [13877] = "剑刃乱舞",
    [51712] = "暗影杀手",
}

-- ------------------------------------------------------------
-- 显示名（追加到专精显示名上，口径同碎冰法的（近战冰）/（远程冰））
-- ------------------------------------------------------------
SC.VARIANT_TAG = {
    poison = "（毒）",
    blade  = "（剑舞）",
    combat = "（战）",
}

-- ------------------------------------------------------------
-- 循环差异常量
-- ------------------------------------------------------------
-- ① 切割提前补：buff 剩余 <= 4 秒就补，不再等断档
--    （毒敏/剑舞敏锐是 SnDDur <= 0 才补，本分支提前 4 秒，避免切割覆盖率掉档）
SC.SND_EARLY_REFRESH = 4

-- ② 无斩杀阶段：战敏不设 HpPct <= 35 特例，斩杀期与非斩杀期完全同规则
--    （刺骨不再无条件抢最高优先级，仍要求三 DOT 齐全）
SC.NO_EXECUTE_PHASE = true

-- ③ 战敏天赋树里没有剑刃乱舞，起手与常规循环一律不推
SC.NO_BLADE_FLURRY = true

-- ④ 舞内第一步（dance_entry）的放弃阈值：
--    暗影之舞剩余不足此秒数仍未挂上锁喉 → 结束起手交回主循环，
--    避免能量不够时占着一整轮舞空等（主循环的舞内规则会继续尝试）
SC.DANCE_ENTRY_MIN_LEFT = 3

-- ⑤ 刺骨只在死印在身时才打（死印优先级高于刺骨）：
--    死亡印记是刺骨的引爆增伤前置，无死印的刺骨纯浪费。主循环优先级4本就走
--    三DOT齐全分支（已含死印）；舞内5星终结技块另加同门控（见 Subtlety.lua，按 isCombatSub 内联）。
--    Boss临死(TTD<8，死印块不再触发)时放行刺骨，把最后的星倾泻掉，同临死收尾口径。
SC.EVISCERATE_REQUIRES_DI = true

-- ------------------------------------------------------------
-- 战敏起手序列树
-- ------------------------------------------------------------
-- 与毒敏/剑舞敏锐起手表的三点差异：
--   1) 删除舞前的 shadowstep + garrote 两步。进场改为潜行中直接打「预谋伏击宏」——
--      席位 48691（ID.Ambush）本身就是 /cast 预谋 /cast 伏击，无需新建席位，
--      bitwire 布线不用重排。
--      进场恒推伏击、不加距离守卫：若因不在近战范围而退化推出血，出血会破潜行，
--      伏击窗口就此永久丢失；宁可图标停在伏击上等玩家自己走近。
--   2) 暗影之舞不再是链条终点。舞激活后推进到 dance_entry，由舞内第一步打
--      「暗影步 + 预谋锁喉」（-206 一键宏），代替原先舞内的第一发伏击。
--      暗影步被 Boss 黑名单禁用或在 CD 时，退化为纯「预谋锁喉宏」-207。
--   3) 无剑刃乱舞变体：战敏起手一律以暗影之舞收尾。
--
-- 复用步骤（实现留在 Subtlety.lua，语义完全不变）：
--   tricks 嫁祸 / stealth 潜行 / redirect 转嫁 / death_imprint 死亡印记 /
--   snd 切割 / build5 攒到5星（潜行中=预谋伏击宏，非潜行=出血；盗贼的尊严涨星天然吸收）/
--   rupture 割裂 / build1 攒1星 / expose_armor 破甲（受开关控制）/ shadow_dance 暗影之舞
-- 新增步骤：
--   dance_entry 舞内第一步（实现见 Subtlety.lua）
--
-- 档位语义与毒敏一致：
--   0  = 全空（CP=0，转嫁存量=0）
--   5  = Boss 身上有星（CP>=1）
--   10 = Boss 有星 + 转嫁存量（CP>=1 且 Redirect>=1）
--   50 = Boss 无星但有转嫁存量（CP=0 且 Redirect>=1，即"5星变种"）
SC.openerSeq = {
    -- 潜行起手树（进战时已潜行，或战前由 State A 潜入）
    stealth = {
        [0]  = {"tricks", "stealth", "build5", "snd", "build1", "expose_armor", "shadow_dance", "dance_entry"},
        [5]  = {"tricks", "snd", "build5", "rupture", "build1", "expose_armor", "shadow_dance", "dance_entry"},
        [50] = {"tricks", "redirect", "snd", "stealth", "build5", "rupture", "build1", "expose_armor", "shadow_dance", "dance_entry"},
        [10] = {"tricks", "snd", "redirect", "death_imprint", "build5", "rupture", "build1", "expose_armor", "shadow_dance", "dance_entry"},
    },
    -- 直进起手树（非潜行进战）：= 潜行树去掉 stealth 与进场伏击两步，其余完全相同。
    -- build5 在非潜行时自动返回出血，配合盗贼的尊严攒到 5 星再打切割。
    direct = {
        [0]  = {"tricks", "build5", "snd", "build1", "expose_armor", "shadow_dance", "dance_entry"},
        [5]  = {"tricks", "snd", "build5", "rupture", "build1", "expose_armor", "shadow_dance", "dance_entry"},
        [50] = {"tricks", "redirect", "snd", "build5", "rupture", "build1", "expose_armor", "shadow_dance", "dance_entry"},
        [10] = {"tricks", "snd", "redirect", "death_imprint", "build5", "rupture", "build1", "expose_armor", "shadow_dance", "dance_entry"},
    },
}

-- 取战敏起手表
-- tree：进战首帧按潜行状态快照定型（stealth / direct），加锁后不翻转
-- tier：档位检测结果（0 / 5 / 10 / 50）
function SC.GetOpenerSequence(tree, tier)
    local fam = SC.openerSeq[tree] or SC.openerSeq.stealth
    return fam[tier] or fam[0]
end

LiuyueChrono._subtletyCombat = SC
