-- ============================================================
-- 天赋校验模块
-- 1. 自动检测职业+天赋树，更新专精选择
-- 2. 敏锐专精天赋点错提醒
-- ============================================================
local _, LiuyueChrono = ...

-- 天赋ID（用于敏锐点错检测）
local TALENT_IDS = {
    killingSpree       = 2076, -- 杀戮
    hungerForBlood     = 2071, -- 血之饥渴
    shadowDance        = 2081, -- 暗影之舞
    honorAmongThieves  = 2078, -- 盗贼的尊严
    shadowstep         = 1714, -- 暗影步
}

-- FOHL 对齐参考：全30专精技能ID映射（诊断用，主检测仍走三层判据+天赋名扫描）
-- 来源 FOHL F14F585B：spellId -> specId，识别失败时可交叉比对
LiuyueChrono.FOHLSpecIDNames = {
    [250]="鲜血", [251]="冰霜", [252]="邪恶", [102]="平衡", [103]="野性战斗",
    [104]="野性坦克", [105]="恢复", [253]="野兽控制", [254]="射击", [255]="生存",
    [62]="奥术", [63]="火焰", [64]="冰霜", [65]="神圣", [66]="防护",
    [70]="惩戒", [256]="戒律", [257]="神圣", [258]="暗影", [259]="刺杀",
    [260]="战斗", [261]="敏锐", [262]="元素", [263]="增强", [264]="恢复",
    [265]="痛苦", [266]="恶魔学识", [267]="毁灭", [71]="武器", [72]="狂怒",
    [73]="防护",
}

LiuyueChrono.FOHLSpecSpells = {
    [33831]=102, [24858]=102, [50516]=102, [53223]=102, [53225]=102, [53226]=102, [61384]=102, [48505]=102,
    [53199]=102, [53200]=102, [53201]=102, [33876]=103, [33982]=103, [33983]=103, [48565]=103, [48566]=103,
    [22568]=103, [22827]=103, [22828]=103, [22829]=103, [31018]=103, [24248]=103, [48576]=103, [48577]=103,
    [50334]=103, [5217]=103, [49800]=103, [9896]=103, [9752]=103, [9894]=103, [9845]=103, [27008]=103,
    [49799]=103, [49801]=103, [16857]=103, [49376]=103, [33878]=104, [33986]=104, [33987]=104, [48563]=104,
    [48564]=104, [6795]=104, [99]=104, [1735]=104, [9490]=104, [9747]=104, [9898]=104, [26998]=104,
    [48559]=104, [48560]=104, [22842]=104, [5229]=104, [16979]=104, [33745]=104, [48567]=104, [48568]=104,
    [33891]=105, [18562]=105, [48438]=105, [53248]=105, [53249]=105, [53251]=105, [50464]=105, [50465]=105,
    [19574]=253, [53257]=253, [34026]=253, [19577]=253, [34477]=253, [53271]=253, [83381]=253, [83245]=253,
    [19621]=253, [34490]=254, [19506]=254, [53209]=254, [53351]=254, [82928]=254, [19434]=254, [20900]=254,
    [20901]=254, [20902]=254, [20903]=254, [20904]=254, [27065]=254, [49049]=254, [49050]=254, [19386]=255,
    [24132]=255, [24133]=255, [27068]=255, [49011]=255, [49012]=255, [3674]=255, [63668]=255, [63669]=255,
    [63670]=255, [63671]=255, [63672]=255, [53301]=255, [60051]=255, [60052]=255, [60053]=255, [12043]=62,
    [12042]=62, [31589]=62, [44425]=62, [44780]=62, [44781]=62, [28682]=63, [48108]=63, [31661]=63,
    [33041]=63, [33042]=63, [33043]=63, [42949]=63, [42950]=63, [44457]=63, [55359]=63, [55360]=63,
    [11426]=64, [13031]=64, [13032]=64, [13033]=64, [27134]=64, [33405]=64, [43038]=64, [43039]=64,
    [44544]=64, [57761]=64, [31687]=64, [44572]=64, [20473]=65, [20929]=65, [20930]=65, [27174]=65,
    [33072]=65, [48824]=65, [48825]=65, [31842]=65, [53563]=65, [20925]=66, [20927]=66, [20928]=66,
    [27179]=66, [48951]=66, [48952]=66, [31935]=66, [32699]=66, [32700]=66, [48826]=66, [48827]=66,
    [53595]=66, [53489]=70, [59578]=70, [20066]=70, [53385]=70, [54171]=70, [35395]=70, [10060]=256,
    [33206]=256, [47540]=256, [53005]=256, [53006]=256, [53007]=256, [20711]=257, [724]=257, [27870]=257,
    [27871]=257, [27875]=257, [48086]=257, [48087]=257, [34861]=257, [34863]=257, [34864]=257, [34865]=257,
    [34866]=257, [48088]=257, [48089]=257, [47788]=257, [15286]=258, [15473]=258, [34914]=258, [34916]=258,
    [34917]=258, [48159]=258, [48160]=258, [47585]=258, [58427]=259, [1329]=259, [34411]=259, [34412]=259,
    [34413]=259, [48663]=259, [48666]=259, [52914]=259, [52915]=259, [52910]=259, [51662]=259, [13750]=260,
    [51690]=260, [58684]=260, [58683]=260, [14251]=260, [13877]=260, [14183]=261, [36554]=261, [51713]=261,
    [16511]=261, [17347]=261, [17348]=261, [26864]=261, [48660]=261, [16166]=262, [30706]=262, [57720]=262,
    [57721]=262, [57722]=262, [51490]=262, [59156]=262, [59158]=262, [59159]=262, [17364]=263, [60103]=263,
    [30823]=263, [53817]=263, [51533]=263, [16190]=264, [51886]=264, [974]=264, [32593]=264, [32594]=264,
    [49283]=264, [49284]=264, [61295]=264, [61299]=264, [61300]=264, [61301]=264, [30108]=265, [30404]=265,
    [30405]=265, [47841]=265, [47843]=265, [18220]=265, [18937]=265, [18938]=265, [27265]=265, [59092]=265,
    [48181]=265, [59161]=265, [59163]=265, [59164]=265, [30146]=266, [47383]=266, [71162]=266, [71165]=266,
    [63165]=266, [63167]=266, [47241]=266, [17962]=267, [30283]=267, [30413]=267, [30414]=267, [47846]=267,
    [47847]=267, [50796]=267, [59170]=267, [59171]=267, [59172]=267, [46856]=71, [46857]=71, [12294]=71,
    [21551]=71, [21552]=71, [21553]=71, [25248]=71, [30330]=71, [47485]=71, [47486]=71, [29623]=71,
    [46924]=71, [29801]=72, [23881]=72, [23892]=72, [23893]=72, [23894]=72, [25251]=72, [30335]=72,
    [85288]=72, [12292]=72, [1719]=72, [18499]=72, [12328]=72, [50720]=73, [20243]=73, [30016]=73,
    [30022]=73, [47497]=73, [47498]=73, [50227]=73, [46968]=73, [12809]=73, [871]=73, [2565]=73,
    [23922]=73, [23923]=73, [23924]=73, [23925]=73, [25258]=73, [30356]=73, [47487]=73, [47488]=73,
    [53137]=250, [53138]=250, [50452]=250, [49016]=250, [55233]=250, [55050]=250, [55258]=250, [55259]=250,
    [55260]=250, [55261]=250, [55262]=250, [49028]=250, [56815]=250, [49222]=250, [48982]=250, [50842]=250,
    [49940]=250, [49941]=250, [49939]=250, [49203]=251, [51271]=251, [49143]=251, [51416]=251, [51417]=251,
    [51418]=251, [51419]=251, [55268]=251, [49184]=251, [51409]=251, [51410]=251, [51411]=251, [51052]=252,
    [63583]=252, [66800]=252, [66801]=252, [66802]=252, [66803]=252, [51726]=252, [51734]=252, [51735]=252,
    [55090]=252, [55265]=252, [55270]=252, [55271]=252, [49206]=252,
}

-- 天赋面板按名扫描：某关键天赋是否已点（rank>0）。
-- 08-28 熊T识别实测：兽群卫士/狩猎天性/原始精准类被动天赋 IsPlayerSpell/
-- IsSpellKnown 双 API 均不认（GetSpellInfo 能查到 ID 存在），
-- 天赋面板扫描是当前客户端对这类天赋的唯一可靠判据（用户面板输出实锤）
local function TalentNameKnown(name)
    if not name or not (GetTalentInfo and GetNumTalents) then return false end
    local ok, found = pcall(function()
        -- 三系职业固定 3 棵天赋树；GetNumTalentTabs 可用时以它为准，
        -- 避免越界页签报错连坐整个扫描（熊特征判据会跟着失效）
        local maxTab = (GetNumTalentTabs and GetNumTalentTabs()) or 3
        for tab = 1, maxTab do
            local n = GetNumTalents(tab) or 0
            for i = 1, n do
                local tname, _, _, _, rank = GetTalentInfo(tab, i)
                if tname == name and (rank or 0) > 0 then return true end
            end
        end
        return false
    end)
    return ok and found or false
end

-- 判断某个天赋/法术是否已习得（三层判据：IsPlayerSpell 先行 → IsSpellKnown
-- 回落 → 天赋面板按名扫描兜底；面板扫描覆盖双法术 API 都不认的被动天赋）
local function KnowsTalent(id, name)
    if not id then return false end
    if IsPlayerSpell and IsPlayerSpell(id) then return true end
    if IsSpellKnown and IsSpellKnown(id) then return true end
    if name and TalentNameKnown(name) then return true end
    return false
end

-- ============================================================
-- 职业 → 专精映射 / 支持职业集合 / 关键天赋清单：
-- 已收编至各循环文件 meta 元数据，经 Registry 统一派生（见 LiuyueChrono_Registry.lua）
-- ============================================================
local Registry = LiuyueChrono.Registry

-- ============================================================
-- 自动检测天赋树并更新专精选择
-- ============================================================

local lastDetected = {}
local function DetectSpecByTalents(playerClass)
    local talents = Registry.GetKeyTalents()[playerClass]
    if not talents then return nil, "", false end

    -- 统计每个天赋树已知天赋的数量
    local tabCount = {}
    local tabNames = {}
    local bearMark = 0        -- 熊专属特征命中计数（2026-10-30：多特征投票替代单点布尔）
    local catMark = 0         -- 猫专属特征命中计数
    local frostVariant = nil   -- 碎冰法子类型："melee"近战冰 / "ranged"远程冰
    -- 当前专精对应的天赋树（平票仲裁用：优先保持现状，防 pairs 遍历序非确定性来回跳）
    local curTab = 0
    local curSpec = lastDetected[LiuyueChrono:PlanGroup()] or (LiuyueChronoCommunityDB and LiuyueChronoCommunityDB.selectedSpec)
    if curSpec then
        local specMap = Registry.GetClassSpecMap()[playerClass]
        for tab, sk in pairs(specMap or {}) do
            if sk == curSpec then curTab = tab break end
        end
    end
    for _, t in ipairs(talents) do
        -- 天赋判定统一走 KnowsTalent（IsPlayerSpell → IsSpellKnown → 天赋面板名扫描）：
        -- 双法术 API 不认纯数值被动天赋，漏认关键天赋会让本系计数偏低、被其他系
        -- 平票非确定性反超（惩戒骑误判防骑根因）；熊特征天赋（兽群卫士/自然反射/厚皮）
        -- 多为纯数值被动，双 API 易失效，靠面板名扫描兜底识别
        if KnowsTalent(t.spellID, t.name) then
            tabCount[t.tab] = (tabCount[t.tab] or 0) + 1
            tabNames[t.tab] = (tabNames[t.tab] or "") .. t.name .. " "
            if t.catMark then catMark = catMark + 1 end
            if t.bearMark then bearMark = bearMark + 1 end
            if t.frostMeleeMark then frostVariant = "melee" end
            if t.frostRangedMark then frostVariant = "ranged" end
        end
    end

    -- 选数量最多的天赋树；平票时优先当前专精所在树（避免识别结果来回跳）
    local bestTab = 0
    local bestCount = 0
    for tab, count in pairs(tabCount) do
        if count > bestCount or (count == bestCount and count > 0 and tab == curTab) then
            bestCount = count
            bestTab = tab
        end
    end

    if bestTab > 0 then
        return bestTab, (tabNames[bestTab] or ""):gsub("%s+$", ""), bearMark, catMark, frostVariant
    end
    return nil, "", 0, 0, nil
end

-- 碎冰法子类型（近战冰/远程冰）识别判据演进（08-21 实测定案）：
-- ①天赋点数 API 读不出；②天赋被动不进技能书（技能书扫描白扫）；
-- ③裸 IsSpellKnown 只认"解锁主动技能"的天赋，纯数值的强化冰锥术/长枪法师
-- 恒 false（且历史上误报过 true 把子类型锁错）；
-- ④IsPlayerSpell 认被动天赋！探针实测 IsPlayerSpell(12490)=false、
-- IsPlayerSpell(1284602)=true（用户点了长枪法师）——自动识别主判据。
-- 优先级：KnowsTalent（IsPlayerSpell 先行，同敏锐点错提醒口径）
-- > 技能书扫描（极端情况残留兜底）
local frostFailPrinted = false   -- 自动识别失败提示每会话只打一次
local function DetectFrostVariantByScan()
    if not GetSpellBookItemInfo then return nil end
    local ok, variant = pcall(function()
        local meleeFound, rangedFound = false, false
        local page = 1
        while true do
            local n = GetNumSpellTabs()
            if not n or page > n then break end
            local nameTab, _, tabOff, tabNum = GetSpellTabInfo(page)
            -- 只扫技能书页签（BOOKTYPE_SPELL：职业+天赋树页签），跳过宠物书
            if nameTab and tabNum and tabNum > 0 then
                for i = tabOff + 1, tabOff + tabNum do
                    local spellName = GetSpellBookItemName(i, BOOKTYPE_SPELL)
                    if spellName then
                        local st = GetSpellBookItemInfo(i, BOOKTYPE_SPELL)
                        -- 被动（天赋特征）优先；名称命中但类型读不出时也记下
                        if spellName == "强化冰锥术" and (st == "PASSIVE" or st == nil) then
                            meleeFound = true
                        elseif spellName == "长枪法师" and (st == "PASSIVE" or st == nil) then
                            rangedFound = true
                        end
                    end
                end
            end
            page = page + 1
            if page > 20 then break end   -- 防御性上限
        end
        if meleeFound and rangedFound then
            -- 两个被动同时在技能书（混点/极端情况）：扫描无法仲裁，
            -- 落空回落 IsSpellKnown 标志位
            return nil
        end
        if rangedFound then return "ranged" end
        if meleeFound then return "melee" end
        return nil
    end)
    return ok and variant or nil
end

-- 全职业兜底：关键天赋 IsSpellKnown 未命中时（当前客户端天赋点数 API 读不出，
-- 无法用点数兜底；实测出现过毁灭术识别为敏锐），
-- 按关键天赋清单（各方案 meta.keyTalents）天赋名扫描对应天赋树（天赋位置可能错乱但名称可靠，
-- 同 DetectFrostVariantByScan 先例），命中最多的树胜出
local function DetectByTalentNameScan(playerClass)
    if not (GetTalentInfo and GetNumTalents) then return nil end
    local talents = Registry.GetKeyTalents()[playerClass]
    if not talents then return nil end
    local ok, bestTab = pcall(function()
        local hits = {}
        for _, t in ipairs(talents) do
            local n = GetNumTalents(t.tab) or 0
            local found = false
            for i = 1, n do
                local name, _, _, _, rank = GetTalentInfo(t.tab, i)
                if name == t.name and (rank or 0) > 0 then
                    found = true
                    break
                end
            end
            if found then hits[t.tab] = (hits[t.tab] or 0) + 1 end
        end
        local best, bestCount = nil, 0
        for tab, count in pairs(hits) do
            if count > bestCount then
                bestCount = count
                best = tab
            end
        end
        return best
    end)
    return (ok and bestTab) or nil
end

-- 检测失败时自动重试（首次进入世界天赋数据可能延迟加载）
local retryFrame = CreateFrame("Frame")
local retryTimer = 0
local retryPending = false
local retryCount = 0
retryFrame:SetScript("OnUpdate", function(self, elapsed)
    if retryPending then
        retryTimer = retryTimer + elapsed
        if retryTimer >= 2.0 then
            retryPending = false
            retryTimer = 0
            if LiuyueChrono.CheckTalents then
                LiuyueChrono:CheckTalents()
            end
        end
    end
end)
local function scheduleRetry()
    if retryCount >= 3 then return end
    retryCount = retryCount + 1
    retryPending = true
    retryTimer = 0
end

-- 双天赋分别记住手选。空值表示自动，账号级的 selectedPlanBySpec 留给原自动逻辑。
function LiuyueChrono:PlanGroup()
    return GetActiveTalentGroup and GetActiveTalentGroup() == 2 and 2 or 1
end

function LiuyueChrono:GetManualPlan()
    local saved = type(LiuyueChronoCommunityCharDB) == "table" and LiuyueChronoCommunityCharDB.manualPlans
    local group = self:PlanGroup()
    local id = type(saved) == "table" and saved[group]
    if not id then return end
    local _, class = UnitClass("player")
    if not class then return end
    if Registry.PlanBase(id, class) then return id end
    -- 导入方案在 PLAYER_LOGIN 才注册，加载途中不清理。
    if IsLoggedIn and IsLoggedIn() and not (LiuyueChronoCommunityDB.importedPlans
        and LiuyueChronoCommunityDB.importedPlans[id] and LiuyueChronoCommunityDB.importedPlans[id].enabled ~= false) then
        saved[group] = nil
    end
end

function LiuyueChrono:SetManualPlan(id)
    local _, class = UnitClass("player")
    if not class or (id ~= nil and not Registry.PlanBase(id, class)) then return false end
    if type(LiuyueChronoCommunityCharDB) ~= "table" then LiuyueChronoCommunityCharDB = {} end
    local db = LiuyueChronoCommunityCharDB
    if type(db.manualPlans) ~= "table" then db.manualPlans = {} end
    db.manualPlans[self:PlanGroup()] = id
    retryCount, retryPending = 0, false
    self:CheckTalents()
    return true
end

retryFrame:SetScript("OnEvent", function(self)
    self:UnregisterEvent("PLAYER_REGEN_ENABLED")
    LiuyueChrono:CheckTalents()
end)

local function AutoDetectSpec()
    if not LiuyueChronoCommunityDB then return end

    -- 自动检测职业
    local _, playerClass = UnitClass("player")
    if not playerClass then return end
    LiuyueChronoCommunityDB.selectedClass = playerClass
    LiuyueChrono.isRogue = (playerClass == "ROGUE")
    LiuyueChrono.isSupported = Registry.GetSupportedClasses()[playerClass] or false

    -- 检查是否支持的职业
    if not Registry.GetSupportedClasses()[playerClass] then return end

    -- 方法一：通过关键天赋检测（KnowsTalent 三层：IsPlayerSpell/IsSpellKnown/面板名扫描）
    local detectedTab, detectedName, bearMark, catMark, frostVariant = DetectSpecByTalents(playerClass)

    -- 注意：当前客户端天赋点数 API（GetTalentTabInfo 点数位）实测读不出，
    -- 禁止用天赋点数做任何判断；关键天赋未命中时直接走天赋名扫描兜底
    local maxTab = detectedTab or 0
    local method = "天赋"
    if maxTab == 0 then
        local scanTab = DetectByTalentNameScan(playerClass)
        if scanTab then
            maxTab = scanTab
            method = "扫描"
        end
    end

    -- 根据职业-专精映射获取 specKey（映射由各循环文件 meta.tab 派生）
    local specMap = Registry.GetClassSpecMap()[playerClass]
    local newSpec = specMap and specMap[maxTab]
    if not newSpec and LiuyueChrono.RotationSkills and (UnitLevel("player") or 80) < 80 then
        newSpec = LiuyueChrono.RotationSkills.LevelingPlan(playerClass, lastDetected[LiuyueChrono:PlanGroup()])
        if newSpec then method = "练级" end
    end
    -- 野性德鲁伊：猫熊区分（2026-10-30 用户定案：多特征投票替代单点兽群卫士）。
    --   猫专属=撕碎攻击+狩猎天性(catMark)；熊专属=兽群卫士+自然反射+厚皮(bearMark)。
    --   熊特征命中数 > 猫特征 → 改判 feral_bear，避免“猫德点满熊天赋”或“熊仅点兽群卫士”误判（平票/零命中默认留猫）。
    if playerClass == "DRUID" and newSpec == "feral_cat" and bearMark > catMark then
        newSpec = "feral_bear"
    end
    -- 恢复德鲁伊：同时习得多系天赋时，天赋计数可能把奶德误判成其他系；
    -- 生命之树形态是奶德专属标志，形态栏名称做最终判据（读不出则维持原结果）
    if playerClass == "DRUID" and newSpec and newSpec ~= "resto_druid" then
        local form = GetShapeshiftForm and GetShapeshiftForm()
        if form and form > 0 and GetShapeshiftFormInfo then
            local formName = GetShapeshiftFormInfo(form)
            if formName == "生命之树" or formName == "Tree of Life" then
                newSpec = "resto_druid"
            end
        end
    end
    -- 碎冰法子类型：近战冰（强化冰锥术）/ 远程冰（长枪法师）；
    -- 存入全局供循环分支与 UI 显示（专精 key 不变，避免席位表无谓重建）
    LiuyueChrono.detectedSpec = newSpec
    local group = LiuyueChrono:PlanGroup()
    local previous = lastDetected[group]
    if newSpec then lastDetected[group] = newSpec end
    local manual = LiuyueChrono:GetManualPlan()
    if manual then
        newSpec = Registry.PlanBase(manual, playerClass)
        method = "手选"
    elseif not newSpec and (LiuyueChrono._manualPlan or previous) then
        -- 临时读不到天赋时，退出手选仍需撤销细分方案覆盖。
        newSpec = Registry.PlanBase(previous, playerClass) or Registry.PlanBase(LiuyueChronoCommunityDB.selectedSpec, playerClass)
        if newSpec then scheduleRetry() end
    end

    if playerClass == "MAGE" and newSpec == "frost_mage" then
        -- 远程冰（长枪法师 1284602）：IsPlayerSpell 探针实测可靠认被动（08-21 定案）→ 正向识别为主判据。
        -- 近战冰（强化冰锥术 12490）：四判据全失效（见上方演进注释①~④），无法正向识别。
        -- 修复（用户反馈：近战冰不吹风冰环）：碎冰法非远程即近战（互斥天赋），检测不到长枪法师即判近战冰，
        --   杜绝近战冰落 nil → meleeIce=false → 吹风/冰环分支全废（远程冰 IsPlayerSpell(1284602)=true
        --   可靠命中，不会被误判成近战）。
        local kv = "melee"
        if KnowsTalent(1284602, "长枪法师") or frostVariant == "ranged" then
            kv = "ranged"
        end
        frostVariant = kv
        if frostVariant ~= LiuyueChrono.frostMageVariant then
            LiuyueChrono.frostMageVariant = frostVariant
            LiuyueChrono:PrintVerbose("碎冰法子类型识别：" .. (frostVariant == "melee" and "近战冰（强化冰锥术）" or "远程冰（长枪法师）"))
        end
    end

    -- 敏锐贼子类型：（毒）敏锐 /（剑舞）敏锐 /（战）敏锐；
    -- 存入全局供 Subtlety 循环分支与 UI 显示（专精 key 不变，避免席位表无谓重建）。
    -- 判定规则（09-11 用户口径）：战敏 = 暗影之舞+闪电反射同时点（缺一不可，单点闪电反射不算）；
    -- 剑舞敏 = 剑刃乱舞+暗影杀手(51712)同时点（缺一不可，该build不点暗影之舞）；都不满足→毒敏。
    -- 上方 tab3 判定已确认是敏锐系，此处只做子类型细分；
    -- 只有战敏会走 LiuyueChrono_Rotation_SubtletyCombat.lua 提供的独立起手表与阈值。
    if playerClass == "ROGUE" and newSpec == "subtlety" then
        local SC = LiuyueChrono._subtletyCombat
        local idDance = (SC and SC.TALENT_SHADOW_DANCE) or 51713
        local idLight = (SC and SC.TALENT_LIGHT_REFLEXES) or 13789
        local idBlade = (SC and SC.TALENT_BLADE_FLURRY) or 13877
        local idKill  = (SC and SC.TALENT_SHADOW_KILLER) or 51712
        local names = SC and SC.TALENT_NAMES
        -- 闪电反射是多档纯数值被动，玩家习得的 spellID 随档位变化，单查 13789 可能读不到，
        -- 必须带名字走 KnowsTalent 第三层的天赋面板扫描兜底（同碎冰法子类型的收敛结论）
        local nameDance = (names and names[idDance]) or "暗影之舞"
        local nameLight = (names and names[idLight]) or "闪电反射"
        local nameBlade = (names and names[idBlade]) or "剑刃乱舞"
        local nameKill  = (names and names[idKill]) or "暗影杀手"
        local hasDance = KnowsTalent(idDance, nameDance)
        local hasLight = KnowsTalent(idLight, nameLight)
        local hasBlade = KnowsTalent(idBlade, nameBlade)
        local hasKill  = KnowsTalent(idKill, nameKill)
        local sv
        if hasDance and hasLight then
            sv = "combat"   -- 战敏：暗影之舞+闪电反射同时点才成立
        elseif hasBlade and hasKill then
            sv = "blade"    -- 剑舞敏：剑刃乱舞+暗影杀手同时点才成立
        else
            sv = "poison"
        end
        if sv ~= LiuyueChrono.subtletyVariant then
            LiuyueChrono.subtletyVariant = sv
            local tag = (SC and SC.VARIANT_TAG and SC.VARIANT_TAG[sv]) or ""
            local desc
            if sv == "combat" then
                desc = "（暗影之舞+闪电反射同时点，走战敏独立分支）"
            elseif sv == "blade" then
                desc = "（剑刃乱舞+暗影杀手同时点，走剑舞敏锐）"
            else
                desc = "（纯暗影之舞）"
            end
            LiuyueChrono:PrintVerbose("敏锐贼子类型识别：" .. tag .. "敏锐" .. desc)
        end
    end

    -- 动态施法队列窗口：专精确认后按推荐值写客户端 SpellQueueWindow
    -- （法系400/猎人250/近战180/猫150；值已一致时不重复写；开关在通用配置）
    -- 多方案口径：按目标专精已选方案解析（缺省内置），与下方 SwitchPlan 一致；
    -- 专精变更时由 SwitchPlan 同步队列窗口和动作按钮。
    if manual or LiuyueChrono.detectedSpec then
        retryCount, retryPending = 0, false
    end
    local preferred = newSpec and (LiuyueChronoCommunityDB.selectedPlanBySpec or {})[newSpec]
    local plan = manual or (preferred and Registry.PlanBase(preferred, playerClass) == newSpec and preferred) or newSpec
    if newSpec and (newSpec ~= LiuyueChronoCommunityDB.selectedSpec
        or plan ~= Registry.ResolveActivePlan() or manual ~= LiuyueChrono._manualPlan) then
        if not LiuyueChrono:SwitchPlan(newSpec, plan, manual) then return end

        local toolbox = _G.LiuyueToolbox
        if toolbox and toolbox.SpellMonitor and toolbox.SpellMonitor.OnSpecChanged then
            toolbox.SpellMonitor:OnSpecChanged(newSpec)
        end
        -- 通知按键按钮按新专精重建席位表（战斗中会挂起到脱战补建）
        if toolbox and toolbox.CastHistory and toolbox.CastHistory.ClearHistory then
            toolbox.CastHistory:ClearHistory()
        end
        -- 通知 AceConfig 刷新界面
        local AceConfigRegistry = LibStub and LibStub("AceConfigRegistry-3.0", true)
        if AceConfigRegistry then
            AceConfigRegistry:NotifyChange("LiuyueChrono")
        end
        LiuyueChrono:PrintVerbose("切换专精为：" .. newSpec .. " [" .. method .. ":" .. tostring(detectedName) .. "]")
    elseif newSpec then
        if LiuyueChrono.Util and LiuyueChrono.Util.ApplySpellQueueWindow then
            LiuyueChrono.Util.ApplySpellQueueWindow(plan)
        end
        -- 检测成功且专精未变化：静默，不刷屏
    else
        -- 检测失败：天赋数据可能未就绪，延迟重试
        local curSpec = LiuyueChronoCommunityDB.selectedSpec or "nil"
        LiuyueChrono:PrintVerbose("天赋检测完成：" .. curSpec .. " [" .. method .. ":" .. tostring(detectedName) .. "]")
        scheduleRetry()
    end
end

-- ============================================================
-- 敏锐天赋点错提醒
-- ============================================================
local lastShouldWarn = nil

function LiuyueChrono:CheckTalents()
    if InCombatLockdown and InCombatLockdown() then
        retryFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
        if self.UI2 and self.UI2.SyncPlanPage then self.UI2:SyncPlanPage() end
        return
    end
    -- 先执行自动检测
    AutoDetectSpec()
    if self.UI2 and self.UI2.SyncPlanPage then self.UI2:SyncPlanPage() end

    if not LiuyueChronoCommunityDB then return end
    local class = LiuyueChronoCommunityDB.selectedClass
    local spec = LiuyueChronoCommunityDB.selectedSpec
    -- 仅敏锐专精需要校验
    if class ~= "ROGUE" or spec ~= "subtlety" then
        return
    end

    local bad = KnowsTalent(TALENT_IDS.killingSpree)
        or KnowsTalent(TALENT_IDS.hungerForBlood)
    local good = KnowsTalent(TALENT_IDS.shadowDance)
        or KnowsTalent(TALENT_IDS.honorAmongThieves)
        or KnowsTalent(TALENT_IDS.shadowstep)

    local shouldWarn = bad and (not good)

    if shouldWarn == lastShouldWarn then
        return
    end
    lastShouldWarn = shouldWarn

    if shouldWarn then
        self:Print("|cFFFF8800当前选择敏锐专精，但点出了杀戮/血之饥渴且未点出暗影之舞/盗贼的尊严/暗影步，请检查天赋是否正确|r")
    end
end

-- ============================================================
-- 专精识别深度诊断（/lyc specdiag）
-- 09-13 痛苦术识别不出：识别链路注册侧（Registry keyTalents / classSpecMap tab1-2-3）
-- 已确认无冲突，剩下唯一变量是关键天赋的实测数据——该服有改名先例（DK 冰霜热疫→
-- 冰霜疫病）、有自定义天赋（毁灭术混沌流星 1295358），ID 档位/天赋名/rank 可读性
-- 都可能与标准版本不符，必须用实测数据定案而不是猜。
-- 双通道输出（聊天框有刷屏与截图限制，故完整数据走存档）：
--   ①聊天框：三层判据 + 树计数/bestTab + 各树 rank 可读性与已点天赋名
--   ②存档：三棵树全部天赋(名/rank) + 技能书全量(名→ID) 写入 LiuyueChronoCommunityDB.specDiag，
--     /reload 落盘后直接读 WTF\...\SavedVariables\LiuyueChrono.lua
-- ============================================================
function LiuyueChrono:DiagnoseSpecDetection()
    local dump = {}
    local function L(s) dump[#dump + 1] = tostring(s) end
    local function flush()
        if LiuyueChronoCommunityDB then
            LiuyueChronoCommunityDB.specDiag = table.concat(dump, "\n")
            LiuyueChronoCommunityDB.specDiagAt = date("%Y-%m-%d %H:%M:%S")
        end
    end
    local ok, err = pcall(function()
        local _, playerClass = UnitClass("player")
        local curSpec = LiuyueChronoCommunityDB and LiuyueChronoCommunityDB.selectedSpec
        self:Print("|cFF00CCFF--- 专精识别诊断 ---|r")
        self:Print("职业=" .. tostring(playerClass) .. " 当前selectedSpec=" .. tostring(curSpec))
        L("=== 专精识别诊断 " .. date("%Y-%m-%d %H:%M:%S") .. " ===")
        L("职业=" .. tostring(playerClass) .. " 当前selectedSpec=" .. tostring(curSpec))

        -- ① 关键天赋三层判据（与识别主链路 KnowsTalent 完全同口径）
        self:Print("|cFF00CCFF[关键天赋三层判据]|r")
        L("[三层判据] PS=IsPlayerSpell SK=IsSpellKnown 面板=天赋名扫描(rank>0) 真名=GetSpellInfo")
        local talents = Registry.GetKeyTalents()[playerClass]
        local tabCount = {}
        if talents then
            for _, t in ipairs(talents) do
                local ps = (IsPlayerSpell and IsPlayerSpell(t.spellID)) or false
                local sk = (IsSpellKnown and IsSpellKnown(t.spellID)) or false
                local panel = TalentNameKnown(t.name)
                local known = KnowsTalent(t.spellID, t.name)
                if known then tabCount[t.tab] = (tabCount[t.tab] or 0) + 1 end
                local s = string.format("%s(树%s ID:%s) PS=%s SK=%s 面板=%s 真名=%s → %s",
                    tostring(t.name), tostring(t.tab), tostring(t.spellID),
                    tostring(ps), tostring(sk), tostring(panel),
                    tostring(GetSpellInfo(t.spellID)), known and "|cFF00FF00已知|r" or "|cFFFF0000未知|r")
                self:Print("  " .. s)
                L("  " .. (s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")))
            end
        else
            self:Print("  无该职业的关键天赋登记（未注册任何方案？）")
            L("  无该职业的关键天赋登记")
        end

        -- ② 树计数 → bestTab → 专精映射（识别主链路的落点）
        local specMap = Registry.GetClassSpecMap()[playerClass]
        local tabs = {}
        for tab in pairs(tabCount) do tabs[#tabs + 1] = tab end
        table.sort(tabs)
        local cntStr = ""
        for _, tab in ipairs(tabs) do cntStr = cntStr .. "树" .. tab .. "=" .. tabCount[tab] .. " " end
        if cntStr == "" then cntStr = "（三棵树全部 0 命中）" end
        local bestTab, bestCount = 0, 0
        for tab, c in pairs(tabCount) do
            if c > bestCount then bestCount = c bestTab = tab end
        end
        local verdict = "计数: " .. cntStr .. "→ bestTab=" .. tostring(bestTab)
            .. " → 映射结果=" .. tostring(specMap and specMap[bestTab])
        self:Print(verdict)
        L(verdict)

        -- ③ 天赋面板 rank 可读性 + 各树已点天赋名（rank API 读不出则第三层判据全废）
        local maxTab = (GetNumTalentTabs and GetNumTalentTabs()) or 0
        self:Print("|cFF00CCFF[天赋面板 rank 可读性]|r")
        L("[天赋面板全量] maxTab=" .. maxTab)
        for tab = 1, maxTab do
            local n = (GetNumTalents and GetNumTalents(tab)) or 0
            local hit, names = 0, {}
            for i = 1, n do
                local nm, _, _, _, rank = GetTalentInfo(tab, i)
                if nm then
                    L(string.format("  树%d #%d %s rank=%s", tab, i, nm, tostring(rank)))
                    if (rank or 0) > 0 then
                        hit = hit + 1
                        if #names < 24 then names[#names + 1] = nm .. "(" .. rank .. ")" end
                    end
                end
            end
            local s = string.format("树%d: 共%d项 rank>0命中%d项", tab, n, hit)
            self:Print("  " .. s)
            L("  " .. s)
            if names[1] then
                self:Print("  已点: " .. table.concat(names, " "))
            end
        end

        -- ④ 技能书全量 名→ID（该服真实 ID 的唯一可靠来源；天赋解锁的主动技能会进书）
        L("[技能书扫描] 名→ID（select(7, GetSpellInfo(name)) 口径）")
        local bookCount = 0
        if GetSpellBookItemName then
            local page = 1
            local numTabs = (GetNumSpellTabs and GetNumSpellTabs()) or 0
            while page <= numTabs and page <= 20 do
                local nameTab, _, tabOff, tabNum = GetSpellTabInfo(page)
                if nameTab and tabNum and tabNum > 0 then
                    L("  -- 页签" .. page .. " " .. tostring(nameTab) .. " (" .. tabNum .. "条)")
                    for i = tabOff + 1, tabOff + tabNum do
                        local nm = GetSpellBookItemName(i, BOOKTYPE_SPELL)
                        if nm then
                            local _, _, _, _, _, _, sid = GetSpellInfo(nm)
                            L(string.format("    %s = %s", nm, tostring(sid)))
                            bookCount = bookCount + 1
                        end
                    end
                end
                page = page + 1
            end
        end
        L("技能书条目数=" .. bookCount)

        flush()
        self:Print("完整转储（" .. #dump .. " 行，含三树全天赋与技能书真ID）已写入存档：/reload 落盘后可直接读盘")
        self:Print("|cFF00CCFF--- 诊断结束 ---|r")
    end)
    if not ok then
        L("诊断异常: " .. tostring(err))
        flush()
        self:Print("|cFFFF0000诊断异常：" .. tostring(err) .. "|r")
    end
end

-- 延迟检测帧（确保天赋/法术数据已就绪）
local delayFrame = CreateFrame("Frame")
local delayTimer = 0
local pendingCheck = false
delayFrame:SetScript("OnUpdate", function(self, elapsed)
    if pendingCheck then
        delayTimer = delayTimer + elapsed
        if delayTimer >= 1.0 then
            pendingCheck = false
            if LiuyueChrono.CheckTalents then
                LiuyueChrono:CheckTalents()
            end
        end
    end
end)

-- 触发延迟检测的辅助函数
local function scheduleCheck()
    delayTimer = 0
    pendingCheck = true
end

-- 注册天赋相关事件，天赋变更时重新校验
local talentEvents = {
    "CHARACTER_POINTS_CHANGED",    -- 加点/洗点
    "PLAYER_TALENT_UPDATE",        -- Cata+ 兼容
    "ACTIVE_TALENT_GROUP_CHANGED", -- 双天赋切换
    "SPELLS_CHANGED",              -- 法术变更（可靠的天赋变更事件）
}
for _, ev in ipairs(talentEvents) do
    local ok = pcall(function()
        LiuyueChrono:RegisterEvent(ev, scheduleCheck)
    end)
end

-- PLAYER_ENTERING_WORLD 时也触发延迟检测
pcall(function()
    LiuyueChrono:RegisterEvent("PLAYER_ENTERING_WORLD", scheduleCheck)
end)
