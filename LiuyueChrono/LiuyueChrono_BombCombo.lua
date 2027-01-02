-- ============================================================
-- 炸弹合流（炸弹 + 填充技能 合并宏）· 2026-11-14 用户方案
-- ============================================================
-- 背景：炸弹是纯 /use 席位时，一旦放不出来（[@cursor] 无效 / 超距 / 背包空 / CD），
--   按钮按下去"没反应"，要等熔断（2.5s 校验 + 停推 30s）才继续 → 嗜血期白丢 1~2 个 GCD。
-- 方案（用户提出）：把炸弹行和"填充技能"写进同一个宏：
--     /use [@cursor] 萨隆邪铁炸弹
--     /cast 闪电箭
--   炸弹放得出来就顺手丢，放不出来也只是这一行失败，填充技能照读 → 零空转。
--
-- 实现要点：
--   1. 本文件集中登记「专精 → 填充技能名 → 炸弹种类」，加载时自动：
--        · 在该专精 ActionEntries 里**按名字找到填充席位**（不硬编码 ID，避免等级/别名踩坑）
--        · 追加一个合并席位（ID 由本文件分配，-33600 起）
--        · 把该专精登记进 _selfBombSpecs（通用流程不再推 -113，避免两套打架）
--   2. 推荐出口（RotationButton）把"填充技能"换成合并席位，判定统一：
--        开关开 + 首领目标 + 背包有货 + 炸弹不在 CD + 不在场景停推窗
--
-- 铁律：**只对首领目标用**（小怪绝对不用炸弹）；**不判距离**——远了炸弹失败，填充照读。
-- 加载顺序：TOC 里排在所有 Rotation 之后、RotationButton 之前。
-- ============================================================
local _, LiuyueChrono = ...

local BC = {}

-- 【专精表】spell = 填充技能名（必须与席位宏里的 /cast 名一致）
--   bomb = "saron"(远程投掷 10 码) | "heat"(近战自身 15 码) | "both"
--   alt  = 备用填充（低蓝/换系时的第二个填充，如术士的烧尽、冰DK的冰霜打击）
local DEFS = {
    elemental     = { spell = "闪电箭",   bomb = "saron" },
    affliction    = { spell = "暗影箭",   bomb = "saron" },
    destruction   = { spell = "暗影箭",   bomb = "saron", alt = { spell = "烧尽", bomb = "saron" } },
    demonology    = { spell = "暗影箭",   bomb = "saron", alt = { spell = "烧尽", bomb = "saron" } },
    beast_mastery = { spell = "稳固射击", bomb = "saron" },
    marksmanship  = { spell = "稳固射击", bomb = "saron" },
    survival      = { spell = "稳固射击", bomb = "saron" },
    fire_mage     = { spell = "火球术",   bomb = "saron" },
    enhancement   = { spell = "风暴打击", bomb = "both", alt = { spell = "闪电箭", bomb = "saron" } },
    retribution   = { spell = "十字军打击", bomb = "both" },
    frost_dk      = { spell = "湮没",     bomb = "both", alt = { spell = "冰霜打击", bomb = "heat" } },
    balance       = { spell = "愤怒",     bomb = "saron" },
}

-- 各专精原有的"纯炸弹席位"：这些席位被自己循环推荐时同样会空转（按了没反应），
-- 所以在推荐出口也一并换成合并席位（合并宏 = 炸弹 + 填充，严格更优）。
BC.PURE_BOMB = {
    fire_mage    = { -41119 },
    enhancement  = { -775, -776 },
    retribution  = { -42641, -41119 },
    frost_dk     = { -7105 },
}

-- 【药水合流】药水席位 → "药水 + 填充"合并席位
--   药水喝不下去（CD 中 / 这场已喝过 / 没带）时，合并宏照样读填充技能 → 不空转。
--   时机仍由 PotionManager 决定（它只在"该喝"的时刻返回这些席位），这里只换宏形态。
BC.POTION_MAP = {
    frost_mage = { [-205] = -33402, [-219] = -33403, [-221] = -33404, [-222] = -33405 },
    fire_mage  = { [-205] = -33406, [-219] = -33407, [-221] = -33408, [-222] = -33409 },
}

-- 【药水合流·自动生成】专精 → 填充技能名。
--   加载时自动在该专精 ActionEntries 里按名字找干净填充席位，
--   再生成 4 个"药水 + 填充"合并席位（速度/狂野魔法/不灭/狂野魔精），
--   并把「药水席位 → 合并席位」映射写进 POTION_MAP。
--   这些专精的药水由 PotionManager 通用调度（返回 -205/-219/-221/-222 纯 /use 席位）。
BC.POTION_DEFS = {
    arms_warrior        = { spell = "英勇打击" },
    fury_warrior        = { spell = "英勇打击" },
    protection_warrior  = { spell = "英勇打击" },
    blood_dk            = { spell = "心脏打击" },
    unholy_dk           = { spell = "天灾打击" },
    balance             = { spell = "愤怒" },
    beast_mastery       = { spell = "稳固射击" },
    marksmanship        = { spell = "稳固射击" },
    survival            = { spell = "稳固射击" },
    combat              = { spell = "影袭" },
    destruction         = { spell = "暗影箭" },
    protection          = { spell = "正义盾击" },
    shadow              = { spell = "精神鞭笞" },
}

-- 药水种类：席位 ID 必须与 PotionManager / 公共席位一致
BC.POTIONS = {
    { seat = -205, item = "速度药水" },
    { seat = -219, item = "狂野魔法药水" },
    { seat = -221, item = "不灭药水" },
    { seat = -222, item = "狂野魔精药水" },
}

BC.DEFS = DEFS
BC.BOMB_SARON = 41119
BC.BOMB_HEAT  = 42641

-- 读条法系的填充宏保留客户端排好的下一发。近战与引导的宏维持各自原策略。
local keepQueue = { elemental=true, fire_mage=true, balance=true,
    affliction=true, demonology=true, destruction=true }

local function BuildMacro(spell, bomb, specKey)
    local lines = { "#showtooltip " .. spell }
    if bomb == "heat" or bomb == "both" then
        lines[#lines + 1] = "/use 通用热力工程炸药"
    end
    if bomb == "saron" or bomb == "both" then
        lines[#lines + 1] = "/use [@cursor] 萨隆邪铁炸弹"
    end
    lines[#lines + 1] = "/cast " .. spell
    if not keepQueue[specKey] then lines[#lines + 1] = "/cqs" end
    return table.concat(lines, "\n")
end

-- 在 ActionEntries 里按"技能名"找填充席位：
--   要求 /cast <spell>，且宏里**不含炸弹/手套/药水**（必须是干净的填充席位）
local function FindFillerSeat(actions, spell)
    local needle = "/cast " .. spell
    local bestId, bestLen
    for _, a in ipairs(actions) do
        local id, kind, text = a[1], a[2], a[3]
        local hit = false
        if kind == "spell" and text == spell then
            hit = true                       -- 纯法术席位（{id,"spell","火球术"}）
        elseif kind == "macro" and type(text) == "string"
            and text:find("/cast", 1, true) and text:find(spell, 1, true) then
            -- 干净填充：用 /cast 施放该技能，且**不含任何物品使用**（炸弹/手套/药水/饰品）
            local dirty = text:find("/use ", 1, true) or text:find("药水", 1, true)
                or text:find("萨隆邪铁", 1, true) or text:find("通用热力", 1, true)
            hit = not dirty
        end
        if id and hit then
            local len = (type(text) == "string" and #text) or 0
            if not bestLen or len < bestLen then bestId, bestLen = id, len end
        end
    end
    return bestId
end

-- 【注册】自动找填充席位 + 追加合并席位（幂等）
function BC:Install()
    if self._installed then return end
    self._installed = true
    LiuyueChrono._selfBombSpecs = LiuyueChrono._selfBombSpecs or {}
    local nextId = -33600
    self.seats = {}
    -- 【药水合流】自动生成"药水 + 填充"席位（每专精 4 个）
    local nextPotionSeat = -33700
    self.POTION_MAP = self.POTION_MAP or {}
    for specKey, pdef in pairs(self.POTION_DEFS or {}) do
        local prot = LiuyueChrono.Rotations and LiuyueChrono.Rotations[specKey]
        local pactions = prot and prot.ActionEntries
        if pactions then
            local pfiller = FindFillerSeat(pactions, pdef.spell)
            if pfiller then
                local map = {}
                for _, pot in ipairs(self.POTIONS) do
                    nextPotionSeat = nextPotionSeat - 1
                    pactions[#pactions + 1] = { nextPotionSeat, "macro",
                        "#showtooltip " .. pdef.spell .. "\n/startattack\n/use " .. pot.item
                        .. "\n/cast " .. pdef.spell .. (keepQueue[specKey] and "" or "\n/cqs") }
                    map[pot.seat] = nextPotionSeat
                end
                self.POTION_MAP[specKey] = map
                if LiuyueChrono.DebugLog then
                    LiuyueChrono:DebugLog("BOMBCOMBO", "%s 药水合流：填充=%s → 席位 %s..%s",
                        specKey, tostring(pfiller), tostring(nextPotionSeat), tostring(nextPotionSeat + 3))
                end
            elseif LiuyueChrono.DebugLog then
                LiuyueChrono:DebugLog("BOMBCOMBO", "%s 药水合流跳过：没找到 /cast %s 的干净填充席位", specKey, pdef.spell)
            end
        end
    end
    for specKey, def in pairs(DEFS) do
        local rot = LiuyueChrono.Rotations and LiuyueChrono.Rotations[specKey]
        local actions = rot and rot.ActionEntries
        if actions then
            local fillerId = FindFillerSeat(actions, def.spell)
            if def.alt then def.alt.seatId = FindFillerSeat(actions, def.alt.spell) end
            if fillerId then
                def.seatId = fillerId
                nextId = nextId - 1
                def.comboId = nextId
                actions[#actions + 1] = { def.comboId, "macro", BuildMacro(def.spell, def.bomb, specKey) }
                if def.alt and def.alt.seatId then
                    nextId = nextId - 1
                    def.alt.comboId = nextId
                    actions[#actions + 1] = { def.alt.comboId, "macro", BuildMacro(def.alt.spell, def.alt.bomb, specKey) }
                end
                LiuyueChrono._selfBombSpecs[specKey] = true
                self.seats[specKey] = { filler = def.seatId, combo = def.comboId,
                                        altFiller = def.alt and def.alt.seatId,
                                        altCombo = def.alt and def.alt.comboId }
                if LiuyueChrono.DebugLog then
                    LiuyueChrono:DebugLog("BOMBCOMBO", "%s 填充席位=%s → 合并席位=%s（%s）",
                        specKey, tostring(def.seatId), tostring(def.comboId), def.spell)
                end
            elseif LiuyueChrono.DebugLog then
                LiuyueChrono:DebugLog("BOMBCOMBO", "%s 没找到干净填充席位（/cast %s）→ 跳过", specKey, def.spell)
            end
        end
    end
end

-- 【判定】炸弹此刻能不能用（开关 / 首领 / 背包 / CD / 场景）
function BC:Available(bombKind)
    if not (LiuyueChrono.IsBombsEnabled and LiuyueChrono:IsBombsEnabled()) then return false end
    local APL = LiuyueChrono.APL
    if not (APL and APL.IsTargetBossUnit and APL:IsTargetBossUnit()) then return false end
    local Aux = LiuyueChrono.AuxManager
    if Aux and Aux.BombSceneHold and Aux:BombSceneHold() then return false end
    local CS = LiuyueChrono.CombatState
    local function ready(id)
        local cnt = (GetItemCount and (GetItemCount(id, false, false) or 0)) or 0
        if cnt <= 0 then return false end
        local cd = (CS and CS.GetBagItemCD and (CS:GetBagItemCD(id) or 0)) or 0
        return cd <= 0
    end
    if bombKind == "heat" then return ready(self.BOMB_HEAT) end
    if bombKind == "saron" then return ready(self.BOMB_SARON) end
    return ready(self.BOMB_HEAT) or ready(self.BOMB_SARON)
end

-- 【换席位】推荐出口调用：推荐的正是该专精"填充席位"且炸弹可用 → 换成合并席位
function BC:TrySwap(specKey, spellID)
    if not specKey or not spellID then return nil end
    if specKey=="frost_dk" then
        local frost=LiuyueChrono.FrostDK
        if not (frost and frost.AllowBomb and frost.AllowBomb()) then return nil end
    end
    if specKey=="retribution" and (spellID==35395 or spellID==-42641 or spellID==-41119) then
        local ret=LiuyueChrono.Rotations and LiuyueChrono.Rotations.retribution
        if ret and ret.AllowBomb and not ret.AllowBomb() then return nil end
    end
    local def = DEFS[specKey]
    if not def or not def.seatId then return nil end
    if spellID == def.seatId then
        if self:Available(def.bomb) then return def.comboId end
    elseif def.alt and def.alt.seatId and spellID == def.alt.seatId then
        if self:Available(def.alt.bomb) then return def.alt.comboId end
    else
        -- 原有纯炸弹席位：换成「炸弹 + 填充」，避免"按了没反应"
        local pure = self.PURE_BOMB and self.PURE_BOMB[specKey]
        if pure then
            for _, id in ipairs(pure) do
                if spellID == id then
                    if self:Available(def.bomb) then return def.comboId end
                    return nil
                end
            end
        end
    end
    return nil
end

-- 【换席位·药水】推荐的正是药水席位 → 换成"药水+填充"合并席位
function BC:TrySwapPotion(specKey, spellID)
    if not specKey or not spellID then return nil end
    local map = self.POTION_MAP and self.POTION_MAP[specKey]
    local combo = map and map[spellID]
    return combo
end

function BC:Status()
    local parts = {}
    for specKey, def in pairs(DEFS) do
        parts[#parts + 1] = string.format("%-14s 填充=%s 合并=%s (%s)",
            specKey, tostring(def.seatId or "未找到"), tostring(def.comboId or "-"), def.spell)
    end
    table.sort(parts)
    return table.concat(parts, "\n")
end

LiuyueChrono.BombCombo = BC
-- TOC 里排在所有 Rotation 之后、RotationButton 之前：此处直接注册（找填充席位 + 追加合并席位）
BC:Install()
