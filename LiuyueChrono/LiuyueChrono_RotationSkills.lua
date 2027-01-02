local _, L = ...
local Skills = {}
L.RotationSkills = Skills

-- 顺序也用于低等级填充。第三列只列不依赖触发的填充技。
local catalog = {
    arms_warrior={"致死打击 压制 猛击 斩杀 英勇打击 顺劈斩","利刃风暴 鲁莽","致死打击 英勇打击"},
    fury_warrior={"嗜血 旋风斩 猛击 斩杀 英勇打击 顺劈斩 乘胜追击","死亡之愿 鲁莽","嗜血 英勇打击"},
    protection_warrior={"盾牌猛击 复仇 毁灭打击 雷霆一击 英勇打击 顺劈斩","鲁莽","盾牌猛击 复仇 毁灭打击 英勇打击"},
    protection_warrior_revenge={"复仇 盾牌猛击 毁灭打击 英勇打击","鲁莽","复仇 盾牌猛击 英勇打击"},
    combat={"影袭 刀扇 割裂 刺骨","剑刃乱舞 冲动 杀戮盛筵","影袭"},
    assassination={"毁伤 影袭 刀扇 割裂 毒伤","冷血","毁伤 影袭"},
    subtlety={"背刺 出血 伏击 刀扇 割裂 刺骨","暗影之舞 剑刃乱舞","出血 背刺"},
    subtlety_combat={"背刺 出血 伏击 刀扇 割裂 刺骨","暗影之舞 剑刃乱舞","出血 背刺"},
    arcane_mage={"奥术冲击 奥术飞弹 奥术弹幕 魔爆术 暴风雪 火球术","奥术强化 冰冷血脉 镜像 唤醒","奥术冲击 火球术 奥术飞弹"},
    holy_priest={"治疗之环 治疗祷言 快速治疗 愈合祷言 恢复 治疗术","守护之魂",""},
    blood_dk_dps={"冰冷触摸 暗影打击 传染 心脏打击 鲜血打击 灵界打击 死亡缠绕 血液沸腾","邪恶狂乱 符文刃舞 符文武器增效 亡者复生","冰冷触摸 暗影打击 鲜血打击"},
    fire_mage={"火球术 炎爆术 活动炸弹 灼烧 霜火之箭","燃烧 镜像","火球术 灼烧"},
    frost_mage={"寒冰箭 冰枪术 深度冻结 霜火之箭 暴风雪 冰锥术 冰霜新星","冰冷血脉 急速冷却 镜像","寒冰箭 火球术"},
    shadow={"心灵震爆 精神鞭笞 暗言术：痛 吸血鬼之触 噬灵疫病 暗言术：灭 精神灼烧","暗影魔 暗言术：渊","心灵震爆 精神鞭笞"},
    discipline={"惩击 神圣之火 暗言术：痛","心灵专注","惩击"},
    feral_cat={"撕碎 裂伤 斜掠 割裂 凶猛撕咬 横扫","狂暴 猛虎之怒","裂伤 撕碎"},
    feral_bear={"裂伤 割伤 横扫 重殴 精灵之火","狂暴","裂伤 横扫 重殴"},
    balance={"愤怒 星火术 月火术 虫群 飓风","星辰坠落 自然之力","愤怒 星火术"},
    resto_druid={"愤怒 月火术","","愤怒"},
    elemental={"闪电箭 闪电链 烈焰震击 熔岩爆裂 大地震击","元素掌握 火元素图腾","闪电箭"},
    enhancement={"风暴打击 熔岩强击 熔岩猛击 大地震击 烈焰震击 闪电箭","野性狼魂 火元素图腾","风暴打击 熔岩猛击"},
    resto_shaman={"闪电箭 烈焰震击","","闪电箭"},
    retribution={"审判 智慧审判 圣光审判 十字军打击 神圣风暴 驱邪术 奉献","复仇之怒","智慧审判 十字军打击"},
    protection={"审判 智慧审判 正义之锤 正义盾击 奉献","复仇之怒","智慧审判 正义之锤"},
    holy_paladin={"审判 智慧审判 圣光审判","",""},
    -- 主技能必须先于宏尾的杀戮命令命中，否则三种射击会共用杀戮命令的开关和宏。
    beast_mastery={"稳固射击 奥术射击 多重射击 瞄准射击 杀戮射击 毒蛇钉刺 雄鹰射击 蝰蛇钉刺","急速射击 狂野怒火 杀戮命令","稳固射击 奥术射击"},
    marksmanship={"稳固射击 奥术射击 瞄准射击 多重射击 奇美拉射击 杀戮射击","急速射击 准备就绪 杀戮命令","稳固射击 奥术射击"},
    survival={"稳固射击 奥术射击 瞄准射击 爆炸射击 黑箭 多重射击 杀戮射击","急速射击 杀戮命令","稳固射击 奥术射击"},
    affliction={"暗影箭 腐蚀术 痛苦无常 痛苦诅咒 鬼影缠身 吸取灵魂","","暗影箭"},
    demonology={"暗影箭 烧尽 灵魂之火 腐蚀术 献祭","恶魔变形 恶魔增效","暗影箭 烧尽"},
    destruction={"烧尽 暗影箭 献祭 燃烧 混乱之箭 腐蚀术","恶魔增效","烧尽 暗影箭"},
    frost_dk={"冰冷触摸 暗影打击 传染 湮没 冰霜打击 凛风冲击 鲜血打击","铜墙铁壁 死从天降 符文武器增效","冰冷触摸 暗影打击 鲜血打击"},
    unholy_dk={"冰冷触摸 暗影打击 天灾打击 鲜血打击 死亡缠绕","召唤石像鬼 符文武器增效","暗影打击 鲜血打击"},
    blood_dk={"冰冷触摸 暗影打击 鲜血打击 心脏打击 灵界打击 死亡缠绕","符文刃舞 符文武器增效","暗影打击 鲜血打击"},
}

local starterSpells = {
    MAGE={116,133}, WARRIOR={78}, ROGUE={1752}, PRIEST={585},
    DRUID={5176}, SHAMAN={403}, PALADIN={20271}, HUNTER={3044,75},
    WARLOCK={686}, DEATHKNIGHT={45477,45462},
}
local levelingPlan = {
    MAGE="frost_mage", WARRIOR="arms_warrior", ROGUE="combat", PRIEST="shadow",
    DRUID="balance", SHAMAN="elemental", PALADIN="retribution", HUNTER="beast_mastery",
    WARLOCK="affliction", DEATHKNIGHT="blood_dk",
}

function Skills.LevelingPlan(class, selected)
    if selected and L.Registry.GetPlanClass(selected) == class then return selected end
    local fallback = levelingPlan[class]
    if fallback and L.Rotations[fallback] then return fallback end
end

local existingKeys = {
    ["蝰蛇钉刺"]="autoViperSting",
    ["冰枪术"]="useIceLance", ["冰锥术"]="useConeOfCold", ["冰霜新星"]="useFrostNova",
    ["冰冷血脉"]="autoIcyVeins", ["急速冷却"]="autoColdSnap", ["镜像"]="autoMirror",
    ["剑刃乱舞"]="enableBladeFlurry", ["杀戮盛筵"]="enableKillingSpree",
    ["冲动"]="enableAdrenalineRush", ["暗言术：灭"]="autoSWD",
    ["精神灼烧"]="autoMindSear", ["暗影魔"]="autoShadowFiend",
}

local book
local function SpellBook()
    if book then return book end
    local spells = {}
    if GetNumSpellTabs and GetSpellTabInfo and GetSpellBookItemName and GetSpellBookItemInfo then
        for tab = 1, GetNumSpellTabs() do
            local _, _, offset, count = GetSpellTabInfo(tab)
            for slot = (offset or 0) + 1, (offset or 0) + (count or 0) do
                local kind, id = GetSpellBookItemInfo(slot, BOOKTYPE_SPELL or "spell")
                local name = GetSpellBookItemName(slot, BOOKTYPE_SPELL or "spell")
                if kind == "SPELL" and name and type(id) == "number" then spells[name] = id end
            end
        end
    end
    book = spells
    return spells
end

function Skills.Learned(name, id)
    if id and ((IsSpellKnown and IsSpellKnown(id)) or (IsPlayerSpell and IsPlayerSpell(id))) then return id end
    local learned = SpellBook()[name]
    if learned then return learned end
    local spellID = GetSpellInfo and select(7, GetSpellInfo(name))
    if type(spellID) == "number" and IsSpellKnown and IsSpellKnown(spellID) then return spellID end
end

local events = CreateFrame("Frame")
events:RegisterEvent("SPELLS_CHANGED")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:SetScript("OnEvent", function() book = nil end)

local function SpellOfAction(action, wanted)
    if action[2] == "spell" then return wanted[action[3]] and action[3] end
    if action[2] ~= "macro" or type(action[3]) ~= "string" then return end
    for line in action[3]:gmatch("[^\r\n]+") do
        local command = line:match("^%s*/cast%s+(.+)")
        if command then
            local name = command:gsub("%b[]", ""):match("^%s*!?(.-)%s*$")
            if wanted[name] then return name end
        end
    end
end

local function FindConfig(options, name)
    local key = existingKeys[name]
    if key and options[key] and options[key].type == "toggle" then return key, options[key] end
    for key, opt in pairs(options) do
        if opt.type == "toggle" and (opt.name == name or opt.name == "自动" .. name
            or opt.name == "使用" .. name) then return key, opt end
    end
end

local function RegisterCatalog(spec, rotation, data)
    local wanted, cards, bySeat, originals = {}, {}, {}, {}
    local frostCards = rotation.SkillCards
    local ok, options = pcall(rotation.GetOptions or function() return {} end)
    if not ok or type(options) ~= "table" then options = {} end
    for group = 1, 2 do
        for name in data[group]:gmatch("%S+") do
            local key, option = FindConfig(options, name)
            local card = {name=name, utility=group==2, key=key, option=option,
                skillKey="skillEnabled:" .. name}
            -- 技能卡与策略共用一个枚举值。宏编辑、禁用检查继续使用布尔接口。
            if name=="传染" and options.pestilenceMode then
                local mode=options.pestilenceMode
                card.key,card.skillMode,card.id="pestilenceMode",mode,50842
                card.option={
                    get=function() return mode.get()~="off" end,
                    set=function(_,on) mode.set(nil,on and "auto" or "off") end,
                }
            end
            cards[#cards+1], wanted[name] = card, card
        end
    end
    for _, action in ipairs(rotation.ActionEntries) do
        local name = SpellOfAction(action, wanted)
        if name then
            local card = wanted[name]
            bySeat[action[1]] = card
            local template = action[2] == "spell" and "/cast " .. action[3] or action[3]
            originals[action[1]] = {kind=action[2], text=action[3], template=template}
            if not card.macro then card.macro = action[1] end
            if action[1] > 0 and L.Util.SpellName(action[1]) == name then card.id = action[1] end
        end
    end
    local existingEditable = {}
    for _, entry in ipairs(rotation.EditableMacros or {}) do existingEditable[entry.seat] = true end
    for _, card in ipairs(frostCards or {}) do
        if card.macro and not card.item and (not wanted[card.name] or card.macro < 0) then
            local extra = {name=card.name, id=card.id, macro=card.macro, key=card.key,
                utility=card.utility, source=card.id == 42842 and "寒冰箭" or card.name, skillKey="skillEnabled:"..card.name}
            local sourceCard = bySeat[card.macro]
            if sourceCard then
                extra.skillKey, extra.option = sourceCard.skillKey, sourceCard.option
            elseif card.key then
                extra.option = options[card.key]
            end
            cards[#cards+1] = extra
            bySeat[card.macro] = extra
        end
    end
    for i = #cards, 1, -1 do
        if not cards[i].macro then table.remove(cards, i) end
    end
    for _, card in ipairs(cards) do
        card.icon = card.id and GetSpellTexture(card.id) or GetSpellTexture(card.name)
        card.config = card.option
        if not card.config then
            local configKey = card.skillKey
            card.config = {get=function() return L:GetSpecConfig(configKey) ~= false end,
                set=function(_, value) L:SetSpecConfig(configKey, value == true) end}
        end
        card.learned = function()
            local name = card.source or card.name
            return (name == "种族爆发" and 1) or Skills.Learned(name, card.id)
                or (card.id and rotation.LearnedSkill and rotation.LearnedSkill(card.id))
        end
    end
    local fallback = {}
    for name in data[3]:gmatch("%S+") do
        local card = wanted[name]
        if card and card.macro then fallback[#fallback+1] = card end
    end
    local starters = {}
    if not rotation.meta.healer then
        for i, id in ipairs(starterSpells[rotation.meta.class] or {}) do
            local name = L.Util.SpellName(id)
            if name then
                local seat = -39000 - i
                rotation.ActionEntries[#rotation.ActionEntries+1] = {seat, "macro", "/cast " .. name}
                local configKey = "skillEnabled:" .. name
                starters[#starters+1] = {id=id,name=name,macro=seat,
                    learned=function() return Skills.Learned(name,id) end,
                    config={get=function() return L:GetSpecConfig(configKey) ~= false end}}
            end
        end
    end
    rotation.SkillStarters = starters
    rotation.SkillCards = cards
    rotation.SkillBySeat = bySeat
    rotation.SkillFallback = fallback
    rotation.SkillDefaults = originals
    rotation.ExistingEditableSkills = existingEditable
end

function Skills.Enabled(card)
    return card and card.learned() and card.config.get()
end

function Skills.Allowed(spec, action)
    return Skills.CanUse(L.Rotations[spec], action)
end

function Skills.CanUse(rotation, action)
    local card = rotation and rotation.SkillBySeat and rotation.SkillBySeat[action]
    if card and L.ActionHistory and L.ActionHistory:Skip(action) then return false end
    return not card or Skills.Enabled(card)
end

function Skills.MacroOption(rotation, seat)
    local default = rotation.SkillDefaults[seat]
    if not default then return end
    local function get()
        local overrides = L:GetSpecConfig("skillMacroOverrides")
        return (overrides and overrides[seat]) or default.template
    end
    local function set(_, raw)
        local text, reason = L.ValidateEditableMacro(raw)
        if not text and reason ~= "empty" then return false, reason end
        -- 用户可增删附加行，技能的原始施放行须保留，避免丢掉引导、目标或姿态保护。
        if text and text ~= default.template then
            for line in default.template:gmatch("[^\r\n]+") do
                if line:match("^%s*/cast") and not ("\n" .. text .. "\n"):find("\n" .. line .. "\n",1,true) then
                    return false, "请保留原宏的技能施放行"
                end
            end
        end
        local overrides = L:GetSpecConfig("skillMacroOverrides") or {}
        overrides[seat] = text ~= default.template and text or nil
        L:SetSpecConfig("skillMacroOverrides", overrides)
        L.RotationButton.OnSpecChanged(nil, L.Registry.ResolveActivePlan())
        return true
    end
    return {get=get,set=set}, function() return default.template end
end

local racial = {
    ["血性狂怒"] = {"Orc", 20572, 33697, 33702},
    ["狂暴"] = {"Troll", 26297},
    ["石像形态"] = {"Dwarf", 20594},
    ["狮心"] = {"Human"},
    ["奥术洪流"] = {"BloodElf", 28730, 25046, 50613, 69179, 80483},
}

function Skills.LearnedRacial(name)
    local rule = racial[name]
    local race = UnitRace and select(2, UnitRace("player"))
    if not rule or race ~= rule[1] then return nil end
    local learned = Skills.Learned(name)
    for i = 2, #rule do learned = learned or Skills.Learned(name, rule[i]) end
    return learned
end

function Skills.FilterEquipmentAndRace(text)
    if type(text) ~= "string" then return text end
    -- 惩戒骑和火法的独立饰品按钮由装备调度器实时检查。登录时的空槽不能永久删掉按钮。
    if (L._currentSpecKey == "retribution" or L._currentSpecKey == "fire_mage")
        and (text == "/use 13" or text == "/use 14") then return text end
    local out = {}
    for line in (text .. "\n"):gmatch("(.-)\n") do
        local cast = line:match("^%s*/cast%s+(.+)")
        local name = cast and cast:gsub("%b[]", ""):gsub("%s*%(种族特长%)%s*$", ""):match("^%s*(.-)%s*$")
        local rule = name and racial[name]
        if name == "狂暴" and cast and not cast:find("(种族特长)", 1, true)
            and UnitClass and select(2, UnitClass("player")) == "DRUID" then rule = nil end
        local keep = not rule or Skills.LearnedRacial(name) ~= nil
        local use = line:match("^%s*/use%s+(.+)")
        local slot = use and tonumber((use:gsub("%b[]", "")))
        if slot == 10 and L.IsGlovesEnabled and not L:IsGlovesEnabled() then keep = false end
        if keep and (slot == 13 or slot == 14) and GetInventoryItemID and GetItemSpell then
            local id = GetInventoryItemID("player", slot)
            -- 缓存未就绪时保留，避免把刚换上的主动饰品误判成被动。
            keep = id and (GetItemSpell(id) or not (GetItemInfo and GetItemInfo(id)))
        end
        if keep then out[#out + 1] = line end
    end
    return table.concat(out, "\n")
end

function Skills.IsCasterDPS(rotation)
    local class = rotation and rotation.meta and rotation.meta.class
    return class == "MAGE" or class == "WARLOCK"
end

function Skills.Fallback(rotation, respectCasting, disabledCard)
    if not rotation or (rotation.meta and rotation.meta.healer) then return 6603 end
    if not UnitCanAttack("player", "target") or UnitIsDead("target")
        or (UnitChannelInfo and UnitChannelInfo("player")) then return 6603 end
    local casting = respectCasting and UnitCastingInfo and UnitCastingInfo("player")
    if casting then
        -- 法师的原技能卡关闭或不可用时，允许在当前读条末端预排仍然启用的填充技。
        -- 保留引导、场景停手、无目标和非技能卡路径原有的保护。
        if not disabledCard or not rotation.meta or rotation.meta.class ~= "MAGE"
            or not UnitAffectingCombat("player") or (L.WAHost and L.WAHost:IsWA()) then return 6603 end
    end
    local moving = respectCasting and GetUnitSpeed and GetUnitSpeed("player") > 0
    local guard = respectCasting and L.V2 and L.V2.CastGuard
    local gcd, window = L.CombatState:GetSpellCD(61304), L.Util.CastWindow(casting and 0 or nil)
    if casting then
        gcd = L.Util.GCDCover(gcd)
        if gcd > window then return 6603 end
    end
    local function pick(list)
        for _, fallback in ipairs(list) do
            local id = fallback.learned()
            local canCast = id and (not moving or (GetSpellInfo and select(4, GetSpellInfo(id)) == 0))
            if canCast and (not rotation.AllowFallback or rotation.AllowFallback(id)) and not (L.ActionHistory and L.ActionHistory:Skip(fallback.macro))
                and fallback.config.get() and IsUsableSpell and IsUsableSpell(id)
                and (not IsSpellInRange or IsSpellInRange(fallback.name, "target") ~= 0)
                and L.Util.CD(id, gcd) <= window and (not guard or not guard:ShouldHold(id)) then
                return fallback.macro
            end
        end
    end
    return pick(rotation.SkillFallback or {})
        or ((UnitLevel("player") or 80) < 80 and pick(rotation.SkillStarters or {})) or 6603
end

function Skills.Resolve(rotation, action)
    if not rotation.SkillBySeat or Skills.CanUse(rotation, action) then return action end
    return Skills.Fallback(rotation, Skills.IsCasterDPS(rotation), true)
end

for spec, rotation in pairs(L.Rotations) do
    local data = catalog[spec] or (rotation.meta and catalog[rotation.meta.baseSpec])
    if not data and rotation.meta and rotation.meta.class == "SHAMAN" and rotation.meta.tab == 2 then
        data = catalog.enhancement
    end
    if data and rotation.meta and not rotation.imported then RegisterCatalog(spec, rotation, data) end
end
