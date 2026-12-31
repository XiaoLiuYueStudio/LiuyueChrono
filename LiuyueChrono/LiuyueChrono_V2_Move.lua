-- ============================================================
-- LiuyueChrono V2 · 位移安全（冲锋/拦截/暗影步这类"突进"技能）
--
-- 对标圣光之花的 Lun_BossRules_AllowCharge：五类检查任一命中就禁止突进，
-- 避免"一头冲进大爆炸/顺劈/地火"当场暴毙。
--   ① 自身危险 debuff（沉默/定身外的易伤、点名等）
--   ② 目标正在读危险法术（交给 V2.Boss 的名单，读条中+hold 窗口）
--   ③ 目标身上的"禁冲"buff
--   ④ 目标身上的"禁冲"debuff
--   ⑤ 目标名字在黑名单（某些 BOSS/小怪不能贴脸）
--
-- 默认名单为空：不臆造 BOSS 规则，数据层按需注册；
--   V2.Move:AddSelfDebuff("妖术")　V2.Move:AddBlockName("亵渎者萨拉德雷")
-- ============================================================
local _, LiuyueChrono = ...

local V2 = LiuyueChrono.V2
if not V2 then return end

local Move = {}
V2.Move = Move

local selfDebuffNames = {}   -- 中文名
local selfDebuffIDs = {}     -- spellID
local blockNames = {}        -- 目标名字黑名单
local blockBuffIDs = {}
local blockDebuffIDs = {}

local function now() return GetTime() end

function Move:AddSelfDebuff(key)
    if type(key) == "number" then selfDebuffIDs[key] = true else selfDebuffNames[tostring(key)] = true end
end

function Move:AddBlockName(name)
    if name then blockNames[tostring(name)] = true end
end

function Move:AddBlockAura(id, isDebuff)
    if type(id) ~= "number" then return end
    if isDebuff then blockDebuffIDs[id] = true else blockBuffIDs[id] = true end
end

function Move:Clear()
    selfDebuffNames, selfDebuffIDs = {}, {}
    blockNames, blockBuffIDs, blockDebuffIDs = {}, {}, {}
end

-- 自身是否带危险 debuff
local function selfHasDangerDebuff()
    if next(selfDebuffIDs) == nil and next(selfDebuffNames) == nil then return false end
    for i = 1, 32 do
        local nm, _, _, _, _, _, _, _, _, spellID = UnitDebuff("player", i)
        if not nm then break end
        if spellID and selfDebuffIDs[spellID] then return true, nm end
        if selfDebuffNames[nm] then return true, nm end
    end
    return false
end

-- 目标是否禁冲（名字 / buff / debuff）
local function targetBlocked()
    local nm = UnitName("target")
    if nm and blockNames[nm] then return true, "目标禁冲名单:" .. nm end
    if next(blockBuffIDs) ~= nil then
        for i = 1, 32 do
            local bn, _, _, _, _, _, _, _, _, bid = UnitBuff("target", i)
            if not bn then break end
            if bid and blockBuffIDs[bid] then return true, "目标buff:" .. bn end
        end
    end
    if next(blockDebuffIDs) ~= nil then
        for i = 1, 32 do
            local dn, _, _, _, _, _, _, _, _, did = UnitDebuff("target", i)
            if not dn then break end
            if did and blockDebuffIDs[did] then return true, "目标debuff:" .. dn end
        end
    end
    return false
end

-- 是否允许突进；blockedBy 返回原因（诊断用）
function Move:AllowCharge()
    -- 手动设置的禁冲名单独立于自动生存策略，按当前目标实时生效。
    local rules=LiuyueChronoCommunityDB and LiuyueChronoCommunityDB.targetPolicy
    local rule=rules and rules[UnitName("target")]
    if type(rule)=="table" and rule.charge==false then
        self.lastBlock="自定义禁冲名单"
        return false
    end
    local cfg = V2:Config()
    if not V2:Enabled() then return true end
    if not (cfg.survive and cfg.survive.enable ~= false) then return true end

    -- ② 危险读条（V2.Boss 名单；未加载则跳过）
    if V2.Boss and V2.Boss.IsDanger and V2.Boss:IsDanger() then
        self.lastBlock = "BOSS 危险读条：" .. tostring(V2.Boss:DangerReason())
        return false
    end
    local bad, why = selfHasDangerDebuff()
    if bad then
        self.lastBlock = "自身危险debuff：" .. tostring(why)
        return false
    end
    local tb, twhy = targetBlocked()
    if tb then
        self.lastBlock = twhy
        return false
    end
    self.lastBlock = nil
    return true
end

-- 旧版曾从圣光之花的表中读取，此版本不分发该数据。
-- 五类检查与圣光之花 Lun_BossRules_NoCharge_* 一一对应；用户仍可用 Add* 叠加。
function Move:SyncFromData()
    local R = LiuyueChrono.ChargeRules
    if not R then return 0 end
    local n = 0
    for nm in pairs(R.selfDebuffNames or {}) do self:AddSelfDebuff(nm); n = n + 1 end
    for id in pairs(R.selfDebuffIDs or {}) do self:AddSelfDebuff(id); n = n + 1 end
    for nm in pairs(R.targetNames or {}) do self:AddBlockName(nm); n = n + 1 end
    for id in pairs(R.targetBuffIDs or {}) do self:AddBlockAura(id, false); n = n + 1 end
    for id in pairs(R.targetDebuffIDs or {}) do self:AddBlockAura(id, true); n = n + 1 end
    -- BOSS 读条：注册进 V2.Boss 危险表（ID 与名字两种）
    if V2.Boss and V2.Boss.RegisterDanger then
        for id in pairs(R.bossCastIDs or {}) do
            V2.Boss:RegisterDanger(id, { hold = 3.0, label = "禁冲读条" }); n = n + 1
        end
        for nm in pairs(R.bossCastNames or {}) do
            V2.Boss:RegisterDanger(nm, { hold = 3.0, label = "禁冲读条" }); n = n + 1
        end
    end
    self.dataCount = n
    return n
end

-- 立即灌一次（数据表在 TOC 里先于本文件加载）
pcall(function() Move:SyncFromData() end)

function Move:Diagnose()
    local ok = self:AllowCharge()
    local lines = {}
    lines[#lines + 1] = string.format("突进许可：%s%s", ok and "允许" or "禁止",
        (not ok and self.lastBlock) and ("（" .. self.lastBlock .. "）") or "")
    local nd, nb = 0, 0
    for _ in pairs(selfDebuffNames) do nd = nd + 1 end
    for _ in pairs(selfDebuffIDs) do nd = nd + 1 end
    for _ in pairs(blockNames) do nb = nb + 1 end
    lines[#lines + 1] = string.format("规则：自身debuff %d 条，目标禁冲 %d 条（数据表 %d 条）",
        nd, nb, self.dataCount or 0)
    return lines
end

-- 注册到 V2 收敛表：禁冲窗口内 autoCharge/prePullCharge 读成 false，
-- 循环自然不再推荐冲锋/拦截（不会"被拦后卡住"）。
V2:RegisterOverlay("autoCharge", function(raw)
    if not Move:AllowCharge() then return false end
    return raw
end)
V2:RegisterOverlay("prePullCharge", function(raw)
    if not Move:AllowCharge() then return false end
    return raw
end)
