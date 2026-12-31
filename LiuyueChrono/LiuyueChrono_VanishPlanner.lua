-- ===========================================================================
-- LiuyueChrono_VanishPlanner.lua
-- 消失/伺机时序规划器
--
-- 架构：预计算查表 + 运行时状态机执行器
-- 优先级层次：BossStrats > VanishPlanner > 7档TTL（旧）> Fallback（旧）
--
-- 预计算表由 generate_plans.py 生成（基于 vanish_simulator.py 算法）
-- 生成命令：cd LiuyueChrono && python generate_plans.py > plans_data.lua
-- ============================================================================

local _, LiuyueChrono = ...
if not LiuyueChrono then return end

local VP = {}
LiuyueChrono.VanishPlanner = VP

-- ==================== 法术 ID ====================
local SPELL = {
    Vanish       = 26889,
    Preparation  = 14185,
    Ambush       = 48691,
    Shadowstep   = 36554,
    TricksOfTrade = 57934,
}

-- 消失连招宏 ID（与 Rotation_Subtlety 一致）
local MACRO = {
    ShadowstepGarrote = -206,  -- 暗影步锁喉宏
    Garrote           = -207,  -- 锁喉宏
    TricksOfTrade     = -208,  -- 嫁祸宏
    ShadowstepAmbush  = -212,  -- 暗影步伏击宏
    Ambush            = -213,  -- 伏击宏
}

-- ==================== 常量 ====================
local TTD_DELTA_THRESHOLD = 20    -- TTD 偏差超此值触发重新查表
local ROLL_HORIZON        = 180   -- 无手动时长时的滚动窗口
local PREP_MIN_DELAY      = 6    -- 消失后至少 6s 才能伺机
local VANISH_WINDOW        = 1    -- 进入消失窗口的前后容差（秒）

-- ==================== 预计算表 ====================
-- VanishPlanner 棰勮绠楄〃
-- 鑷姩鐢熸垚锛岃鐩?20-300s锛屾闀?1s
-- 鐢熸垚鍛戒护: python generate_plans.py > plans_data.lua
local PLANS = {
    [20] = { v={7, 14}, p=13, dl={v1=7, v2=19, prep=13}, r={"ambush", "ambush"} },
    [21] = { v={8, 20}, p=14, dl={v1=8, v2=20, prep=14}, r={"ambush", "ambush"} },
    [22] = { v={8, 20}, p=14, dl={v1=8, v2=21, prep=14}, r={"ambush", "ambush"} },
    [23] = { v={8, 20}, p=14, dl={v1=8, v2=22, prep=14}, r={"ambush", "garrote"} },
    [24] = { v={8, 20}, p=14, dl={v1=8, v2=23, prep=14}, r={"ambush", "garrote"} },
    [25] = { v={8, 20}, p=14, dl={v1=8, v2=24, prep=14}, r={"ambush", "garrote"} },
    [26] = { v={8, 20}, p=14, dl={v1=8, v2=25, prep=14}, r={"ambush", "garrote"} },
    [27] = { v={8, 20}, p=14, dl={v1=8, v2=26, prep=14}, r={"ambush", "garrote"} },
    [28] = { v={8, 20}, p=14, dl={v1=8, v2=27, prep=14}, r={"ambush", "garrote"} },
    [29] = { v={8, 20}, p=14, dl={v1=8, v2=28, prep=14}, r={"ambush", "garrote"} },
    [30] = { v={8, 20}, p=14, dl={v1=8, v2=29, prep=14}, r={"ambush", "garrote"} },
    [31] = { v={8, 21}, p=14, dl={v1=8, v2=30, prep=14}, r={"ambush", "garrote"} },
    [32] = { v={8, 21}, p=14, dl={v1=8, v2=31, prep=14}, r={"ambush", "garrote"} },
    [33] = { v={8, 22}, p=14, dl={v1=8, v2=32, prep=14}, r={"ambush", "garrote"} },
    [34] = { v={8, 23}, p=14, dl={v1=8, v2=33, prep=14}, r={"ambush", "garrote"} },
    [35] = { v={8, 23}, p=14, dl={v1=8, v2=34, prep=14}, r={"ambush", "garrote"} },
    [36] = { v={8, 24}, p=14, dl={v1=8, v2=35, prep=14}, r={"ambush", "garrote"} },
    [37] = { v={8, 25}, p=14, dl={v1=8, v2=36, prep=14}, r={"ambush", "garrote"} },
    [38] = { v={20, 27}, p=26, dl={v1=20, v2=37, prep=26}, r={"garrote", "garrote"} },
    [39] = { v={20, 27}, p=26, dl={v1=20, v2=38, prep=26}, r={"garrote", "garrote"} },
    [40] = { v={20, 27}, p=26, dl={v1=20, v2=39, prep=26}, r={"garrote", "garrote"} },
    [41] = { v={20, 27}, p=26, dl={v1=20, v2=40, prep=26}, r={"garrote", "garrote"} },
    [42] = { v={20, 28}, p=26, dl={v1=20, v2=41, prep=26}, r={"garrote", "garrote"} },
    [43] = { v={20, 28}, p=26, dl={v1=20, v2=42, prep=26}, r={"garrote", "garrote"} },
    [44] = { v={20, 27}, p=26, dl={v1=20, v2=43, prep=26}, r={"garrote", "garrote"} },
    [45] = { v={20, 27}, p=26, dl={v1=20, v2=44, prep=26}, r={"garrote", "garrote"} },
    [46] = { v={20, 27}, p=26, dl={v1=20, v2=45, prep=26}, r={"garrote", "garrote"} },
    [47] = { v={20, 27}, p=26, dl={v1=20, v2=46, prep=26}, r={"garrote", "garrote"} },
    [48] = { v={20, 27}, p=26, dl={v1=20, v2=47, prep=26}, r={"garrote", "garrote"} },
    [49] = { v={20, 27}, p=26, dl={v1=20, v2=48, prep=26}, r={"garrote", "garrote"} },
    [50] = { v={20, 27}, p=26, dl={v1=20, v2=49, prep=26}, r={"garrote", "garrote"} },
    [51] = { v={20, 27}, p=26, dl={v1=20, v2=50, prep=26}, r={"garrote", "garrote"} },
    [52] = { v={20, 40}, p=26, dl={v1=20, v2=51, prep=26}, r={"garrote", "garrote"} },
    [53] = { v={20, 47}, p=28, dl={v1=22, v2=52, prep=28}, r={"garrote", "garrote"} },
    [54] = { v={20, 48}, p=40, dl={v1=34, v2=53, prep=40}, r={"garrote", "garrote"} },
    [55] = { v={20, 48}, p=40, dl={v1=34, v2=54, prep=40}, r={"garrote", "garrote"} },
    [56] = { v={20, 47}, p=28, dl={v1=22, v2=55, prep=28}, r={"garrote", "garrote"} },
    [57] = { v={20, 48}, p=40, dl={v1=34, v2=56, prep=40}, r={"garrote", "garrote"} },
    [58] = { v={20, 48}, p=40, dl={v1=34, v2=57, prep=40}, r={"garrote", "garrote"} },
    [59] = { v={20, 47}, p=28, dl={v1=22, v2=58, prep=28}, r={"garrote", "garrote"} },
    [60] = { v={20, 48}, p=40, dl={v1=34, v2=59, prep=40}, r={"garrote", "garrote"} },
    [61] = { v={20, 48}, p=40, dl={v1=34, v2=60, prep=40}, r={"garrote", "garrote"} },
    [62] = { v={20, 47}, p=28, dl={v1=22, v2=61, prep=28}, r={"garrote", "garrote"} },
    [63] = { v={20, 48}, p=40, dl={v1=34, v2=62, prep=40}, r={"garrote", "garrote"} },
    [64] = { v={20, 48}, p=40, dl={v1=34, v2=63, prep=40}, r={"garrote", "garrote"} },
    [65] = { v={20, 47}, p=28, dl={v1=22, v2=64, prep=28}, r={"garrote", "garrote"} },
    [66] = { v={48, 60}, p=54, dl={v1=48, v2=65, prep=54}, r={"garrote", "garrote"} },
    [67] = { v={48, 60}, p=54, dl={v1=48, v2=66, prep=54}, r={"garrote", "garrote"} },
    [68] = { v={48, 60}, p=54, dl={v1=48, v2=67, prep=54}, r={"garrote", "garrote"} },
    [69] = { v={48, 60}, p=54, dl={v1=48, v2=68, prep=54}, r={"garrote", "garrote"} },
    [70] = { v={48, 60}, p=54, dl={v1=48, v2=69, prep=54}, r={"garrote", "garrote"} },
    [71] = { v={48, 60}, p=54, dl={v1=48, v2=70, prep=54}, r={"garrote", "garrote"} },
    [72] = { v={48, 60}, p=54, dl={v1=48, v2=71, prep=54}, r={"garrote", "garrote"} },
    [73] = { v={48, 60}, p=54, dl={v1=48, v2=72, prep=54}, r={"garrote", "garrote"} },
    [74] = { v={48, 60}, p=54, dl={v1=48, v2=73, prep=54}, r={"garrote", "garrote"} },
    [75] = { v={48, 60}, p=54, dl={v1=48, v2=74, prep=54}, r={"garrote", "garrote"} },
    [76] = { v={48, 60}, p=54, dl={v1=48, v2=75, prep=54}, r={"garrote", "garrote"} },
    [77] = { v={48, 60}, p=54, dl={v1=48, v2=76, prep=54}, r={"garrote", "garrote"} },
    [78] = { v={48, 60}, p=54, dl={v1=48, v2=77, prep=54}, r={"garrote", "garrote"} },
    [79] = { v={48, 60}, p=54, dl={v1=48, v2=78, prep=54}, r={"garrote", "garrote"} },
    [80] = { v={48, 60}, p=54, dl={v1=48, v2=79, prep=54}, r={"garrote", "garrote"} },
    [81] = { v={48, 60}, p=54, dl={v1=48, v2=80, prep=54}, r={"garrote", "garrote"} },
    [82] = { v={48, 60}, p=54, dl={v1=48, v2=81, prep=54}, r={"garrote", "garrote"} },
    [83] = { v={48, 60}, p=54, dl={v1=48, v2=82, prep=54}, r={"garrote", "garrote"} },
    [84] = { v={48, 60}, p=54, dl={v1=48, v2=83, prep=54}, r={"garrote", "garrote"} },
    [85] = { v={48, 60}, p=54, dl={v1=48, v2=84, prep=54}, r={"garrote", "garrote"} },
    [86] = { v={48, 60}, p=54, dl={v1=48, v2=85, prep=54}, r={"garrote", "garrote"} },
    [87] = { v={48, 60}, p=54, dl={v1=48, v2=86, prep=54}, r={"garrote", "garrote"} },
    [88] = { v={48, 60}, p=54, dl={v1=48, v2=87, prep=54}, r={"garrote", "garrote"} },
    [89] = { v={48, 60}, p=54, dl={v1=48, v2=88, prep=54}, r={"garrote", "garrote"} },
    [90] = { v={48, 60}, p=54, dl={v1=48, v2=89, prep=54}, r={"garrote", "garrote"} },
    [91] = { v={48, 60}, p=54, dl={v1=48, v2=90, prep=54}, r={"garrote", "garrote"} },
    [92] = { v={48, 60}, p=54, dl={v1=48, v2=91, prep=54}, r={"garrote", "garrote"} },
    [93] = { v={48, 60}, p=54, dl={v1=48, v2=92, prep=54}, r={"garrote", "garrote"} },
    [94] = { v={48, 60}, p=54, dl={v1=48, v2=93, prep=54}, r={"garrote", "garrote"} },
    [95] = { v={48, 60}, p=54, dl={v1=48, v2=94, prep=54}, r={"garrote", "garrote"} },
    [96] = { v={48, 60}, p=54, dl={v1=48, v2=95, prep=54}, r={"garrote", "garrote"} },
    [97] = { v={48, 60}, p=54, dl={v1=48, v2=96, prep=54}, r={"garrote", "garrote"} },
    [98] = { v={48, 60}, p=54, dl={v1=48, v2=97, prep=54}, r={"garrote", "garrote"} },
    [99] = { v={48, 60}, p=54, dl={v1=48, v2=98, prep=54}, r={"garrote", "garrote"} },
    [100] = { v={48, 60}, p=54, dl={v1=48, v2=99, prep=54}, r={"garrote", "garrote"} },
    [101] = { v={48, 60}, p=54, dl={v1=48, v2=100, prep=54}, r={"garrote", "garrote"} },
    [102] = { v={48, 60}, p=54, dl={v1=48, v2=101, prep=54}, r={"garrote", "garrote"} },
    [103] = { v={48, 60}, p=54, dl={v1=48, v2=102, prep=54}, r={"garrote", "garrote"} },
    [104] = { v={48, 60}, p=54, dl={v1=48, v2=103, prep=54}, r={"garrote", "garrote"} },
    [105] = { v={48, 60}, p=54, dl={v1=48, v2=104, prep=54}, r={"garrote", "garrote"} },
    [106] = { v={48, 60}, p=54, dl={v1=48, v2=105, prep=54}, r={"garrote", "garrote"} },
    [107] = { v={48, 60}, p=54, dl={v1=48, v2=106, prep=54}, r={"garrote", "garrote"} },
    [108] = { v={48, 60}, p=54, dl={v1=48, v2=107, prep=54}, r={"garrote", "garrote"} },
    [109] = { v={60, 100}, p=81, dl={v1=75, v2=108, prep=81}, r={"garrote", "garrote"} },
    [110] = { v={60, 100}, p=81, dl={v1=75, v2=109, prep=81}, r={"garrote", "garrote"} },
    [111] = { v={60, 100}, p=81, dl={v1=75, v2=110, prep=81}, r={"garrote", "garrote"} },
    [112] = { v={60, 100}, p=81, dl={v1=75, v2=111, prep=81}, r={"garrote", "garrote"} },
    [113] = { v={60, 100}, p=81, dl={v1=75, v2=112, prep=81}, r={"garrote", "garrote"} },
    [114] = { v={60, 100}, p=81, dl={v1=75, v2=113, prep=81}, r={"garrote", "garrote"} },
    [115] = { v={60, 100}, p=81, dl={v1=75, v2=114, prep=81}, r={"garrote", "garrote"} },
    [116] = { v={60, 100}, p=81, dl={v1=75, v2=115, prep=81}, r={"garrote", "garrote"} },
    [117] = { v={60, 100}, p=81, dl={v1=75, v2=116, prep=81}, r={"garrote", "garrote"} },
    [118] = { v={60, 100}, p=81, dl={v1=75, v2=117, prep=81}, r={"garrote", "garrote"} },
    [119] = { v={60, 100}, p=81, dl={v1=75, v2=118, prep=81}, r={"garrote", "garrote"} },
    [120] = { v={60, 100}, p=81, dl={v1=75, v2=119, prep=81}, r={"garrote", "garrote"} },
    [121] = { v={60, 100}, p=66, dl={v1=60, v2=120, prep=66}, r={"garrote", "garrote"} },
    [122] = { v={60, 100}, p=66, dl={v1=60, v2=121, prep=66}, r={"garrote", "garrote"} },
    [123] = { v={60, 100}, p=66, dl={v1=60, v2=122, prep=66}, r={"garrote", "garrote"} },
    [124] = { v={60, 100}, p=66, dl={v1=60, v2=123, prep=66}, r={"garrote", "garrote"} },
    [125] = { v={60, 100}, p=66, dl={v1=60, v2=124, prep=66}, r={"garrote", "garrote"} },
    [126] = { v={60, 100}, p=66, dl={v1=60, v2=125, prep=66}, r={"garrote", "garrote"} },
    [127] = { v={60, 100}, p=66, dl={v1=60, v2=126, prep=66}, r={"garrote", "garrote"} },
    [128] = { v={60, 100}, p=77, dl={v1=71, v2=127, prep=77}, r={"garrote", "garrote"} },
    [129] = { v={60, 100}, p=77, dl={v1=71, v2=128, prep=77}, r={"garrote", "garrote"} },
    [130] = { v={60, 100}, p=80, dl={v1=74, v2=129, prep=80}, r={"garrote", "garrote"} },
    [131] = { v={60, 100}, p=81, dl={v1=75, v2=130, prep=81}, r={"garrote", "garrote"} },
    [132] = { v={60, 100}, p=81, dl={v1=75, v2=131, prep=81}, r={"garrote", "garrote"} },
    [133] = { v={60, 100}, p=80, dl={v1=74, v2=132, prep=80}, r={"garrote", "garrote"} },
    [134] = { v={60, 100}, p=80, dl={v1=74, v2=133, prep=80}, r={"garrote", "garrote"} },
    [135] = { v={60, 100}, p=80, dl={v1=74, v2=134, prep=80}, r={"garrote", "garrote"} },
    [136] = { v={60, 100}, p=80, dl={v1=74, v2=135, prep=80}, r={"garrote", "garrote"} },
    [137] = { v={60, 100}, p=77, dl={v1=71, v2=136, prep=77}, r={"garrote", "garrote"} },
    [138] = { v={60, 100}, p=77, dl={v1=71, v2=137, prep=77}, r={"garrote", "garrote"} },
    [139] = { v={60, 100}, p=66, dl={v1=60, v2=138, prep=66}, r={"garrote", "garrote"} },
    [140] = { v={60, 100}, p=66, dl={v1=60, v2=139, prep=66}, r={"garrote", "garrote"} },
    [141] = { v={7, 20, 140}, p=13, dl={v1=7, v2=140, v3=140, prep=13}, r={"ambush", "garrote", "ambush"} },
    [142] = { v={7, 20, 140}, p=13, dl={v1=7, v2=141, v3=141, prep=13}, r={"ambush", "garrote", "ambush"} },
    [143] = { v={7, 20, 140}, p=13, dl={v1=7, v2=142, v3=142, prep=13}, r={"ambush", "garrote", "garrote"} },
    [144] = { v={7, 20, 140}, p=13, dl={v1=7, v2=143, v3=143, prep=13}, r={"ambush", "garrote", "garrote"} },
    [145] = { v={7, 20, 140}, p=13, dl={v1=7, v2=144, v3=144, prep=13}, r={"ambush", "garrote", "garrote"} },
    [146] = { v={7, 20, 140}, p=13, dl={v1=7, v2=145, v3=145, prep=13}, r={"ambush", "garrote", "garrote"} },
    [147] = { v={7, 20, 141}, p=13, dl={v1=7, v2=146, v3=146, prep=13}, r={"ambush", "garrote", "garrote"} },
    [148] = { v={7, 20, 142}, p=13, dl={v1=7, v2=147, v3=147, prep=13}, r={"ambush", "garrote", "garrote"} },
    [149] = { v={7, 20, 140}, p=13, dl={v1=7, v2=148, v3=148, prep=13}, r={"ambush", "garrote", "garrote"} },
    [150] = { v={7, 20, 141}, p=13, dl={v1=7, v2=149, v3=149, prep=13}, r={"ambush", "garrote", "garrote"} },
    [151] = { v={7, 20, 142}, p=13, dl={v1=7, v2=150, v3=150, prep=13}, r={"ambush", "garrote", "garrote"} },
    [152] = { v={7, 20, 140}, p=13, dl={v1=7, v2=151, v3=151, prep=13}, r={"ambush", "garrote", "garrote"} },
    [153] = { v={7, 20, 141}, p=13, dl={v1=7, v2=152, v3=152, prep=13}, r={"ambush", "garrote", "garrote"} },
    [154] = { v={7, 20, 142}, p=13, dl={v1=7, v2=153, v3=153, prep=13}, r={"ambush", "garrote", "garrote"} },
    [155] = { v={7, 20, 140}, p=13, dl={v1=7, v2=154, v3=154, prep=13}, r={"ambush", "garrote", "garrote"} },
    [156] = { v={7, 20, 141}, p=13, dl={v1=7, v2=155, v3=155, prep=13}, r={"ambush", "garrote", "garrote"} },
    [157] = { v={7, 20, 142}, p=13, dl={v1=7, v2=156, v3=156, prep=13}, r={"ambush", "garrote", "garrote"} },
    [158] = { v={7, 20, 140}, p=13, dl={v1=7, v2=157, v3=157, prep=13}, r={"ambush", "garrote", "garrote"} },
    [159] = { v={7, 20, 141}, p=13, dl={v1=7, v2=158, v3=158, prep=13}, r={"ambush", "garrote", "garrote"} },
    [160] = { v={7, 20, 142}, p=13, dl={v1=7, v2=159, v3=159, prep=13}, r={"ambush", "garrote", "garrote"} },
    [161] = { v={7, 20, 143}, p=13, dl={v1=7, v2=160, v3=160, prep=13}, r={"ambush", "garrote", "garrote"} },
    [162] = { v={20, 27, 147}, p=26, dl={v1=20, v2=161, v3=161, prep=26}, r={"garrote", "garrote", "garrote"} },
    [163] = { v={20, 27, 147}, p=26, dl={v1=20, v2=162, v3=162, prep=26}, r={"garrote", "garrote", "garrote"} },
    [164] = { v={20, 27, 147}, p=26, dl={v1=20, v2=163, v3=163, prep=26}, r={"garrote", "garrote", "garrote"} },
    [165] = { v={20, 27, 147}, p=26, dl={v1=20, v2=164, v3=164, prep=26}, r={"garrote", "garrote", "garrote"} },
    [166] = { v={20, 27, 147}, p=26, dl={v1=20, v2=165, v3=165, prep=26}, r={"garrote", "garrote", "garrote"} },
    [167] = { v={20, 27, 147}, p=26, dl={v1=20, v2=166, v3=166, prep=26}, r={"garrote", "garrote", "garrote"} },
    [168] = { v={20, 27, 147}, p=26, dl={v1=20, v2=167, v3=167, prep=26}, r={"garrote", "garrote", "garrote"} },
    [169] = { v={20, 27, 147}, p=26, dl={v1=20, v2=168, v3=168, prep=26}, r={"garrote", "garrote", "garrote"} },
    [170] = { v={20, 27, 147}, p=26, dl={v1=20, v2=169, v3=169, prep=26}, r={"garrote", "garrote", "garrote"} },
    [171] = { v={20, 27, 147}, p=26, dl={v1=20, v2=170, v3=170, prep=26}, r={"garrote", "garrote", "garrote"} },
    [172] = { v={20, 27, 147}, p=26, dl={v1=20, v2=171, v3=171, prep=26}, r={"garrote", "garrote", "garrote"} },
    [173] = { v={20, 27, 147}, p=26, dl={v1=20, v2=172, v3=172, prep=26}, r={"garrote", "garrote", "garrote"} },
    [174] = { v={20, 27, 147}, p=26, dl={v1=20, v2=173, v3=173, prep=26}, r={"garrote", "garrote", "garrote"} },
    [175] = { v={20, 27, 147}, p=26, dl={v1=20, v2=174, v3=174, prep=26}, r={"garrote", "garrote", "garrote"} },
    [176] = { v={20, 27, 147}, p=26, dl={v1=20, v2=175, v3=175, prep=26}, r={"garrote", "garrote", "garrote"} },
    [177] = { v={20, 27, 147}, p=26, dl={v1=20, v2=176, v3=176, prep=26}, r={"garrote", "garrote", "garrote"} },
    [178] = { v={20, 27, 147}, p=26, dl={v1=20, v2=177, v3=177, prep=26}, r={"garrote", "garrote", "garrote"} },
    [179] = { v={20, 27, 147}, p=26, dl={v1=20, v2=178, v3=178, prep=26}, r={"garrote", "garrote", "garrote"} },
    [180] = { v={20, 27, 147}, p=26, dl={v1=20, v2=179, v3=179, prep=26}, r={"garrote", "garrote", "garrote"} },
    [181] = { v={20, 27, 147}, p=26, dl={v1=20, v2=180, v3=180, prep=26}, r={"garrote", "garrote", "garrote"} },
    [182] = { v={20, 27, 147}, p=26, dl={v1=20, v2=181, v3=181, prep=26}, r={"garrote", "garrote", "garrote"} },
    [183] = { v={20, 27, 147}, p=26, dl={v1=20, v2=182, v3=182, prep=26}, r={"garrote", "garrote", "garrote"} },
    [184] = { v={20, 27, 147}, p=26, dl={v1=20, v2=183, v3=183, prep=26}, r={"garrote", "garrote", "garrote"} },
    [185] = { v={20, 27, 147}, p=26, dl={v1=20, v2=184, v3=184, prep=26}, r={"garrote", "garrote", "garrote"} },
    [186] = { v={48, 60, 180}, p=54, dl={v1=48, v2=185, v3=185, prep=54}, r={"garrote", "garrote", "garrote"} },
    [187] = { v={48, 60, 180}, p=54, dl={v1=48, v2=186, v3=186, prep=54}, r={"garrote", "garrote", "garrote"} },
    [188] = { v={48, 60, 182}, p=54, dl={v1=48, v2=187, v3=187, prep=54}, r={"garrote", "garrote", "garrote"} },
    [189] = { v={48, 60, 180}, p=54, dl={v1=48, v2=188, v3=188, prep=54}, r={"garrote", "garrote", "garrote"} },
    [190] = { v={48, 60, 180}, p=54, dl={v1=48, v2=189, v3=189, prep=54}, r={"garrote", "garrote", "garrote"} },
    [191] = { v={48, 60, 182}, p=54, dl={v1=48, v2=190, v3=190, prep=54}, r={"garrote", "garrote", "garrote"} },
    [192] = { v={48, 60, 180}, p=54, dl={v1=48, v2=191, v3=191, prep=54}, r={"garrote", "garrote", "garrote"} },
    [193] = { v={48, 60, 180}, p=54, dl={v1=48, v2=192, v3=192, prep=54}, r={"garrote", "garrote", "garrote"} },
    [194] = { v={48, 60, 182}, p=54, dl={v1=48, v2=193, v3=193, prep=54}, r={"garrote", "garrote", "garrote"} },
    [195] = { v={48, 60, 180}, p=54, dl={v1=48, v2=194, v3=194, prep=54}, r={"garrote", "garrote", "garrote"} },
    [196] = { v={48, 60, 180}, p=54, dl={v1=48, v2=195, v3=195, prep=54}, r={"garrote", "garrote", "garrote"} },
    [197] = { v={48, 60, 182}, p=54, dl={v1=48, v2=196, v3=196, prep=54}, r={"garrote", "garrote", "garrote"} },
    [198] = { v={48, 60, 180}, p=54, dl={v1=48, v2=197, v3=197, prep=54}, r={"garrote", "garrote", "garrote"} },
    [199] = { v={48, 60, 180}, p=54, dl={v1=48, v2=198, v3=198, prep=54}, r={"garrote", "garrote", "garrote"} },
    [200] = { v={48, 60, 182}, p=54, dl={v1=48, v2=199, v3=199, prep=54}, r={"garrote", "garrote", "garrote"} },
    [201] = { v={48, 60, 183}, p=54, dl={v1=48, v2=200, v3=200, prep=54}, r={"garrote", "garrote", "garrote"} },
    [202] = { v={48, 60, 183}, p=54, dl={v1=48, v2=201, v3=201, prep=54}, r={"garrote", "garrote", "garrote"} },
    [203] = { v={48, 60, 183}, p=54, dl={v1=48, v2=202, v3=202, prep=54}, r={"garrote", "garrote", "garrote"} },
    [204] = { v={48, 60, 183}, p=54, dl={v1=48, v2=203, v3=203, prep=54}, r={"garrote", "garrote", "garrote"} },
    [205] = { v={48, 60, 183}, p=54, dl={v1=48, v2=204, v3=204, prep=54}, r={"garrote", "garrote", "garrote"} },
    [206] = { v={48, 60, 183}, p=54, dl={v1=48, v2=205, v3=205, prep=54}, r={"garrote", "garrote", "garrote"} },
    [207] = { v={48, 60, 183}, p=54, dl={v1=48, v2=206, v3=206, prep=54}, r={"garrote", "garrote", "garrote"} },
    [208] = { v={48, 60, 183}, p=54, dl={v1=48, v2=207, v3=207, prep=54}, r={"garrote", "garrote", "garrote"} },
    [209] = { v={48, 60, 183}, p=54, dl={v1=48, v2=208, v3=208, prep=54}, r={"garrote", "garrote", "garrote"} },
    [210] = { v={48, 60, 183}, p=54, dl={v1=48, v2=209, v3=209, prep=54}, r={"garrote", "garrote", "garrote"} },
    [211] = { v={48, 60, 183}, p=54, dl={v1=48, v2=210, v3=210, prep=54}, r={"garrote", "garrote", "garrote"} },
    [212] = { v={48, 60, 183}, p=54, dl={v1=48, v2=211, v3=211, prep=54}, r={"garrote", "garrote", "garrote"} },
    [213] = { v={48, 60, 183}, p=54, dl={v1=48, v2=212, v3=212, prep=54}, r={"garrote", "garrote", "garrote"} },
    [214] = { v={48, 60, 183}, p=54, dl={v1=48, v2=213, v3=213, prep=54}, r={"garrote", "garrote", "garrote"} },
    [215] = { v={48, 60, 183}, p=54, dl={v1=48, v2=214, v3=214, prep=54}, r={"garrote", "garrote", "garrote"} },
    [216] = { v={48, 60, 183}, p=54, dl={v1=48, v2=215, v3=215, prep=54}, r={"garrote", "garrote", "garrote"} },
    [217] = { v={48, 60, 183}, p=54, dl={v1=48, v2=216, v3=216, prep=54}, r={"garrote", "garrote", "garrote"} },
    [218] = { v={48, 60, 183}, p=54, dl={v1=48, v2=217, v3=217, prep=54}, r={"garrote", "garrote", "garrote"} },
    [219] = { v={48, 60, 183}, p=54, dl={v1=48, v2=218, v3=218, prep=54}, r={"garrote", "garrote", "garrote"} },
    [220] = { v={48, 60, 183}, p=54, dl={v1=48, v2=219, v3=219, prep=54}, r={"garrote", "garrote", "garrote"} },
    [221] = { v={48, 60, 183}, p=54, dl={v1=48, v2=220, v3=220, prep=54}, r={"garrote", "garrote", "garrote"} },
    [222] = { v={48, 60, 183}, p=54, dl={v1=48, v2=221, v3=221, prep=54}, r={"garrote", "garrote", "garrote"} },
    [223] = { v={48, 60, 183}, p=54, dl={v1=48, v2=222, v3=222, prep=54}, r={"garrote", "garrote", "garrote"} },
    [224] = { v={48, 60, 183}, p=54, dl={v1=48, v2=223, v3=223, prep=54}, r={"garrote", "garrote", "garrote"} },
    [225] = { v={48, 60, 183}, p=54, dl={v1=48, v2=224, v3=224, prep=54}, r={"garrote", "garrote", "garrote"} },
    [226] = { v={48, 60, 183}, p=54, dl={v1=48, v2=225, v3=225, prep=54}, r={"garrote", "garrote", "garrote"} },
    [227] = { v={48, 60, 183}, p=54, dl={v1=48, v2=226, v3=226, prep=54}, r={"garrote", "garrote", "garrote"} },
    [228] = { v={48, 60, 183}, p=54, dl={v1=48, v2=227, v3=227, prep=54}, r={"garrote", "garrote", "garrote"} },
    [229] = { v={48, 60, 183}, p=54, dl={v1=48, v2=228, v3=228, prep=54}, r={"garrote", "garrote", "garrote"} },
    [230] = { v={48, 60, 183}, p=54, dl={v1=48, v2=229, v3=229, prep=54}, r={"garrote", "garrote", "garrote"} },
    [231] = { v={48, 60, 183}, p=54, dl={v1=48, v2=230, v3=230, prep=54}, r={"garrote", "garrote", "garrote"} },
    [232] = { v={48, 60, 183}, p=54, dl={v1=48, v2=231, v3=231, prep=54}, r={"garrote", "garrote", "garrote"} },
    [233] = { v={48, 60, 183}, p=54, dl={v1=48, v2=232, v3=232, prep=54}, r={"garrote", "garrote", "garrote"} },
    [234] = { v={48, 60, 183}, p=54, dl={v1=48, v2=233, v3=233, prep=54}, r={"garrote", "garrote", "garrote"} },
    [235] = { v={48, 60, 183}, p=54, dl={v1=48, v2=234, v3=234, prep=54}, r={"garrote", "garrote", "garrote"} },
    [236] = { v={48, 60, 183}, p=54, dl={v1=48, v2=235, v3=235, prep=54}, r={"garrote", "garrote", "garrote"} },
    [237] = { v={48, 60, 183}, p=54, dl={v1=48, v2=236, v3=236, prep=54}, r={"garrote", "garrote", "garrote"} },
    [238] = { v={48, 60, 183}, p=54, dl={v1=48, v2=237, v3=237, prep=54}, r={"garrote", "garrote", "garrote"} },
    [239] = { v={48, 60, 183}, p=54, dl={v1=48, v2=238, v3=238, prep=54}, r={"garrote", "garrote", "garrote"} },
    [240] = { v={48, 60, 183}, p=54, dl={v1=48, v2=239, v3=239, prep=54}, r={"garrote", "garrote", "garrote"} },
    [241] = { v={48, 60, 183}, p=54, dl={v1=48, v2=240, v3=240, prep=54}, r={"garrote", "garrote", "garrote"} },
    [242] = { v={48, 60, 183}, p=54, dl={v1=48, v2=241, v3=241, prep=54}, r={"garrote", "garrote", "garrote"} },
    [243] = { v={48, 60, 183}, p=54, dl={v1=48, v2=242, v3=242, prep=54}, r={"garrote", "garrote", "garrote"} },
    [244] = { v={48, 60, 183}, p=54, dl={v1=48, v2=243, v3=243, prep=54}, r={"garrote", "garrote", "garrote"} },
    [245] = { v={60, 101, 227}, p=100, dl={v1=94, v2=244, v3=244, prep=100}, r={"garrote", "garrote", "garrote"} },
    [246] = { v={60, 101, 228}, p=100, dl={v1=94, v2=245, v3=245, prep=100}, r={"garrote", "garrote", "garrote"} },
    [247] = { v={60, 101, 228}, p=100, dl={v1=94, v2=246, v3=246, prep=100}, r={"garrote", "garrote", "garrote"} },
    [248] = { v={60, 101, 228}, p=100, dl={v1=94, v2=247, v3=247, prep=100}, r={"garrote", "garrote", "garrote"} },
    [249] = { v={60, 101, 228}, p=100, dl={v1=94, v2=248, v3=248, prep=100}, r={"garrote", "garrote", "garrote"} },
    [250] = { v={60, 101, 228}, p=100, dl={v1=94, v2=249, v3=249, prep=100}, r={"garrote", "garrote", "garrote"} },
    [251] = { v={60, 101, 228}, p=100, dl={v1=94, v2=250, v3=250, prep=100}, r={"garrote", "garrote", "garrote"} },
    [252] = { v={60, 101, 228}, p=100, dl={v1=94, v2=251, v3=251, prep=100}, r={"garrote", "garrote", "garrote"} },
    [253] = { v={60, 101, 228}, p=100, dl={v1=94, v2=252, v3=252, prep=100}, r={"garrote", "garrote", "garrote"} },
    [254] = { v={60, 101, 228}, p=100, dl={v1=94, v2=253, v3=253, prep=100}, r={"garrote", "garrote", "garrote"} },
    [255] = { v={60, 101, 228}, p=100, dl={v1=94, v2=254, v3=254, prep=100}, r={"garrote", "garrote", "garrote"} },
    [256] = { v={60, 101, 228}, p=100, dl={v1=94, v2=255, v3=255, prep=100}, r={"garrote", "garrote", "garrote"} },
    [257] = { v={60, 101, 228}, p=100, dl={v1=94, v2=256, v3=256, prep=100}, r={"garrote", "garrote", "garrote"} },
    [258] = { v={60, 101, 228}, p=100, dl={v1=94, v2=257, v3=257, prep=100}, r={"garrote", "garrote", "garrote"} },
    [259] = { v={60, 101, 228}, p=100, dl={v1=94, v2=258, v3=258, prep=100}, r={"garrote", "garrote", "garrote"} },
    [260] = { v={60, 101, 228}, p=100, dl={v1=94, v2=259, v3=259, prep=100}, r={"garrote", "garrote", "garrote"} },
    [261] = { v={7, 20, 140, 260}, p=13, dl={v1=7, v2=260, v3=260, v4=260, prep=13}, r={"ambush", "garrote", "garrote", "ambush"} },
    [262] = { v={7, 20, 140, 260}, p=13, dl={v1=7, v2=261, v3=261, v4=261, prep=13}, r={"ambush", "garrote", "garrote", "ambush"} },
    [263] = { v={7, 20, 140, 260}, p=13, dl={v1=7, v2=262, v3=262, v4=262, prep=13}, r={"ambush", "garrote", "garrote", "garrote"} },
    [264] = { v={7, 20, 140, 260}, p=13, dl={v1=7, v2=263, v3=263, v4=263, prep=13}, r={"ambush", "garrote", "garrote", "garrote"} },
    [265] = { v={7, 20, 140, 260}, p=13, dl={v1=7, v2=264, v3=264, v4=264, prep=13}, r={"ambush", "garrote", "garrote", "garrote"} },
    [266] = { v={7, 20, 140, 260}, p=13, dl={v1=7, v2=265, v3=265, v4=265, prep=13}, r={"ambush", "garrote", "garrote", "garrote"} },
    [267] = { v={7, 20, 141, 261}, p=13, dl={v1=7, v2=266, v3=266, v4=266, prep=13}, r={"ambush", "garrote", "garrote", "garrote"} },
    [268] = { v={7, 20, 142, 262}, p=13, dl={v1=7, v2=267, v3=267, v4=267, prep=13}, r={"ambush", "garrote", "garrote", "garrote"} },
    [269] = { v={7, 20, 140, 260}, p=13, dl={v1=7, v2=268, v3=268, v4=268, prep=13}, r={"ambush", "garrote", "garrote", "garrote"} },
    [270] = { v={7, 20, 141, 261}, p=13, dl={v1=7, v2=269, v3=269, v4=269, prep=13}, r={"ambush", "garrote", "garrote", "garrote"} },
    [271] = { v={7, 20, 142, 262}, p=13, dl={v1=7, v2=270, v3=270, v4=270, prep=13}, r={"ambush", "garrote", "garrote", "garrote"} },
    [272] = { v={7, 20, 140, 260}, p=13, dl={v1=7, v2=271, v3=271, v4=271, prep=13}, r={"ambush", "garrote", "garrote", "garrote"} },
    [273] = { v={7, 20, 141, 261}, p=13, dl={v1=7, v2=272, v3=272, v4=272, prep=13}, r={"ambush", "garrote", "garrote", "garrote"} },
    [274] = { v={7, 20, 142, 262}, p=13, dl={v1=7, v2=273, v3=273, v4=273, prep=13}, r={"ambush", "garrote", "garrote", "garrote"} },
    [275] = { v={7, 20, 140, 260}, p=13, dl={v1=7, v2=274, v3=274, v4=274, prep=13}, r={"ambush", "garrote", "garrote", "garrote"} },
    [276] = { v={7, 20, 141, 261}, p=13, dl={v1=7, v2=275, v3=275, v4=275, prep=13}, r={"ambush", "garrote", "garrote", "garrote"} },
    [277] = { v={7, 20, 142, 262}, p=13, dl={v1=7, v2=276, v3=276, v4=276, prep=13}, r={"ambush", "garrote", "garrote", "garrote"} },
    [278] = { v={7, 20, 140, 260}, p=13, dl={v1=7, v2=277, v3=277, v4=277, prep=13}, r={"ambush", "garrote", "garrote", "garrote"} },
    [279] = { v={7, 20, 141, 261}, p=13, dl={v1=7, v2=278, v3=278, v4=278, prep=13}, r={"ambush", "garrote", "garrote", "garrote"} },
    [280] = { v={7, 20, 142, 262}, p=13, dl={v1=7, v2=279, v3=279, v4=279, prep=13}, r={"ambush", "garrote", "garrote", "garrote"} },
    [281] = { v={7, 20, 143, 263}, p=13, dl={v1=7, v2=280, v3=280, v4=280, prep=13}, r={"ambush", "garrote", "garrote", "garrote"} },
    [282] = { v={20, 27, 147, 267}, p=26, dl={v1=20, v2=281, v3=281, v4=281, prep=26}, r={"garrote", "garrote", "garrote", "garrote"} },
    [283] = { v={20, 27, 147, 267}, p=26, dl={v1=20, v2=282, v3=282, v4=282, prep=26}, r={"garrote", "garrote", "garrote", "garrote"} },
    [284] = { v={20, 27, 147, 267}, p=26, dl={v1=20, v2=283, v3=283, v4=283, prep=26}, r={"garrote", "garrote", "garrote", "garrote"} },
    [285] = { v={20, 27, 147, 267}, p=26, dl={v1=20, v2=284, v3=284, v4=284, prep=26}, r={"garrote", "garrote", "garrote", "garrote"} },
    [286] = { v={20, 27, 147, 280}, p=26, dl={v1=20, v2=285, v3=285, v4=285, prep=26}, r={"garrote", "garrote", "garrote", "garrote"} },
    [287] = { v={20, 27, 147, 280}, p=26, dl={v1=20, v2=286, v3=286, v4=286, prep=26}, r={"garrote", "garrote", "garrote", "garrote"} },
    [288] = { v={20, 27, 147, 280}, p=26, dl={v1=20, v2=287, v3=287, v4=287, prep=26}, r={"garrote", "garrote", "garrote", "garrote"} },
    [289] = { v={20, 27, 147, 280}, p=26, dl={v1=20, v2=288, v3=288, v4=288, prep=26}, r={"garrote", "garrote", "garrote", "garrote"} },
    [290] = { v={20, 27, 147, 280}, p=26, dl={v1=20, v2=289, v3=289, v4=289, prep=26}, r={"garrote", "garrote", "garrote", "garrote"} },
    [291] = { v={20, 27, 147, 280}, p=26, dl={v1=20, v2=290, v3=290, v4=290, prep=26}, r={"garrote", "garrote", "garrote", "garrote"} },
    [292] = { v={20, 27, 147, 280}, p=26, dl={v1=20, v2=291, v3=291, v4=291, prep=26}, r={"garrote", "garrote", "garrote", "garrote"} },
    [293] = { v={20, 27, 147, 280}, p=26, dl={v1=20, v2=292, v3=292, v4=292, prep=26}, r={"garrote", "garrote", "garrote", "garrote"} },
    [294] = { v={20, 27, 147, 280}, p=26, dl={v1=20, v2=293, v3=293, v4=293, prep=26}, r={"garrote", "garrote", "garrote", "garrote"} },
    [295] = { v={20, 27, 147, 280}, p=26, dl={v1=20, v2=294, v3=294, v4=294, prep=26}, r={"garrote", "garrote", "garrote", "garrote"} },
    [296] = { v={20, 27, 147, 280}, p=26, dl={v1=20, v2=295, v3=295, v4=295, prep=26}, r={"garrote", "garrote", "garrote", "garrote"} },
    [297] = { v={20, 27, 147, 280}, p=26, dl={v1=20, v2=296, v3=296, v4=296, prep=26}, r={"garrote", "garrote", "garrote", "garrote"} },
    [298] = { v={20, 27, 147, 280}, p=26, dl={v1=20, v2=297, v3=297, v4=297, prep=26}, r={"garrote", "garrote", "garrote", "garrote"} },
    [299] = { v={20, 27, 147, 280}, p=26, dl={v1=20, v2=298, v3=298, v4=298, prep=26}, r={"garrote", "garrote", "garrote", "garrote"} },
    [300] = { v={20, 27, 147, 280}, p=26, dl={v1=20, v2=299, v3=299, v4=299, prep=26}, r={"garrote", "garrote", "garrote", "garrote"} },
}

-- ==================== 运行时状态 ====================
local activePlan      = nil   -- 当前计划（PLANS 中的引用）
local activeDuration  = nil   -- 计划对应的战斗时长
local planSource      = ""    -- 计划来源："manual"=手动输入 / "predicted"=DPS预估
local vanishIndex     = 0     -- 下一个待执行的消失轮次（1-based）
local prepTriggered   = false -- 伺机是否已触发
local combatBaseTime  = 0     -- 战斗开始时的 GetTime()
local activeWins      = nil   -- 计划时间点吸附到饰品ICD窗口后的[{s,e}]列表；nil=回退旧点式执行
local lastSnap        = nil   -- 本场/上一场计划快照（LoadPlan 记录、Reset 不清；供时间轴面板战后复盘）

-- 窗口耗尽判定缓冲（与 Rotation 的 VANISH_WINDOW_GRACE 保持一致）
local PLAN_EXHAUST_GRACE = 3

-- ==================== 计划窗口吸附 ====================
-- 把查表时间点吸附到常规消失窗口表（饰品ICD 45秒循环）上，生成时间段窗口
-- 单调吸附：每个计划点只能落在比上一个更后的窗口（同窗口容纳不了两次消失）
-- 回退保护：吸附后窗口起点超出计划战斗时长（短战斗会丢消失）→返回nil（activeWins=nil）
--   → GetCurrentAction 委托窗口机制回退常规 VANISH_WINDOWS（旧点式已退役 2026-09-11）
local function SnapPlanToWindows(vList, fightDuration)
    local grid = (LiuyueChrono._vanishWin or {}).windows
    if not grid or #grid == 0 then return nil end
    local wins, lastIdx = {}, 0
    for _, t in ipairs(vList) do
        local bestIdx, bestDist
        for i = lastIdx + 1, #grid do
            local w = grid[i]
            local dist
            if t >= w.s and t <= w.e then
                dist = 0
            elseif t < w.s then
                dist = w.s - t
            else
                dist = t - w.e
            end
            if not bestDist or dist < bestDist then
                bestDist = dist
                bestIdx = i
            end
            -- 已进窗或已越过计划点：后续窗口只会更远，停止扫描
            if dist == 0 or t < w.s then break end
        end
        if not bestIdx then return nil end
        if grid[bestIdx].s > (fightDuration or 9999) then return nil end
        lastIdx = bestIdx
        wins[#wins + 1] = { s = grid[bestIdx].s, e = grid[bestIdx].e }
    end
    if #wins ~= #vList then return nil end
    return wins
end

-- 窗口列表格式化成日志串：[45-53][90-98]
local function FmtWins(wins)
    if not wins then return "无" end
    local parts = {}
    for _, w in ipairs(wins) do
        parts[#parts + 1] = string.format("[%d-%d]", w.s, w.e)
    end
    return table.concat(parts)
end

-- ==================== 核心 API ====================

-- 查表获取计划（O(1)）
function VP:GetPlan(fightDuration)
    if not fightDuration or fightDuration <= 0 then return nil end
    local dur = math.floor(fightDuration + 0.5)  -- 四舍五入到整数

    -- 精确匹配（1s 步长覆盖 20-300s）
    if PLANS[dur] then return PLANS[dur] end

    -- 范围外夹取
    if dur < 20 then return PLANS[20] end
    if dur > 300 then return PLANS[300] end

    return nil
end

-- 战斗开始时加载计划
-- source: 计划来源 "manual"=手动输入时长 / "predicted"=DPS预估（诊断显示用）
function VP:LoadPlan(fightDuration, source)
    local plan = self:GetPlan(fightDuration)
    if not plan then
        activePlan = nil
        activeDuration = nil
        planSource = ""
        return
    end

    activePlan = plan
    activeDuration = fightDuration
    planSource = source or "manual"
    combatBaseTime = GetTime()
    vanishIndex = 1
    prepTriggered = false
    activeWins = SnapPlanToWindows(plan.v, fightDuration)

    -- 快照：脱战后 FE/VP 会 Reset，时间轴面板靠此快照复盘本场计划（窗口/路线/俟机/时长）
    lastSnap = {
        boss = UnitName("target"),
        duration = fightDuration,
        source = source or "manual",
        wins = activeWins,
        route = plan.r,
        prep = plan.p,
    }

    if LiuyueChrono.DebugLog then
        LiuyueChrono:DebugLog("VP", "LoadPlan: src=%s dur=%ds vanishes=%d prep=%ds",
            planSource, fightDuration, #plan.v, plan.p)
        LiuyueChrono:DebugLog("VP", "窗口吸附: %s", FmtWins(activeWins))
    end
end

-- 战斗结束/脱战时清理
function VP:Reset()
    activePlan = nil
    activeDuration = nil
    planSource = ""
    vanishIndex = 0
    prepTriggered = false
    activeWins = nil
    -- 注意：不清 lastSnap（战后复盘依赖）
end

-- 获取本场/上一场计划快照（LoadPlan 时记录、Reset 不清；供消失时间轴面板战后复盘）
function VP:GetLastSnapshot()
    return lastSnap
end

-- 是否有活跃计划
function VP:HasActivePlan()
    return activePlan ~= nil
end

-- 获取当前计划的吸附窗口列表（供窗口机制/嫁祸hold复用；nil=吸附失败，委托方回退常规VANISH_WINDOWS）
function VP:GetPlanWindows()
    return activeWins
end

-- 获取当前计划的伺机待发触发时间（秒；无计划返回 nil，供消失时间轴面板显示）
function VP:GetPlanPrepTime()
    return activePlan and activePlan.p or nil
end

-- 获取当前计划每轮消失的连招路线（{"ambush"/"garrote",...}；无计划返回 nil）
function VP:GetPlanRoute()
    return activePlan and activePlan.r or nil
end

-- 按战斗时长查预计算表的连招路线（不加载/不改动活跃计划；
-- 供消失时间轴面板在无活跃计划时（场景时间轴/默认网格）也能显示伏击/锁喉）
function VP:GetRouteForDuration(duration)
    if not duration or duration <= 0 then return nil end
    local d = math.floor(duration + 0.5)
    if d < 20 then d = 20 end
    if d > 300 then d = 300 end
    local plan = PLANS[d]
    return plan and plan.r or nil
end

-- 获取下一个待执行的消失轮次（1-based；供消失时间轴面板标记"已放/错过"）
function VP:GetVanishIndex()
    return vanishIndex
end

-- 伺机待发本场是否已触发（供消失时间轴面板标记）
function VP:IsPrepTriggered()
    return prepTriggered
end

-- 计划窗口是否已耗尽：最后一个窗口上限+缓冲已过 → 常规窗口机制接管（战斗超时继续）
function VP:PlanExhausted(combatTime)
    if not activePlan then return false end
    if not activeWins or #activeWins == 0 then return false end
    return combatTime > activeWins[#activeWins].e + PLAN_EXHAUST_GRACE
end

-- 获取当前活跃计划的诊断信息
function VP:GetStatus()
    if not activePlan then
        return "无活跃计划"
    end
    local elapsed = GetTime() - combatBaseTime
    local parts = {}
    parts[#parts+1] = string.format("来源=%s 计划时长=%ds 已过=%.1fs",
        planSource == "predicted" and "DPS预估" or "手动输入", activeDuration, elapsed)
    parts[#parts+1] = string.format("消失[%s] 当前轮次=%d",
        table.concat(activePlan.v, ","), vanishIndex)
    parts[#parts+1] = string.format("伺机=%ds 已触发=%s",
        activePlan.p, tostring(prepTriggered))
    if activeWins then
        parts[#parts+1] = "吸附窗口" .. FmtWins(activeWins)
    end
    parts[#parts+1] = string.format("路线[%s]",
        table.concat(activePlan.r, ","))
    return table.concat(parts, " | ")
end

-- ==================== 消失序列执行 ====================
-- 【已退役 2026-09-11】旧点式 ExecuteVanishSequence + IsShadowStepAvailable：
--   吸附失败(activeWins=nil，如无预估数据/短战斗)时曾在 VP:GetCurrentAction 走此旧点式路径，
--   只有死印门控、无嫁祸/饰品同步、无窗口间隔，导致「消失→伺机待发→立刻消失」的敏锐大师(MoS)重叠
--   （NAXX 因缺 bossMaxHP 配置预估过短→吸附失败→踩此路径）。
--   现统一委托 _vanishWin.GetSpell：吸附成功用计划窗口，失败回退常规 VANISH_WINDOWS
--   （20/45/90s，含嫁祸/死印/饰品同步 + 消失连招 + 45s间隔天然防重叠）。消失连招由 GetSpell 阶段A接管。

-- ==================== 伺机待发条件检查 ====================

local function CheckPrepConditions(rt)
    -- 伺机待发的前置条件（与现有逻辑一致）
    if rt.PreparationCD > rt.CastWindow then return false end
    if not rt.flagFirstVanishUsed then return false end
    if rt.ShadowDanceDur > 0 then return false end
    if rt.StealthDur > 0 then return false end
    if rt.SnDDur <= 0 then return false end
    -- 敏锐大师在身=消失连招正在进行（含手动消失），此时伺机会重置消失CD促成贴脸第二次消失→MoS重叠
    if rt.MoSDur and (rt.MoSDur > 0 or rt.MoSDur == -1) then return false end
    -- 锁喉DOT未结束=消失连招刚打完，伺机须等连招收尾（与常规 CanCastPreparation 门控一致）
    if rt.GarroteDur and (rt.GarroteDur > 0 or rt.GarroteDur == -1) then return false end
    -- 场景 Boss 压制伺机
    if rt.sceneHoldPreparation then return false end
    return true
end

-- ==================== 主 API：GetCurrentAction ====================
-- 每帧调用，根据 combatTime 和计划返回应执行的动作
-- 返回 spellID（消失/伺机/连招宏）或 nil
function VP:GetCurrentAction(combatTime, rt)
    if not activePlan then return nil end
    if not rt then return nil end
    if not LiuyueChrono:GetSpecConfig("enableVanish") then return nil end
    -- 场景约束（延迟BF：穆鲁/加亚莱等）：首轮BF前保留消失给BF窗口
    if rt.sceneHoldVanish then return nil end
    -- 场景约束（消失时间轴：布鲁塔卢斯/祖尔金）：场景接管消失时机，VP计划让路
    if rt.sceneVanishTL then return nil end

    local plan = activePlan
    local numVanishes = #plan.v

    -- ===== 统一委托窗口机制（吸附成功=计划窗口 / 吸附失败=常规VANISH_WINDOWS）=====
    -- 嫁祸hold/饰品同步/分支判定/能量闸门/消失连招全部复用 _vanishWin.GetSpell，规则只维护一份
    -- 轮次 = 消失实际施放次数+1（CD起跳计数，函数内部自算），错过自动顺延后续窗口
    -- activeWins=nil（无预估数据/短战斗吸附失败）时 planWindows 传 nil → GetSpell 内部回退常规
    --   VANISH_WINDOWS（20/45/90s），同样具备同步+消失连招+45s间隔（天然防敏锐大师重叠）
    --   —— 取代旧点式 ExecuteVanishSequence（缺同步/缺间隔，会导致消失→伺机→立刻消失的MoS重叠）
    local vw = LiuyueChrono._vanishWin
    if vw and vw.GetSpell then
        local vanishID = (rt.ID and rt.ID.Vanish) or SPELL.Vanish
        local spell = vw.GetSpell({
            ID = rt.ID or { Vanish = vanishID },
            combatTime = combatTime,
            planWindows = activeWins,   -- nil→常规VANISH_WINDOWS
            VanishCD = rt.VanishCD,
            StealthDur = rt.StealthDur,
            ToTDur = rt.ToTDur,
            CastWindow = rt.CastWindow,
            ShadowstepCD = rt.ShadowstepCD,
            BladeFlurryCD = rt.BladeFlurryCD,
            Energy = rt.Energy,
            TargetDeadTime = rt.TargetDeadTime,
            DIDur = rt.DIDur,  -- 死印门控（消失同步死印，吃敏锐大师+20%）
            tricksEnabled = rt.tricksEnabled,
            hasValidFocus = rt.hasValidFocus,
            TricksOfTradeCD = rt.TricksOfTradeCD,
            TrinketDur = rt.TrinketDur,
            minTrinketCD = rt.minTrinketCD,
            hasTrinket = rt.hasTrinket,
            GarroteDur = rt.GarroteDur,   -- 【10-22】锁喉在场感知级联（阶段A）用
            CP = rt.CP,
            autoAOE = rt.autoAOE,
            naruEquipped = rt.naruEquipped,   -- 【10-22】纳鲁薄片叠层对齐三字段（阶段B）
            naruRem = rt.naruRem,
            naruStacks = rt.naruStacks,
            sceneHoldVanish = rt.sceneHoldVanish,
            sceneVanishTL = rt.sceneVanishTL,
            sceneTocNoShadowStep = rt.sceneTocNoShadowStep,
        })
        if spell == vanishID and LiuyueChrono.DebugLog then
            if activeWins then
                local w = activeWins[vanishIndex] or activeWins[#activeWins]
                LiuyueChrono:DebugLog("VP", "消失%d 计划窗口[%d-%d] @%.0fs",
                    vanishIndex, w.s, w.e, combatTime)
            else
                LiuyueChrono:DebugLog("VP", "消失 常规窗口(吸附失败回退) @%.0fs", combatTime)
            end
        end
        if spell then return spell end
    end

    -- 轮次推进（诊断展示 + 伺机门控用）：消失CD转好且不在潜行 → 上一轮已完成
    -- 注：消失实际轮次由 _vs.vanishCastCount（CD起跳派生）驱动窗口机制；vanishIndex 仅VP内部记账
    if vanishIndex <= numVanishes then
        local refTime = activeWins and (activeWins[vanishIndex] or {}).e
            or (plan.v[vanishIndex] or 0)
        if rt.VanishCD <= rt.CastWindow and rt.StealthDur <= 0
            and combatTime > refTime + PREP_MIN_DELAY then
            vanishIndex = vanishIndex + 1
            if LiuyueChrono.DebugLog then
                LiuyueChrono:DebugLog("VP", "消失轮次推进到 %d", vanishIndex)
            end
        end
    end

    return nil
end

-- ==================== 主 API：GetPrepAction ====================
-- 检查是否应该释放伺机待发
-- 返回 SPELL.Preparation 或 nil
function VP:GetPrepAction(combatTime, rt)
    if not activePlan then return nil end
    if not rt then return nil end
    -- 守卫用"实际已施放"（CD派生标志）而非推荐闩锁：按漏时保持false，每帧重试直到真正开出
    if rt.flagPrepUsedAfterVanish then return nil end
    if not LiuyueChrono:GetSpecConfig("enablePreparation") then return nil end

    local plan = activePlan
    local prepTime = plan.p

    -- 伺机的前置条件
    if not CheckPrepConditions(rt) then return nil end

    -- 消失1必须已释放
    if vanishIndex < 2 and not rt.flagFirstVanishUsed then return nil end

    -- 检查是否到达伺机时间
    local prepDeadline = plan.dl.prep or prepTime
    local shouldPrep = false

    if combatTime >= prepTime then
        shouldPrep = true
    elseif combatTime >= prepDeadline then
        -- 截止线强制
        shouldPrep = true
    end

    if shouldPrep then
        prepTriggered = true  -- 仅作诊断展示用；实际闩定由主循环CD派生标志完成
        if LiuyueChrono.DebugLog then
            LiuyueChrono:DebugLog("VP",
                "伺机待发 @%.0fs (计划=%ds 截止=%ds)",
                combatTime, prepTime, prepDeadline)
        end
        return SPELL.Preparation
    end

    return nil
end

-- ==================== TTD 偏差检查 ====================
-- 如果实际 TTD 偏离计划 > 20s，重新查表调整计划
function VP:CheckTTDDrift(currentTDT, combatTime)
    if not activePlan or not activeDuration then return end
    if not currentTDT or currentTDT <= 0 or currentTDT >= 999 then return end

    local delta = math.abs(currentTDT - activeDuration)
    if delta <= TTD_DELTA_THRESHOLD then return end  -- 偏差在阈值内，不处理

    if LiuyueChrono.DebugLog then
        LiuyueChrono:DebugLog("VP",
            "TTD偏差=%.0fs (计划=%ds 实际=%ds)，重新查表",
            delta, activeDuration, currentTDT)
    end

    -- 用新的 TTD 查表
    local newPlan = self:GetPlan(currentTDT)
    if not newPlan or newPlan == activePlan then return end

    -- 更新计划，保留已执行的消失记录
    activePlan = newPlan
    activeDuration = currentTDT
    activeWins = SnapPlanToWindows(newPlan.v, currentTDT)

    -- 如果新的消失次数少于已执行的，保持当前进度
    if #newPlan.v < vanishIndex then
        -- 新计划消失次数更少，保持已执行的数量
        -- 这不会造成问题，只是后续消失按新计划走
    end

    if LiuyueChrono.DebugLog then
        LiuyueChrono:DebugLog("VP",
            "计划更新: 消失[%s] 伺机=%ds",
            table.concat(newPlan.v, ","), newPlan.p)
        LiuyueChrono:DebugLog("VP", "窗口吸附: %s", FmtWins(activeWins))
    end
end

-- ==================== 调试：查询计划 ====================
function VP:QueryPlan(duration)
    local plan = self:GetPlan(duration)
    if not plan then
        return string.format("无 %ds 的计划（表为空或未覆盖）", duration)
    end

    local lines = {}
    lines[#lines+1] = string.format("=== %ds 战斗计划 ===", duration)
    lines[#lines+1] = string.format("消失次数: %d", #plan.v)
    lines[#lines+1] = string.format("消失时间: %s", table.concat(plan.v, ", "))
    lines[#lines+1] = string.format("伺机时间: %ds", plan.p)
    lines[#lines+1] = string.format("路线推荐: %s", table.concat(plan.r, ", "))

    -- 截止线
    local dlParts = {}
    for k, v in pairs(plan.dl) do
        dlParts[#dlParts+1] = string.format("%s=%ds", k, v)
    end
    table.sort(dlParts)
    lines[#lines+1] = string.format("安全截止线: %s", table.concat(dlParts, ", "))

    return table.concat(lines, "\n")
end
