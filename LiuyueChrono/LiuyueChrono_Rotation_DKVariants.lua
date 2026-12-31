local _, L = ...
local function register(baseId, id, label, order, policy)
    local base = L.Rotations[baseId]
    local definition, meta = {}, {}
    for k, v in pairs(base) do definition[k] = v end
    for k, v in pairs(base.meta) do meta[k] = v end
    meta.baseSpec, meta.keyTalents = baseId, nil
    meta.planLabel, meta.planOrder = label, order
    -- 只有冰霜的两个流派替换循环入口，邪恶系变体继续使用自己的基础循环。
    if policy then definition.GetNextSpell = policy.GetNextSpell end
    definition.ActionEntries = {}
    for i, action in ipairs(base.ActionEntries) do definition.ActionEntries[i] = { unpack(action) } end
    definition.meta, definition.name = meta, "小六月（" .. label .. "）"
    L:RegisterRotation(id, definition)
end

register("frost_dk", "frost_dk_blood", "血冰传染", 11, L.FrostDK.Blood)
register("frost_dk", "frost_dk_unholy", "邪冰传染", 12, L.FrostDK.Unholy)
register("unholy_dk", "unholy_dk_twohand", "双手邪 DK", 11)
register("unholy_dk", "unholy_dk_decay", "凋零邪 DK", 12)
