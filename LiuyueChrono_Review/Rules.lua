-- 只观察本角色的成功施法和光环。方案、标签均在开战时冻结。
local _, R = ...
local L = LiuyueChrono
L.Review = R
R.limits = { boss=30, dummy=10, pack=10, world=5 }
R.labels = { boss="首领", dummy="木桩", pack="副本小怪", world="野外" }
R.defaults = { enabled=true, boss=true, wipes=true, dummy=true, pack=true, world=false, minimum=10 }
-- 自身持续效果、本人施加的目标效果、关键技能。未观测的效果不推断为漏放。
local disease = "冰霜疫病 血之疫病"
local profiles = {
    subtlety={"切割", "割裂", "暗影之舞 消失 伺机待发 剑刃乱舞"},
    combat={"切割", "割裂", "剑刃乱舞 杀戮盛筵 冲动"},
    assassination={"切割 毒伤", "割裂", "冷血 消失 剑刃乱舞"},
    shadow={"", "吸血鬼之触 暗言术：痛 噬灵疫病", "暗言术：渊 暗影魔"},
    balance={"", "虫群 月火术", "星辰坠落 自然之力 月神轨道炮"},
    feral_cat={"野蛮咆哮", "斜掠 割裂", "猛虎之怒 狂暴"},
    feral_bear={"", "割伤", "狂暴"},
    fury_warrior={"乱舞", "", "死亡之愿 鲁莽"},
    arms_warrior={"", "撕裂", "利刃风暴 鲁莽"},
    protection_warrior={"盾牌格挡", "撕裂", "盾墙"},
    blood_dk={"", disease, "吸血鬼之血 符文刃舞"},
    blood_dk_dps={"", disease, "符文刃舞 邪恶狂乱"},
    frost_dk={"铜墙铁壁", disease, "铜墙铁壁 死从天降 活力分流"},
    unholy_dk={"白骨之盾", disease, "召唤石像鬼 枯萎凋零 活力分流"},
    retribution={"复仇之怒", "神圣复仇 血之腐蚀", "复仇之怒"},
    protection={"神圣之盾", "", "复仇之怒"},
    elemental={"元素掌握", "烈焰震击", "元素掌握 火元素图腾"},
    enhancement={"萨满之怒", "烈焰震击 风暴打击", "野性狼魂 火元素图腾"},
    fire_mage={"法术连击", "活动炸弹 点燃", "燃烧 镜像"},
    frost_mage={"寒冰指", "", "冰冷血脉 急速冷却 暴风雪"},
    arcane_mage={"奥术强化", "", "奥术强化 气定神闲"},
    affliction={"", "腐蚀术 痛苦无常 鬼影缠身 痛苦诅咒", "鬼影缠身"},
    demonology={"恶魔变形 熔火之心", "腐蚀术 献祭 厄运诅咒", "恶魔变形 献祭光环"},
    destruction={"", "献祭 腐蚀术", "混乱之箭 燃烧"},
    beast_mastery={"雄鹰射击 狂野怒火", "毒蛇钉刺", "狂野怒火 豪猪诱饵 急速射击 陷阱发射器：爆炸陷阱"},
    marksmanship={"急速射击", "毒蛇钉刺", "急速射击 准备就绪 奇美拉射击"},
    survival={"狙击训练", "毒蛇钉刺 黑箭", "急速射击 爆炸射击 陷阱发射器：爆炸陷阱"},
}
local aliases = {
    [5171]="切割",[6774]="切割",[31665]="敏锐大师",[51713]="暗影之舞",
    [13877]="剑刃乱舞",[51690]="杀戮盛筵",[13750]="冲动",[14177]="冷血",
    [48160]="吸血鬼之触",[48125]="暗言术：痛",[48300]="噬灵疫病",[1299469]="暗言术：渊",
    [55078]="血之疫病",[55095]="冰霜疫病",[51271]="铜墙铁壁",[49206]="召唤石像鬼",
    [48463]="月火术",[48468]="虫群",[53201]="星辰坠落",[1309397]="月神轨道炮",
    [49001]="毒蛇钉刺",[1284379]="雄鹰射击",[1284198]="豪猪诱饵",[54681]="巨兽之力",
    [425777]="陷阱发射器：爆炸陷阱",[31884]="复仇之怒",[2894]="火元素图腾",[1275836]="火元素图腾",
    [2825]="嗜血",[32182]="英勇",[80353]="时间扭曲",
}
local function add(t, names, kind)
    for name in names:gmatch("%S+") do t[name]=kind end
end
function R.Profile()
    local class=select(2, UnitClass("player"))
    local plan=L.Registry and L.Registry.ResolveActivePlan and L.Registry.ResolveActivePlan()
        or L._currentSpecKey or (LiuyueChronoCommunityDB and LiuyueChronoCommunityDB.selectedSpec)
    local meta=L.Rotations[plan] and L.Rotations[plan].meta
    if not meta or meta.class~=class then plan,meta=class,{} end
    local base=profiles[plan] and plan or meta.baseSpec or plan
    local def=profiles[base] or {}
    local p={class=class,role=meta.healer and "治疗" or profiles[base] and "坦克" or "未识别方案",plan=plan, base=base, label=meta.planLabel or meta.label or UnitClass("player"), watch={}, key={}}
    if base=="frost_mage" and L._frostVariant and L._frostVariant.VariantKey then
        p.variant=L._frostVariant:VariantKey()
        p.label=p.variant=="ranged" and "远程冰" or "近战冰"
    elseif base=="subtlety" and L.subtletyVariant then
        p.variant=L.subtletyVariant
        p.label=({combat="战敏",blade="剑舞敏",poison="毒敏"})[p.variant] or p.label
    end
    add(p.watch,def[1] or "","self")
    add(p.watch,def[2] or "","target")
    add(p.key,def[3] or "",true)
    if class=="HUNTER" then p.watch["巨兽之力"]="pet" end
    if class=="ROGUE" then add(p.watch,"暗影之舞 敏锐大师","self") end
    add(p.watch,"嗜血 英勇 时间扭曲 能量灌注","raid")
    add(p.key,"血性狂怒 狂暴 超级加速器",true)
    for id,name in pairs(aliases) do
        if p.watch[name] then p.watch[id]=name end
        if p.key[name] then p.key[id]=true end
    end
    return p
end
function R.Init()
    local db=type(LiuyueChronoCommunityReviewDB)=="table" and LiuyueChronoCommunityReviewDB or {}
    LiuyueChronoCommunityReviewDB, R.db=db,db
    db.options=type(db.options)=="table" and db.options or {}
    db.history=type(db.history)=="table" and db.history or {}
    for k,v in pairs(R.defaults) do
        if type(db.options[k])~=type(v) then db.options[k]=v end
    end
end
function R.Store(r)
    local h, o = R.db.history, R.db.options
    if not o.enabled or not o[r.kind] or r.total<=0 or (r.result=="未击杀" and not o.wipes)
        or (r.kind~="boss" and r.duration<o.minimum) then return end
    table.insert(h,1,r)
    local counts,i={},1
    while h[i] do
        local k=h[i].kind
        counts[k]=(counts[k] or 0)+1
        if counts[k]>(R.limits[k] or 0) then table.remove(h,i) else i=i+1 end
    end
    return true
end
