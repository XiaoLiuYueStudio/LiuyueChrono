local _, LiuyueChrono = ...

LiuyueChrono.BossStrats = {}
local BS = LiuyueChrono.BossStrats

BS.Strategies = {
    [649] = {
        name = "诺森德猛兽",
        aliases = {"穿刺者戈莫克", "酸喉", "恐鳞", "冰吼"},
        -- TOC1三阶段场景规则（旋转侧实现，见 Rotation_Subtlety beastPhases 场景块）：
        -- 阶段识别=姓名板扫描单调锁存（有冰吼→P3/有双虫→P2/否则P1，只进不退）；天赋识别=学会的技能（暗影之舞→SD套/剑刃乱舞→BF套）
        -- SD天赋：P1=20秒消失+兜底（禁伺机待发）；P2=禁消失禁伺机待发；P3=消失仅限重型撞击读条窗口，
        --   暗影步与爆发（舞/BF）需冰吼踉跄晕眩(66758)；伺机待发走绝对兜底（消失后≥20秒）重置消失，第二个消失留给下一次重型撞击
        -- BF天赋：P1=禁剑刃乱舞禁消失；P2=目标双虫+有切割开BF，BF期间消失暗影步伏击（暗影步CD则裸伏击），
        --   BF结束目标仍双虫且血量>15%→伺机待发→第二个BF（伺机待发后禁止第二个消失）；P3同SD的重型撞击窗口+踉跄晕眩门控
        -- P3场景窗口定向突破VanishBlacklist["冰吼"]；临死≤15秒放行倾泻（全局爆发兜底块不门控，
        --   例外：P2双虫阶段与BF套P1的禁消失优先级高于临死倾泻；倾泻消失同样遵守消失黑名单仅P3豁免冰吼）
        beastPhases = true,
        -- 多阶段总血量：戈莫克10174272 + 酸喉5719280 + 恐鳞5719280 + 冰吼15102435
        bossMaxHP = 36715267,
        dpsModifier = 0.67,  -- 3阶段跑位+小怪，固定停工期拉低有效DPS
        fightType = "long",
        duration = 170,
        bannedSpells = {},
        -- 旧时间轴规划（死配置，旋转侧未消费），已由 beastPhases 场景规则接管
        burstTimeline = {
            {time = 44, action = "handle_kobold"},
            {time = 58, action = "target_krin"},
            {time = 62, action = "blade_flurry_burst"},
            {time = 65, action = "vanish_ambush"},
            {time = 75, action = "preparation"},
            {time = 77, action = "blade_flurry"},
            {time = 105, action = "target_icehowl"},
            {time = 143, action = "vanish_dodge_knockback"},
            {time = 145, action = "rocket_boots_chase"},
        },
        phaseTransitions = {
            {time = 58, strategy = "p2_dragon"},
            {time = 105, strategy = "p3_icehowl"},
        },
        phaseStrategies = {
            ["default"] = {
                energyReserve = 90,
                preferredFinisher = "rupture",
                useBladeFlurry = false,
                canVanish = true,
            },
            ["p2_dragon"] = {
                energyReserve = 80,
                preferredFinisher = "eviscerate",
                useBladeFlurry = true,
                canVanish = true,
            },
            ["p3_icehowl"] = {
                energyReserve = 95,
                preferredFinisher = "eviscerate",
                useBladeFlurry = false,
                canVanish = false,
            },
        },
    },

    [661] = {
        name = "加拉克苏斯大王",
        bossMaxHP = 23051085,
        dpsModifier = 1.06,  -- 纯单体，跨团一致
        fightType = "medium",
        duration = 80,
        bannedSpells = {},
        burstTimeline = {
            {time = 45, action = "tricks_double_trinket_garrote"},
            {time = 46, action = "preparation"},
            {time = 47, action = "super_eviscerate"},
            {time = 60, action = "tricks_vanish_ambush_shadowdance"},
        },
        phaseStrategies = {
            ["default"] = {
                energyReserve = 90,
                preferredFinisher = "eviscerate",
                useBladeFlurry = false,
                canVanish = true,
            },
        },
    },

    [641] = {
        name = "瓦格里双子",
        bossMaxHP = 31794600,
        dpsModifier = 1.38,  -- 双Boss可AOE，有效DPS偏高
        aliases = {"黑暗邪使艾蒂丝", "光明邪使菲奥拉"},
        fightType = "medium",
        duration = 73,
        bannedSpells = {},
        burstTimeline = {
            {time = 5, action = "blade_flurry_open"},
            {time = 6, action = "tricks_after_merge"},
            {time = 15, action = "death_imprint_then_vanish_ambush"},
            {time = 48, action = "execute_prep_blade_flurry_tricks"},
            {time = 52, action = "vanish_shadowstep_ambush"},
        },
        phaseStrategies = {
            ["default"] = {
                energyReserve = 80,
                preferredFinisher = "eviscerate_over_di",
                useBladeFlurry = true,
                canVanish = true,
            },
        },
    },

    [645] = {
        name = "阿努巴拉克",
        bossMaxHP = 23845950,
        dpsModifier = 0.62,  -- 跑位+小怪，固定停工期长
        fightType = "medium",
        duration = 90,
        bannedSpells = {},
        burstTimeline = {
            {time = 45, action = "super_garrote"},
            {time = 46, action = "preparation"},
            {time = 47, action = "super_eviscerate"},
            {time = 60, action = "tricks_shadowdance_garrote"},
        },
        phaseStrategies = {
            ["default"] = {
                energyReserve = 90,
                preferredFinisher = "eviscerate",
                useBladeFlurry = false,
                canVanish = true,
            },
        },
    },

    -- ==================== VoA 阿尔卡冯的宝库（encounterID 772）====================
    [772] = {
        name = "岩石看守者阿尔卡冯",
        bossMaxHP = 13260997,
        dpsModifier = 1.0,  -- 纯单体，基准值（待更多数据校准）
        fightType = "medium",
        duration = 98,
        bannedSpells = {},
        burstTimeline = {},
        phaseTransitions = {},
        phaseStrategies = {
            default = {
                energyReserve = 90,
                preferredFinisher = "eviscerate",
                useBladeFlurry = false,
                canVanish = true,
            },
        },
    },

    -- ==================== ZG 祖尔格拉布全Boss（encounterID 784-793）====================
    [784] = {
        name = "高阶祭司温诺希斯",
        bossMaxHP = 9689697,
        dpsModifier = 1.24,  -- 短战斗爆发
        fightType = "very_short",
        duration = 25,
        bannedSpells = {"death_imprint"},
        burstTimeline = {
            {time = 7, action = "vanish_after_masters"},
            {time = 15, action = "preparation_during_cp"},
            {time = 21, action = "tricks_vanish_ambush"},
        },
        phaseStrategies = {
            ["default"] = {
                energyReserve = 60,
                preferredFinisher = "eviscerate",
                useBladeFlurry = false,
                canVanish = true,
                banDeathImprint = true,
            },
        },
    },

    [785] = {
        name = "高阶祭司耶克里克",
        bossMaxHP = 15140152,
        dpsModifier = 1.10,  -- 短战斗，爆发占比中
        fightType = "short",
        duration = 40,
        bannedSpells = {},
        burstTimeline = {
            {time = 7, action = "vanish_after_masters"},
            {time = 21, action = "preparation_after_ss"},
            {time = 27, action = "tricks_delay"},
            {time = 30, action = "vanish_shadowstep_ambush"},
        },
        phaseStrategies = {
            ["default"] = {
                energyReserve = 70,
                preferredFinisher = "eviscerate",
                useBladeFlurry = false,
                canVanish = true,
            },
        },
    },

    [786] = {
        name = "高阶祭司玛尔里",
        bossMaxHP = 15140152,
        dpsModifier = 1.17,  -- 有小怪+短战斗爆发
        fightType = "short",
        duration = 40,
        bannedSpells = {},
        burstTimeline = {
            {time = 7, action = "vanish_after_masters"},
            {time = 27, action = "tricks_delay"},
            {time = 30, action = "vanish_shadowstep_ambush"},
        },
        phaseStrategies = {
            ["default"] = {
                energyReserve = 70,
                preferredFinisher = "eviscerate",
                useBladeFlurry = false,
                canVanish = true,
            },
        },
    },

    [787] = {
        name = "血领主曼多基尔",
        bossMaxHP = 16958442,
        dpsModifier = 0.94,  -- 有小怪分伤
        aliases = {"血领主曼多基尔", "奥根"},
        fightType = "short",
        duration = 50,
        bannedSpells = {},
        burstTimeline = {
            {time = 20, action = "super_garrote"},
            {time = 40, action = "tricks_vanish_shadowstep_ambush"},
        },
        phaseStrategies = {
            ["default"] = {
                energyReserve = 70,
                preferredFinisher = "eviscerate",
                useBladeFlurry = false,
                canVanish = true,
            },
        },
    },

    -- [788] = 疯狂之缘（4选1随机Boss，暂无专属策略）

    [789] = {
        name = "高阶祭司塞卡尔",
        -- 多阶段总血量：塞卡尔6056061 + 扎斯4120000 + 洛卡恩4120000
        bossMaxHP = 14296061,
        dpsModifier = 0.71,  -- AOE阶段打小怪，有效DPS低
        aliases = {"高阶祭司塞卡尔", "狂热者洛卡恩", "狂热者扎斯"},
        fightType = "short",
        duration = 66,
        bannedSpells = {},
        burstTimeline = {
            {time = 10, action = "vanish_after_masters_fan_of_knives"},
            {time = 40, action = "preparation_second_blade_flurry"},
        },
        phaseTransitions = {
            {condition = "enemyCount >= 3", strategy = "default"},
            {condition = "enemyCount < 3", strategy = "single_target"},
            {condition = "noTarget", strategy = "no_target"},
        },
        phaseStrategies = {
            ["default"] = {
                energyReserve = 70,
                preferredFinisher = "eviscerate",
                useBladeFlurry = true,
                useFanOfKnives = true,
                canVanish = true,
                notes = "起手正常，敏锐大师结束后消失；目标>3一直刀扇，5星补DI/切割",
            },
            ["single_target"] = {
                energyReserve = 90,
                preferredFinisher = "eviscerate",
                useBladeFlurry = false,
                useFanOfKnives = false,
                canVanish = true,
                notes = "目标<3切单体循环和斩杀循环",
            },
            ["no_target"] = {
                energyReserve = 90,
                preferredFinisher = "eviscerate",
                useBladeFlurry = false,
                useFanOfKnives = false,
                canVanish = false,
                notes = "无目标不使用技能",
            },
        },
    },

    [790] = {
        name = "加兹兰卡",
        bossMaxHP = 12113173,
        dpsModifier = 1.22,  -- 短战斗爆发，纯单体
        fightType = "very_short",
        duration = 33,
        bannedSpells = {},
        burstTimeline = {
            {time = 7, action = "vanish_after_masters"},
            {time = 21, action = "tricks_vanish_ambush"},
        },
        phaseStrategies = {
            ["default"] = {
                energyReserve = 60,
                preferredFinisher = "eviscerate",
                useBladeFlurry = false,
                canVanish = true,
            },
        },
    },

    [791] = {
        name = "高阶祭司娅尔罗",
        bossMaxHP = 12717728,
        dpsModifier = 0.62,  -- 隐身阶段拉低有效DPS（流水团估值）
        fightType = "very_short",
        duration = 30,
        bannedSpells = {},
        burstTimeline = {
            {time = 7, action = "vanish_after_masters"},
            {time = 21, action = "tricks_vanish_ambush"},
        },
        phaseStrategies = {
            ["default"] = {
                energyReserve = 60,
                preferredFinisher = "eviscerate",
                useBladeFlurry = false,
                canVanish = true,
            },
        },
    },

    [792] = {
        name = "妖术师金度",
        bossMaxHP = 14534546,
        dpsModifier = 1.14,  -- 短战斗爆发
        fightType = "short",
        duration = 37,
        bannedSpells = {},
        burstTimeline = {
            {time = 7, action = "vanish_after_masters"},
            {time = 27, action = "tricks_delay"},
            {time = 30, action = "vanish_shadowstep_ambush"},
        },
        phaseStrategies = {
            ["default"] = {
                energyReserve = 70,
                preferredFinisher = "eviscerate",
                useBladeFlurry = false,
                canVanish = true,
            },
        },
    },

    [793] = {
        name = "哈卡",
        bossMaxHP = 32702729,
        dpsModifier = 1.0,  -- 基准值（纯单体长战斗基准）
        fightType = "long",
        duration = 130,
        bannedSpells = {},
        burstTimeline = {
            {time = 45, action = "super_garrote"},
            {time = 46, action = "preparation"},
            {time = 47, action = "super_eviscerate"},
            {time = 60, action = "tricks_shadowdance"},
            {time = 95, action = "tricks_double_trinket_garrote"},
        },
        phaseStrategies = {
            ["default"] = {
                energyReserve = 90,
                preferredFinisher = "eviscerate",
                useBladeFlurry = false,
                canVanish = true,
            },
        },
    },
    -- ==================== ZA 祖阿曼（encounterID 1189-1193）====================
    -- 注：祖尔金（1194）不计WCL评分，团队按通用规则打，不设专属策略（走通用逻辑）
    -- bossMaxHP = 服务器实测血量（单体Boss实测血量≈有效伤害池；哈尔拉兹多阶段用含灵体的伤害池）
    -- dpsModifierByTemplate 按团型分档：实测团队DPS ÷ 模板名义baseDPS（casual 160K / farm 191K插值 / speedrun 270K）
    --   键与 DataCollector.RAID_TEMPLATES 一致；注意百元团各Boss实测DPS偏离160K很大（137K~190K）
    [1189] = {
        name = "埃基尔松",
        bossMaxHP = 30021133,  -- 服务器实测血量（2026-08-08采集，与冲分团有效池29.94M吻合）
        dpsModifier = 1.11,  -- 百元团实测（默认回退）
        dpsModifierByTemplate = { casual = 1.11, farm = 1.01, speedrun = 0.95 },  -- 实测团队DPS：百元团178.0K / 流水团193.7K（2026-08-08实测155s） / 冲分团255.9K
        fightType = "long",
        duration = 168,  -- 百元团 2分48秒（冲分团 1分57秒）
        bannedSpells = {},
        burstTimeline = {},
        phaseStrategies = {
            ["default"] = {
                energyReserve = 90,
                preferredFinisher = "eviscerate",
                useBladeFlurry = false,
                canVanish = true,
            },
        },
    },

    [1190] = {
        name = "纳洛拉克",
        bossMaxHP = 24599224,  -- 服务器实测血量（2026-08-08采集，与冲分团有效池24.40M吻合）
        dpsModifier = 1.09,  -- 百元团实测（默认回退）
        dpsModifierByTemplate = { casual = 1.09, farm = 1.00, speedrun = 1.04 },  -- 实测团队DPS：百元团174.7K / 流水团190.7K（2026-08-08实测129s） / 冲分团280.5K
        fightType = "long",
        duration = 140,  -- 百元团 2分20秒（冲分团 1分27秒）
        bannedSpells = {},
        burstTimeline = {},
        phaseStrategies = {
            ["default"] = {
                energyReserve = 90,
                preferredFinisher = "eviscerate",
                useBladeFlurry = false,
                canVanish = true,
            },
        },
    },

    [1191] = {
        name = "加亚莱",
        -- 延迟BF场景规则（旋转侧实现，见 Rotation_Subtlety 延迟BF专属约束）：
        -- 起手序列禁用剑刃乱舞；首轮BF需≥36秒且≥3目标（龙鹰小怪）；BF期间必须消失；
        -- BF结束立即伺机待发→立刻开第二个BF；首轮BF前保留消失/伺机待发（保护期=time+25秒）
        delayedBF = { time = 36, minAOE = 3 },
        bossMaxHP = 18398316,  -- 服务器实测血量（2026-08-08采集，与冲分团有效池18.39M吻合）
        dpsModifier = 1.07,  -- 百元团实测（默认回退）
        dpsModifierByTemplate = { casual = 1.07, farm = 1.06, speedrun = 1.02 },  -- 实测团队DPS：百元团171.0K / 流水团202.2K（2026-08-08实测91s） / 冲分团274.4K，有龙鹰小怪分伤
        fightType = "long",
        duration = 107,  -- 百元团 1分47秒（冲分团 1分07秒）
        bannedSpells = {},
        burstTimeline = {},
        phaseStrategies = {
            ["default"] = {
                energyReserve = 90,
                preferredFinisher = "eviscerate",
                useBladeFlurry = false,
                canVanish = true,
            },
        },
    },

    [1192] = {
        name = "哈尔拉兹",
        -- 延迟BF场景规则（旋转侧实现，见 Rotation_Subtlety 延迟BF专属约束）：
        -- 起手序列禁用剑刃乱舞；首轮BF需≥10秒且≥2目标（灵体阶段本体+灵体）；BF期间消失暗影步伏击连招；
        -- BF结束立即伺机待发→第二轮BF仍需≥2目标（secondBFNeedsAOE）；首轮BF前保留消失/伺机待发（保护期=time+25秒）
        delayedBF = { time = 10, minAOE = 2, secondBFNeedsAOE = true },
        -- ★禁止AOE模式（09-15）：山猫本体+灵体2目标靠剑刃乱舞顺勈，走单体循环（死亡印记+攒星技能+刺骨），绝不刀扇。
        -- 强制 autoAOE=false（见 Rotation_Subtlety 的 strategy.banAOE 覆盖点），与图腾是否被计入AOECount无关，杜绝乱刀扇；
        -- BF 仍由 delayedBF 的 sceneBFOK(AOECount>=2) 正常触发，不受 banAOE 影响。
        -- 战斗里的图腾（腐化/腐蚀/堕落闪电图腾）已在 APL.AOE_IGNORE_NAMES 排除，避免虚高AOECount导致提前误开BF。
        banAOE = true,
        -- 多阶段机制：75%/50%/25%血量进灵体形态，本体暂不可攻击，灵体击杀后回对应阶段血量继续
        -- bossMaxHP 用有效伤害池（本体伤害池 + 灵体阶段团队输出）
        -- 运行时扫描只能读到本体血量（实测11,073,062），击杀记录已改为优先用本表伤害池
        bossMaxHP = 24484000,  -- 冲分团实测：272.0K DPS × 90s
        dpsModifier = 1.19,  -- 百元团实测（默认回退）
        dpsModifierByTemplate = { casual = 1.19, farm = 1.01, speedrun = 1.01 },  -- 实测团队DPS：百元团190.2K / 流水团192.8K（2026-08-08实测127s，伤害池口径） / 冲分团272.0K
        fightType = "long",
        duration = 123,  -- 百元团 2分03秒（冲分团 1分30秒）
        bannedSpells = {},
        burstTimeline = {},
        phaseStrategies = {
            ["default"] = {
                energyReserve = 90,
                preferredFinisher = "eviscerate",
                useBladeFlurry = false,
                canVanish = true,
            },
        },
    },

    [1193] = {
        name = "妖术领主玛拉卡斯",
        bossMaxHP = 18422059,  -- 服务器实测血量（2026-08-08采集，与冲分团有效池18.26M吻合）
        dpsModifier = 0.86,  -- 百元团实测（默认回退）
        dpsModifierByTemplate = { casual = 0.86, farm = 0.76, speedrun = 0.86 },  -- 实测团队DPS：百元团137.7K / 流水团145.1K（2026-08-08实测127s） / 冲分团231.1K，小怪分伤下流水团更低
        fightType = "long",
        duration = 133,  -- 百元团 2分13秒（冲分团 1分19秒）
        bannedSpells = {},
        burstTimeline = {},
        -- 早期BF窗口（2026-10-24 用户定案）：妖术领主是多目标战（MutiTargetEncounterIDlist 含 1193，
        -- 用户报「能识别多目标打刀扇但BF没第一时间开」）。根因：BF1 是起手序列最后一步、无早BF场景窗口。
        -- Subtlety 通用 earlyBF 消费块：进战 min~max 秒 + 已识别多目标(autoAOE)即开BF，不等整条起手
        -- （消费点「不受起手序列阻塞」，BF先开、起手随后继续），与塞卡尔早BF同口径但不要求 openerDone。
        earlyBF = { min = 3, max = 8 },
        phaseStrategies = {
            ["default"] = {
                energyReserve = 80,
                preferredFinisher = "eviscerate",
                useBladeFlurry = true,
                canVanish = true,
            },
        },
    },

    -- ==================== SWP 太阳之井高地（encounterID 724-729）====================
    -- 注：卡雷苟斯（724）不计WCL评分，不设bossMaxHP/dpsModifier（不影响DPS预估与/eta），
    -- 仅为爆发门控识别设最小条目（同祖尔金1194形态）
    -- bossMaxHP = 有效伤害池（冲分团实测团队DPS × 击杀时长，含双位面/双目标/小怪等分摊伤害）
    -- dpsModifierByTemplate 按团型分档：实测团队DPS ÷ 模板名义baseDPS（casual 160K / farm 191K插值 / speedrun 270K）
    --   键与 DataCollector.RAID_TEMPLATES 一致；注意百元团各Boss实测DPS偏离160K很大（37K~184K）
    [724] = {
        name = "卡雷苟斯",
        aliases = {"腐蚀者萨索瓦尔"},
        -- 爆发门控（Util.SceneBurstOK 第一层名字直压，全输出职业公共层生效）：
        -- SWP1 双位面战——爆发只给内场腐蚀者萨索瓦尔，外场卡雷苟斯本体压制；
        -- 内场目标名不命中索引，自然放行（萨索瓦尔同为Boss级，第三层无拦截）
        burstHoldAddNames = { "卡雷苟斯" },
    },

    [725] = {
        name = "布鲁塔卢斯",
        -- 场景消失时间轴（旋转侧实现，见 Rotation_Subtlety GetSceneVanishTimelineSpell）：
        -- 消失时机接管为50秒/95秒两窗口，消失暗影步锁喉连招（暗影步CD则裸锁喉），
        -- 保留现有消失释放规则（嫁祸/饰品等待）；时间轴用尽后兜底CD好即放
        timelineAnchor = "boss",   -- 时间轴按「首领可攻击」起算（开场演出不进战时间）
        vanishTimeline = { 44, 89 },
        bossMaxHP = 28602810,  -- 服务器实测血量（2026-08-08采集，与冲分团有效池28.57M吻合）
        dpsModifier = 1.15,  -- 百元团实测（默认回退）
        dpsModifierByTemplate = { casual = 1.15, farm = 0.97, speedrun = 0.94 },  -- 实测团队DPS：百元团183.8K / 流水团185.7K（2026-08-08实测154s） / 冲分团255.0K，纯单体木桩（实测可用暗影步，已移出黑名单）
        fightType = "long",
        duration = 155,  -- 百元团 2分35秒（冲分团 1分52秒）
        bannedSpells = {},
        burstTimeline = {},
        phaseStrategies = {
            ["default"] = {
                energyReserve = 90,
                preferredFinisher = "eviscerate",
                useBladeFlurry = false,
                canVanish = true,
            },
        },
    },

    [726] = {
        name = "菲米丝",
        aliases = {"菲米丝", "菲米斯"},
        bossMaxHP = 23880399,  -- 服务器实测血量（2026-08-08采集，飞行期远程持续输出，本体血量≈伤害池，与三团型反推池23.8M吻合）
        dpsModifier = 0.43,  -- 百元团实测（默认回退）
        dpsModifierByTemplate = { casual = 0.43, farm = 0.60, speedrun = 0.51 },  -- 实测团队DPS：百元团69.4K / 流水团114.8K（2026-08-08实测208s） / 冲分团138.5K，飞行阶段停工占比随团速变化
        -- 地面/空中阶段时间轴（实测）：P1地面 13-63s → 空中 63-170s（近战无法攻击）→ P2地面 170s至击杀
        -- 09-14 移除 meleeDowntime：菲米丝改用「射程驱动四态循环」（Rotation_Subtlety GetNextSpell 消失块前），
        -- 飞行阶段靠死亡印记(25码)续割裂、够不到则发呆跑位、打小怪则刀扇，不再用时间窗压制爆发。
        -- 原 meleeDowntime={{63,170}} 的「起飞前10秒压制」会误伤起飞前的第2次消失(45-59s)，故连根移除。
        -- 09-15 消失时间轴（vanishTimeline 接管态1地面消失，独立于 VP/DPS预估/encounterID，绕开口径bug）：
        --   tl[1]=20s 第1次消失；tl[2]=50s 第2次消失（起飞前，窗口 WIN=15/LATE=8，最晚58s兜底放行，起飞60s仍有余量）。
        --   第3次消失靠 GetSceneVanishTimelineSpell 兜底（两轮用尽 late=true，消失CD好即放）：50s+120s消失CD=170s，
        --   恰逢龙下地 inMeleeRange 恢复；消费点 L2755 含 inMeleeRange，飞行阶段(态2/3)被四态分流拦截，天然只在态1触发。
        --   伺机待发由「Prep绝对兜底」(Rotation_Subtlety L3025，消失后20s即 VanishCD<=100 触发)自动衔接：
        --   20s第1次消失 → ~40s伺机重置消失CD → 50s第2次消失，无需为本boss单独配置伺机。
        vanishTimeline = { 20, 50 },
        fightType = "long",
        duration = 344,  -- 百元团 5分44秒（冲分团 2分52秒）
        bannedSpells = {},
        burstTimeline = {},
        phaseStrategies = {
            ["default"] = {
                energyReserve = 90,
                preferredFinisher = "eviscerate",
                useBladeFlurry = false,
                canVanish = true,
            },
        },
    },

    [727] = {
        name = "艾瑞达双子",
        aliases = {"萨洛拉丝女王", "高阶术士奥蕾塞丝"},
        bossMaxHP = 19494000,  -- 冲分团实测：246.8K DPS × 79s（双Boss合计，修正WCL单Boss口径9.83M）
        dpsModifier = 0.99,  -- 百元团实测（默认回退）
        dpsModifierByTemplate = { casual = 0.99, farm = 0.91, speedrun = 0.91 },  -- 实测团队DPS：百元团158.1K / 流水团174.1K（2026-08-08实测112s，双Boss伤害池口径） / 冲分团246.8K
        fightType = "long",
        duration = 125,  -- 百元团 2分05秒（冲分团 1分19秒）
        bannedSpells = {},
        burstTimeline = {},
        phaseStrategies = {
            ["default"] = {
                energyReserve = 80,
                preferredFinisher = "eviscerate",
                useBladeFlurry = true,
                canVanish = true,
            },
        },
    },

    [728] = {
        name = "穆鲁",
        aliases = {"穆鲁", "熵魔"},
        -- 延迟BF场景规则（旋转侧实现，见 Rotation_Subtlety 延迟BF专属约束）：
        -- 起手序列禁用剑刃乱舞；首轮BF需≥25秒且≥3目标；BF期间必须消失；
        -- BF结束立即伺机待发→立刻开第二个BF；首轮BF前保留消失/伺机待发（保护期=time+25秒）
        -- 武器战利刃风暴共用本字段（起手禁开，等小怪波≥time秒且≥minAOE目标，见 Rotation_Arms）
        delayedBF = { time = 25, minAOE = 3, armsBlade = true },
        bossMaxHP = 14984000,  -- 冲分团实测：230.5K DPS × 65s（两阶段合计，含小怪分摊）
        dpsModifier = 0.90,  -- 百元团实测（默认回退）
        dpsModifierByTemplate = { casual = 0.90, farm = 0.93, speedrun = 0.85 },  -- 实测团队DPS：百元团143.6K / 流水团178.4K（2026-08-08实测84s，含熵魔伤害池口径） / 冲分团230.5K
        fightType = "medium",
        duration = 90,  -- 百元团 1分30秒（冲分团 1分05秒）
        bannedSpells = {},
        burstTimeline = {},
        phaseStrategies = {
            ["default"] = {
                energyReserve = 80,
                preferredFinisher = "eviscerate",
                useBladeFlurry = true,
                canVanish = true,
            },
        },
    },

    [729] = {
        name = "基尔加丹",
        -- 爆发门控（武器战侧实现，见 Rotation_Arms）：起始3个虚空使者不开爆发（鲁莽/利刃风暴），
        -- 切目标到Boss本体（Boss级单位）后才放行；目标将死（≤20秒）兜底放行
        burstNeedsBossTarget = true,
        -- 爆发压制小怪名（Util.SceneBurstOK 直压，不依赖 ENCOUNTER_START 时机）：起始3个虚空使者当小怪
        burstHoldAddNames = { "虚空使者" },
        bossMaxHP = 36278000,  -- 冲分团实测：219.9K DPS × 165s
        dpsModifier = 0.86,  -- 百元团实测（默认回退）
        dpsModifierByTemplate = { casual = 0.86, farm = 0.76, speedrun = 0.81 },  -- 实测团队DPS：百元团138.3K / 流水团145.7K（2026-08-08实测249s，伤害池口径；开打扫描血量704K为召唤态误读已弃用） / 冲分团219.9K，长战斗+护盾阶段停工
        fightType = "long",
        duration = 254,  -- 百元团 4分14秒（冲分团 2分45秒）
        bannedSpells = {},
        burstTimeline = {},
        phaseStrategies = {
            ["default"] = {
                energyReserve = 90,
                preferredFinisher = "eviscerate",
                useBladeFlurry = false,
                canVanish = true,
            },
        },
    },

    -- ==================== NAXX（纳克萨玛斯）14 Boss 死亡预估数据 ====================
    -- 数据来源：流水团(farm)实测 2026-09-11（该客户端 encounterID 体系，团队难度[244]）
    -- dpsModifier 校准口径：farm baseDPS=191000（DataCollector.RAID_TEMPLATES）；
    --   modifier = (bossMaxHP ÷ duration) ÷ 191000，如实反映各boss有效DPS（机制停工越多值越低）。
    --   仅有流水团数据故用单值 dpsModifier；casual/speedrun 经 baseDPS 比例自然缩放（GetDpsModifier 回退）。
    -- 作用：FE 预估准 → VP:LoadPlan 窗口吸附成功 → NAXX 走窗口机制（而非吸附失败回退旧点式，即MoS重叠bug根源）。
    -- 消失/暗影步/背刺/多目标规则已在黑名单处理：VanishBlacklist(迈克斯纳/萨菲隆)、
    --   ShadowStepBlacklist(塔迪乌斯/萨菲隆)、NoBackList(塔迪乌斯)、MutiTargetEncounterIDlist([1121]四骑士/[1110]黑女巫)，此处仅补预估数据。
    -- 缺 [1114] 克尔苏加德（用户未提供数据，暂留空）；fightType 为元数据（全项目无消费）。
    [1107] = {
        name = "阿努布雷坎",
        bossMaxHP = 16840679,
        dpsModifier = 0.74,  -- 流水团119s：有效DPS 141.5K（虫群小怪分摊）
        fightType = "medium",
        duration = 119,
    },
    [1108] = {
        name = "格拉斯",
        bossMaxHP = 21007445,
        dpsModifier = 0.52,  -- 流水团212s：有效DPS 99.1K（恐惧/狂暴停工）
        fightType = "long",
        duration = 212,
    },
    [1109] = {
        name = "收割者戈提克",
        bossMaxHP = 6250149,
        dpsModifier = 0.10,  -- 流水团314s：有效DPS 19.9K（收割/灵魂阶段长停工，本体血量低）
        fightType = "long",
        duration = 314,
    },
    [1110] = {
        name = "黑女巫法琳娜",
        bossMaxHP = 16840679,
        dpsModifier = 0.73,  -- 流水团121s：有效DPS 139.2K（多目标，见 MutiTargetEncounterIDlist）
        fightType = "medium",
        duration = 121,
    },
    [1111] = {
        name = "格罗布鲁斯",
        bossMaxHP = 23785289,
        dpsModifier = 0.79,  -- 流水团158s：有效DPS 150.5K（软泥怪清场停工）
        fightType = "long",
        duration = 158,
    },
    [1112] = {
        name = "肮脏的希尔盖",
        bossMaxHP = 23090828,
        dpsModifier = 0.77,  -- 流水团158s：有效DPS 146.1K（瘟疫云跑位）
        fightType = "long",
        duration = 158,
    },
    [1113] = {
        name = "教官拉苏维奥斯",
        bossMaxHP = 25174211,
        dpsModifier = 0.85,  -- 流水团155s：有效DPS 162.4K
        fightType = "long",
        duration = 155,
    },
    [1115] = {
        name = "洛欧塞布",
        bossMaxHP = 50348423,
        dpsModifier = 0.92,  -- 流水团285s：有效DPS 176.7K（血最高，接近纯木桩）
        fightType = "long",
        duration = 285,
    },
    [1116] = {
        name = "迈克斯纳",
        bossMaxHP = 18924062,
        dpsModifier = 0.70,  -- 流水团141s：有效DPS 134.2K（VanishBlacklist：蛛网裹人不消失）
        fightType = "medium",
        duration = 141,
        -- 消失躲网（2026-11-04 用户要求）：读条即消失，靠无敌帧覆盖命中
        dodgeCasts = {
            {
                castName = "蛛网喷射",     -- 群体定身读条（读条名匹配，无需 spellId）
                castTime = 1.5,
                bossName = "迈克斯纳",
                windows = {
                    { eMin = 0.1, eMax = 99, act = "vanish" },
                },
            },
            {
                castName = "蛛网裹体",     -- 单体裹网（若本服为读条则同样消失躲）
                castTime = 1.5,
                bossName = "迈克斯纳",
                windows = {
                    { eMin = 0.1, eMax = 99, act = "vanish" },
                },
            },
        },
    },
    [1117] = {
        name = "瘟疫使者诺斯",
        bossMaxHP = 21007445,
        dpsModifier = 0.50,  -- 流水团221s：有效DPS 95.1K（闪现/小怪清场停工）
        fightType = "long",
        duration = 221,
    },
    [1118] = {
        name = "帕奇维克",
        bossMaxHP = 32466052,
        dpsModifier = 0.83,  -- 流水团204s：有效DPS 159.1K（纯单体木桩，狂暴计时）
        fightType = "long",
        duration = 204,
    },
    [1119] = {
        name = "萨菲隆",
        bossMaxHP = 32466052,
        dpsModifier = 0.60,  -- 流水团281s：有效DPS 115.5K（飞行阶段近战停工；VanishBlacklist+ShadowStepBlacklist）
        fightType = "long",
        duration = 281,
    },
    [1120] = {
        name = "塔迪乌斯",
        bossMaxHP = 5208458,
        dpsModifier = 0.09,  -- 流水团316s：有效DPS 16.5K（正负极跑位长停工，含前置费尔根/斯塔拉格；NoBackList+ShadowStepBlacklist）
        fightType = "long",
        duration = 316,
    },
    [1121] = {
        name = "天启四骑士",
        bossMaxHP = 5902919,
        dpsModifier = 0.18,  -- 流水团168s：有效DPS 35.1K（四骑士分摊/跑位；MutiTargetEncounterIDlist）
        fightType = "long",
        duration = 168,
    },

    -- 祖尔金不计WCL评分，原无策略条目（走通用逻辑）；因场景消失时间轴规则需要识别而设最小条目，
    -- 不设bossMaxHP/dpsModifier，不影响DPS预估与/eta命令
    [1194] = {
        name = "祖尔金",
        -- 场景消失时间轴（同布鲁塔卢斯）：50秒/95秒两窗口接管消失时机
        vanishTimeline = { 50, 95 },
    },

    -- ==================== 奥杜尔（encounterID 744-757；2026-10-08 开荒日 + 2026-10-09 冲分团 /lyc bossdata 实测）=====================
    -- duration=冲分团 2026-10-09 击杀实测；dpsModifier=开荒日机制校准（有效DPS/292K），预估靠 baseDPS 动态学冲分团速度，冲分团伤害池数据到位后再重校 dpsModifier
    -- bossMaxHP = 实测扫描血量；钢铁议会为3Boss组合：扫描只读当前目标本体(8,032,320)，伤害池×3
    -- dpsModifier = (伤害池/实测时长) ÷ 292K（开荒日团队实测总DPS，霍迪尔纯单体口径）；
    --   单日单团口径，待更多团型数据后再分 dpsModifierByTemplate
    -- 缺 [752] 托里姆（未击杀，待补；WCL 口径：P1伤害全移除仅本体32865）；754/757 已用 2026-10-08 击杀数据补入
    -- 745 开荒日无可靠击杀时长，占位口径待校准；756 已用同日354s击杀校准（击杀局扫描30,388为开场阶段误读，不采）
    -- WCL 特殊过滤规则（2026-10-08 用户提供）：
    --   ✅ 不计分（个人全明星/个人页/全程战斗/公会全明星移除）：744 烈焰巨兽 / 751 霍迪尔 / 753 弗蕾亚 / 755 维扎克斯 → wclNoScore 标记
    --   745 仅计铁铸像(33121)最后碎裂一下；746 P1 不计战斗时间+剔哨兵33453/守卫33388/戒卫33846；
    --   747 剔 XM-024 击打者33344、未击杀之心伤害全移除；748 剔非当前目标无效伤害+压倒能量61888÷2；
    --   749 剔碎石33768+未击杀手臂32933/32934移除；750 剔群居护卫者34034；
    --   752 P1伤害全移除仅本体32865（敏锐光环=全团本Boss+全程分失效）；754 转阶段空闲不计战斗时长；
    --   756 仅前7只卫士33136计入、0灯剔不朽守护者33988；757 剔生命星尘33052/暗物质33089/被释放暗物质34097
    [744] = {
        name = "烈焰巨兽",
        wclNoScore = true,  -- WCL 不计分：个人全明星/个人页/全程战斗/公会全明星移除
        noDpsLearn = true,  -- 载具战：时长与玩家/团队DPS无关，不计入DPS校准学习（2026-10-08 用户定案）
        bossMaxHP = 215131720,  -- 2026-10-08实测（含塔叠加血量；随保留塔数变化，待多团数据校准）
        dpsModifier = 2.29,  -- 开荒日322s：有效668.1K（载具战+塔增伤倍率）
        fightType = "long",
        duration = 322,
    },
    [745] = {
        name = "掌炉者伊格尼斯",
        bossMaxHP = 19523000,  -- 2026-10-08实测
        -- WCL 口径：仅计铁铸像(33121)最后碎裂那一下伤害，其余铁铸像伤害不计 → 本体池≈WCL口径
        dpsModifier = 1.0,  -- 纯单体口径（冲分团54s击杀确认无停工，有效DPS≈团队DPS）
        fightType = "medium",
        duration = 54,  -- 2026-10-09冲分团实测（击杀）
    },
    [746] = {
        name = "锋鳞",
        bossMaxHP = 12550500,  -- 2026-10-08实测（冲分团扫描32,627疑开场误读不采，同756口径）
        -- WCL 口径：P1 不计入战斗时间；剔黑暗符文哨兵33453/守卫33388/戒卫33846 → 本体池合WCL口径（duration 为插件口径含P1）
        dpsModifier = 0.24,  -- 开荒日177s：有效70.9K（飞行阶段长停工）
        fightType = "long",
        duration = 149,  -- 2026-10-09冲分团实测（击杀）
        -- 锋鳞 P1 飞行阶段打小怪（黑暗符文哨兵/守卫/戒卫），本体~120s 龙落地才可攻击；小怪阶段目标非
        -- Boss级单位时压制全部爆发（鲁莽/饰品/利刃风暴），龙落地接触本体才放行（对齐托里姆752；SceneBurstOK 消费本字段）
        burstNeedsBossTarget = true,
        -- 消失1=120s龙落地爆发（暗影步预谋锁喉连招）；消失2兜底145s（实际由龙翼打击dodgeCasts在落地后接管，145仅读条检测失败时防消失2锁死）
        -- 消失1=120s龙落地爆发（暗影步预谋锁喉连招）；消失2 **只留给龙翼打击**（dodgeCasts 强制出口）
        -- 【11-09】现场景时间轴已改「首领交战时间」口径：vanishTimeline 的值是「落地后秒数」
        vanishReserve = true,   -- 【11-09】第二个消失只留给「龙翼打击」
        timelineAnchor = "boss",   -- 时间轴按「龙落地可攻击」起算（P1 小怪阶段不计）
        vanishTimeline = { 1 },   -- 首伤口径：龙一挨打就进爆发（给预谋/暗影步留 1 秒）
        dodgeCasts = {
            {
                castName = "龙翼打击",       -- 击飞读条技能（读条名匹配，不需spellId；该客户端改名只调此处）
                castTime = 3,            -- CLEU 通道读条时长
                bossName = "锋鳞",
                windows = {
                    { eMin = 0.1, eMax = 99, act = "vanish" },  -- 读条即消失，无敌帧覆盖命中躲击飞（读条时长待实战确认）
                },
            },
        },
    },
    [747] = {
        name = "XT-002拆解者",
        -- WCL 口径：剔 XM-024 击打者33344；未击杀拆解者之心伤害全移除 → 击杀局池应含心脏伤害，
        --   心脏血量待补采（现为本体，低估工作量）
        bossMaxHP = 19124980,  -- 2026-10-08实测（本体；心脏伤害不入池）
        dpsModifier = 0.30,  -- 开荒日217s：有效88.1K（心脏阶段+狂暴停工）
        fightType = "long",
        duration = 144,  -- 2026-10-09冲分团实测（击杀）
        -- XT-002心脏场景（Subtlety xtScene 块消费）：废弃固定 vanishTimeline，改心脏 unit 驱动
        --   （时光服仅暴露一次心脏，boss 战时长不足以出现第二次）
        xtScene = {
            heartName = "拆解者之心",   -- 心脏 unit 名（AssemblyFindUnit/TocFindUnit 扫描锁存）
            poolHpPct = 80,             -- 本体血量≤80% 起池化能量（供心脏爆发）
            poolEnergy = 85,            -- 能量攒到 85（=sdPoolThresh 常规门槛，靠全局溢出保护不溢出）
            heartTriggerHp = 75,        -- 本体≤75%（消失）放嫁祸，吃「攻击后触发10秒增伤」覆盖心脏爆发
        },
    },
    [748] = {
        name = "钢铁议会",
        aliases = {"断钢者", "符文大师莫尔基姆", "符文大师莫尔格姆", "唤雷者布隆迪尔"},
        -- WCL 口径：剔对非当前目标 Boss 无效伤害；压倒能量(61888)伤害÷2标准化 → ×3 池近似WCL口径
        bossMaxHP = 24096960,  -- 3Boss组合：单体实测8,032,320 ×3（2026-10-08；冲分团单体扫描8,032,320确认）
        dpsModifier = 0.61,  -- 开荒日136s：有效177.2K（3目标分伤）
        fightType = "long",
        duration = 63,  -- 2026-10-09冲分团实测（击杀）
    },
    [749] = {
        name = "科隆加恩",
        -- WCL 口径：剔碎石33768；未击杀左右臂(32933/32934)伤害移除 → 击杀局若手臂被击杀则其伤害计入，手臂血量待补采（现为本体）
        bossMaxHP = 15339500,  -- 2026-10-08实测（本体；手臂伤害不入池）
        dpsModifier = 0.75,  -- 开荒日70s：有效219.1K
        fightType = "medium",
        duration = 30,  -- 2026-10-09冲分团实测（击杀）
        -- 消失时间轴：7秒消失1(后锁喉)、14秒消失2；消失2的CD靠「消失1连招后早期伺机待发」重置
        -- （kologarnScene 消费；消失1@7s 受 openerDone 门控，保证起手锁喉→5星切割→BF1 先完成）
        vanishTimeline = { 7, 14 },
        -- 客户端实测名：主体=科隆加恩、两臂=右臂/左臂（2026-10-15用户截图确认，手臂名不含本体名）。
        -- 无效小怪多（碎石等不记WCL分），小怪计数失真；改用 Boss 框架令牌（本体+右臂+左臂=boss1-3）判三目标（2026-10-08 用户定案）
        aoeByBossTokens = true,
        -- 名字扫描兜底（2026-10-24 用户定案）：左右臂在本服常不占 boss1-5 令牌 → GetAliveBossTokens()<2
        -- 漏判单体（贼不刀扇/战不顺劈/骑不神圣风暴/猫德不横扫）。APL:CountNamedUnits 按客户端名宽源扫描
        -- 在场数与令牌数取大（仅本字段生效），补出真实三目标。名字对齐上方客户端实测（主体+右臂+左臂）。
        aoeTokenNames = { "科隆加恩", "左臂", "右臂" },
        -- 战前不喝药（禁战前偷药，药水改为随战斗内剑刃乱舞同步喝）
        noPrePot = true,
        -- 科隆加恩专属场景（Subtlety kologarnScene 块消费）：消失1后早期伺机→重置消失/BF CD→14秒消失2 + BF1结束直接BF2
        kologarnScene = true,
    },
    [750] = {
        name = "欧尔莉亚",
        -- WCL 口径：剔群居护卫者34034伤害 → 本体池=WCL口径
        bossMaxHP = 16734000,  -- 2026-10-08实测
        dpsModifier = 0.62,  -- 开荒日92s：有效181.9K（守卫猫小怪分伤）
        fightType = "medium",
        duration = 49,  -- 2026-10-09冲分团实测（击杀）
        -- 消失1=6s(起手敏锐大师结束≈6s，场景时间轴接管)；消失2不走时间轴(tl[2]=999封死)，改由 auriayaScene 血量分支+惊骇尖啸dodgeCasts接管
        vanishTimeline = { 6, 999 },
        -- 欧尔莉亚专属场景（Subtlety auriayaScene 块消费）：BF1→伺机→BF2 + 消失2血量分支 + AOE时间门控
        auriayaScene = {
            bfMinAOE = 3,        -- BF1需≥3目标（守卫猫小怪群）
            aoeCutoff = 20,      -- ≥20秒强制单体（忽略小怪数量，专注boss）
            vanish2Decide = 35,  -- 消失2决策点：35秒
            vanish2HpPct = 15,   -- 血量>15%留着躲惊骇尖啸；≤15%兜底爆发用掉
        },
        vanishReserve = true,   -- 【11-09】第一个消失用掉后，剩余消失留给「惊骇尖啸」躲恐惧
        dodgeCasts = {
            {
                castName = "惊骇尖啸",   -- 2秒读条恐惧（读条名匹配，不需spellId；该客户端改名只调此处）
                castTime = 2,            -- CLEU 通道读条时长
                bossName = "欧尔莉亚",
                windows = {
                    { eMin = 0.1, eMax = 99, act = "vanish" },  -- 读条即消失，无敌帧躲恐惧（消失2留着就是为这个）
                },
            },
        },
    },
    [751] = {
        name = "霍迪尔",
        wclNoScore = true,  -- WCL 不计分：个人全明星/个人页/全程战斗移除（插件内仍作开荒日DPS基准）
        bossMaxHP = 29230114,  -- 2026-10-08实测（纯单体，作开荒日团队DPS基准292K）
        dpsModifier = 1.0,
        fightType = "medium",
        duration = 68,  -- 2026-10-09冲分团实测（击杀）
    },
    [752] = {
        name = "托里姆",
        -- 冲分团207s击杀，但扫描血量29,767异常（疑P1小怪/开场误读，托里姆本体应更高）→ bossMaxHP暂不采，预估回退UnitHealthMax
        -- 小怪阶段（P1）目标非Boss级单位时压制全部爆发（影舞/消失/乱舞），
        -- Boss 跳下来接触本体才放行（2026-10-08 用户规则；SceneBurstOK 消费本字段）
        burstNeedsBossTarget = true,
        timelineAnchor = "boss",   -- 【11-09】P1 通道杂兵阶段不计入首领时间
        duration = 207,  -- 2026-10-09冲分团实测（击杀）
    },
    [753] = {
        name = "弗蕾亚",
        wclNoScore = true,  -- WCL 不计分：个人全明星/个人页/全程战斗移除
        bossMaxHP = 3346800,  -- 2026-10-08实测（本体；伤害池主体为小怪波）
        dpsModifier = 0.04,  -- 开荒日294s：有效11.4K（小怪为主战斗，本体池极小）
        fightType = "long",
        duration = 27,  -- 2026-10-09冲分团实测（击杀）
    },
    [754] = {
        name = "米米尔隆",
        -- 客户端可选中名字就是「米米尔隆」（2026-10-15 用户实测截图确认：场上无「米米隆」单位名，
        -- 外部 MDT 数据表的「米米隆」键与该客户端不符，勿据此加别名）。主识别走 encounterID=754 不受影响。
        -- WCL 口径：转阶段空闲时间剔除、不计入战斗时长 → duration 为插件口径（含转阶段空闲），比WCL长
        -- 池为单阶段组件扫描（四阶段合体总池待复核，现低估工作量）
        bossMaxHP = 4181760,  -- 2026-10-08 击杀局扫描
        dpsModifier = 0.03,  -- 击杀494s：有效8.5K（四阶段转场长战斗）
        fightType = "long",
        duration = 357,  -- 2026-10-09冲分团实测（击杀）= 5分57秒
        -- 用户规则（2026-10-10 定案，Subtlety mimironScene 块消费；群体战雕文=嫁祸+伺机待发+刀扇随群体集）：
        --   P1 起手全爆发：起手暗影步(预谋)锁喉后直接开剑刃乱舞；7秒消失1、14秒消失2
        --     （消失2靠消失1连招后早期伺机重置CD）；BF1结束直接开第二剑刃乱舞；
        --   P2 全爆发（VX-001 暗影步禁用见 ShadowStep 黑名单）；
        --   P3 刀扇 A 小怪、保持飞机头死亡印记续割裂（DI/割裂维护走旋转默认优先级）；
        --   P4 3个boss都在一直刀扇、2个改单体（默认敌数 AOECount>=3 天然满足，无需字段覆盖）。
        --   P1 消失时间轴仅 60 秒内接管，超时释放防吃 P2/P4 爆发消失
        mimironScene = true,
        -- P4「完美重构」合体成 V-07-TR-0N(战神)，场上是3个各自可选中/可攻击的独立部件：
        --   脚=巨兽二型(P1)、胸=VX-001(P2)、头=空中指挥单位(P3)，P4 三者各有独立血条(2026-10-15用户截图确认)。
        -- 三部件不一定占满 boss1-5 令牌、姓名板 activePlates 也常数不到 → 纯 max(姓名板,令牌) 仍可能<3 漏刀扇；
        -- aoeCountMaxTokens：有效计数取 max(姓名板, boss令牌, 宽源枚举)，P3废料小怪走姓名板、
        --   P4部件靠宽源(target/focus/boss1-5/pettarget/全团目标/nameplate，对齐MultiDotTracker)兜出(2026-10-15修复)
        -- 注：勿与科隆加恩(749)混淆——那个才是「本体+左右臂」，走纯令牌 aoeByBossTokens(含碎石无效小怪)。
        aoeCountMaxTokens = true,
        -- 【11-01】P1 巨兽二型「震荡冲击」4秒读条躲避（敏锐/刺杀/战斗三系同款）：剩2秒开斗篷、剩1秒消失。
        --   周期性机制(非奥尔加隆式一次性)：dodgeHoldMode="cast"=仅读条期间动态压消失，窗口外爆发消失照放；
        --   若用默认整场静态压会废掉 mimironScene P1 7/14s 爆发消失，故标 cast。
        dodgeHoldMode = "cast",
        dodgeCasts = {
            {
                castName = "震荡冲击",   -- 4秒读条（读条名匹配，不需spellId；该客户端改名只调此处）
                castTime = 4,            -- CLEU 通道的读条时长（CastWatch 无单位帧时据此算剩余秒数）
                bossName = "巨兽二型",   -- P1载具/P4脚部件名
                windows = {
                    { eMin = 2, eMax = 2.9, act = "cloak" },  -- 进行2秒(剩2秒)开斗篷：5秒免疫罩到进行4秒命中；纯斗篷不补佯攻
                    { preHit = 0.5, act = "vanish" },         -- 剩0.5秒(进行3.5秒)消失无敌帧躲命中（用户 11-03 定案）
                },
            },
        },
        -- 【11-01】P3(空中指挥单元+小怪)禁消失（三系贼）：打头/打小怪消失无收益；躲震荡冲击只在P1/P4脚。
        --   判定见 BS:IsVanishSuppressed：P3小怪在场 或 打头且巨兽二型不在场(P4合体有头部件同名,需排除)。
        vanishSuppressAdds = { "突击机器人", "炸弹机器人", "废弃机器人", "废物机器人", "紧急消防机器人" },  -- 仅P3刷
        vanishSuppressHead = "空中指挥单元",
        vanishSuppressUnless = "巨兽二型",  -- P4合体该部件在场→不压(保留躲震荡冲击消失)
    },
    [755] = {
        name = "维扎克斯将军",
        wclNoScore = true,  -- WCL 不计分：个人全明星/个人页/全程战斗移除
        bossMaxHP = 20708324,  -- 2026-10-08实测
        dpsModifier = 0.22,  -- 开荒日329s：有效62.9K（蓝量管理/硬模式长停工）
        fightType = "long",
        duration = 293,  -- 2026-10-09冲分团实测（击杀）
        vanishTimeline = { 20, 147 },  -- 新表：20秒锁喉/147秒锁喉两轮消失（27伏击与20间隔过近不取）
    },
    [756] = {
        name = "尤格-萨隆",
        aliases = {"萨拉"},
        -- WCL 口径：仅前7只卫士(33136)计入伤害、第8只起全剔；0灯剔不朽守护者33988 → 池应含前7卫士血量，待补采
        bossMaxHP = 14433075,  -- 灭团局扫描（唯一体量级扫描；击杀局扫描30,388为开场阶段误读，不采）
        dpsModifier = 0.14,  -- 击杀354s：有效40.8K（多阶段+卫士小怪分伤）
        fightType = "long",
        duration = 354,  -- 2026-10-08 击杀实测
    },
    [757] = {
        name = "观察者奥尔加隆",
        aliases = {"奥尔加隆"},
        -- WCL 口径：剔生命星尘33052/暗物质33089/被释放暗物质34097伤害 → 本体池=WCL口径
        bossMaxHP = 41834998,  -- 2026-10-08 击杀局实测（纯单体）
        dpsModifier = 0.53,  -- 击杀272s：有效153.8K
        fightType = "long",
        duration = 148,  -- 2026-10-09冲分团实测（击杀）
        vanishReserve = true,   -- 【11-09】第二个消失只留给「大爆炸」（110 时间轴兜底已删）
        vanishTimeline = { 48 },   -- 消失1=48 秒爆发；消失2由大爆炸 dodgeCasts 接管
        -- 大爆炸躲避连招（读条8秒；第一次≈98秒读条、106秒命中；敏锐/刺杀两系贼同款全防链）：
        --   进行5~7秒（剩余3~1秒）→ 佯攻(48659)+暗影斗篷(31224)，斗篷优先(魔法免疫5秒覆盖命中)、斗篷在身后补佯攻减50%范围伤害（2026-10-25 用户定案：旧进行3~5秒太早，斗篷仅5秒会在进行8秒命中瞬间到期盖不住，改为剩余3秒起放，斗篷覆盖进行5~10秒稳罩命中）
        --   命中前0.3秒起 → 消失(26889)，无敌帧躲掉（preHit=0.3 相对读条总时长 total，读条时长漂移也精准；2026-10-11 定案 0.8→0.5，2026-10-14 从绝对 eMin=7.5 改相对，2026-10-28 用户定案 0.5 改 0.3 贴近命中）；此刻≈饰品触发，潜行接暗影步(预谋)锁喉连招爆发
        --   消失后3秒 → 闪避(26669)：闪避会破潜行，故等消失无敌帧躲完命中后约3秒再交，物理躲闪覆盖大爆炸后续（evasionAfter=3，敏锐/刺杀消费同一字段；独立于「自动保命」开关，躲技能链必开；10-19 用户定案）
        -- 消失1(48秒)→伺机(~68秒Prep绝对兜底重置消失CD)→消失2(105秒大爆炸) CD 刚好衔接
        dodgeCasts = {
            {
                castName = "大爆炸",
                castTime = 8,            -- CLEU 通道读条时长（奥尔加隆大爆炸约 8 秒）
                bossName = "观察者奥尔加隆",
                windows = {
                    { eMin = 5, eMax = 7, act = "feintCloak" },   -- 进行5~7秒（剩余3~1秒）放斗篷：斗篷5秒，最早进行5秒放→覆盖到进行10秒，稳罩进行8秒的命中；eMax=7 保留2秒catch宽(防帧跳/斗篷5秒时正CD)，且早于消失窗(preHit=0.3→进行≥7.7)不重叠；2026-10-25 用户定案(旧 eMin=3 太早斗篷在命中瞬间到期)
                    { preHit = 0.3, act = "vanish", evasionAfter = 3 },   -- 命中前0.3秒消失（相对读条总时长 total，读条时长漂移也精准；2026-10-14 从绝对 eMin=7.5 改相对，2026-10-28 用户定案 0.5→0.3 贴近命中让无敌帧稳罩）；evasionAfter=消失后3秒补闪避
                },
            },
        },
    },
}

-- 时光服 244，2026-12-18 至 29 的击杀样本。时长仅供核对，不硬编码爆发时间。
-- 首领本体不等于整场伤害池时不拿本次时长校准团队 DPS。
local p7Records = {
    [649] = { name="莫加尔大王", p7Map=565, bossMaxHP=6951157,  sampleSeconds=38, noDpsLearn=true },
    [650] = { name="屠龙者格鲁尔", aliases={"格鲁尔","Gruul the Dragonkiller"}, p7Map=565, bossMaxHP=31280170, sampleSeconds=172, gruulShatter=true },
    -- 原记录为地狱火导魔者 (17256)。17 场记录交叉核对玛瑟里顿 (17257) 的本体血量。
    [651] = { name="玛瑟里顿", aliases={"Magtheridon"}, p7Map=544, bossMaxHP=26073455, sampleHP=1468351, sampleSeconds=174, noDpsLearn=true },
    [652] = { name="猎手阿图门", aliases={"午夜","Attumen the Huntsman","Midnight"}, p7Map=532, bossMaxHP=16046019, sampleSeconds=140, noDpsLearn=true },
    [653] = { name="莫罗斯", p7Map=532, bossMaxHP=16366926, sampleSeconds=123 },
    [654] = { name="贞节圣女", p7Map=532, bossMaxHP=22493361, sampleSeconds=174 },
    -- 随机剧目和棋子都没有通用的单体血量。仅保存样本，禁止回退到当前目标。
    [655] = { name="歌剧院", p7Map=532, sampleHP=89095, sampleSeconds=64, noTargetHP=true, noDpsLearn=true },
    [656] = { name="馆长", p7Map=532, bossMaxHP=29562726, sampleSeconds=137 },
    [657] = { name="特雷斯坦·邪蹄", p7Map=532, bossMaxHP=29516731, sampleSeconds=131 },
    [658] = { name="埃兰之影", aliases={"Shade of Aran"}, p7Map=532, bossMaxHP=28783207, sampleSeconds=134 },
    [659] = { name="虚空幽龙", p7Map=532, bossMaxHP=38432139, sampleSeconds=167 },
    [660] = { name="国际象棋", p7Map=532, sampleHP=9628, sampleSeconds=100, noTargetHP=true, noDpsLearn=true },
    [661] = { name="玛克扎尔王子", aliases={"Prince Malchezaar"}, p7Map=532, bossMaxHP=33696663, sampleSeconds=162 },
    [662] = { name="夜之魇", aliases={"Nightbane"}, p7Map=532, noDpsLearn=true },
    [3762] = { name="特里斯·黯血王子", aliases={"Prince Tenris Mirkblood"}, p7Map=532, noDpsLearn=true },
}
-- 649 / 661 与十字军试炼重号。只为重号使用独立表键，游戏事件仍传原始 ID。
for id, strat in pairs(p7Records) do
    strat.p7ID = id
    strat.key = BS.Strategies[id] and (100000 + id) or id
    BS.Strategies[strat.key] = strat
end

function BS:EncounterKey(id, name)
    if type(id) ~= "number" then return id end
    if id >= 100000 then
        local p7 = p7Records[id - 100000]
        return p7 and p7.key or id
    end
    local p7 = p7Records[id]
    if not p7 or p7.key == id then return id end
    if name == p7.name or (name and self.AliasIndex[name] == p7.key) then return p7.key end
    if name == self.Strategies[id].name or (name and self.AliasIndex[name] == id) then return id end
    if GetInstanceInfo and select(8,GetInstanceInfo()) == p7.p7Map then return p7.key end
    return id
end

local function P7Disabled(strat, off)
    -- 重号的裸数字开关专属十字军试炼。P7 旧配置另有按名称和带偏移 ID 的开关。
    return off and (off[strat.name] or off[strat.key] or off[100000 + strat.p7ID])
end

-- 卡拉赞敏锐贼的剑刃乱舞窗口
local karazhanBladeFlurry = {
    [652] = { boss = "猎手阿图门", adds = { ["午夜"] = true } },
    [656] = { boss = "馆长", adds = { ["星界光芒"] = true } },
    [657] = { boss = "特雷斯坦·邪蹄", adds = { ["基尔里克"] = true, ["恶魔小鬼"] = true } },
    [662] = { boss = "夜之魇", adds = { ["无法安息的骷髅"] = true }, minimumAdds = 2, finish = true },
}

local karazhanFan = {
    [653] = { boss = "莫罗斯", adds = {
        ["吉拉·拜瑞巴克女伯爵"] = true, ["卡翠欧娜·沃宁迪女伯爵"] = true,
        ["克里斯宾·费伦斯伯爵"] = true, ["拉弗·德鲁格尔男爵"] = true,
        ["杜萝希·米尔斯迪普女伯爵"] = true, ["罗宾·达尼斯伯爵"] = true,
    } },
    [657] = { boss = "特雷斯坦·邪蹄", adds = { ["恶魔小鬼"] = true } },
    [662] = karazhanBladeFlurry[662],
}

-- 只查名单。爆发判断不扫描附近敌人，也不依赖是否开启副本策略。
function BS:IsKarazhanAdd(id, name)
    local rule = karazhanFan[id]
    return rule and rule.adds[name] == true
end

local function ActiveKarazhanRule(rule)
    if not rule or not GetInstanceInfo or select(8, GetInstanceInfo()) ~= 532
        or not LiuyueChrono:GetConfig("bossStratsEnabled")
        or LiuyueChrono:GetConfig("disabledBosses")[rule.boss] then
        return nil
    end
    return rule
end

local function NearbyKarazhanTargets(rule)
    local _, nearby = LiuyueChrono.APL:GetEnemyCountWide(10)
    local bossNear, addsNear = false, 0
    for _, name in ipairs(nearby) do
        if name == rule.boss then bossNear = true end
        if rule.adds[name] then addsNear = addsNear + 1 end
    end
    return bossNear, addsNear
end

function BS:KarazhanBladeFlurryAllowed(encounterID, targetName, targetHP, targetTTD)
    if encounterID==100652 or encounterID==100656 then encounterID=encounterID-100000 end
    if encounterID==2444 then encounterID=652 end
    if encounterID==652 or encounterID==656 then
        local raid=LiuyueChrono.RaidMechanics
        if raid and (LiuyueChrono:GetSpecConfig("raidPair")==false or not raid.Enabled(encounterID,karazhanBladeFlurry[encounterID].boss)) then return true end
        if raid and (targetName=="午夜" or targetName=="猎手阿图门" or targetName=="馆长")
            and ActiveKarazhanRule(karazhanBladeFlurry[encounterID]) then
            return not raid.PairHold(10,14,10)
        end
    end
    local rule = ActiveKarazhanRule(karazhanBladeFlurry[encounterID])
    if not rule then return true end
    if rule.finish and targetName == rule.boss and targetHP > 0 and targetHP <= 15 and targetTTD <= 20 then
        return true
    end
    local bossNear, addsNear = NearbyKarazhanTargets(rule)
    if rule.minimumAdds then return addsNear >= rule.minimumAdds end
    return bossNear and addsNear > 0
end

function BS:KarazhanFanMode(encounterID, targetName)
    if encounterID == 652 and ActiveKarazhanRule(karazhanBladeFlurry[652]) then return false end
    local rule = ActiveKarazhanRule(karazhanFan[encounterID])
    if not rule then return nil end
    local bossNear, addsNear = NearbyKarazhanTargets(rule)
    -- 前两项沿用三系盗贼的原有约定。刺杀用后两项判断实际聚怪，避免重复扫描。
    return addsNear >= 2, addsNear >= 2 and rule.adds[targetName] == true, addsNear, bossNear
end

function BS:KarazhanHasBladeFlurryRule(encounterID)
    if encounterID==100652 or encounterID==100656 then encounterID=encounterID-100000 end
    if encounterID==2444 then encounterID=652 end
    if (encounterID==652 or encounterID==656) and LiuyueChrono.RaidMechanics
        and (LiuyueChrono:GetSpecConfig("raidPair")==false or not LiuyueChrono.RaidMechanics.Enabled(encounterID,karazhanBladeFlurry[encounterID].boss)) then return false end
    return ActiveKarazhanRule(karazhanBladeFlurry[encounterID]) ~= nil
end

-- ==================== 别名索引系统 ====================
-- 构建 alias → encounterID 的反向查找表
-- 用于 ENCOUNTER_START 未触发时，通过 UnitName("target") 别名匹配策略
BS.AliasIndex = {}
for id, strat in pairs(BS.Strategies) do
    if type(id) == "number" then
        -- 主名称作为别名
        if strat.name then
            BS.AliasIndex[strat.name] = id
        end
        -- aliases 列表中的每个名字也作为别名
        if strat.aliases then
            for _, alias in ipairs(strat.aliases) do
                BS.AliasIndex[alias] = id
            end
        end
    end
end

-- 爆发压制小怪名索引（策略 burstHoldAddNames 字段汇总）：
-- ENCOUNTER_START 未 firing 时也能按目标名直压爆发（基尔加丹起始虚空使者，见 Util.SceneBurstOK）
BS.BurstHoldAddNames = {}
for id, strat in pairs(BS.Strategies) do
    if type(id) == "number" and strat.burstHoldAddNames then
        for _, addName in ipairs(strat.burstHoldAddNames) do
            BS.BurstHoldAddNames[addName] = true
        end
    end
end

-- [已删除 2026-10-08] ShadowStepBlacklist 死表（IsShadowStepAllowed 无调用点）已移除；13 个 Boss 全部并集同步至 Subtlety shadowStepList 生效名单（唯一源）

BS.VanishBlacklist = {
    ["费尔根"] = true,
    ["迈克斯纳"] = true,
    ["斯塔拉格"] = true,
    ["萨菲隆"] = true,
    ["维斯匹隆"] = true,
    ["鲜血女王兰娜瑟尔"] = true,
    ["观察者奥尔加隆"] = true,
    ["普崔塞德教授"] = true,
    ["冰吼"] = true,
}

BS.NoBackList = {
    ["塔迪乌斯"] = true,
    ["科隆加恩"] = true,
}

BS.MutiTargetEncounterIDlist = {
    [1121] = true,
    [789] = true,
    [633] = true,
    [637] = true,
    [641] = true,
    [626] = true,
    [649] = true,
    [653] = true,
    [652] = true,
    [655] = true,
    [727] = true,
    [1193] = true,
    [1137] = true,
    [750] = true,
    [1090] = true,
    [1100] = true,
    [1096] = true,
    [1133] = true,
    [1138] = true,
    [733] = true,
    [1110] = true,
}

function BS:GetStrategy(bossName, encounterID)
    if not LiuyueChrono:GetConfig("bossStratsEnabled") then
        return nil
    end

    local disabledBosses = LiuyueChrono:GetConfig("disabledBosses") or {}
    encounterID = self:EncounterKey(encounterID, bossName)
    local key = encounterID and self.Strategies[encounterID] and encounterID or self.AliasIndex[bossName]
    local p7 = key and self.Strategies[key]
    if p7 and p7.p7Map then
        if not P7Disabled(p7, disabledBosses) then return p7 end
        return
    end
    -- 路径1：encounterID精确查找（最高优先级）
    if encounterID and encounterID > 0 then
        local disabled = disabledBosses[encounterID]
        if not disabled and self.Strategies[encounterID] then
            return self.Strategies[encounterID]
        end
    end

    -- 路径2：bossName精确查找（策略名完全匹配）
    if bossName and bossName ~= "" then
        local disabled = disabledBosses[bossName]
        if not disabled and self.Strategies[bossName] then
            return self.Strategies[bossName]
        end
    end

    -- 路径3：别名索引回退查找（ENCOUNTER_START未触发时，通过目标名匹配别名）
    if bossName and bossName ~= "" and self.AliasIndex[bossName] then
        local aliasID = self.AliasIndex[bossName]
        local disabled = disabledBosses[aliasID]
        if not disabled and self.Strategies[aliasID] then
            return self.Strategies[aliasID]
        end
    end

    return nil
end

-- 【11-01】按名称找单位帧（target/focus/boss1-5/姓名板），供 P3 禁消失判定
local function BSUnitMatches(unit, name, alias)
    if not UnitExists(unit) then return false end
    local actual = UnitName(unit)
    return actual == name or (alias and actual == alias)
end

local function BSFindUnit(name, alias)
    if not name then return nil end
    if BSUnitMatches("target", name, alias) then return "target" end
    if BSUnitMatches("focus", name, alias) then return "focus" end
    for i = 1, 5 do
        local u = "boss" .. i
        if BSUnitMatches(u, name, alias) then return u end
    end
    local plates = LiuyueChrono.APL and LiuyueChrono.APL.activePlates
    if plates then
        for u in pairs(plates) do
            if BSUnitMatches(u, name, alias) then return u end
        end
    end
    return nil
end

-- 三系共用。只等对应首领的指定施法，不用击飞、传送或固定周期猜测命中。
local dodgeRules = {
    [658] = { spell=29973, seconds=10, endKey="aranBlastEnd", casterKey="aranCaster",
        names={ ["魔爆术"]=true, ["奥术爆炸"]=true, ["Arcane Explosion"]=true, ["超强奥爆"]=true, ["超强奥术爆炸"]=true } },
    [661] = { spell=30852, seconds=2, endKey="princeNovaEnd", casterKey="princeCaster",
        names={ ["暗影新星"]=true, ["Shadow Nova"]=true } },
    [650] = { spell=33654, seconds=1, endKey="gruulShatterEnd", casterKey="gruulCaster",
        names={ ["碎裂"]=true, ["Shatter"]=true } },
}
BS.DodgeBySpell = {}
local dodgeByBoss = {}
for id, rule in pairs(dodgeRules) do
    local strat = p7Records[id]
    rule.strat, rule.sources = strat, { [strat.name]=true }
    for _, name in ipairs(strat.aliases) do rule.sources[name] = true end
    for name in pairs(rule.sources) do dodgeByBoss[name] = rule end
    BS.DodgeBySpell[rule.spell] = rule
end

function BS:ReservedVanishRule(plan)
    if plan ~= "subtlety" and plan ~= "assassination" and plan ~= "combat" then return end
    local enc = LiuyueChrono.currentEncounterID or 0
    local rule
    if enc == 0 then
        rule = dodgeByBoss[UnitName("target")] or dodgeByBoss[UnitName("boss1")] or dodgeByBoss[UnitName("focus")]
        if not rule or not GetInstanceInfo or select(8, GetInstanceInfo()) ~= rule.strat.p7Map then return end
    else
        rule = dodgeRules[enc] or dodgeRules[enc - 100000]
        if not rule then return end
        if enc == 661 and self:EncounterKey(enc, UnitName("boss1") or UnitName("target")) ~= rule.strat.key then return end
    end
    if not LiuyueChrono:GetConfig("bossStratsEnabled") or LiuyueChrono:GetSpecConfig("vanishReserveAll") == false then return end
    if P7Disabled(rule.strat, LiuyueChrono:GetConfig("disabledBosses")) then return end
    if plan == "subtlety" and LiuyueChrono:GetSpecConfig("enableVanish") == false then return end
    if plan == "assassination" and LiuyueChrono:GetSpecConfig("autoVanish") == false then return end
    return rule
end

local function dodgeRemaining(rule, now, cw)
    local strat = rule.strat
    local unit = BSFindUnit(strat.name, strat.aliases[1])
    if not unit and strat.aliases[2] then unit = BSFindUnit(strat.aliases[2]) end
    local fallback = cw and cw[rule.endKey]
    if not unit then return fallback and fallback - now end
    local name, _, _, a, b, c, _, _, id, oldID = UnitCastingInfo(unit)
    -- 旧客户端第 4 项可能是数字图标。先识别旧式的第 5、6 项时间戳。
    local startMs, endMs
    if type(b) == "number" and type(c) == "number" and c > b and c-b < 60000 then
        startMs, endMs, id = b, c, oldID
    elseif type(a) == "number" and type(b) == "number" and b > a and b-a < 60000 then
        startMs, endMs = a, b
    end
    -- 可见单位以真实读条为准。有 ID 时拒绝其他同名法术（如 33671）。
    local hasID = type(id) == "number" and id > 0
    if not name or UnitIsDead(unit) or (hasID and id ~= rule.spell) or (not hasID and not rule.names[name]) then
        if cw then cw[rule.endKey], cw[rule.casterKey] = nil, nil end
        return
    end
    if not endMs then return fallback and fallback - now end
    if startMs <= now * 1000 then return endMs / 1000 - now end
end

-- 只在读条末段抢占输出和饰品，成功后避免紧接着破潜。
function BS:VanishDodgeAction(plan, rule)
    if not UnitAffectingCombat("player") and not (IsStealthed and IsStealthed()) then return end
    local now, cw = GetTime(), LiuyueChrono.CastWatch
    local left = dodgeRemaining(rule, now, cw)
    if not left or left <= 0 or left > 0.35 then return end
    local id = LiuyueChrono.APL.ID.Vanish
    if (cw and cw.dodgeVanishAt and now - cw.dodgeVanishAt < 0.55) or (IsStealthed and IsStealthed()) then return -761 end
    if not UnitAffectingCombat("player") or UnitIsDead("player") then return end
    local skills = LiuyueChrono.RotationSkills
    if skills and skills.Allowed and not skills.Allowed(plan,id) then return end
    if not (IsSpellKnown and IsSpellKnown(id)) and not (IsPlayerSpell and IsPlayerSpell(id)) then return end
    if IsUsableSpell and not IsUsableSpell(id) then return end
    if LiuyueChrono.CombatState:GetSpellCD(id) > 0 then return end
    return id
end

-- 【11-01】P3 禁消失判定（米米尔隆）：P3小怪在场 或 当前打头且巨兽二型不在场 → true。
--   P4合体(巨兽二型在场)返回 false，保留躲震荡冲击的消失；非配置 boss 返回 false。
function BS:IsVanishSuppressed(targetName)
    local strat = self:GetStrategy(targetName or "", LiuyueChrono.currentEncounterID or 0)
    if not strat or not strat.vanishSuppressAdds then return false end
    if strat.vanishSuppressUnless and BSFindUnit(strat.vanishSuppressUnless) then return false end
    for _, n in ipairs(strat.vanishSuppressAdds) do
        if BSFindUnit(n) then return true end
    end
    if strat.vanishSuppressHead and targetName == strat.vanishSuppressHead then return true end
    return false
end

-- [暂停] 阶段策略查询（暂未接入旋转，后续精调场景时启用）
-- function BS:GetPhaseStrategy(bossName, encounterID, fightTime)
--     local strategy = self:GetStrategy(bossName, encounterID)
--     if not strategy then return nil end
--     if strategy.phaseTransitions then
--         for _, pt in ipairs(strategy.phaseTransitions) do
--             if fightTime >= pt.time then
--                 return strategy.phaseStrategies[pt.strategy] or strategy.phaseStrategies.default
--             end
--         end
--     end
--     return strategy.phaseStrategies.default
-- end

-- ==================== 场景时间口径（首伤口径） ====================
-- 【11-09】首领时间轴统一入口：BossStrats 里配了 timelineAnchor = "boss" 的首领，
--   时间一律按「首领首次受到伤害」起算（BossClock），其余首领仍按进战时间。
--   已配置：锋鳞(746 P1修炮台+小怪)、托里姆(752 P1通道)、布鲁塔卢斯(725 开场演出)。
function BS:SceneTime(strategy, combatTime)
    local BC = LiuyueChrono.BossClock
    if BC and strategy and strategy.timelineAnchor == "boss" and BC:IsEngaged() then
        return BC:Time()
    end
    return combatTime or 0
end

-- 时间轴动作检查（burstTimeline）：返回 time±1.5 秒内最近的动作名
--   【11-09】已接首伤口径：锚定 boss 的首领自动按首伤时间比对，避免前置阶段把动作整体错位。
--   注：目前各专精循环尚未消费本函数（原先整段是注释状态），启用时无需再改口径。
function BS:CheckTimeLineAction(bossName, encounterID, fightTime)
    local strategy = self:GetStrategy(bossName, encounterID)
    if not strategy or not strategy.burstTimeline then return nil end
    local t = self:SceneTime(strategy, fightTime)
    local bestAction, bestDist = nil, 999
    for _, bt in ipairs(strategy.burstTimeline) do
        local dist = math.abs(t - bt.time)
        if dist <= 1.5 and dist < bestDist then
            bestAction, bestDist = bt.action, dist
        end
    end
    return bestAction
end


function BS:IsVanishAllowed(bossName)
    return not self.VanishBlacklist[bossName]
end

function BS:IsBackAttackAllowed(bossName)
    return not self.NoBackList[bossName]
end

function BS:IsMultiTargetEncounter(encounterID)
    return self.MutiTargetEncounterIDlist[encounterID]
end

-- [暂停] 技能禁用（暂未实现，后续精调场景时启用）
-- function BS:IsSpellBanned(spellID, bossName, encounterID)
--     return false
-- end

-- DPS预估查询函数
function BS:GetDpsModifier(encounterID, bossName)
    encounterID = self:EncounterKey(encounterID, bossName)
    if not encounterID then return 1.0 end
    local strat = self.Strategies[encounterID]
    if not strat then return 1.0 end
    -- 优先按团型模板取分档校准值（键与 DataCollector.RAID_TEMPLATES 一致：casual/farm/speedrun）
    local byTemplate = strat.dpsModifierByTemplate
    if byTemplate then
        local key = (LiuyueChronoCommunityDB and LiuyueChronoCommunityDB.raidTemplate) or "farm"
        local v = byTemplate[key]
        if v then return v end
    end
    return strat.dpsModifier or 1.0
end

-- 近战真空窗口查询（Boss飞行/钻地等近战无法攻击的阶段，由策略表 meleeDowntime 定义）
-- 返回：inDowntime(当前是否处于窗口内), timeToNextStart(距下一窗口开始的秒数，无则nil)
function BS:GetMeleeDowntime(encounterID, combatTime)
    encounterID = self:EncounterKey(encounterID)
    local strat = encounterID and self.Strategies[encounterID]
    local windows = strat and strat.meleeDowntime
    if not windows or not combatTime then return false, nil end
    local nextStart = nil
    for _, w in ipairs(windows) do
        if combatTime >= w[1] and combatTime <= w[2] then
            return true, nil
        end
        if w[1] > combatTime and (not nextStart or w[1] < nextStart) then
            nextStart = w[1]
        end
    end
    return false, nextStart and (nextStart - combatTime) or nil
end

function BS:GetBossMaxHP(encounterID, bossName)
    encounterID = self:EncounterKey(encounterID, bossName)
    if not encounterID then return nil end
    local strat = self.Strategies[encounterID]
    return strat and strat.bossMaxHP or nil
end

-- 供 /lyc eta 命令：按指定团型模板计算预估击杀时长（秒）
-- 无数据（bossMaxHP缺失/模板不存在）返回 nil
function BS:EstimateTimeForTemplate(encounterID, templateKey, bossName)
    encounterID = self:EncounterKey(encounterID, bossName)
    local strat = self.Strategies[encounterID]
    if not strat or not strat.bossMaxHP or strat.bossMaxHP <= 0 then return nil end
    local DC = LiuyueChrono.DataCollector
    local tpl = DC and DC.RAID_TEMPLATES and DC.RAID_TEMPLATES[templateKey]
    if not tpl or not tpl.baseDPS or tpl.baseDPS <= 0 then return nil end
    local mod = (strat.dpsModifierByTemplate and strat.dpsModifierByTemplate[templateKey]) or strat.dpsModifier or 1.0
    return strat.bossMaxHP / (tpl.baseDPS * mod)
end

-- 供 /lyc eta 命令：带动态校准的预估（越打越准：按当前团型前几个Boss实测收敛）
-- 规则：查当前团型且校准系数在合理范围[0.5,2.0] → 模板DPS×校准；跨团型/无校准 → 名义预估
function BS:EstimateTimeCalibrated(encounterID, templateKey, bossName)
    local DC = LiuyueChrono.DataCollector
    local curKey = (LiuyueChronoCommunityDB and LiuyueChronoCommunityDB.raidTemplate) or "farm"
    local eta = self:EstimateTimeForTemplate(encounterID, templateKey, bossName)
    if templateKey == curKey and eta and DC and DC.GetSession then
        local cal = (DC:GetSession().calibration) or 1.0
        if cal >= 0.5 and cal <= 2.0 then
            eta = eta / cal  -- 实测DPS高于模板 → 时间更短
        end
    end
    return eta
end
