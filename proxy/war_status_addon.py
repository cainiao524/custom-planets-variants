"""Narrow mitmproxy addon. Never persists HTTP bodies, credentials or account IDs."""
import json
import os
import re
import copy
import time
import uuid
import base64
import hashlib
import asyncio
import urllib.request
import urllib.error
import math
from pathlib import Path

HOST = "api.live.prod.thehelldiversgame.com"
STATUS = re.compile(r"^/api/WarSeason/[0-9]+/Status$")
WAR_INFO = re.compile(r"(?:/api)?/WarSeason/([0-9]+)/warinfo/?", re.ASCII | re.IGNORECASE)
INVENTORY = "/api/Progression/inventory"
ITEM_CATALOG = "/api/Progression/items"
PROGRESSION = "/api/Progression"
SEASON_PASS = "/api/SeasonPass"
ARMORY_ENDPOINTS = {INVENTORY.lower(): "inventory", ITEM_CATALOG.lower(): "item_catalog"}
PREVIEW_CATEGORIES = frozenset((0, 2, 3, 4, 5, 7, 8, 9, 23))
WEAPON_TEMPLATES = {0x7DE53646: 0xE673DCC8, 0x7349AF9A: 0x7C816371, 0xC9F609BA: 0xA7977F98}
DEFAULT_WEAPON_TEMPLATES = {"primary": 0xAA035309, "secondary": 0xA7977F98, "throwable": 0xBE376EA8}
MAX_BODY = 8 * 1024 * 1024
# Verified type40 tag/type71 presence pairs, war 801. Never infer by ID adjacency.
EFFECT_PAIRS = ((1202,1203),(1243,1245),(1244,1386),(1248,1249),(1303,1310),
                (1306,1309),(1307,1308),(1360,1361),(1377,1378),(1380,1379),
                (1401,1400),(1402,1403),(1413,1414))
EXTENDED_EFFECT_PAIRS = EFFECT_PAIRS + ((1430,1431),(1434,1433),(1435,1436))
# Verified native bots_cyborgs presence. Only use ORIGINAL server effects to
# infer a liberated planet's enemy; user-added cross-faction effects don't count.
NATIVE_ENEMY_EFFECTS = {1361: 3}


# Verified local catalog constants. Keep in sync with assets/atlas.json.
EXTENDED = {9001: (1595311067, 1595311067, 2),
 9002: (4057060964, 4057060964, 3),
 9003: (2428534546, 2257364273, 1),
 9004: (4092289539, 4092289539, 2),
 9005: (843717858, 1402882285, 2),
 9006: (363224733, 363224733, 1),
 9007: (1790243961, 1790243961, 3),
 9008: (3281702796, 3281702796, 2),
 9009: (762584056, 3106925116, 0),
 9010: (3082503125, 1160644752, 0),
 9011: (992079466, 2138935687, 0),
 9012: (854563507, 2616066963, 0),
 9013: (3353508219, 2369837022, 0),
 9014: (2002187052, 2437239365, 0),
 9015: (512147393, 316296057, 0),
 9016: (2028427002, 2587822579, 0),
 9017: (563851843, 841332828, 3),
 9018: (3288352984, 4001788629, 0),
 9019: (3748434442, 3413503378, 0),
 9020: (2271469939, 2427670661, 0),
 9021: (3572024208, 1214427163, 0),
 9022: (1119259337, 1382081790, 0),
 9023: (272480476, 1382612374, 0),
 9024: (929878807, 2169155633, 3),
 9025: (3001049275, 2773910920, 2),
 9026: (1238358532, 700547364, 2),
 9027: (3656370131, 1220665708, 4),
 9028: (2808191861, 2025422424, 4),
 9029: (4261593827, 2961443701, 0),
 9030: (1813634375, 4189624954, 0),
 9031: (474724029, 669794144, 0),
 9032: (3343676429, 1159284196, 0),
 9033: (485866824, 3791047893, 0),
 9034: (1125307795, 4252990341, 0),
 9035: (960389145, 914471076, 0),
 9036: (2934950455, 4095488231, 0),
 9037: (3086305673, 1299305542, 3),
 9038: (4239785897, 1228689284, 0),
 9039: (3455841218, 3659583399, 0),
 9040: (2229216190, 894488513, 0),
 9041: (774795224, 4080785205, 0),
 9042: (1582497738, 461790327, 0),
 9043: (4146034362, 2938888268, 0),
 9044: (1063322614, 2928105092, 0),
 9045: (1560416221, 2831720448, 0),
 9046: (1695682779, 1695682779, 0),
 9047: (3523620028, 2391781446, 0),
 9048: (3796132384, 3941786368, 0),
 9049: (2266266587, 2266266587, 0),
 9050: (867876502, 548295611, 0),
 9051: (717707279, 3467463065, 0),
 9052: (1337271929, 906184838, 0),
 9053: (336693041, 4030799106, 0),
 9054: (905054095, 905054095, 1),
 9055: (2663642538, 2663642538, 1),
 9056: (3989310204, 3989310204, 0),
 9057: (1053576110, 1053576110, 0),
 9058: (3868299561, 3868299561, 1),
 9059: (3722314010, 3722314010, 0),
 9060: (599201298, 599201298, 0),
 9061: (4177070437, 4177070437, 1),
 9062: (3193487269, 3193487269, 1),
 9063: (1091253198, 1091253198, 1),
 9064: (255298804, 255298804, 1),
 9065: (1295431756, 1295431756, 0),
 9066: (2587901119, 2587901119, 1),
 9067: (3316399568, 3316399568, 1),
 9068: (3275255096, 3275255096, 1),
 9069: (1567517764, 1567517764, 1),
 9070: (3753216434, 3753216434, 2),
 9071: (4007058507, 4007058507, 0),
 9072: (2715641240, 2715641240, 0),
 9073: (344455342, 344455342, 0),
 9074: (65564476, 65564476, 0),
 9075: (913592461, 913592461, 0),
 9076: (2720892179, 2720892179, 0),
 9077: (1606251952, 1606251952, 0),
 9078: (2670122272, 2670122272, 0),
 9079: (681028671, 681028671, 0),
 9080: (716273285, 716273285, 0),
 9081: (716088572, 716088572, 0),
 9082: (115737856, 115737856, 0),
 9083: (2230051894, 2230051894, 0),
 9084: (871315230, 871315230, 0),
 9085: (1503060624, 1503060624, 0),
 9086: (509712523, 509712523, 0),
 9087: (705279885, 705279885, 0),
 9088: (685210453, 685210453, 0),
 9089: (863373678, 863373678, 0),
 9090: (1232978203, 1232978203, 0),
 9091: (1005987791, 1005987791, 0),
 9092: (2985177386, 2985177386, 0),
 9093: (1449420233, 1449420233, 0),
 9094: (650447969, 650447969, 0),
 9095: (1824787072, 1824787072, 0),
 9096: (2319566343, 2319566343, 0),
 9097: (3928947721, 3928947721, 0),
 9098: (2186648412, 2186648412, 0),
 9099: (1426041086, 1426041086, 0),
 9100: (3300666223, 3300666223, 0)}
NUMERIC = {55: [25, 0, 100, -90, 500, 2, 76488365],
 87: [56, 0, 1, -5, 20, 1, 3514565128],
 95: [21, 1, 1, -120, 300, 1, 4067482618],
 113: [63, 0, 2, -4, 20, 1, 1040794349],
 114: [56, 0, -1, -5, 20, 1, 3861654825],
 1134: [25, 0, -50, -90, 500, 2, 646639239],
 1135: [36, 1, -90, -99, 500, 2, 4027573343],
 1140: [25, 0, -50, -90, 500, 2, 619186385],
 1144: [25, 0, 0, -90, 500, 2, 2784761516],
 1182: [21, 1, -90, -120, 300, 1, 23818252],
 1191: [72, 1, 0, -100, 5000, 2, 3512129478],
 1192: [72, 1, -100, -100, 5000, 2, 1831503828],
 1250: [23, 0, 30, -95, 300, 2, 3310029577],
 1251: [23, 0, -45, -120, 300, 1, 3643201624],
 1253: [24, 0, -90, -95, 500, 2, 295734132],
 1257: [56, 0, -50, -90, 500, 2, 474781084],
 1258: [69, 0, -1, -10, 50, 1, 1185184206],
 1261: [36, 1, -35, -99, 500, 2, 2050925525],
 1262: [36, 1, -35, -99, 500, 2, 238981512],
 1264: [80, 0, -1, -4, 20, 1, 1269218559],
 1265: [36, 1, 100, -99, 500, 2, 2802820557],
 1272: [69, 0, 2, -10, 50, 1, 2892067749],
 1273: [23, 0, 60, -120, 300, 1, 934177149],
 1275: [36, 1, 15, -300, 600, 1, 1885689062],
 1278: [25, 0, -25, -90, 500, 2, 1519985697],
 1283: [72, 1, 50, -100, 5000, 2, 3323678927],
 1285: [72, 1, 101, -100, 5000, 2, 2550506322],
 1288: [72, 1, 200, -100, 5000, 2, 4158923159],
 1289: [36, 1, -120, -300, 600, 1, 6833908],
 1293: [72, 1, 45, -100, 5000, 2, 700766248],
 1294: [72, 1, -100, -100, 5000, 2, 691339417],
 1296: [72, 1, 400, -100, 5000, 2, 902550128],
 1297: [72, 1, 125, -100, 5000, 2, 2320001104],
 1298: [36, 1, 100, -99, 500, 2, 2761307382],
 1299: [21, 1, 150, -120, 300, 1, 2763368911],
 1300: [25, 0, 50, -90, 500, 2, 3166913296],
 1305: [21, 1, 50, -120, 300, 1, 981069940],
 1312: [21, 1, 20, -120, 300, 1, 1362615920],
 1313: [21, 1, 30, -120, 300, 1, 1628213888],
 1314: [23, 0, 20, -95, 300, 2, 2231387466],
 1315: [21, 1, 40, -120, 300, 1, 3957075233],
 1316: [23, 0, 30, -95, 300, 2, 3981571385],
 1317: [56, 0, -50, -90, 500, 2, 1933406498],
 1318: [69, 0, -1, -10, 50, 1, 435602687],
 1319: [56, 0, -50, -90, 500, 2, 993532852],
 1320: [23, 0, 30, -95, 300, 2, 4116919288],
 1321: [21, 1, 20, -120, 300, 1, 525406374],
 1322: [21, 1, 40, -120, 300, 1, 1510456834],
 1323: [23, 0, 30, -95, 300, 2, 2215568379],
 1325: [23, 0, 15, -95, 300, 2, 1768196933],
 1326: [21, 1, 25, -120, 300, 1, 2642820989],
 1336: [56, 0, -25, -90, 500, 2, 316109761],
 1337: [36, 1, 30, -300, 600, 1, 932731762],
 1338: [36, 1, 60, -300, 600, 1, 1894035506],
 1339: [36, 1, 150, -300, 600, 1, 1456667677],
 1340: [36, 1, 150, -300, 600, 1, 2909474996],
 1354: [72, 1, 101, -100, 5000, 2, 3487019763],
 1356: [72, 1, 1000, -100, 5000, 2, 3354749077],
 1358: [72, 1, 1000, -100, 5000, 2, 3816067723],
 1363: [21, 1, 30, -120, 300, 1, 1762114919],
 1364: [21, 1, -30, -120, 300, 1, 23818252],
 1365: [36, 1, 40, -300, 600, 1, 3368107320],
 1366: [56, 0, 0, -90, 500, 2, 3373261145],
 1367: [61, 0, -1, -4, 20, 1, 2870476391],
 1368: [80, 0, 1, -4, 20, 1, 2355276929],
 1369: [61, 0, 1, -4, 20, 1, 423874996],
 1370: [23, 0, 15, -120, 300, 1, 2646332237],
 1371: [72, 1, 50, -100, 5000, 2, 2858132773],
 1384: [36, 1, -35, -99, 500, 2, 2556356384],
 1385: [36, 1, -35, -99, 500, 2, 1536839978],
 1394: [36, 1, -30, -300, 600, 1, 351032219],
 1415: [72, 1, -70, -100, 5000, 2, 3447873011],
 1424: [36, 1, -120, -300, 600, 1, 4067568618],
 1429: [72, 1, 3000, -100, 5000, 2, 1028487615]}
REGION_HASHES = {3175334400, 3263317504, 3421372928, 2033316867, 476417027, 1676064266, 3644870667, 1881788943, 1050611219, 3034375188, 3380242454, 586167831, 3363260441, 1344426011, 167295516, 763067932, 2849889311, 1338066975, 3600431647, 1123715107, 3212629027, 2190098981, 1512842277, 1023474728, 491224618, 316170794, 3216000044, 1415969325, 3964263469, 281317935, 3106360883, 3849073717, 518148662, 1578230839, 2300130357, 1543050297, 3311068219, 3647907388, 3921926208, 1954453569, 1178227778, 2788606019, 991650372, 3896987202, 484247622, 660742724, 452138560, 2936987719, 1017291850, 741084747, 3510978126, 1273177678, 1761215575, 16522331, 2491531357, 314025568, 4087006817, 3067104866, 1599927394, 4248413283, 1762725992, 2541809256, 2895050350, 3090254958, 4127238767, 1039071856, 3320001654, 3495232119, 4028778105, 1199462527, 2541292675, 2500124294, 1161134727, 2903117961, 3634134154, 1713282699, 1201038992, 3373033616, 755864726, 1199071894, 2391484056, 1122447002, 1725242014, 1475859103, 3756959393, 3568007842, 3147829923, 2577020579, 2591044773, 4121418923, 1468847276, 1451291824, 4196558004, 3841350324, 2853318855, 3878380748, 2126832849, 3858818769, 2098963156, 4038285524, 3404329179, 1978368732, 1750980320, 4151302370, 873382628, 1230494439, 2735744233, 502504685, 550918906, 1954581243, 2507971325, 2006541056, 3900513024, 3116199682, 832046850, 3185820932, 2634960640, 3603744514, 3626214155, 1063822606, 2184145680, 1028801816, 4187567384, 483548446, 1999301409, 1329166626, 2919580452, 718092071, 1878476075, 1193052974, 687069999, 3342476592, 511490869, 2057457464, 1032709433, 649934138, 3958784315, 4221006651, 786867005, 1000010048, 770916674, 3513777986, 3006088005, 3732722501, 2519594311, 3212687176, 2024755529, 3184875338, 874781515, 1428185423, 2634421583, 438247765, 521454425, 3188612954, 539875676, 1143862620, 4162876257, 4204734822, 472831334, 2258293610, 2563609963, 1097134956, 189783404, 1235784042, 2143424881, 2472296828, 400630653, 2876102528, 2231267715, 2106184075, 2762012044, 2547946895, 4253491601, 3491570579, 559843220, 1121037205, 3540948886, 2409136536, 391918492, 3263074211, 2180989349, 2332413862, 829716394, 1061744043, 1702672301, 1365889454, 2557369266, 27836851, 3036848565, 4179557814, 4051063223, 523284406, 4264188855, 1897395642, 324613052, 2253802431, 2696938432, 3455315905, 119875523, 3385219022, 334066640, 3066706899, 2775422932, 3550784979, 3910908375, 3924472281, 2340207578, 706797536, 311758306, 974467043, 1872830438, 1239520232, 579852265, 3851016682, 3028191212, 3054618608, 855833074, 3205582835, 905823730, 1501066740, 481340922, 4275209727}
WORLD_HASHES = {997855239, 301092871, 457459722, 3973023754, 3923589145, 1496025116, 1316898847, 4130121765, 1722929190, 3825459240, 207323189, 945664053, 696145979, 3990945853, 1531805760, 417099853, 1377257553, 982935642, 768352347, 3087050848, 3407890530, 430094434, 3709894755, 2299441253, 641745001, 3894638699, 3031668844, 1223630977, 449319042, 2956267651, 2453835909, 386932878, 4125730959, 1267519632, 438925458, 1126502547, 1597423767, 2623879324, 1321031843, 3450067110, 2442303658, 1557881004, 312754351, 2994862260, 3556243646, 3315509438, 158585041, 458291410, 2151164116, 1138804949, 3265310936, 101839064, 1046304993, 1812451556, 1108826348, 3671746797, 3795087598, 1655533806, 843081973, 2627332343, 1524642040, 1159313659, 3244992775, 2935376141, 3604506896, 925874448, 703506709, 2612672794, 3544477981, 1606226206, 1249196326, 3966660905, 939299113, 922433838, 1297056046, 1486045487, 1555026222, 1366049074, 3052439858, 1730154803, 2995599666, 2830340410, 2360232252, 3531149629, 2391509311, 3087944000, 572242261, 3538905431, 3634094425, 3756972388, 1640169839, 2112907641, 662854011, 2798506372, 293058952, 252504470, 897386910, 3074955678, 3533355425, 412801448, 3992185257, 1657395632, 3118907831, 205330875, 10324412, 1383762373, 4148701638, 635122119, 356540875, 2695815635, 3638342106, 1581052380, 1937725917, 3512826333, 2282459618, 3461540330, 910588397, 4135188973, 2071495162, 3717376507, 572365311, 429955586, 2165203458, 3404343820, 4234355218, 3575106066, 2564387350, 2306843160, 638110234, 2127508003, 2174423588, 688773671, 1018677806, 248400433, 2344219187, 3650236983, 3602852408, 3265059383, 910436923, 1109752394, 975759959, 4206815834, 600607323, 1526977116, 3465898597, 1756822119, 3115954791, 3213455987, 3674393208, 2100206204, 2136773246, 1406573183, 2243203717, 3856827013, 1143730827, 2654907023, 1156965013, 3550298780, 2831860380, 2845725342, 2729833133, 3480296110, 264536752, 2595930801, 4171074231, 792705719, 215016124, 36651719, 3266374354, 1556929234, 101741274, 3084757731, 1043181, 1367796466, 1923795699, 1270268663, 3517952761, 701410047, 3290149632, 2539875090, 3659340575, 457558822, 1588671273, 2872263469, 4182360890, 352961341, 3339959103, 4225545023, 1272337220, 1076755284, 902359892, 1653510998, 4283005796, 1750606702, 2525961073, 694418289, 357264243, 3921453955, 752016260, 17046409, 1616302990, 612402065, 3472221087, 2543303604, 3548580792, 2767954873, 3621417917, 2078192573, 721718208, 964201429, 2003553249, 1231236069, 4020204519, 1678797801, 3215655918, 1586523119, 3766232050, 2706883571, 2875368439, 3685868535, 2007360508, 3407029244, 1886266372, 1125831687, 1730968584, 4053031948, 229350423, 1299274778, 539364379, 1371866141, 3781016616, 2146401321, 499915819, 1826401325, 1805868079, 584272944, 280001593, 4039961663, 996779072, 3692735566, 36406352, 3822560341, 760056919, 1344035939, 279293045, 529527934, 1391690878, 2013504640, 2807946366, 4060269695, 1008084099, 3060137094, 2768073863, 997215371, 435094671, 563995798, 4172053662, 2157554849, 4169407650, 2414771368, 3715077297, 1529228469, 160818366, 984145086, 2174989502, 1017957570, 3757403334, 2115544264, 1538639048, 3487417548, 3117259984, 3791008976, 4254371037, 1554138344, 1413440747, 1969390828, 4231826668, 1029706994, 2378790132, 2198453495, 2426410233, 3789806846, 770159872, 4017257734, 1669152006, 1986037000, 2633633039, 1569522965, 943068451, 4068066596, 2659689769, 2871915822, 2437002548, 1550292276, 4190033207, 957113655, 232742202, 4238148929, 670993741, 726381918, 40826223, 4046521716, 2580049274, 745407869, 1387273604, 46552461, 3172148623, 2131959183, 2442155408, 1797727633, 1838271887, 1003822495, 912379297, 1423930789, 3837447591, 728004013, 642854317, 298165685, 2655630774, 1831450049, 2969736642, 1398996417, 3764590020, 3478070727, 260933067, 4097379787, 714233297, 3482441182, 1534729714, 2877873656, 2658926073, 319528443, 1096398337, 575825411, 1922612740, 3897302531, 2517847560, 1389686288, 2281137684, 3809134104, 2542431771, 23809574, 3515684391, 839493170, 1231076923, 1257502272, 2371182145, 2792842826, 912524883, 3625072224, 2748759648, 2097290850, 1050117740, 167872110, 3064614513, 4009717368, 1260646010, 1341206145, 3860924039, 3900315277, 2273175182, 3749877391, 2036924050, 230950549, 2862366365, 1049999007, 2822176416, 2974582451, 1192040123, 3228999359, 3508924100, 90283719, 2459737800, 104621771, 3088889549, 2598991571, 2529588949, 224163544, 160106209, 1317273314, 433678065, 559027961, 3844933373, 3659425534, 1344759552, 3508592390, 3161413384, 255676170, 3238002446, 4056948497, 1644011282, 1019569949, 2563880739, 3882819373, 666353454, 3951456049, 2740025151, 3843221315, 137703244, 2076606288, 2435651414, 3515299681, 635797345, 440274794, 4065501043, 1039531899, 410562438, 2658611086, 2621050767, 2585302931, 2473967507, 2254239637, 49391513, 1697634205, 1025193891, 835280806, 31903659, 3945891756, 1438199726, 2640422831, 1982461871, 2216912817, 3293929397, 1806559160, 3148797885, 784275392, 4011448258, 2695598028, 3828432844, 487135181, 3822147543, 1640052698, 1893896155, 3551496165, 2898292715, 33972203, 2016899055, 1776828403}


# Type -> (item ID, catalog mix ID, initial uses, native extra stratagem type).
# Generated from assets/stratagem_trials.json, checked by the offline suite.
TRIAL_TABLE = {
    1: (2002187052, 2437239365, 0, 0),
    2: (1692135420, 2686392625, 0, 0),
    3: (4119049995, 1982351727, 1, 54),
    4: (2084654169, 1078307866, 0, 0),
    5: (1695682779, 1695682779, 0, 0),
    6: (2232989803, 3212037062, 0, 0),
    7: (871315230, 871315230, 0, 0),
    8: (474724029, 669794144, 0, 0),
    9: (762584056, 3106925116, 0, 0),
    10: (1290499887, 754365924, 3, 0),
    11: (3722314010, 3722314010, 0, 0),
    12: (2239174926, 783152568, 0, 0),
    13: (14345846, 1978117092, 0, 0),
    14: (3748434442, 3413503378, 0, 0),
    15: (4007058507, 4007058507, 0, 0),
    16: (3753216434, 3753216434, 2, 0),
    17: (2934950455, 4095488231, 0, 0),
    18: (2720892179, 2720892179, 0, 0),
    19: (1238358532, 700547364, 2, 54),
    20: (3281702796, 3281702796, 2, 155),
    21: (650447969, 650447969, 0, 0),
    22: (1091253198, 1091253198, 1, 0),
    23: (3279813377, 808823003, 0, 0),
    24: (2281932031, 70017975, 0, 0),
    25: (960389145, 914471076, 0, 0),
    26: (2185045091, 3123380863, 0, 0),
    27: (875551083, 841182351, 0, 0),
    28: (2636699686, 2996892424, 0, 0),
    29: (295629711, 3857719901, 3, 0),
    30: (3082503125, 1160644752, 0, 0),
    31: (2985177386, 2985177386, 0, 0),
    32: (1042447730, 1788177336, 0, 0),
    33: (2808191861, 2025422424, 4, 54),
    34: (1053576110, 1053576110, 0, 0),
    35: (533318241, 4038802832, 0, 0),
    36: (867876502, 548295611, 0, 0),
    37: (1280711447, 3551336597, 0, 0),
    38: (929878807, 2169155633, 3, 54),
    39: (65564476, 65564476, 0, 0),
    40: (2587901119, 2587901119, 1, 0),
    41: (1685231450, 1062482104, 2, 54),
    42: (1813634375, 4189624954, 0, 0),
    43: (2230051894, 2230051894, 0, 0),
    44: (3193297673, 1134323464, 0, 0),
    45: (3989310204, 3989310204, 0, 0),
    46: (843717858, 1402882285, 2, 155),
    47: (3843705076, 485637029, 0, 0),
    48: (3085503322, 3157053145, 0, 0),
    49: (4261593827, 2961443701, 0, 0),
    50: (644090457, 1326547218, 0, 0),
    51: (101457192, 101457192, 0, 0),
    52: (681028671, 681028671, 0, 0),
    53: (71548051, 2381989410, 5, 54),
    54: (3837064536, 3064457538, 0, 0),
    55: (460870572, 2237630340, 0, 0),
    56: (3572024208, 1214427163, 0, 0),
    57: (3183339606, 3428286935, 0, 0),
    58: (717707279, 3467463065, 0, 0),
    59: (2007887745, 3201417018, 0, 0),
    60: (73468749, 230501979, 0, 0),
    61: (3078242205, 295440526, 0, 0),
    62: (1125307795, 4252990341, 0, 0),
    63: (2744472229, 2197477188, 0, 0),
    64: (2028427002, 2587822579, 0, 0),
    65: (2480128092, 1736727415, 0, 0),
    66: (4264661046, 4264661046, 0, 0),
    67: (4152191751, 1725541340, 0, 0),
    68: (3796132384, 3941786368, 0, 0),
    69: (2822568285, 961518079, 0, 0),
    70: (4146034362, 2938888268, 0, 0),
    71: (1426041086, 1426041086, 0, 0),
    72: (3656370131, 1220665708, 4, 54),
    73: (623391597, 2446402932, 0, 0),
    74: (272480476, 1382612374, 0, 0),
    75: (992079466, 2138935687, 0, 0),
    76: (3275255096, 3275255096, 1, 0),
    77: (344455342, 344455342, 0, 0),
    78: (685210453, 685210453, 0, 0),
    79: (4092289539, 4092289539, 2, 155),
    80: (1606251952, 1606251952, 0, 0),
    81: (1503060624, 1503060624, 0, 0),
    82: (485866824, 3791047893, 0, 0),
    83: (3713568312, 1363304012, 0, 0),
    84: (3923676543, 202236804, 0, 0),
    85: (3928947721, 3928947721, 0, 0),
    86: (2229216190, 894488513, 0, 0),
    87: (2186648412, 2186648412, 0, 0),
    88: (2319566343, 2319566343, 0, 0),
    89: (3343676429, 1159284196, 0, 0),
    90: (774795224, 4080785205, 0, 0),
    91: (1567517764, 1567517764, 1, 0),
    92: (1560416221, 2831720448, 0, 0),
    93: (3868299561, 3868299561, 1, 0),
    94: (599201298, 599201298, 0, 0),
    95: (1232978203, 1232978203, 0, 0),
    96: (2271469939, 2427670661, 0, 0),
    97: (563851843, 841332828, 3, 0),
    98: (1337271929, 906184838, 0, 0),
    99: (255298804, 255298804, 1, 0),
    100: (3086305673, 1299305542, 3, 0),
    101: (458198946, 934703916, 0, 0),
    102: (863373678, 863373678, 0, 0),
    103: (913592461, 913592461, 0, 0),
    104: (3702563421, 3702563421, 0, 0),
    105: (3353508219, 2369837022, 0, 0),
    106: (890972990, 3564779466, 0, 0),
    107: (716088572, 716088572, 0, 0),
    108: (3288352984, 4001788629, 0, 0),
    109: (4057060964, 4057060964, 3, 155),
    110: (3330450692, 2771075958, 0, 0),
    111: (1907808218, 336620886, 0, 0),
    112: (705279885, 705279885, 0, 0),
    113: (905054095, 905054095, 1, 0),
    114: (2402590523, 1671728820, 0, 0),
    115: (363224733, 363224733, 1, 155),
    116: (3935317067, 2074801524, 0, 0),
    117: (2902516083, 691091357, 0, 0),
    118: (970450596, 1520012896, 3, 0),
    119: (1005987791, 1005987791, 0, 0),
    120: (1295431756, 1295431756, 0, 0),
    121: (3455841218, 3659583399, 0, 0),
    122: (509712523, 509712523, 0, 0),
    123: (1432571981, 1944161163, 0, 0),
    124: (336693041, 4030799106, 0, 0),
    125: (1595311067, 1595311067, 2, 155),
    126: (2265180087, 1247082912, 0, 0),
    127: (951988742, 4277455125, 0, 0),
    128: (1449420233, 1449420233, 0, 0),
    129: (1582497738, 461790327, 0, 0),
    130: (3523620028, 2391781446, 0, 0),
    131: (12688472, 3039399791, 0, 0),
    132: (45875024, 66059712, 0, 0),
    133: (4239785897, 1228689284, 0, 0),
    134: (1824787072, 1824787072, 0, 0),
    135: (4177070437, 4177070437, 1, 0),
    136: (2266266587, 2266266587, 0, 0),
    137: (3108516875, 4158531749, 0, 0),
    138: (2715641240, 2715641240, 0, 0),
    139: (4196275240, 2961949068, 2, 54),
    140: (1790243961, 1790243961, 3, 155),
    141: (512147393, 316296057, 0, 0),
    142: (3300666223, 3300666223, 0, 0),
    143: (716273285, 716273285, 0, 0),
    144: (1119259337, 1382081790, 0, 0),
    145: (1298599997, 1594211884, 0, 0),
    146: (153819019, 3560739565, 0, 0),
    147: (2663642538, 2663642538, 1, 0),
    148: (2040137691, 1427614189, 2, 54),
    149: (1753436707, 3863540692, 0, 0),
    150: (2846457047, 3657826519, 0, 0),
    151: (1063322614, 2928105092, 0, 0),
    152: (854563507, 2616066963, 0, 0),
    153: (2670122272, 2670122272, 0, 0),
    154: (2742141597, 3111134131, 0, 0),
    155: (2218957487, 2218957487, 0, 0),
    156: (2428534546, 2257364273, 1, 155),
    157: (1979913877, 3723465233, 3, 54),
    158: (2207713849, 376960160, 0, 0),
    159: (4267557474, 376245393, 0, 0),
    160: (5185868, 3484474549, 0, 0),
    161: (3316399568, 3316399568, 1, 0),
    162: (2919842659, 3827587060, 0, 0),
    163: (3193487269, 3193487269, 1, 0),
    164: (3001049275, 2773910920, 2, 54),
    165: (3413606544, 1207425221, 0, 0),
    166: (115737856, 115737856, 0, 0),
    167: (2625074523, 1597673685, 0, 0),
}
TRIAL_BASE = 0x43500000
MANUAL_BASE = 0x43600000
BUZZARD_REARM = 155
EXTENSION_FOR_TYPE = {t:e for e,grant in EXTENDED.items() for t,row in TRIAL_TABLE.items()
                      if row[:3]==grant}


def trial_items(rows):
    return sorted({(r['itemId'], r['mixId']) for r in rows if
        isinstance(r,dict) and r.get('progressionCategory')==10 and
        all(type(r.get(k)) is int and 0<r[k]<=0xffffffff for k in ('itemId','mixId'))})


def public_links(rows):
    # Preserve the native parent relation before any local trial overlay.
    from collections import Counter
    def counts(category):
        return Counter(r['mixId'] for r in rows if isinstance(r, dict) and
                       r.get('progressionCategory') == category and type(r.get('mixId')) is int
                       and 0 < r['mixId'] <= 0xffffffff)
    permits, children = counts(11), counts(10)
    links = {(r['itemId'], r['mixId'], r['parentId']) for r in rows
             if isinstance(r, dict) and r.get('progressionCategory') == 10
             and all(type(r.get(k)) is int and 0 < r[k] <= 0xffffffff
                     for k in ('itemId', 'mixId', 'parentId'))
             and permits[r['parentId']] == 1 and children[r['mixId']] == 1}
    return sorted(links)


def companion_types(types):
    # The game provides Buzzard Rearm. Only grant #155 when explicitly selected.
    return sorted({TRIAL_TABLE[t][3] for t in types} - {0, BUZZARD_REARM})


# The plan can only transport bounded numeric grant identities.
# No remote code, file names, item payloads or arbitrary effect fields are accepted.
ARCHIVE_BASE, ARCHIVE_END = 1_000_000, 2_000_000
ARCHIVE_TEMPLATE = dict(id=1279,gameplayEffectId32=0,effectType=32,flags=0,nameHash=1181673243,
    descriptionFluffHash=0,descriptionGamePlayLongHash=1569800370,descriptionGamePlayShortHash=2151089975,
    valueTypes=[4,1],values=[2074801524,0])


def archive_extensions(plan):
    raw=plan.get('archivedGrants',[])
    if not isinstance(raw,list) or len(raw)>8192:
        raise ValueError("无效的归档目录")
    extra,categories={},{}
    pairs={(v[1],v[2]) for v in EXTENDED.values()}
    for row in raw:
        if not isinstance(row,list) or len(row)!=5 or any(type(n) is not int for n in row):
            raise ValueError("无效的归档参数")
        eid,item,mix,uses,category=row
        if (not ARCHIVE_BASE<=eid<ARCHIVE_END or eid in extra or not 0<=item<=0xffffffff or
                not 0<mix<=0xffffffff or category not in (0,10,11) or (item==0 and category!=0) or
                not 0<=uses<=65535 or (mix,uses) in pairs or
                (eid-ARCHIVE_BASE-mix*37-uses*7919)%1_000_000>len(raw)):
            raise ValueError("归档编号或物品冲突")
        pairs.add((mix,uses))
        extra[eid]=(item,mix,uses)
        categories[eid]=category
    return extra,categories


class BuzzardTrial:
    """Local response overlay, separate from inventory and normal effect IDs."""

    def __init__(self):
        self.ready=set()
        self.extensions=set()
        self.extended=dict(EXTENDED)
        self.categories={}
        self.pre_register=False
        self.registered={'items':set(), 'effects':set()}
        self.collisions={'items':set(), 'effects':set()}
        self.observed={}
        self.official={}
        self.reset()

    def reset(self, status="off"):
        if getattr(self,'types',()) or getattr(self,'manual',{}):
            self.ready.clear()
        self.selections = {}
        self.manual = {}
        self.manual_ids = {}
        self.bindings = {}
        self.types = ()
        self.report = {"status": status}

    def refresh(self, plan_path):
        try:
            if not plan_path:
                self.reset()
                return
            with plan_path.with_name("buzzard-trial.json").open("rb") as file:
                raw = file.read(2097153)
            if len(raw) > 2097152:
                raise ValueError()
            plan = json.loads(raw)
            if not isinstance(plan, dict) or not isinstance(plan.get("others", []), list):
                raise ValueError()
            selections, manual = {}, {}
            for row in [plan, *plan.get("others", [])]:
                if not isinstance(row, dict) or type(row.get("enabled")) is not bool:
                    raise ValueError()
                if not row["enabled"]:
                    continue
                planet, selected = row["planet"], row["types"]
                custom = row.get("itemIds", [])
                if (type(planet) is not int or not 0<=planet<=10000 or planet in selections or
                        not isinstance(selected,list) or not isinstance(custom,list) or
                        any(type(t) is not int or t not in TRIAL_TABLE for t in selected) or
                        any(type(n) is not int or not 0<n<=0xffffffff for n in custom)):
                    raise ValueError()
                slots = len(set(selected).union(companion_types(selected))) + len(set(custom))
                if not 1<=slots<=32:
                    raise ValueError()
                selections[planet] = tuple(sorted(set(selected)))
                if custom:
                    manual[planet] = tuple(sorted(set(custom)))
            if not selections:
                self.reset()
                return
            types = tuple(sorted({t for group in selections.values() for t in group}))
        except FileNotFoundError:
            self.reset()
            return
        except (KeyError, ValueError, OSError, RecursionError):
            self.reset("invalid")
            return
        if not set(types).issubset(self.types):
            self.ready.clear()
            self.report = {"items":"waiting","effects":"waiting"}
            self.bindings={}
        if self.selections!=selections or self.manual!=manual:
            self.selections, self.types, self.manual = selections, types, manual
            all_manual=sorted({n for ids in manual.values() for n in ids})
            # Keep each live-only ID stable across edits. Dropping one planet
            # must not invalidate grants already in use by a different planet.
            for n in all_manual:
                if n not in self.manual_ids:
                    self.manual_ids[n]=MANUAL_BASE+len(self.manual_ids)
            first=next(iter(selections))
            self.report.update(planet=first,types=list(selections[first]),status="waiting",
                planets={p:{"types":list(ids),"itemIds":list(manual.get(p,())),
                            "companions":companion_types(ids),"status":"waiting"} for p,ids in selections.items()})
            if all_manual and not self.observed:
                try:
                    prior=json.loads(plan_path.with_name("item-catalog.json").read_bytes())
                    self.observed={x:y for x,y in prior.get("trialItems",[]) if type(x) is int and type(y) is int}
                except (OSError,ValueError,TypeError,AttributeError):
                    self.observed={}

    def sync_extended(self, plan):
        extra,categories=archive_extensions(plan)
        table={**EXTENDED,**extra}
        changed={i for i in set(self.categories)|set(categories) if
                 self.extended.get(i)!=table.get(i) or self.categories.get(i)!=categories.get(i)}
        for key in ('items','effects'):
            self.registered[key].difference_update(changed)
            self.collisions[key].difference_update(changed)
        self.extended,self.categories=table,categories
        ids = {i for row in plan.get('targets',[]) if row.get('enabled',True)
               for i in row.get('effects',[]) if i in self.extended}
        ids.update(set(plan.get('galaxy',{}).get('effects',[])) & self.extended.keys())
        self.pre_register=plan.get('preRegister',plan.get('galaxy',{}).get('preRegister',plan.get('schema')==2)) is True
        self.extensions=set(self.extended) if self.pre_register else ids

    def invalidate(self,key):
        self.ready.discard(key)
        self.registered[key].clear()
        self.collisions[key].clear()

    def registrations(self):
        regs={TRIAL_BASE+t:TRIAL_TABLE[t][:3] for t in self.types
              if not (self.pre_register and t in EXTENSION_FOR_TYPE)}
        regs.update({k:self.extended[k] for k in sorted(self.extensions)})
        for t in companion_types(self.types):
            regs[TRIAL_BASE+t]=TRIAL_TABLE[t][:3]
        # Unknown item IDs can be saved in advance. Never invent catalog items for them.
        requested={i for ids in self.manual.values() for i in ids}
        for item,eid in self.manual_ids.items():
            if item in requested and item in self.observed:
                regs[eid]=(item,self.observed[item],0)
        return regs

    def catalog(self, response, key):
        self.invalidate(key)
        regs=self.registrations()
        if not regs and not self.manual:
            return
        if self.selections:
            self.report.update(status="waiting")
            self.report[key]="incompatible"
        if response.status_code!=200 or not response.content or len(response.content)>MAX_BODY:
            return
        try:
            doc=json.loads(response.content)
            field='items' if key=='items' else 'galacticEffects'
            rows=doc.get(field) if isinstance(doc,dict) else doc
            if not isinstance(rows,list) or not all(isinstance(r,dict) for r in rows):
                return
            additions=[]
            conflicts=self.collisions[key]
            trial_collision=False
            if key=='items':
                if not any(r.get('progressionCategory')==10 for r in rows):
                    return
                self.observed=dict(trial_items(rows))
                regs=self.registrations()
                live={}
                occupied={}
                for row in rows:
                    if type(row.get('mixId')) is int and type(row.get('itemId')) is int:
                        live.setdefault(row['mixId'],set()).add((row['itemId'],row.get('progressionCategory')))
                        occupied.setdefault(row['itemId'],set()).add(row['mixId'])
                for eid,(stable,mix,_) in regs.items():
                    # Dark Fluid Vessel is a mission item. The original #1389
                    # grant points to its category-0 mix, never add a second row.
                    category=self.categories.get(eid,0 if (stable,mix)==TRIAL_TABLE[32][:2] else 10)
                    if not stable:
                        # An unknown item can only be referenced if this response
                        # proves a single, unambiguous identity. Never synthesize it.
                        candidates=live.get(mix,set())
                        if len(candidates)==1:
                            item,cat=next(iter(candidates))
                            if cat in (0,10,11) and 0<item<=0xffffffff and occupied.get(item)=={mix}:
                                continue
                        conflicts.add(eid)
                        continue
                    if live.get(mix)=={(stable,category)}:
                        if occupied.get(stable)=={mix}:
                            continue
                        # CQC-1's official child and self-Mix alias share the
                        # same ItemID. Accept only this complete known pair.
                        if (eid in self.categories and category==10 and
                                (stable,mix)==TRIAL_TABLE[126][:2] and
                                live.get(stable)=={(stable,10)} and
                                occupied.get(stable)=={mix,stable}):
                            continue
                    if mix in live or stable in occupied or category!=10:
                        if eid in self.extended:
                            conflicts.add(eid)
                        else:
                            trial_collision=True
                        continue
                    # Independent temporary item, never a permit or a module upgrade.
                    additions.append(dict(itemId=stable,mixId=mix,isConsumable=False,
                        progressionCategory=10,requiredLevel=0,tags=[],requiredItems=[],buyPrice=[],sellPrice=[]))
                    live[mix]={(stable,category)}
                    occupied[stable]={mix}
            else:
                candidates=[r for r in rows if r.get('effectType')==32 and r.get('valueTypes')==[4,1]
                            and isinstance(r.get('values'),list) and len(r['values'])==2]
                if not candidates:
                    # A retired type may vanish entirely. Never guess if the live
                    # server still advertises type 32 with an incompatible shape.
                    if (not self.categories or any(r.get('effectType')==32 for r in rows)
                            or not any(isinstance(r.get('values'),list) and
                                       isinstance(r.get('valueTypes'),list) and type(r.get('effectType')) is int for r in rows)):
                        return
                    template=ARCHIVE_TEMPLATE
                else:
                    template=next((r for r in candidates if r.get('id')==1279),candidates[0])
                self.official={r['id']:r['values'][0] for r in candidates if type(r.get('id')) is int
                               and type(r['values'][0]) is int and 0<r['values'][0]<=0xffffffff}
                self.bindings={item:self.observed[item] for item,eid in self.manual_ids.items() if eid in regs}
                occupied={r.get('id') for r in rows}
                for eid,(_,mix,uses) in regs.items():
                    if eid in occupied:
                        if eid in self.extended:
                            conflicts.add(eid)
                        else:
                            trial_collision=True
                        continue
                    additions.append({**template,'id':eid,'values':[mix,uses]})
            if trial_collision and not self.extensions:
                self.report[key]='collision'
                return
            if additions:
                result=rows+additions
                local_body(response,{**doc,field:result} if isinstance(doc,dict) else result)
            self.registered[key]=self.extensions-conflicts
            if self.selections:
                self.report[key]='collision' if trial_collision else 'ready'
            if not trial_collision:
                self.ready.add(key)
        except (ValueError,KeyError,TypeError,RecursionError):
            return

    def available(self):
        return self.registered['items'] & self.registered['effects']

    def overlay(self, document):
        if not self.selections:
            return document,0
        available=self.available()
        trial_ready=self.ready=={'items','effects'}
        if not trial_ready and not (available and self.pre_register):
            return document,0
        rows=document['planetActiveEffects']
        current={p['index']:set() for p in document['planetStatus']}
        for row in rows:
            if row['index'] in current:
                current[row['index']].add(row['galacticEffectId'])
        added=[]
        for planet,types in self.selections.items():
            if planet not in current:
                self.report['planets'][planet]['status']='missing_planet'
        event_mix=event_rewards(document,current,self.official)
        for planet,active in current.items():
            types=self.selections.get(planet,())
            manual=self.manual.get(planet,())
            if not types and not manual:
                continue
            state=self.report.get('planets',{}).get(planet)
            companions=companion_types(types)
            present={self.official[e] for e in active if e in self.official} | event_mix.get(planet,set())
            present.update(self.extended[e][1] for e in active if e in self.extended and e not in self.official)
            missing=[]
            local=[]
            for t in dict.fromkeys((*types,*companions)):
                item,mix=TRIAL_TABLE[t][:2]
                if mix not in present:
                    ext_id=EXTENSION_FOR_TYPE.get(t) if self.pre_register else None
                    if (ext_id is not None and ext_id not in available) or (ext_id is None and not trial_ready):
                        missing.append(t)
                        continue
                    local.append(ext_id or TRIAL_BASE+t)
                    present.add(mix)
            pending=[]
            for item in manual:
                if not trial_ready or item not in self.observed or self.bindings.get(item)!=self.observed[item]:
                    pending.append(item)
                elif self.observed[item] not in present:
                    local.append(self.manual_ids[item])
                    present.add(self.observed[item])
            if state is not None:
                state['pendingItems']=pending
                state['pendingTypes']=missing
            extra=[e for e in local if e not in active]
            if len(active)+len(extra)>32:
                if state is not None:
                    state['status']='full'
                continue
            added.extend({'index':planet,'galacticEffectId':eid} for eid in extra)
            if state is not None:
                state['status']='pending_items' if pending or missing else 'local_response'
        if self.selections:
            self.report['status']=self.report['planets'][self.report['planet']]['status']
        return {**document,'planetActiveEffects':rows+added},len(added)


def terrain_reference(document, war_id):
    """Only persist the native entry IDs/hashes needed to validate a later edit."""
    layout = document.get("layoutVersion")
    rows = document.get("planetInfos")
    if (type(document.get("warId")) is not int or document["warId"] != war_id or
            type(layout) is not int or not 0 <= layout <= 0xffffffff or
            not isinstance(rows, list) or not 1 <= len(rows) <= 10001):
        return None
    entries = {}
    for row in rows:
        if not isinstance(row, dict):
            return None
        index, value = row.get("index"), row.get("settingsHash")
        if (type(index) is not int or not 0 <= index <= 10000 or index in entries or
                type(value) is not int or not 0 < value <= 0xffffffff):
            return None
        entries[index] = value
    return {"warId": war_id, "layoutVersion": layout, "planetInfos": [
        {"index": index, "settingsHash": value} for index, value in entries.items()]}


def apply_terrain(document, reference, plan, allowed):
    """WarServer override semantics. Validate the entire set before copying any row."""
    if plan is None:
        return document, {"status": "off"}
    if reference is None:
        return document, {"status": "incompatible"}
    if (not isinstance(plan, dict) or type(plan.get("build")) is not int or
            plan["build"] not in (27243501, 26926980) or not isinstance(plan.get("changes"), list) or
            not 1 <= len(plan["changes"]) <= 64):
        return document, {"status": "invalid"}
    if any(type(plan.get(k)) is not int or plan[k] != reference[k] for k in ("warId", "layoutVersion")):
        return document, {"status": "stale"}
    native = {r["index"]: r["settingsHash"] for r in reference["planetInfos"]}
    changes = {}
    for row in plan["changes"]:
        if not isinstance(row, dict):
            return document, {"status": "invalid"}
        index, expected, source = (row.get(k) for k in
                                   ("targetIndex", "expectedSettingsHash", "sourceSettingsHash"))
        if (any(type(n) is not int for n in (index, expected, source)) or index in changes
                or source == expected or source not in allowed):
            return document, {"status": "invalid"}
        if native.get(index) != expected:
            return document, {"status": "stale"}
        changes[index] = source
    rows = [{**row, "settingsHash": changes[row["index"]]} if row["index"] in changes else row
            for row in document["planetInfos"]]
    return {**document, "planetInfos": rows}, {
        "status": "local_response", "warId": reference["warId"],
        "layoutVersion": reference["layoutVersion"], "applied": changes}


class InventorySchemaError(ValueError):
    pass


def weapon_series(model):
    match = re.match(r"^([A-Z0-9/]+)-(\d+)", model.upper())
    return match.groups() if match else ("", "")


def inject_catalog_rows(rows, ids, categories=None):
    """Clone a real catalog row of the right category for missing ids.

    The client only renders and equips items that exist in this response.
    ``categories`` maps a mix id to its progression category so the clone uses
    a template of the same kind instead of turning everything into a stratagem.
    """
    if not isinstance(rows, list) or not ids:
        return rows, 0
    templates = {}
    for row in rows:
        if isinstance(row, dict) and type(row.get("itemId")) is int and row.get("itemId"):
            templates.setdefault(row.get("progressionCategory"), row)
    have = {row.get("mixId") for row in rows if isinstance(row, dict)}
    added = 0
    for mix_id in sorted({value for value in ids if item_id(value)}):
        if mix_id in have:
            continue
        template = templates.get((categories or {}).get(str(mix_id)))
        if template is None:
            continue
        row = dict(template)
        row["itemId"] = mix_id
        row["mixId"] = mix_id
        rows.append(row)
        have.add(mix_id)
        added += 1
    return rows, added


def rewrite_weapon_catalog(document, plan, weapons):
    """Use only original live rows as templates for selected armory items."""
    manual = plan.get("items")
    if not isinstance(manual, list) or len(manual) > 128:
        return document, 0
    selected = set(weapons) if plan.get("unlockAllWeapons") is True or plan.get("unlockEverything") is True else {
        row["mixId"] for row in manual if isinstance(row, dict)
        and type(row.get("mixId")) is int and row["mixId"] in weapons}
    if not selected:
        return document, 0
    if not isinstance(document, list) or not all(isinstance(row, dict) for row in document):
        raise InventorySchemaError()
    existing = {row[key] for row in document for key in ("itemId", "mixId") if type(row.get(key)) is int}
    templates = {}
    for row in document:
        item_id = row.get("itemId")
        if type(item_id) is int and item_id in weapons and row.get("mixId") == item_id:
            kind, model = weapons[item_id]
            templates.setdefault(kind, []).append((item_id, weapon_series(model), row))

    added = []
    missing = 0
    for item_id in sorted(selected - existing):
        kind, model = weapons[item_id]
        candidates = templates.get(kind)
        if not candidates:
            missing += 1
            continue
        series = weapon_series(model)
        preferred = WEAPON_TEMPLATES.get(item_id)
        _, _, template = max(candidates, key=lambda candidate: (
            candidate[0] == preferred,
            bool(series[0]) and candidate[1] == series,
            bool(series[0]) and candidate[1][0] == series[0],
            candidate[0] == DEFAULT_WEAPON_TEMPLATES[kind],
            -candidate[0],
        ))
        added.append({**template, "itemId": item_id, "mixId": item_id})
    return ([*document, *added] if added else document), missing


def item_id(value):
    return type(value) is int and 0 < value <= 0xFFFFFFFF


def local_permit_binding(t):
    """Mirror Rust's type/identity check. This is never an official licence."""
    stable = TRIAL_TABLE[t][0]
    parent = 0xec500000 + t
    m = 0x5bd1e995
    key = stable * m & 0xffffffff
    child = (((key ^ (key >> 24)) * m) ^ (parent * m)) & 0xffffffff
    return t, stable, parent, child


def checked_local_permits(plan):
    if not isinstance(plan, dict) or plan.get("enabled") is not True:
        return ()
    values = plan.get("localPermits", [])
    if not values:
        return ()
    if not isinstance(values, list) or len(values) > len(TRIAL_TABLE):
        raise ValueError("invalid local permits")
    manual = plan.get("items")
    if not isinstance(manual, list) or len(manual) > 128 or not all(
            isinstance(r, dict) and item_id(r.get("mixId")) for r in manual):
        raise ValueError("invalid inventory entries")
    occupied = {r["mixId"] for r in manual}
    result = []
    for pair in values:
        if (not isinstance(pair, list) or len(pair) != 4 or not all(map(item_id, pair))
                or pair[0] not in TRIAL_TABLE or local_permit_binding(pair[0]) != tuple(pair)
                or len(set(pair[1:])) != 3 or occupied.intersection(pair[2:])):
            raise ValueError("unexpected local permit")
        occupied.update(pair[2:])
        result.append(tuple(pair))
    return tuple(result)


def append_local_permits(rows, bindings):
    """Operate on the outgoing copy only, after all native and temporary ID checks."""
    if not isinstance(rows, list) or not rows or not all(
            isinstance(r, dict) and item_id(r.get('itemId')) and item_id(r.get('mixId'))
            and type(r.get('progressionCategory')) is int
            and (r.get('parentId') is None or item_id(r['parentId'])) for r in rows):
        raise ValueError("incomplete item catalogue")
    occupied, by_stable, by_mix = set(), {}, {}
    for r in rows:
        occupied.update((r['itemId'], r['mixId'], r.get('parentId')))
        by_stable.setdefault(r['itemId'], []).append(r)
        by_mix.setdefault(r['mixId'], []).append(r)
    additions, registered, blocked, replaced = [], set(), [], []
    for binding in bindings:
        t, stable, permit, child = binding
        originals = by_stable.get(stable, [])
        # A real or incomplete parent is never overwritten. Keep the original
        # unparented trial row (e.g. flare) and the category-0 Dark Fluid vessel.
        if any(r['progressionCategory'] == 10 and r.get('parentId') for r in originals):
            replaced.append(t)
            continue
        def original_trial(r):
            return ((r['progressionCategory'] == 10 and r['mixId'] == stable and not r.get('parentId'))
                    or (t == 32 and r['progressionCategory'] == 0 and r['mixId'] == TRIAL_TABLE[t][1]))
        if (permit in occupied or child in occupied or len(originals) > 1
                or any(not original_trial(r) for r in originals)
                or any(r['itemId'] != stable for r in by_mix.get(stable, []))
                or (stable in occupied and not originals)):
            blocked.append(t)
            continue
        # Do not copy another stratagem's price, upgrade tags or prerequisites.
        base = dict(requiredLevel=0, tags=[], requiredItems=[], buyPrice=[], sellPrice=[])
        additions.append(dict(base, itemId=permit, mixId=permit,
                              progressionCategory=11, isConsumable=False))
        additions.append(dict(base, itemId=stable, mixId=child, parentId=permit,
                              progressionCategory=10, isConsumable=True))
        registered.add(binding)
        occupied.update((stable, permit, child))
    return rows + additions if additions else rows, registered, blocked, replaced


def progression_ids(rows):
    """Index original catalog mix IDs, grouping attachment licenses by parent weapon.

    Every category is indexed so unlock-everything can grant the whole catalog;
    the selected categories still decide what a normal plan unlocks.
    """
    if not isinstance(rows, list) or not all(isinstance(row, dict) for row in rows):
        raise InventorySchemaError()
    items, attachments = {}, {}
    for row in rows:
        category, mix_id = row.get("progressionCategory"), row.get("mixId")
        if type(category) is not int or not item_id(mix_id):
            continue
        if category == 2:
            parent = row.get("parentId")
            if item_id(parent):
                attachments.setdefault(str(parent), []).append(mix_id)
        elif category >= 0:
            items.setdefault(str(category), []).append(mix_id)
    return items, attachments


# Ship modules and weapon packages are progression packages, not inventory
# rows: the client shows them from packageProgress (captured from a real
# session by the reference toolkit).
SHIP_MODULE_PACKAGES = (131213678, 4202868518, 2822932719, 792686718, 1831255310, 2636037703)
SHIP_MODULE_MAX_LEVEL = 5
SHIP_MODULE_REQUIRED_ITEMS = (3440915970, 3421210661, 2070435954, 1402181160,
                              3822450566, 3764534604)
WEAPON_PACKAGES = (
    1949876251, 3439606727, 2221505542, 2659105163, 1334452973, 4111972552, 883379673,
    4090978686, 2373460877, 1973516948, 1437213432, 2875976550, 1681710644, 3499835822,
    1059686006, 287968734, 1445043045, 3988417885, 3479006272, 1414744964, 2679158493,
    2750223772, 2941409959, 2093204274, 652555970, 2031945469, 297733241, 1240353314,
    1125762146, 3350514626, 3247913466, 3391943729, 1691930195, 1084659860, 9042909,
    1535490275, 3400574762, 3115977081, 359248235, 2797172057, 4286173191, 872226585,
    1350237306, 934119933, 674723509, 1715358342, 277818845, 2541413995, 67627790,
    4246017227)
WEAPON_LEVEL_DEFAULT = 1


def patch_package_progress(document):
    """Give each ship module and weapon package a starting level."""
    progress = document.get("packageProgress")
    if not isinstance(progress, list):
        return 0
    changed = 0
    by_id = {}
    for entry in progress:
        if isinstance(entry, dict):
            by_id[entry.get("id32")] = entry
    for pid in WEAPON_PACKAGES:
        entry = by_id.get(pid)
        if entry is None:
            progress.append({"id32": pid, "level": WEAPON_LEVEL_DEFAULT,
                             "progress": 0, "sortOrder": 0, "claimedLevels": []})
            changed += 1
        elif (entry.get("level") or 0) < WEAPON_LEVEL_DEFAULT:
            entry["level"] = WEAPON_LEVEL_DEFAULT
            changed += 1
    for pid in SHIP_MODULE_PACKAGES:
        entry = by_id.get(pid)
        if entry is None:
            progress.append({"id32": pid, "level": SHIP_MODULE_MAX_LEVEL,
                             "progress": 0, "sortOrder": 0, "claimedLevels": []})
            changed += 1
        elif (entry.get("level") or 0) != SHIP_MODULE_MAX_LEVEL:
            entry["level"] = SHIP_MODULE_MAX_LEVEL
            entry["progress"] = 0
            changed += 1
    return changed


def rewrite_inventory(document, plan, weapon_ids=(), item_ids=None, attachment_ids=None,
                      stratagem_ids=(), warbond_items=(), local_ids=()):
    """Apply local unlock rows to the inventory response without changing requests."""
    def uint(value):
        return type(value) is int and 0 <= value <= 0xFFFFFFFF

    if not isinstance(plan, dict) or plan.get("enabled") is not True:
        return document
    if not isinstance(document, dict):
        raise InventorySchemaError()
    unlock_all = plan.get("unlockAllWeapons", False)
    unlock_stratagems = plan.get("unlockAllStratagems", False)
    unlock_everything = plan.get("unlockEverything", False)
    if type(unlock_all) is not bool or type(unlock_stratagems) is not bool or type(unlock_everything) is not bool:
        return document
    categories = plan.get("previewCategories", [])
    attachment_weapons = plan.get("attachmentUnlockWeapons", [])
    if not isinstance(categories, list) or len(categories) > len(PREVIEW_CATEGORIES) or not all(
            type(category) is int and category in PREVIEW_CATEGORIES for category in categories):
        return document
    if not isinstance(attachment_weapons, list) or len(attachment_weapons) > 128 or not all(
            map(item_id, attachment_weapons)):
        return document
    items, customized = document.get("items"), document.get("customization")
    added, overrides = (plan.get(key) for key in ("items", "customization"))
    if not all(isinstance(rows, list) and len(rows) <= 128 for rows in (added, overrides)):
        return document
    if not isinstance(items, list) or not all(isinstance(row, dict) and uint(row.get("mixId")) for row in items):
        raise InventorySchemaError()
    if not all(isinstance(row, dict) and uint(row.get("mixId")) and row["mixId"]
               and type(row.get("amount")) is int and row["amount"] == 1
               and type(row.get("isDiscovered")) is bool for row in added):
        return document
    fields = ("mixId32", "index", "activeIndex", "slots", "modes")
    for row in overrides:
        if not isinstance(row, dict) or not all(uint(row.get(key)) for key in fields[:3]) or not row["mixId32"]:
            return document
        for key, length in (("slots", 8), ("modes", 4)):
            values = row.get(key)
            if not isinstance(values, list) or len(values) != length or not all(map(uint, values)):
                return document
    changes = plan.get("attachmentChanges", [])
    if not isinstance(changes, list) or len(changes) > 128:
        return document
    swaps = {}
    for row in changes:
        if not isinstance(row, dict) or not all(uint(row.get(key)) and row[key]
                for key in ("weapon", "from", "to")) or row["from"] == row["to"]:
            return document
        # Saved preview files can be used before first opening the armory editor.
        alias = {1531812051: 3001259111}
        swaps.setdefault(row["weapon"], {})[alias.get(row["from"], row["from"])] = alias.get(row["to"], row["to"])
    result_items = list(items)
    owned = {row["mixId"] for row in result_items}

    def grant(mix_id):
        """Add a missing owned row; existing rows stay exactly as the game sent them.

        Real inventories only list owned items and every row carries
        ``isDiscovered: false``; rewriting existing rows to true makes the client
        drop the attachment buttons for every weapon.
        """
        if mix_id in owned:
            return
        owned.add(mix_id)
        result_items.append({"mixId": mix_id, "amount": 1, "isDiscovered": False})

    for row in added:
        grant(row["mixId"])
    for mix_id in local_ids:
        grant(mix_id)
    item_ids = item_ids or {}
    attachment_ids = attachment_ids or {}
    bulk = [item_ids.get(str(category), ()) for category in categories if category != 2]
    if unlock_all:
        bulk.extend((weapon_ids, item_ids.get("1", ())))
    if unlock_stratagems:
        # Every released stratagem is granted: catalogued licences, the ids the
        # item catalogue reports, and every warbond entry the game published.
        bulk.append(tuple(item_ids.get("11", ())) + tuple(stratagem_ids)
                    + tuple(warbond_items))
    if unlock_everything:
        bulk.extend((weapon_ids, tuple(item_ids.get("11", ())) + tuple(stratagem_ids)))
        bulk.extend(ids for category, ids in item_ids.items() if category not in ("2", "11", "18"))
        bulk.extend(attachment_ids.values())
        bulk.append(tuple(warbond_items))
        bulk.append(SHIP_MODULE_REQUIRED_ITEMS)
    if 2 in categories:
        bulk.extend(attachment_ids.values())
    else:
        bulk.extend(attachment_ids.get(str(weapon), ()) for weapon in attachment_weapons)
    for ids in bulk:
        for mix_id in ids:
            if item_id(mix_id):
                grant(mix_id)
    if not overrides and not swaps:
        return {**document, "items": result_items} if result_items != items else document
    if not isinstance(customized, list) or not all(
            isinstance(row, dict) and uint(row.get("mixId32")) and uint(row.get("index"))
            for row in customized):
        raise InventorySchemaError()
    replacements = {(row["mixId32"], row["index"]): {key: row[key] for key in fields}
                    for row in overrides}
    for entry in replacements.values():
        entry["slots"] = [3001259111 if v == 1531812051 else v for v in entry["slots"]]
    result_customized = []
    for row in customized:
        replacement = replacements.pop((row["mixId32"], row["index"]), None)
        result_customized.append({**row, **replacement} if replacement else row)
    result_customized.extend(replacements.values())
    for index, row in enumerate(result_customized):
        by_option = swaps.get(row["mixId32"])
        slots = row.get("slots")
        if by_option and isinstance(slots, list) and len(slots) == 8 and all(map(uint, slots)):
            # Match actual option IDs, never treat a data-table slot enum as an array index.
            result_customized[index] = {**row, "slots": [by_option.get(value, value) for value in slots]}
    if result_items == items and result_customized == customized:
        return document
    return {**document, "items": result_items, "customization": result_customized}


# ---------------------------------------------------------------------------
# Signed progression requests.
#
# Every call rebuilds the envelope the game uses: a rolling key derived from
# the request timestamp, compact JSON, and a SHA-256 digest mixed with the fixed
# salt below. Nothing is written outside the profile directory.
# ---------------------------------------------------------------------------
AGENT = "Stingray WIN64 : stingray:46805 437a3d445f9df7662b60086ac8ae3c65b5c95da6"
KEY_ID = "t8w6"
MAGIC = b"t8w6"
MURMUR_M = 0xC6A4A7935BD1E995
U64 = (1 << 64) - 1
MURMUR_SHIFT = 47
BUCKET_US = 30_000_000
ACTIVITY_IDS = {0: 0x7F8FCE26, 1: 0x0A2ECE4E, 2: 0x7549A744}
ACTIVITY_REWARD = {0: 10, 1: 6, 2: 10}
SETTLE_BADGES = ((0x2F3FB092, 1), (0x60D87AD4, 1))
SETTLE_BADGES_ALT = ((0x565F864C, 0x54),)
SETTLE_REWARD_BADGES = (0x34FFE656, 0xECD665AC, 0x44978A41, 0x59446738, 0xF9647C9C,
                        0x68339D7A, 0xE87C1E2D, 0x0656C265, 0xCB6BB863, 0x60D8DAD4,
                        0x8AC508A1)
SAMPLE_IDS = (0xEDF6EAF5, 0xB1ED1C41, 0xDAC0E9DB)
SIGNATURE_SALT = bytes.fromhex(
    "54925212c88f5d8114cad967978e75dc775cbe9ce7f2058ece1d8a29e39b80b4"
    "b938778da86f440d1bef0f4e53a836a07df038b154b664f30e0c41d2b5fe4a1"
    "b3b5741f0987b503afc40acf31571a7915ee991ee7310b2922855dea4d1c5701"
    "d55c26eda88e6065e2f9b114ef07ff322e95daa6f5cceba81b5c073d7ca20361"
    "b1c22e263140d0ba91f2e448e068ca478186640f26aec563872812826fa60bc6c"
    "018b12d2a83fee95c4d33e449ba235762ac66b8f4247ab96696d1b5dd802a4b4d"
    "1b20e464de04694a9652aaf17fcdc43c14033423d6afc593fb855a0496620796f"
    "752063616e207265616420746869732c20706c6561736520656d61696c20696c"
    "62623431636e6c406172726f776865616467732e636f6d406172726f77686561"
    "6467732e636f6d20736f20746861742077652063616e20666967757265206f75"
    "7420612062657474657220736563757269747920736f6c7574696f6e2e94ee11"
    "56a9f865caf6676c90010fc4f04ee215373eae9803cb6340084db246600df7a6c"
    "9345e2382bccae7722472560d20c45861a049bfed893428a734e0262cadbd49cf"
    "873974d6937fa3c8e5e622c0d4147155d44adbc1aa7e9208105b2bcfc79b4d7c"
    "7ec4e056b5240ea0ff0d0cbe749f3727754c2e165fb2b34d0fef1cc3a17ad07c"
    "7e69013f8179f4425dc59c589d94b5bfb655400751244353267cae9d15e9"
)
SETTLE_TEMPLATE = (
    '{"warSeasonId":801,"type":1,"isOperationOwner":true,"difficultyType":10,'
    '"planetIndex":268,"warTime":84865090,"race":2,"healthAtStartPlanet":2000000,'
    '"campaignId":51715,"objectives":[{"id":1204907413,"succeeded":true}],'
    '"operationId":2239,"missionId":"%s","territoryIndex":52,"missionIndex":0,'
    '"campaignWonAtStart":false,"missionSuccess":true,"badges":[%s],'
    '"participants":[{"extracted":true,"loadout":[%u,%u],"lootedItems":[%s],'
    '"platformAccountId":"%s","progressedPackages":%s}],"heavyLootedItems":[]}'
)


def murmur64a(data, seed):
    """MurmurHash64A body without finalisation."""
    h = seed & U64
    for index in range(len(data) // 8):
        k = int.from_bytes(data[index * 8:index * 8 + 8], "little")
        k = (k * MURMUR_M) & U64
        k ^= k >> MURMUR_SHIFT
        k = (k * MURMUR_M) & U64
        h = ((h ^ k) * MURMUR_M) & U64
    tail = data[len(data) // 8 * 8:]
    if tail:
        for index in range(len(tail) - 1, 0, -1):
            h ^= tail[index] << (8 * index)
        h = ((h ^ tail[0]) * MURMUR_M) & U64
    return h


def rolling_key(stamp, agent=AGENT):
    value = murmur64a(agent.encode("utf-8"), (len(agent) * MURMUR_M) & U64)
    for _ in range(2):
        value = (((value >> MURMUR_SHIFT) ^ value) * MURMUR_M) & U64
    mixed = (((value >> MURMUR_SHIFT) ^ value) * MURMUR_M) & U64
    return (((stamp // BUCKET_US) ^ mixed) * MURMUR_M) & U64


def sign_request(stamp, body, agent=AGENT):
    """Base64 SHA-256 over magic + key + XOR(body) + salt."""
    key = rolling_key(stamp, agent)
    stream = key.to_bytes(8, "little")
    mixed = bytes(byte ^ stream[index & 7] for index, byte in enumerate(body))
    return base64.b64encode(hashlib.sha256(MAGIC + stream + mixed + SIGNATURE_SALT).digest()).decode("ascii")


def request_headers(token, body, stamp=None, agent=AGENT):
    stamp = int(time.time() * 1e6) if stamp is None else stamp
    return {
        "User-Agent": agent,
        "Authorization": "session " + token,
        "Accept": "application/json",
        "Accept-Language": "cn",
        "Content-Type": "application/json",
        "ct": str(stamp),
        "Key_ID": KEY_ID,
        "X-Signature": sign_request(stamp, body, agent),
    }


def compact(document):
    return json.dumps(document, separators=(",", ":"), ensure_ascii=False).encode("utf-8")


def coin_body(mode, mission_id=None):
    raw = int.from_bytes(uuid.uuid4().bytes[:4], "little")
    other = int.from_bytes(uuid.uuid4().bytes[4:8], "little")
    seed = int(time.monotonic() * 1000) & 0xFFFFFFFF
    base = (other + seed + raw * 1000) & 0xFFFFFFFF
    unique = (base + ((base >> 10) * 0x44B83 >> 0x27) * -2_000_000_000 + 100_000_000) & 0xFFFFFFFF
    digest = murmur64a(uuid.uuid4().bytes, 0)
    obj = ((((digest ^ (digest >> MURMUR_SHIFT)) * MURMUR_M) & U64) >> 32) & 0xFFFFFFFF
    return {"uniqueId": unique, "activityId32": ACTIVITY_IDS[mode],
            "missionId": mission_id or str(uuid.uuid4()), "objectId": obj,
            "gmiStr": "", "participants": []}


def settle_body(account_id, mission_id, alt_badges=False, reward_badges=True,
                weapon_mix_id=0, weapon_factor=1, loadout_weapon=0, samples=(0, 0, 0)):
    badges = list(SETTLE_BADGES_ALT if alt_badges else SETTLE_BADGES)
    if reward_badges:
        badges.extend((mix_id, 100) for mix_id in SETTLE_REWARD_BADGES)
    looted = [{"mixId": mix_id, "amount": amount}
              for mix_id, amount in zip(SAMPLE_IDS, samples) if amount > 0]
    packages = [{"id32": weapon_mix_id, "factor": weapon_factor}] if reward_badges and weapon_mix_id else []
    document = SETTLE_TEMPLATE % (
        mission_id,
        ",".join(json.dumps({"id32": mix_id, "amount": amount}) for mix_id, amount in badges),
        loadout_weapon, loadout_weapon,
        ",".join(json.dumps(row) for row in looted),
        account_id,
        json.dumps(packages),
    )
    return json.loads(document)


def request_signed(token, path, body=None, method="POST", timeout=20):
    """Send one signed request; returns ``(status, text)``."""
    data = b"" if body is None else compact(body)
    headers = request_headers(token, data) if method == "POST" else {
        "User-Agent": AGENT, "Authorization": "session " + token,
        "Accept": "application/json", "Accept-Language": "cn",
    }
    request = urllib.request.Request("https://" + HOST + path, data=data or None,
                                     headers=headers, method=method)
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    try:
        with opener.open(request, timeout=timeout) as reply:
            return reply.status, reply.read(MAX_BODY).decode("utf-8", "replace")
    except urllib.error.HTTPError as error:
        return error.code, error.read(MAX_BODY).decode("utf-8", "replace")


class ApiOnlyRouter:
    """Loopback CONNECT dispatcher. Only the exact game API enters mitmproxy.

    PlayFab can use a local upstream CONNECT tunnel without TLS inspection.
    All other TLS connections remain direct. No destination data is persisted.
    """
    @staticmethod
    def login_route(value, api_port, router_port):
        if not value:
            return None
        from ipaddress import ip_address
        host, _, port = value.rpartition(":")
        addr = ip_address(host.removeprefix("[").removesuffix("]"))
        if not addr.is_loopback or not 0 < int(port) <= 65535 or int(port) in (api_port, router_port):
            raise ValueError("Invalid login route")
        return (str(addr), int(port))

    @staticmethod
    def login_host(host, port):
        return port == 443 and len(host) <= 253 and re.fullmatch(
            r"(?:[a-z0-9-]{1,63}\.)*playfab(?:api)?\.com", host.lower()) is not None

    def __init__(self, api_port):
        import socket
        import socketserver
        import select
        from threading import Thread
        class Handler(socketserver.BaseRequestHandler):
            def handle(self):
                upstream = None
                established = False
                try:
                    self.request.settimeout(10)
                    header = bytearray()
                    while b"\r\n\r\n" not in header:
                        part = self.request.recv(1)
                        if not part:
                            return
                        header.extend(part)
                        if len(header) > 16384:
                            return
                    first = bytes(header).split(b"\r\n", 1)[0].decode("ascii")
                    method, destination, version = first.split(" ")
                    if method == "CONNECT":
                        host, port = destination.rsplit(":", 1)
                        host = host.removeprefix("[").removesuffix("]")
                        port = int(port)
                    else:
                        from urllib.parse import urlsplit
                        url = urlsplit(destination)
                        if url.scheme != "http" or not url.hostname or url.username or url.password:
                            raise ValueError("absolute HTTP URL required")
                        host, port = url.hostname, url.port or 80
                    if not host or not 1 <= port <= 65535:
                        return
                    is_api = method == "CONNECT" and host.lower() == HOST and port == 443
                    relay = login_route and method == "CONNECT" and ApiOnlyRouter.login_host(host, port)
                    if is_api or relay:
                        endpoint = ("127.0.0.1", api_port) if is_api else login_route
                        upstream = socket.create_connection(endpoint, timeout=10)
                        name = HOST if is_api else host.lower()
                        # Rebuild the public CONNECT line only; don't forward
                        # Proxy-Authorization or unrelated client headers.
                        upstream.sendall(("CONNECT " + name + ":443 HTTP/1.1\r\nHost: " + name + ":443\r\n\r\n").encode("ascii"))
                    elif method == "CONNECT":
                        upstream = socket.create_connection((host, port), timeout=10)
                        self.request.sendall(b"HTTP/1.1 200 Connection established\r\n\r\n")
                    else:
                        upstream = socket.create_connection((host, port), timeout=10)
                        # Anti-cheat/update clients may use plain HTTP. Send
                        # origin-form requests directly, not through mitmproxy.
                        path = (url.path or "/") + ("?" + url.query if url.query else "")
                        lines = bytes(header).split(b"\r\n")[1:]
                        lines = [line for line in lines if line and not line.lower().startswith((b"proxy-authorization:", b"proxy-connection:", b"connection:"))]
                        upstream.sendall((method + " " + path + " " + version + "\r\n").encode("ascii") + b"\r\n".join(lines) + b"\r\nConnection: close\r\n\r\n")
                    established = True
                    self.request.settimeout(15);upstream.settimeout(15)
                    while True:
                        readable, _, _ = select.select([self.request, upstream], [], [], 300)
                        if not readable:
                            return
                        for source in readable:
                            chunk = source.recv(65536)
                            if not chunk:
                                return
                            (upstream if source is self.request else self.request).sendall(chunk)
                except (OSError, ValueError, UnicodeError):
                    if not established:
                        try:
                            self.request.sendall(b"HTTP/1.1 502 Bad Gateway\r\nConnection: close\r\nContent-Length: 0\r\n\r\n")
                        except OSError:
                            pass
                    return
                finally:
                    if upstream:
                        upstream.close()
        class Server(socketserver.ThreadingTCPServer):
            daemon_threads = True
            allow_reuse_address = False
        self.server = Server(("127.0.0.1", 0), Handler)
        self.port = self.server.server_address[1]
        try:
            login_route = self.login_route(os.environ.get("CPV_PLAYFAB_UPSTREAM"), api_port, self.port)
        except ValueError:
            self.server.server_close()
            raise
        self.thread = Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()

    def close(self):
        self.server.shutdown();self.server.server_close();self.thread.join(timeout=2)


class LocalRevocationService:
    """Serve only this session's CA-signed CRL on loopback, never files."""
    def __init__(self, certstore):
        from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
        from threading import Thread
        from cryptography import x509
        crl = certstore.default_crl

        class Handler(BaseHTTPRequestHandler):
            def do_GET(self):
                if self.path != "/ca.crl":
                    self.send_error(404)
                    return
                self.send_response(200)
                self.send_header("Content-Type", "application/pkix-crl")
                self.send_header("Content-Length", str(len(crl)))
                self.end_headers()
                self.wfile.write(crl)

            def log_message(self, *args):
                pass

        self.server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.server.daemon_threads = True
        self.url = "http://127.0.0.1:%s/ca.crl" % self.server.server_port
        try:
            entry = certstore.get_cert(HOST, [x509.DNSName(HOST)], crl_url=self.url)
            certstore.add_cert(entry, HOST)
            self.certificate = entry.cert.to_pem()
            self.thread = Thread(target=self.server.serve_forever, daemon=True)
            self.thread.start()
        except BaseException:
            self.server.server_close()
            raise

    def close(self):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join(timeout=2)


def normalize_targets(plan,generated=0):
    if plan.get("schema", 2) != 2:
        raise ValueError("不支持的方案版本")
    targets = plan.get("targets")
    if not isinstance(targets, list) or len(targets) > 64+generated:
        raise ValueError("方案最多包含 64 颗星球")
    result, seen = [], set()
    for raw in targets:
        if not isinstance(raw, dict):
            raise ValueError("星球配置无效")
        if type(raw.get("enabled", True)) is not bool:
            raise ValueError("星球开关必须是布尔值")
        if raw.get("enabled", True) is False:
            continue
        planet = raw.get("planet")
        if type(planet) is not int or not 0 <= planet <= 10000 or planet in seen:
            raise ValueError("星球索引无效或重复")
        seen.add(planet)
        effects = raw.get("effects")
        if effects is None:
            effects = plan.get("variants", {}).get(raw.get("variant"), [])
        if not isinstance(effects, list) or any(type(e) is not int or not 1 <= e <= 0x7fffffff for e in effects):
            raise ValueError("效果配置无效")
        effects = list(dict.fromkeys(effects))
        mode = raw.get("effect_mode", "append")
        if mode not in ("append", "replace"):
            raise ValueError("词条保存方式无效")
        excluded = raw.get("exclude_effects", [])
        if not isinstance(excluded, list) or any(type(e) is not int or not 1 <= e <= 0x7fffffff for e in excluded):
            raise ValueError("原生词条排除列表无效")
        excluded = sorted(set(excluded))
        if excluded and "effect_mode" in raw:
            raise ValueError("不能混用旧版排除列表和词条保存方式")
        if set(effects).intersection(excluded):
            raise ValueError("同一词条不能同时添加和排除")
        if len(effects) > 32:
            raise ValueError("每颗星球最多 32 个效果")
        explicit_effects = raw.get("explicit_effects", False)
        if type(explicit_effects) is not bool:
            raise ValueError("词条选择模式必须是布尔值")
        keys = raw.get('variant_groups', [])
        definitions = plan.get('variant_definitions', {})
        if not isinstance(keys, list) or len(keys) > 32 or not isinstance(definitions, dict):
            raise ValueError("变种组合无效")
        groups = {}
        for key in keys:
            members = definitions.get(key) if isinstance(key, str) else None
            if not isinstance(members, list) or not members or len(members) > 32:
                raise ValueError("变种组合未定义")
            for member in members:
                if (not isinstance(member, dict) or
                        any(type(member.get(k)) is not int for k in ('id', 'effectType', 'nameHash')) or
                        member['id'] not in effects or member['id'] in groups):
                    raise ValueError("变种组合成员无效或重复")
                groups[member['id']] = members
        owner, campaign_type = raw.get("owner", 0), raw.get("campaign_type", 0)
        campaign_race = raw.get("campaign_race", 0)
        if type(campaign_race) is not int or campaign_race not in (0, 1, 2, 3, 4):
            raise ValueError("作战敌人阵营无效")
        if type(owner) is not int or owner not in range(5) or type(campaign_type) is not int or campaign_type not in range(5):
            raise ValueError("阵营或战役类型无效")
        campaign = raw.get("campaign", False)
        if type(campaign) is not bool:
            raise ValueError("战役开关无效")
        force_open = raw.get('force_open', False)
        if type(force_open) is not bool:
            raise ValueError('强制开放开关必须为布尔值')
        campaign = campaign or force_open
        open_regions=raw.get('open_regions',False)
        if type(open_regions) is not bool:
            raise ValueError("分区开放开关必须为布尔值")
        initialize_regions=raw.get('initialize_regions',False)
        if type(initialize_regions) is not bool:
            raise ValueError("分区初始化开关必须为布尔值")
        if initialize_regions and (not campaign or campaign_race not in (2,3,4)):
            raise ValueError("初始化分区需要开启战役并明确选择作战敌人")
        defense = {key: raw.get(key, default) for key, default in (
            ('defense_source', -1), ('defense_level', 20), ('defense_hours', 48), ('defense_count', 38))}
        for key, low, high in (('defense_source', -1, 10000), ('defense_level', 1, 1000), ('defense_hours', 1, 168), ('defense_count', 1, 1000)):
            if type(defense[key]) is not int or not low <= defense[key] <= high:
                raise ValueError('防守战役参数无效：' + key)
        campaign_count = raw.get('campaign_count', 20)
        if type(campaign_count) is not int or not 1 <= campaign_count <= 1000:
            raise ValueError('作战数量无效')
        if campaign_type == 4:
            if not campaign or owner != 1 or campaign_race not in (2, 3, 4):
                raise ValueError('防守战役需要开启战役、超级地球归属和明确的敌人阵营')
            if defense['defense_source'] < 0 or defense['defense_source'] == planet:
                raise ValueError('请选择另一颗敌方星球作为进攻来源')
        dormant = raw.get('dormant', False)
        if type(dormant) is not bool:
            raise ValueError('休眠星开关必须为布尔值')
        position = None
        if dormant:
            raw_position = raw.get('position')
            if not isinstance(raw_position, dict):
                raise ValueError('休眠星需要坐标')
            position = {}
            for axis in ('x', 'y'):
                value = raw_position.get(axis)
                if type(value) not in (int, float) or not -2 <= value <= 2:
                    raise ValueError('休眠星坐标无效')
                position[axis] = float(value)
        result.append(dict(planet=planet, effects=effects, variant_members=groups,
                           effect_mode=mode, exclude_effects=excluded,
                           explicit_effects=explicit_effects or bool(groups) or "effect_mode" in raw,
                           owner=owner, campaign=campaign, force_open=force_open,
                           campaign_type=campaign_type, campaign_race=campaign_race,
                           open_regions=open_regions, initialize_regions=initialize_regions,
                           campaign_count=campaign_count, dormant=dormant, position=position, **defense))
    return result


class RegionAvailabilityError(ValueError):
    pass


def apply_defense(result, target, campaign, states):
    """Build the linked Status records together; never mutate an unrelated event."""
    import math
    now = result.get('time')
    if type(now) not in (int, float) or not math.isfinite(now) or now < 0:
        raise ValueError('防守战役缺少有效的战况时间')
    source = next((p for p in result['planetStatus'] if p['index'] == target['defense_source']), None)
    if source is None or source.get('owner') != target['campaign_race']:
        raise ValueError('进攻来源不在本次战况中，或其归属与所选敌人阵营不符')
    for name in ('planetAttacks', 'planetEvents', 'jointOperations'):
        if not isinstance(result.get(name), list) or any(not isinstance(row, dict) for row in result[name]):
            raise ValueError('防守战役响应结构不兼容：' + name)
    events, joints = result['planetEvents'], result['jointOperations']
    for row in events + joints:
        if type(row.get('id')) is not int or row['id'] < 0 or type(row.get('planetIndex')) is not int:
            raise ValueError('防守事件或联合作战编号不兼容')
    pid = target['planet']
    event = next((e for e in events if e['planetIndex'] == pid and e.get('eventType') == 1 and e.get('campaignId') == campaign['id']), None)
    if any(e['planetIndex'] == pid and e.get('eventType') == 1 and e is not event for e in events):
        raise ValueError('目标星球已有另一条防守事件，请选择其他星球或保留原生战役')
    signature = (campaign['id'], target['defense_source'], target['campaign_race'], target['defense_hours'])
    state = states.get(pid)
    used = {r['id'] for r in events + joints}
    if event is not None:
        eid = event['id']
        start, expire = event.get('startTime'), event.get('expireTime')
    elif state and state['signature'] == signature:
        eid, start, expire = state['id'], state['start'], state['expire']
        if eid in used:
            eid = max(used | {9100 + pid}) + 1
    else:
        eid = max(used | {9100 + pid}) + 1
        start, expire = now, now + target['defense_hours'] * 3600
    if eid >= 2**31 or any(type(t) not in (int, float) or not math.isfinite(t) for t in (start, expire)) or expire <= start:
        raise ValueError('防守战役编号或时间无效')
    if any(j['id'] == eid and j['planetIndex'] != pid for j in joints):
        raise ValueError('防守联合作战编号与其他星球冲突')
    edge = {'source': target['defense_source'], 'target': pid}
    if not any(a.get('source') == edge['source'] and a.get('target') == pid for a in result['planetAttacks']):
        result['planetAttacks'].append(edge)
    maximum = target['defense_level'] * 50000
    fields = dict(id=eid, planetIndex=pid, eventType=1, race=target['campaign_race'], health=maximum * 99 // 100,
                  maxHealth=maximum, startTime=start, expireTime=expire, campaignId=campaign['id'], jointOperationIds=[eid], potentialBuildUp=0)
    if event is None:
        events.append(fields)
    else:
        event.update(fields)
    joint = next((j for j in joints if j['id'] == eid), None)
    if joint is None:
        joints.append(dict(id=eid, planetIndex=pid, hqNodeIndex=2))
    campaign['count'] = target['defense_count']
    states[pid] = dict(signature=signature, id=eid, start=start, expire=expire)


def patch_planet_regions(regions, definitions, target, skipped):
    """Prepare one planet's rows before changing any of them."""
    planet = target['planet']
    if not isinstance(regions, list):
        raise RegionAvailabilityError('当前战况不包含有效分区列表')
    positions = {}
    for position, row in enumerate(regions):
        if not isinstance(row, dict):
            raise RegionAvailabilityError('原生分区结构不兼容')
        if row.get('planetIndex') != planet:
            continue
        index = row.get('regionIndex')
        if type(index) is not int or index < 0 or index in positions:
            raise RegionAvailabilityError('原生分区编号无效或重复')
        positions[index] = position

    replacements = {}
    additions = []
    if target['initialize_regions']:
        if definitions is None:
            raise RegionAvailabilityError('缺少当前战争及布局对应的原生分区定义')
        native = [row for row in definitions if isinstance(row, dict) and row.get('planetIndex') == planet]
        if not native:
            skipped.append((planet, '所选星球没有原生分区定义'))
        seen = set()
        for row in native:
            index, maximum = row.get('regionIndex'), row.get('maxHealth')
            if type(index) is not int or index < 0 or index in seen or type(maximum) is not int or maximum <= 1:
                raise RegionAvailabilityError('原生分区编号或生命值上限不兼容')
            seen.add(index)
            if index not in positions:
                additions.append(dict(planetIndex=planet, regionIndex=index, owner=target['campaign_race'],
                                      health=maximum//2, players=0, regerPerSecond=0,
                                      isAvailable=True, availabilityFactor=1))
                continue
            position = positions[index]
            original = regions[position]
            region = dict(original, owner=target['campaign_race'], isAvailable=True)
            factor = region.get('availabilityFactor')
            if type(factor) not in (int, float) or not math.isfinite(factor) or factor <= 0:
                region['availabilityFactor'] = 1
            health = region.get('health')
            if type(health) not in (int, float) or not math.isfinite(health) or not 0 < health <= maximum:
                region['health'] = maximum//2
            if region != original:
                replacements[position] = region

    if target['open_regions']:
        if not positions and not additions:
            skipped.append((planet, '所选星球缺少原生分区状态'))
        for position in positions.values():
            original = regions[position]
            region = replacements.get(position, original)
            factor = region.get('availabilityFactor')
            if type(region.get('isAvailable')) is not bool or type(factor) not in (int, float) or not math.isfinite(factor):
                raise RegionAvailabilityError('原生分区可用性字段不兼容，已保持原样')
            health = region.get('health')
            if type(health) in (int, float) and health <= 0:
                skipped.append((planet, '分区血量为 0，未开放'))
                continue
            if not region['isAvailable'] or factor <= 0:
                replacements[position] = dict(region, isAvailable=True, availabilityFactor=factor if factor > 0 else 1)
    for position, replacement in replacements.items():
        regions[position] = replacement
    regions.extend(additions)
    return len(replacements) + len(additions)


def enemy_for_plan(target, planet, campaigns, entries):
    for race in (target['campaign_race'], target['owner']):
        if race in (2, 3, 4):
            return race
    native = {c.get('race') for c in campaigns if c.get('planetIndex') == target['planet']
              and c.get('race') in (2, 3, 4)}
    if len(native) == 1:
        return next(iter(native))
    owner = planet.get('owner')
    if owner in (2, 3, 4):
        return owner
    effects = {NATIVE_ENEMY_EFFECTS[e['galacticEffectId']] for e in entries
               if e['index'] == target['planet'] and e['galacticEffectId'] in NATIVE_ENEMY_EFFECTS}
    return next(iter(effects)) if len(effects) == 1 else None


FRACTURED_EFFECTS = {1241: (71, 260372133), 1252: (71, 1664620687)}


def exclude_native_effects(target, pairs, allowed, effect_types, effect_hashes, recovery):
    """Compatibility for saved exclusion lists predating the mode selector."""
    planet = target['planet']
    removed = set()
    for eid in target['exclude_effects']:
        identity = ((effect_types or {}).get(eid), (effect_hashes or {}).get(eid))
        if (planet, eid) not in pairs:
            reason = 'absent_exclusions'
        elif (allowed is None or eid not in allowed or
              (eid in FRACTURED_EFFECTS and identity != FRACTURED_EFFECTS[eid])):
            reason = 'skipped_exclusions'
        else:
            removed.add((planet, eid))
            reason = 'excluded_effects'
        if recovery is not None:
            recovery.setdefault(reason, {}).setdefault(planet, []).append(eid)
    return removed


def resolve_effects(target, original, allowed, effect_types, effect_hashes, recovery):
    """Admit a selected group as a unit, counting retained native IDs first."""
    planet = target['planet']
    working = set(original)
    visited = set()
    accepted = set()
    for eid in target['effects']:
        if eid in visited:
            continue
        members = target['variant_members'].get(eid, [])
        ids = [row['id'] for row in members] or [eid]
        visited.update(ids)
        missing = [i for i in ids if allowed is None or i not in allowed]
        changed = [row['id'] for row in members if target['explicit_effects'] and row['id'] not in missing and
                   ((effect_types or {}).get(row['id']) != row['effectType'] or
                    (effect_hashes or {}).get(row['id']) != row['nameHash'])]
        if missing or changed:
            if recovery is None:
                raise ValueError("效果 #" + str((missing or changed)[0]) + " 不在本次战争目录中或定义不匹配，已保持原样")
            if missing:
                recovery.setdefault('unavailable_effects', {}).setdefault(planet, []).extend(missing)
            if changed:
                recovery.setdefault('changed_effects', {}).setdefault(planet, []).extend(changed)
            if members:
                recovery.setdefault('skipped_groups', {}).setdefault(planet, []).append(ids)
            continue
        if len(working.union(ids)) > 32 and not working.issuperset(ids):
            if recovery is None:
                raise ValueError("与原生词条合并后超过 32 个效果")
            recovery.setdefault('effect_overflow', {}).setdefault(planet, []).extend(ids)
            if members:
                recovery.setdefault('skipped_groups', {}).setdefault(planet, []).append(ids)
            continue
        working.update(ids)
        accepted.update(ids)
    return [eid for eid in target['effects'] if eid in accepted]


def active_maps(plan):
    return {t['planet']: t['atlas'] for t in plan.get('targets', [])
            if t.get('enabled', True) and t.get('atlas')}


def map_definitions(info, plan, terrain_ids=()):
    """Apply local definition overrides to an isolated copy of a WarInfo."""
    edits = active_maps(plan)
    if not edits or not isinstance(info, dict) or not isinstance(info.get('planetInfos'), list):
        return info
    out = copy.deepcopy(info)
    planets = {p['index']: p for p in out['planetInfos']}
    regions = out.setdefault('planetRegions', [])
    for pid, edit in edits.items():
        if edit.get('new'):
            if pid in planets or edit.get('terrain') not in WORLD_HASHES:
                continue
            source = next((p for p in planets.values() if p.get('settingsHash') == edit['terrain']), {})
            row = {k:source.get(k,0) for k in ('planetNameId32','planetBiomeId32','sector')}
            row.update(index=pid, initialOwner=1, maxHealth=1000000, disabled=False, waypoints=[])
            out['planetInfos'].append(row)
            planets[pid] = row
        if pid not in planets:
            continue
        p = planets[pid]
        if 'x' in edit:
            p['position'] = {'x': edit['x'], 'y': edit['y']}
        if (edit.get('new') or pid not in terrain_ids) and edit.get('terrain') in WORLD_HASHES:
            p['settingsHash'] = edit['terrain']
        for key in ('maxHealth', 'sector', 'waypoints'):
            if key in edit:
                p[key] = edit[key]
        if 'regions' in edit:
            if not all(r['settingsHash'] in REGION_HASHES for r in edit['regions']):
                raise ValueError('未知的城市或工厂模板')
            regions[:] = [r for r in regions if r['planetIndex'] != pid]
            for index, region in enumerate(edit['regions']):
                entry = {k: region[k] for k in ('settingsHash','maxHealth','flags','regionSize','damageMultiplier')}
                regions.append(dict(entry, planetIndex=pid, regionIndex=index))
    return out


def compact_worlds(info):
    result = {}
    for p in info.get('planetInfos', []):
        if isinstance(p,dict) and type(p.get('index')) is int:
            result[str(p['index'])] = {k:p[k] for k in ('position','maxHealth','waypoints','sector','settingsHash') if k in p}
            result[str(p['index'])]['regions'] = []
    for r in sorted(info.get('planetRegions',[]),key=lambda r:r.get('regionIndex',0)):
        if str(r['planetIndex']) in result:
            result[str(r['planetIndex'])]['regions'].append({k:r[k] for k in ('settingsHash','maxHealth','flags','regionSize','damageMultiplier') if k in r})
    return {'worlds':result}


def filter_events(doc, planets, blocked, options):
    # Split events by recipient sets. An empty index list means galaxy-wide,
    # so never turn a fully cancelled local event into an empty recipient list.
    all_blocked = set(options.get('blocked', []))
    moved = {}
    if 'globalEvents' in doc and isinstance(doc['globalEvents'],list):
        for event in doc['globalEvents']:
            indices = event.get('planetIndices') or sorted(planets)
            if not isinstance(event.get('effectIds'),list):
                continue
            keep = []
            for eid in event['effectIds']:
                if eid in all_blocked:
                    continue
                enabled = [pid for pid in indices if eid not in blocked.get(pid, ())]
                if len(enabled) == len(indices):
                    keep.append(eid)
                else:
                    existing = {(e['index'],e['galacticEffectId']) for e in doc['planetActiveEffects']}
                    for pid in enabled:
                        if pid not in planets:
                            continue
                        moved.setdefault(pid, {})[eid] = None
                        if (pid,eid) not in existing:
                            doc['planetActiveEffects'].append(dict(index=pid, galacticEffectId=eid))
                            existing.add((pid,eid))
            event['effectIds'] = keep
    if isinstance(doc.get('spaceStations'),list):
        stations = []
        for station in doc['spaceStations']:
            dis = blocked.get(station.get('planetIndex'),set()) | all_blocked
            if options.get('stationOff') or 1217 in dis:
                continue
            if isinstance(station.get('activeEffectIds'),list):
                station['activeEffectIds'] = [x for x in station['activeEffectIds'] if x not in dis]
            stations.append(station)
        doc['spaceStations'] = stations
    return moved


def event_rewards(doc, planets, mixes):
    """Reserve event and station grants without altering native event records."""
    rewards={}
    for key,field in (('globalEvents','effectIds'),('spaceStations','activeEffectIds')):
        for row in doc.get(key) or []:
            if not isinstance(row,dict) or not isinstance(row.get(field),list):
                continue
            values={mixes[e] for e in row[field] if type(e) is int and e in mixes}
            if not values:
                continue
            recipients=(row.get('planetIndices') or planets) if key=='globalEvents' else [row.get('planetIndex')]
            for pid in recipients:
                if type(pid) is int:
                    rewards.setdefault(pid,set()).update(values)
    return rewards


def distinct_rewards(ids, mixes, seen, pid, recovery):
    keep=[]
    for eid in ids:
        mix=mixes.get(eid)
        if mix and mix in seen:
            if recovery is not None:
                recovery.setdefault('duplicate_rewards',{}).setdefault(pid,[]).append(eid)
            continue
        if mix:
            seen.add(mix)
        keep.append(eid)
    return keep


def manual_effect(eid, options):
    # The opt-in covers ordinary IDs only. Never bypass registration or group checks.
    return (options.get('allowUnlisted') is True and type(eid) is int and
            0 < eid < TRIAL_BASE and eid not in EXTENDED and not ARCHIVE_BASE<=eid<ARCHIVE_END)


def rewrite_status(document, plan, allowed, campaign_ids=None, effect_types=None,
                   region_reference=None, defense_states=None, region_skips=None,
                   recovery=None, effect_hashes=None, reward_mix=None, planet_ids=()):
    options = plan.get('galaxy') or {}
    mixes={eid:spec[1] for eid,spec in EXTENDED.items()}
    mixes.update({eid:spec[1] for eid,spec in archive_extensions(plan)[0].items()})
    mixes.update(reward_mix or {})
    edits = active_maps(plan)
    if not options and not edits:
        return base_rewrite_status(document,plan,allowed,campaign_ids,effect_types,
                                     region_reference,defense_states,region_skips,recovery,effect_hashes,
                                     reward_mix=mixes, planet_ids=planet_ids)
    if not isinstance(document,dict) or not isinstance(document.get('planetStatus'),list) or not isinstance(document.get('planetActiveEffects'),list):
        raise ValueError('星图数据格式不兼容')
    doc = copy.deepcopy(document)
    working = copy.deepcopy(plan)
    info = region_reference or {}
    if not (info.get('warId') == doc.get('warId') and info.get('layoutVersion') == doc.get('layoutVersion')):
        info = {}
    worlds = {p['index']:p for p in info.get('planetInfos',[])}
    planets = {p['index']:p for p in doc['planetStatus']}
    targets = {r['planet']:r for r in working['targets'] if r.get('enabled', True)}
    auto_open = options.get('dormant',False)
    for pid, p in worlds.items():
        edit = edits.get(pid,{})
        if pid in planets or not (auto_open or edit.get('new') or edit.get('dormant')):
            continue
        if pid not in targets and any(t['planet']==pid for t in working['targets']):
            continue
        race = options.get('race',3)
        pos = p.get('position') or {'x':0,'y':0}
        if not any(pos.values()) and pid != 0 and 'x' not in edit:
            pos = dict(x=round(math.cos(pid*2.4)*.72,5),y=round(math.sin(pid*2.4)*.72,5))
        planet = dict(index=pid,position=pos,health=p.get('maxHealth',1000000),regenPerSecond=0,players=0,owner=race)
        doc['planetStatus'].append(planet)
        planets[pid] = planet
        if pid not in targets:
            targets[pid]=dict(planet=pid,effects=[],force_open=True,campaign_race=race)
            working['targets'].append(targets[pid])
    blocked={pid:set(e.get('blocked',[])) for pid,e in edits.items()}
    global_block=set(options.get('blocked',[]))
    if options.get('stationOff'):
        global_block.add(1217)
    ready_regions=set()
    for pid,edit in edits.items():
        if pid not in planets:
            continue
        row = planets[pid]
        if 'x' in edit:
            row['position'] = {'x':edit['x'],'y':edit['y']}
        if 'health' in edit or 'maxHealth' in edit:
            row['health']=min(edit.get('health',row.get('health',1)),worlds.get(pid,{}).get('maxHealth',2147483647))
        if 'regen' in edit:
            row['regenPerSecond']=edit['regen']
        if 'regions' in edit:
            definitions=sorted([r for r in info.get('planetRegions',[]) if r.get('planetIndex')==pid],
                               key=lambda r:r.get('regionIndex',0))
            if pid not in worlds or [r['settingsHash'] for r in definitions]!=[r['settingsHash'] for r in edit['regions']]:
                if recovery is not None:
                    recovery.setdefault('pending_regions',[]).append(pid)
                continue
            ready_regions.add(pid)
            doc['planetRegions']=[r for r in doc.get('planetRegions',[]) if r['planetIndex']!=pid]
            for i,reg in enumerate(edit['regions']):
                race=reg.get('owner') or targets[pid].get('campaign_race') or row.get('owner') or 1
                doc['planetRegions'].append(dict(planetIndex=pid,regionIndex=i,owner=race,
                    health=reg.get('health',reg['maxHealth']),regerPerSecond=reg.get('regen',0),
                    isAvailable=reg.get('isAvailable',True),availabilityFactor=reg.get('availabilityFactor',1),players=0))
    moved = {}
    if global_block or any(blocked.values()):
        moved = filter_events(doc, planets,blocked,options)
        doc['planetActiveEffects']=[r for r in doc['planetActiveEffects'] if
            r['galacticEffectId'] not in global_block and r['galacticEffectId'] not in blocked.get(r['index'],())]
    # Auto-open can exceed the stored 64-planet limit. Only the local generated
    # list is allowed to expand beyond it, never an imported target list.
    extra=len(working['targets'])-len(plan['targets'])
    out,changes=base_rewrite_status(doc,working,allowed,campaign_ids,effect_types,
                                    info or None,defense_states,region_skips,recovery,effect_hashes,
                                    generated=extra,reward_mix=mixes, planet_ids=planet_ids)
    for r in out.get('planetRegions',[]):
        if r['planetIndex'] not in ready_regions:
            continue
        regions=edits[r['planetIndex']]['regions']
        if 0<=r['regionIndex']<len(regions):
            spec=regions[r['regionIndex']]
            for key in ('owner','health','availabilityFactor','isAvailable'):
                if key in spec and not (key=='owner' and spec[key]==0):
                    r[key]=spec[key]
    current={pid:set() for pid in planets}
    for r in out['planetActiveEffects']:
        current.setdefault(r['index'],set()).add(r['galacticEffectId'])
    event_mix=event_rewards(out,planets,mixes)
    for pid in planets:
        replace = targets.get(pid,{}).get('effect_mode')=='replace'
        granted=event_mix.get(pid,set()) | {mixes[e] for e in current[pid] if e in mixes}
        # A local opt-out splits the event into planet rows. Replacement may
        # remove those rows, but its other recipients still inherit the trial.
        inherited = list(moved.get(pid, ())) if replace else []
        inherited.extend(options.get('effects', []))
        for eid in inherited:
            if replace and eid not in mixes and (effect_types or {}).get(eid)!=32:
                continue
            if eid in blocked.get(pid,()) or eid in global_block or eid in current[pid]:
                continue
            mix=mixes.get(eid)
            if mix and mix in granted:
                if recovery is not None:
                    recovery.setdefault('duplicate_rewards',{}).setdefault(pid,[]).append(eid)
                continue
            if (eid not in (allowed or ()) and not manual_effect(eid,options)) or len(current[pid])>=32:
                if recovery is not None:
                    recovery.setdefault('global_skipped',{}).setdefault(pid,[]).append(eid)
                continue
            current[pid].add(eid)
            if mix:
                granted.add(mix)
            out['planetActiveEffects'].append(dict(index=pid,galacticEffectId=eid))
    return out, max(changes,int(out!=document))


def public_effect(row):
    info = {k: row[k] for k in ("id", "effectType", "nameHash", "descriptionGamePlayShortHash")
            if type(row.get(k)) is int}
    # Weapon experimentation shares a title hash across different stratagems.
    # Keep only the public item reference needed for the catalog label.
    values = row.get("values")
    types = row.get("valueTypes")
    # Match the public WarSeason projection. Old caches omit the pair entirely.
    if (isinstance(values, list) and len(values) == 2
            and all(type(v) in (int, float) and -0x80000000 <= v <= 0xffffffff
                    and int(v) == v for v in values)):
        if info.get("effectType") == 32:
            info["grantParameter"] = int(values[1])
        else:
            info["identityValues"] = [int(v) for v in values]
        if types is not None:
            if (isinstance(types, list) and len(types) == 2
                    and all(type(v) is int and 0 <= v <= 0xffffffff for v in types)):
                info["identityTypes"] = types.copy()
            else:
                info["unreviewedParameters"] = True
    elif values is not None or types is not None:
        info["unreviewedParameters"] = True
    # Only the first slot identifies the item. Extra grant parameters can vary.
    if (info.get("effectType") == 32 and isinstance(values, list) and values
            and (types is None or (isinstance(types, list) and types
                 and type(types[0]) is int and types[0] == 4))):
        mix = values[0]
        if type(mix) in (int, float) and 0 < mix <= 0xffffffff and int(mix) == mix:
            info["stratagemMixId"] = int(mix)
    return info


def numeric_effects(rows, bindings):
    changed=0
    for row in rows:
        eid=row['id']
        if str(eid) not in bindings or eid not in NUMERIC:
            continue
        kind,slot,_,lo,hi,vt,name=NUMERIC[eid]
        value=bindings[str(eid)]
        if (row.get('effectType')==kind and row.get('nameHash')==name and type(value) is int and lo<=value<=hi
                and len(row.get('values',[]))>slot and len(row.get('valueTypes',[]))>slot
                and row['valueTypes'][slot]==vt):
            row['values'][slot]=value
            changed+=1
    return changed


def local_body(response,obj):
    response.content=json.dumps(obj,ensure_ascii=False,separators=(',',':')).encode()
    for h in ('etag','content-md5','last-modified','digest'):
        response.headers.pop(h,None)
    response.headers['cache-control']='no-store'


def base_rewrite_status(document, plan, allowed, campaign_ids=None, effect_types=None,
                   region_reference=None, defense_states=None,
                   region_skips=None, recovery=None, effect_hashes=None, generated=0,reward_mix=None, planet_ids=()):
    """Pure transformation; malformed/unknown schema must fail before mutation."""
    if not isinstance(document, dict):
        raise ValueError("战况响应不是对象，已保持原样")
    entries = document.get("planetActiveEffects")
    planets = document.get("planetStatus")
    if not isinstance(entries, list) or not isinstance(planets, list):
        raise ValueError("战况结构不兼容，已保持原样")
    if any(not isinstance(p, dict) or type(p.get("index")) is not int for p in planets):
        raise ValueError("星球条目结构不兼容，已保持原样")
    pairs = set()
    for entry in entries:
        if not isinstance(entry, dict) or type(entry.get("index")) is not int or type(entry.get("galacticEffectId")) is not int:
            raise ValueError("星球效果条目结构不兼容，已保持原样")
        pairs.add((entry["index"], entry["galacticEffectId"]))
    known_planets = {p["index"] for p in planets if isinstance(p, dict) and type(p.get("index")) is int}
    additions = []
    targets = normalize_targets(plan,generated)
    # Dormant planets: everything the war definition knows but this status does
    # not list has no star-map node and can never be entered. The plan can ask
    # for all of them to be opened at once (positions are derived from the id).
    options = plan.get("options") if isinstance(plan.get("options"), dict) else {}
    if options.get("openDormantPlanets") is True:
        owner = options.get("dormantOwner", 1)
        race = options.get("dormantRace", 3)
        known = {t["planet"] for t in targets}
        listed = {p["index"] for p in planets
                  if isinstance(p, dict) and type(p.get("index")) is int}
        # Planets that have a node and no campaign are visible but locked; open
        # them as well, otherwise only missing nodes would be added.
        active = {c["planetIndex"] for c in document.get("campaigns") or []
                  if isinstance(c, dict) and type(c.get("planetIndex")) is int}
        owners = {p["index"]: p.get("owner") for p in planets
                  if isinstance(p, dict) and type(p.get("index")) is int}
        defense_ready = all(isinstance(document.get(name), list)
                            for name in ("planetAttacks", "planetEvents", "jointOperations"))
        positions = {p["index"]: p.get("position") for p in planets
                     if isinstance(p, dict) and type(p.get("index")) is int
                     and isinstance(p.get("position"), dict)}
        native_planets = {
            row.get("planetIndex")
            for row in (region_reference.get("planetRegions")
                        if isinstance(region_reference, dict) else []) or []
            if isinstance(row, dict) and type(row.get("planetIndex")) is int
        }

        def sector_faction(index, synthetic_angle=None):
            """Three contiguous territories: Terminids top-right, Automatons
            top-left, Illuminate across the bottom half."""
            import math
            pos = positions.get(index)
            try:
                if pos is not None and "x" in pos and "y" in pos:
                    angle = math.atan2(float(pos["y"]), float(pos["x"]))
                else:
                    angle = synthetic_angle if synthetic_angle is not None else 0.0
            except (TypeError, ValueError):
                angle = 0.0
            degrees = (math.degrees(angle) + 360.0) % 360.0
            if degrees <= 90.0:
                return 2
            if degrees <= 180.0:
                return 3
            return 4

        for index in sorted(planet_ids):
            if index in known:
                continue
            if index in listed and index in active:
                continue
            angle = (index * 2.399963) % 6.283185
            radius = 0.45 + (index % 11) / 24.0
            if index == 0:
                # Super Earth itself: open it with a city campaign.
                targets.append({
                    "planet": 0, "effects": [], "owner": 0, "campaign": True,
                    "force_open": False, "campaign_type": 3,
                    "campaign_race": int(options.get("dormantRace", 3)),
                    "open_regions": False, "initialize_regions": False,
                    "campaign_count": 20, "defense_source": -1, "defense_level": 20,
                    "defense_hours": 48, "defense_count": 38,
                    "dormant": False,
                    "position": {"x": 0.0, "y": 0.0},
                })
                continue
            # Never recolour existing planets: keep their own faction. Only a
            # planet without a node gets the default owner when it is added.
            if index in listed:
                native = owners.get(index)
                if native in (2, 3, 4):
                    target_owner, target_race = 0, native
                    campaign_type, defense_source = (3 if index in native_planets else 0), -1
                elif defense_ready:
                    faction = sector_faction(index)
                    source = next(
                        (other for other, holder in owners.items()
                         if holder == faction and other != index), None)
                    if source is None:
                        continue
                    target_owner, target_race = 1, faction
                    campaign_type, defense_source = 4, source
                else:
                    continue
            else:
                faction = sector_faction(index, angle)
                target_owner, target_race = 1, faction
                campaign_type, defense_source = (3 if index in native_planets else 0), -1
            targets.append({
                "planet": index, "effects": [], "owner": target_owner, "campaign": True,
                "force_open": False, "campaign_type": campaign_type,
                "campaign_race": target_race,
                "open_regions": False, "initialize_regions": False,
                "campaign_count": 20, "defense_source": defense_source,
                "defense_level": 20,
                "defense_hours": 48, "defense_count": 38,
                "dormant": index not in listed, "effect_mode": "append",
                "exclude_effects": set(), "explicit_effects": False, "variant_members": {},
                "position": {"x": round(radius * __import__("math").cos(angle), 4),
                             "y": round(radius * __import__("math").sin(angle), 4)},
            })
    # Dormant planets: the star map only draws a node when planetStatus carries
    # it, so the node has to exist before effects and campaigns are validated.
    dormant_nodes = []
    for target in targets:
        if not target["dormant"] or target["planet"] in known_planets:
            continue
        position = target["position"]
        dormant_nodes.append({
            "index": target["planet"],
            "owner": target["owner"] or 2,
            "health": 1000000,
            "regenPerSecond": 4.1666665,
            "players": 0,
            "position": {"x": position["x"], "y": position["y"]},
        })
        known_planets.add(target["planet"])
    if dormant_nodes:
        planets = planets + dormant_nodes
        document = {**document, "planetStatus": planets}
    if recovery is not None:
        missing = [t['planet'] for t in targets if t['planet'] not in known_planets]
        if missing:
            recovery['missing_planets'] = missing
        targets = [t for t in targets if t['planet'] in known_planets]
    if recovery is None:
        target_owners = {t['planet']:t['owner'] for t in targets if t['owner']}
        for target in targets:
            if target['campaign_type'] == 4 and target['defense_source'] in target_owners and target_owners[target['defense_source']] != target['campaign_race']:
                raise ValueError('进攻来源的另一份方案会改变其阵营，请先解决冲突')
    # Old plans inferred partners from single IDs. Explicit plans already store
    # the IDs the user selected, and must not silently pick additional effects.
    if effect_types and allowed is not None:
        opts = plan.get('galaxy',{})
        edits = active_maps(plan)
        for target in targets:
            opt_in = opts.get('autoPairs') and target['effect_mode']=='append'
            if target['explicit_effects'] and not opt_in:
                continue
            table = EXTENDED_EFFECT_PAIRS if opt_in else EFFECT_PAIRS
            for tag, presence in table:
                if opt_in:
                    blocked=set(opts.get('blocked',[]))|set(edits.get(target['planet'],{}).get('blocked',[]))
                    if blocked.intersection((tag,presence)) or any(k in target['variant_members'] for k in (tag,presence)):
                        continue
                if tag in target['exclude_effects'] or presence in target['exclude_effects']:
                    continue
                if (tag in target['effects'] or presence in target['effects']) and effect_types.get(tag)==40 and effect_types.get(presence)==71 and tag in allowed and presence in allowed:
                    # Keep a legacy inferred pair together if native IDs leave
                    # space for only one more effect. No new hash requirement.
                    members = [{'id': tag}, {'id': presence}]
                    if opt_in:
                        members=[dict(id=k,effectType=effect_types[k],nameHash=(effect_hashes or {}).get(k)) for k in (tag,presence)]
                    for eid in (tag, presence):
                        target['variant_members'][eid] = members
                        if eid not in target['effects']:
                            target['effects'].append(eid)
    campaigns = document.get("campaigns", [])
    if any(t["campaign"] or t["owner"] or t["campaign_race"] for t in targets) and (not isinstance(campaigns, list) or any(not isinstance(c, dict) or type(c.get("id")) is not int or type(c.get("planetIndex")) is not int for c in campaigns)):
        raise ValueError("战役结构不兼容，已保持原样")
    mixes=reward_mix or {}
    event_mix=event_rewards(document,known_planets,mixes)
    options=plan.get('galaxy') or {}
    removed = set()
    for target in targets:
        planet = target["planet"]
        if planet not in known_planets:
            raise ValueError("星球 #"+str(planet)+" 不在本次战况中，已保持原样")
        granted=event_mix.get(planet,set()).copy()
        permitted=allowed
        if options.get('allowUnlisted') is True:
            permitted=set(allowed or ()) | {i for i in target['effects'] if
                manual_effect(i,options) and i not in target['variant_members']}
        if target['effect_mode'] == 'replace':
            # Resolve against an empty list before touching any original rows.
            # Never turn a pending catalog or a broken group into an accidental clear.
            selected = target['effects'] = distinct_rewards(target['effects'],mixes,granted,planet,recovery)
            resolved = resolve_effects(target, set(), permitted, effect_types, effect_hashes, recovery)
            if resolved != selected:
                if recovery is not None:
                    recovery.setdefault('deferred_replacements', {})[planet] = [
                        eid for eid in selected if eid not in resolved]
                continue
            if recovery is not None:
                recovery.setdefault('replaced_effects', {})[planet] = resolved
            replacement = [{"index": planet, "galacticEffectId": eid} for eid in resolved]
            current = [entry for entry in entries if entry['index'] == planet]
            if current != replacement:
                removed.update((planet, entry['galacticEffectId']) for entry in current)
                additions.extend(replacement)
            continue
        matches = exclude_native_effects(target, pairs, allowed, effect_types, effect_hashes, recovery)
        removed.update(matches)
        pairs.difference_update(matches)
        original = {eid for pid, eid in pairs if pid == planet}
        granted.update(mixes[e] for e in original if e in mixes)
        target['effects']=distinct_rewards(target['effects'],mixes,granted,planet,recovery)
        target['effects'] = resolve_effects(target, original, permitted, effect_types, effect_hashes, recovery)
        for effect in target["effects"]:
            if (planet, effect) not in pairs:
                additions.append({"index": planet, "galacticEffectId": effect})
                pairs.add((planet, effect))
    # Work on copies only: one bad target must never leave a partially changed body.
    result = copy.deepcopy(document)
    next_defense_states = copy.deepcopy(defense_states) if defense_states is not None else {}
    retained = [row for row in result["planetActiveEffects"]
                if (row["index"], row["galacticEffectId"]) not in removed]
    result["planetActiveEffects"] = retained + additions
    changes = len(entries) - len(retained) + len(additions)
    definitions = None
    if (isinstance(region_reference, dict)
            and region_reference.get('warId') == document.get('warId')
            and region_reference.get('layoutVersion') == document.get('layoutVersion')
            and isinstance(region_reference.get('planetRegions'), list)):
        definitions = region_reference['planetRegions']
    if recovery is not None and definitions is not None and 'planetRegions' not in result:
        result['planetRegions'] = []
    world_info = {}
    if definitions is not None and isinstance(region_reference.get('planetInfos'), list):
        world_info = {row['index']: row for row in region_reference['planetInfos']
                      if isinstance(row, dict) and type(row.get('index')) is int}
    native_planets = {row.get('planetIndex') for row in (definitions or [])
                      if isinstance(row, dict) and type(row.get('planetIndex')) is int}
    for target in targets:
        pid = target['planet']
        if recovery is not None and target['campaign']:
            planet = next(row for row in planets if row['index'] == pid)
            race = enemy_for_plan(target, planet, campaigns, entries)
            if target['force_open'] and target['campaign_type'] != 4:
                target['campaign_race'] = target['owner'] = race or 2
            elif not any(c['planetIndex'] == pid for c in campaigns):
                target['campaign_race'] = race or 2
            if target['campaign_type'] in (0, 3) and pid in native_planets:
                target['campaign_race'] = race or 2
                target['initialize_regions'] = True
        if target['initialize_regions'] or target['open_regions']:
            skipped = []
            try:
                changes += patch_planet_regions(result.get('planetRegions'), definitions, target, skipped)
            except RegionAvailabilityError as error:
                if recovery is None:
                    raise
                skipped = [(pid, str(error))]
            if region_skips is not None:
                region_skips.extend(skipped)
            if recovery is not None and target['initialize_regions'] and pid in native_planets and not skipped:
                recovery.setdefault('initialized', []).append(pid)
        if recovery is not None and target['campaign'] and target['campaign_type'] == 3:
            regions = result.get('planetRegions')
            planet = next(row for row in planets if row['index'] == pid)
            race = enemy_for_plan(target, planet, campaigns, entries)
            usable = isinstance(regions, list) and any(
                isinstance(row, dict) and row.get('planetIndex') == pid
                and row.get('owner') == race and row.get('isAvailable') is True
                and type(row.get('regionIndex')) is int
                and type(row.get('health')) in (int, float) and 0 < row['health'] < math.inf
                and type(row.get('availabilityFactor')) in (int, float)
                and 0 < row['availabilityFactor'] < math.inf for row in regions)
            if not usable:
                target['campaign_type'] = 0
                recovery.setdefault('campaign_fallbacks', {})[pid] = '分区不可用，改用常规解放'
    output_campaign_ids = campaign_ids
    campaign_ids = dict(campaign_ids) if campaign_ids is not None else {}
    used_ids = {c["id"] for c in campaigns} if any(t["campaign"] or t["owner"] for t in targets) else set()
    original_owners = {p['index']: p.get('owner') for p in planets}
    output_planets = {p['index']: p for p in result['planetStatus']}
    for target in targets:
        planet = output_planets[target['planet']]
        if target['owner'] and planet.get('owner') != target['owner']:
            planet['owner'] = target['owner']
            changes += 1
        if recovery is not None and target['force_open'] and target['campaign_type'] != 4:
            maximum = world_info.get(target['planet'], {}).get('maxHealth')
            health = planet.get('health')
            if type(maximum) is int and maximum > 1 and type(health) in (int, float) and health <= 0:
                planet['health'] = maximum//2
                changes += 1
    for target in targets:
        planet = output_planets[target['planet']]
        original_owner = original_owners[target['planet']]
        native_races = {NATIVE_ENEMY_EFFECTS[e['galacticEffectId']] for e in entries if e['index'] == target['planet'] and e['galacticEffectId'] in NATIVE_ENEMY_EFFECTS}
        inferred_race = original_owner if original_owner in (2, 3, 4) else next(iter(native_races)) if len(native_races) == 1 else 1
        requested_race = target['campaign_race'] or (target['owner'] if target['owner'] in (2, 3, 4) else 0)
        if requested_race:
            for campaign in result.get("campaigns", []):
                if campaign["planetIndex"] == target["planet"] and campaign.get("race") != requested_race:
                    campaign["race"] = requested_race
                    changes += 1
        if target["campaign"]:
            current = next((c for c in result.get("campaigns", []) if c["planetIndex"] == target["planet"]), None)
            if current is None:
                candidate = campaign_ids.get(target["planet"])
                if candidate is None or candidate in used_ids:
                    candidate = max(used_ids | {0}) + 1
                if candidate >= 2**31:
                    raise ValueError("无法分配实验性战役编号")
                campaign_ids[target["planet"]] = candidate
                used_ids.add(candidate)
                current = {"id": candidate, "planetIndex": target["planet"], "type": target["campaign_type"], "count": target["campaign_count"], "race": requested_race or inferred_race}
                result.setdefault("campaigns", []).append(current)
                changes += 1
            elif current.get("type") != target["campaign_type"]:
                current["type"] = target["campaign_type"]
                changes += 1
            if type(current.get('count')) is not int or current['count'] <= 0 or (
                    recovery is not None and (target['force_open'] or target['initialize_regions'])
                    and current['count'] < target['campaign_count']):
                current['count'] = target['campaign_count']
                changes += 1
            if requested_race and current.get("race") != requested_race:
                current["race"] = requested_race
                changes += 1
            if target['campaign_type'] == 4:
                before = copy.deepcopy(result)
                try:
                    apply_defense(result, target, current, next_defense_states)
                except ValueError as error:
                    if recovery is None:
                        raise
                    # An incompatible defense cannot make unrelated planets fail.
                    result.update(before)
                    output_planets = {p['index']: p for p in result['planetStatus']}
                    pid = target['planet']
                    existing = [c for c in campaigns if c['planetIndex'] == pid]
                    native_events = document.get('planetEvents')
                    has_native_defense = any(c.get('type') == 4 for c in existing) or (
                        isinstance(native_events, list) and any(
                            isinstance(e, dict) and e.get('planetIndex') == pid and e.get('eventType') == 1
                            for e in native_events))
                    if has_native_defense:
                        untouched = iter(copy.deepcopy(existing))
                        restored = []
                        for row in result['campaigns']:
                            if row['planetIndex'] != pid:
                                restored.append(row)
                                continue
                            original = next(untouched, None)
                            if original is not None:
                                restored.append(original)
                        result['campaigns'] = restored
                        if 'owner' in next(p for p in planets if p['index'] == pid):
                            output_planets[pid]['owner'] = original_owner
                        else:
                            output_planets[pid].pop('owner', None)
                        reason = '防守配置不可用，保留原生防守'
                    else:
                        for row in result['campaigns']:
                            if row['id'] == current['id']:
                                row.update(type=0, count=target['campaign_count'], race=target['campaign_race'])
                        output_planets[pid]['owner'] = target['campaign_race']
                        reason = '防守配置不可用，改用常规解放'
                    recovery.setdefault('campaign_fallbacks', {})[pid] = f'{reason}（{error}）'
                    changes += 1
                else:
                    changes += int(result != before)
    if defense_states is not None:
        defense_states.clear()
        defense_states.update(next_defense_states)
    if output_campaign_ids is not None:
        output_campaign_ids.clear()
        output_campaign_ids.update(campaign_ids)
    return result if changes else document, changes


class WarStatusAddon:
    def __init__(self):
        self.plan = None
        self.armory_weapons = {}
        self.armory_item_ids = {}
        self.armory_stratagems = set()
        self.armory_attachment_ids = {}
        self.warbond_items = {value for value in
                              json.loads(os.environ.get("CPV_WARBOND_FALLBACK", "[]"))
                              if item_id(value)}
        self.item_categories = json.loads(os.environ.get("CPV_ITEM_CATEGORIES", "{}"))
        # Fallback planet universe so dormant planets can open before the game
        # sends its own WarInfo response.
        self.planet_ids = {value for value in
                           json.loads(os.environ.get("CPV_PLANET_FALLBACK", "[]"))
                           if type(value) is int and value > 0}
        # planet_ids may already hold the fallback universe seeded above.
        if not hasattr(self, "planet_ids"):
            self.planet_ids = set()
        self.progression = {"responses": 0, "status": "waiting", "http_status": 0,
                            "added": 0, "warbonds": len(self.warbond_items)}
        self.inventory = {"responses": 0, "status": "waiting", "http_status": 0, "added": 0}
        self.item_catalog = {**self.inventory, "missing_templates": 0}
        self.local_permits = set()
        self.permit_catalog_seen = asyncio.Event()
        self.token = ""
        self.account_id = ""
        self.special_digest = None
        self.special_log = []
        self.special = {"token": False, "runs": 0, "action": "", "ok": False, "message": "尚未使用"}
        self.buzzard = BuzzardTrial()
        self.status_cache = None
        self.cache_hits=0
        self.terrain_hashes = frozenset(json.loads(os.environ.get("CPV_TERRAIN_HASHES", "[]")))
        self.terrain_report = {"status": "waiting"}
        self.allowed = None
        self.effect_types = {}
        self.effect_hashes = {}
        self.effect_report = {}
        self.rewrites = 0
        self.dormant = 0
        self.planets_opened = 0
        self.health_path = None
        self.plan_path = None
        self.plan_stamp = None
        self.plan_digest = None
        self.applied_plan_digest = None
        self.last_status_at = None
        self.poll_seconds = 300
        self.campaign_ids = {}
        self.defense_states = {}
        self.statuses = 0
        self.catalog_count = 0
        self.war_id = None
        self.region_reference = None
        self.region_reference_error = None
        self.region_reference_lock = asyncio.Lock()
        self.region_reference_retry = {}
        self.shutting_down = False
        self.ready = False
        self.revocation_service = None
        self.api_router = None
        self.last_message = "插件已加载，捕获尚未就绪"
        self.failures = {"client_tls": 0, "server_tls": 0, "connect": 0, "http": 0}
        self.connection = {"client_tls": 0, "server_tls": 0, "requests": 0, "responses": 0, "last_status": 0, "failure_kind": ""}

    def health(self, message):
        self.last_message = message
        if not self.health_path:
            return
        try:
            target = Path(self.health_path)
            temporary = target.with_suffix(".tmp")
            temporary.write_text(json.dumps({
                "message": message, "ready": self.ready,
                "router_port": self.api_router.port if self.api_router else 0,
                "failures": self.failures, "connection": self.connection, "inventory": self.inventory,
                "progression": self.progression, "planets": len(self.planet_ids),
                "dormant": self.dormant, "opened": self.planets_opened, "special": self.special,
                "item_catalog": self.item_catalog, "rewrites": self.rewrites, "statuses": self.statuses,
                "catalog_count": self.catalog_count, "war_id": self.war_id,
                "applied_plan_digest": self.applied_plan_digest, "effect_report": self.effect_report,
                "atlas_cache_hits": self.cache_hits,
                "last_status_at":self.last_status_at, "status_poll_seconds":self.poll_seconds,
                "extended_total":len(self.buzzard.extended),
                "extended_pending":sorted(self.buzzard.extensions-self.buzzard.available()
                                          -set.union(*self.buzzard.collisions.values())),
                "extended_collisions":sorted(set.union(*self.buzzard.collisions.values())),
                "extended_ready":len(self.buzzard.available()),
                "buzzard_trial": self.buzzard.report, "terrain": self.terrain_report, "updated": time.time(),
            }, ensure_ascii=False), encoding="utf-8")
            os.replace(temporary, target)
        except OSError:
            pass  # Diagnostics must not break forwarding.

    def load(self, loader):
        self.plan_path = Path(os.environ["CPV_WAR_PLAN"])
        self.armory_weapons = {item_id: (kind, model) for item_id, kind, model in
                               json.loads(os.environ.get("CPV_ARMORY_WEAPON_CATALOG", "[]"))}
        self.armory_item_ids = json.loads(os.environ.get("CPV_ARMORY_ITEM_IDS", "{}"))
        self.armory_stratagems = {value for value in
                                  json.loads(os.environ.get("CPV_ARMORY_STRATAGEMS", "[]"))
                                  if item_id(value)}
        self.armory_attachment_ids = json.loads(os.environ.get("CPV_ARMORY_ATTACHMENT_IDS", "{}"))
        self.plan = json.loads(self.plan_path.read_text(encoding="utf-8"))
        self.plan_digest = hashlib.sha256(self.plan_path.read_bytes()).hexdigest()
        normalize_targets(self.plan)
        self.plan_stamp = self.plan_path.stat().st_mtime_ns
        self.health_path = self.plan["health_path"]
        self.health("插件已加载，等待游戏获取效果目录")

    def snapshot(self, name, data):
        if self.health_path:
            target = Path(self.health_path).parent / name
            temporary = target.with_suffix(".tmp")
            try:
                temporary.write_text(json.dumps(data, ensure_ascii=False), encoding="utf-8")
                os.replace(temporary, target)
            except OSError:
                pass

    def reload_plan(self):
        if self.plan_path:
            raw = self.plan_path.read_bytes()
            digest = hashlib.sha256(raw).hexdigest()
            if digest == self.plan_digest:
                return
            candidate = json.loads(raw)
            normalize_targets(candidate)
            archive_extensions(candidate)
            self.plan = candidate
            self.effect_report = {}
            if self.plan.get('galaxy',{}).get('poll',300)==300:
                self.status_cache=None
            self.plan_stamp = self.plan_path.stat().st_mtime_ns
            self.plan_digest = digest
            self.health("方案已更新，等待下一次游戏战况刷新；当前地图和已生成作战可能仍使用缓存")

    def tick(self):
        # Shutdown is owned by this process' private profile directory, not a
        # network endpoint. Let the upstream core release its capture helper.
        if self.health_path and (Path(self.health_path).parent / "stop.request").exists() and not self.shutting_down:
            from mitmproxy import ctx
            self.shutting_down = True
            ctx.master.shutdown()
        if not self.shutting_down:
            try:
                self.reload_plan()
            except (ValueError, OSError) as error:
                self.health("新方案未通过校验，继续保留上次有效方案："+str(error)[:100])
            try:
                self.special_tick()
            except (OSError, ValueError, TypeError):
                pass  # A bad command file must never stall forwarding.

    def special_paths(self):
        if not self.plan_path:
            return None, None
        return (self.plan_path.parent / "special-command.json",
                self.plan_path.parent / "special-result.json")

    def special_write(self, result):
        _, path = self.special_paths()
        if path is None:
            return
        temporary = path.with_suffix(".tmp")
        try:
            temporary.write_text(json.dumps(result, ensure_ascii=False), encoding="utf-8")
            os.replace(temporary, path)
        except OSError:
            pass

    def special_log_write(self):
        """Keep the last 100 runs on disk so the page can show a history."""
        if not self.plan_path:
            return
        target = self.plan_path.parent / "special-log.json"
        temporary = target.with_suffix(".tmp")
        try:
            temporary.write_text(json.dumps({"entries": self.special_log[-100:]},
                                            ensure_ascii=False), encoding="utf-8")
            os.replace(temporary, target)
        except OSError:
            pass

    def special_record(self, action, ok, message):
        self.special_log.append({"time": time.strftime("%H:%M:%S"),
                                 "stamp": round(time.time(), 3),
                                 "action": str(action), "ok": ok is True,
                                 "message": str(message)[:200]})
        del self.special_log[:-100]
        self.special_log_write()

    def special_tick(self):
        """Run one queued command; the file digest makes repeats idempotent."""
        command_path, _ = self.special_paths()
        if command_path is None:
            return
        try:
            raw = command_path.read_bytes()
        except OSError:
            return
        digest = hashlib.sha256(raw).hexdigest()
        if digest == self.special_digest:
            return
        self.special_digest = digest
        try:
            command = json.loads(raw)
        except ValueError:
            self.special_write({"id": None, "ok": False, "message": "命令无法解析"})
            return
        if not isinstance(command, dict):
            return
        identifier, action = command.get("id"), command.get("action")
        params = command.get("params")
        if not isinstance(params, dict):
            params = {}
        try:
            loop = asyncio.get_running_loop()
        except RuntimeError:
            loop = None
        if loop is None:
            result = self.special_execute(action, params)
            result["id"] = identifier
            self.special_write(result)
            self.special_record(action, result.get("ok"), result.get("message", ""))
            return
        loop.create_task(self.special_dispatch(identifier, action, params))

    async def special_dispatch(self, identifier, action, params):
        loop = asyncio.get_running_loop()
        result = await loop.run_in_executor(None, self.special_execute, action, params)
        result["id"] = identifier
        self.special_write(result)
        self.special.update(token=bool(self.token), runs=self.special["runs"] + 1,
                            action=str(action), ok=result.get("ok") is True,
                            message=str(result.get("message", ""))[:160])
        self.special_record(action, result.get("ok"), result.get("message", ""))
        self.health(self.last_message)

    def special_execute(self, action, params):
        """Execute one special action; never raises, always returns a report."""
        if action == "status":
            return {"ok": True, "message": "状态已更新",
                    "result": {"token": bool(self.token), "account": self.account_id,
                               "runs": self.special["runs"]}}
        if not self.token:
            return {"ok": False, "message": "没有抓到游戏会话，请先启动代理并进入游戏"}
        try:
            if action == "coin":
                return self.special_coin(params)
            if action == "settle":
                return self.special_settle(params)
            if action == "identity":
                return self.special_identity()
        except (OSError, ValueError) as error:
            return {"ok": False, "message": type(error).__name__ + ": " + str(error)[:120]}
        return {"ok": False, "message": "未知操作"}

    def special_coin(self, params):
        mode = params.get("mode")
        count = params.get("count")
        gap = params.get("gap")
        if type(mode) is not int or mode not in ACTIVITY_IDS:
            return {"ok": False, "message": "币种无效"}
        if type(count) is not int or not 1 <= count <= 500:
            return {"ok": False, "message": "次数需在 1-500"}
        if type(gap) is not int or not 0 <= gap <= 60:
            return {"ok": False, "message": "间隔需在 0-60 秒"}
        statuses, rewards = [], 0
        for index in range(count):
            status, text = request_signed(self.token, "/api/Operation/Mission/ActivityV2", coin_body(mode))
            statuses.append(status)
            rewarded = status == 200 and '"rewards":[]' not in text
            if rewarded:
                rewards += 1
            self.special_record("coin", status == 200,
                                f"#{index + 1}/{count} HTTP {status}" + (" · 奖励" if rewarded else ""))
            if index + 1 < count and gap:
                time.sleep(gap)
            if self.shutting_down:
                break
        ok = bool(statuses) and statuses[-1] == 200
        return {"ok": ok, "message": f"完成 {len(statuses)} 次，奖励 {rewards} 次",
                "result": {"statuses": statuses[-20:], "rewards": rewards,
                           "amount": rewards * ACTIVITY_REWARD[mode]}}

    def special_settle(self, params):
        account = params.get("account") or self.account_id
        weapon = params.get("weapon")
        factor = params.get("factor")
        samples = params.get("samples")
        if not isinstance(account, str) or not account or len(account) > 64:
            return {"ok": False, "message": "缺少身份码，请先查询账号"}
        if weapon is not None and (type(weapon) is not int or not 1 <= weapon <= 0xFFFFFFFF):
            return {"ok": False, "message": "武器 ID 无效"}
        if type(factor) is not int or not 1 <= factor <= 100:
            return {"ok": False, "message": "倍率需在 1-100"}
        if samples is None:
            samples = (0, 0, 0)
        if (not isinstance(samples, (list, tuple)) or len(samples) != 3
                or not all(type(value) is int and 0 <= value <= 100 for value in samples)):
            return {"ok": False, "message": "样本数量无效"}
        body = settle_body(account, str(uuid.uuid4()),
                           alt_badges=params.get("alt_badges") is True,
                           reward_badges=params.get("reward_badges") is not False,
                           weapon_mix_id=weapon or 0, weapon_factor=factor,
                           loadout_weapon=weapon or 0, samples=tuple(samples))
        status, text = request_signed(self.token, "/api/Operation/Mission/end", body)
        return {"ok": status == 200, "message": f"结算 HTTP {status}",
                "result": {"status": status, "response": text[:400]}}

    def special_identity(self):
        status, text = request_signed(self.token, "/api/FriendsV2/FriendCode", method="GET")
        if status != 200:
            return {"ok": False, "message": f"好友码 HTTP {status}"}
        match = re.search(r'"friendCode":"([^"]+)"', text)
        if not match:
            return {"ok": False, "message": "响应里没有好友码"}
        code = match.group(1)
        status, text = request_signed(self.token, "/api/FriendsV2/FriendCode/" + code, method="GET")
        if status != 200:
            return {"ok": False, "message": f"身份 HTTP {status}"}
        account = re.search(r'"platformAccountId":"([^"]+)"', text)
        name = re.search(r'"name":"([^"]*)"', text)
        if not account:
            return {"ok": False, "message": "响应里没有身份码"}
        self.account_id = account.group(1)
        return {"ok": True, "message": "身份已获取",
                "result": {"code": code, "account": self.account_id,
                           "name": name.group(1) if name else ""}}

    def request(self, flow):
        request = flow.request
        if request.pretty_host.lower() == HOST:
            self.connection["requests"] += 1
            try:
                authorization = request.headers.get("authorization", "")
                if request.method != "CONNECT" and authorization.lower().startswith("session "):
                    token = authorization[8:].strip()
                    if token and token != self.token:
                        self.token = token
                        self.special["token"] = True
            except (AttributeError, TypeError, ValueError):
                pass  # Capture must never break forwarding.
        path = request.path.split('?', 1)[0]
        if request.method == 'GET' and request.pretty_host.lower() == HOST and (
                STATUS.fullmatch(path) or WAR_INFO.fullmatch(path) or path == "/api/WarSeason/GalacticWarEffects"
                or path.lower().removesuffix('/') in ARMORY_ENDPOINTS
                or path.lower().startswith(SEASON_PASS.lower()) or path.removesuffix('/') == PROGRESSION):
            if STATUS.fullmatch(path) and (self.plan or {}).get('galaxy',{}).get('poll',300)<300 and self.status_cache:
                key,stamp,raw=self.status_cache
                if request.path==key and time.monotonic()-stamp<300:
                    from mitmproxy import http
                    flow.response=http.Response.make(200,raw,{'content-type':'application/json','cache-control':'no-store'})
                    flow.metadata['cpv_cached']=True
                    self.cache_hits+=1
                    return
            # Request a full response for the public catalogs and locally previewed inventory.
            for name in list(request.headers):
                if name.lower() in ('if-none-match', 'if-modified-since'):
                    request.headers.pop(name, None)
            request.headers['cache-control']='no-cache'

    def running(self):
        import asyncio
        if os.environ.get("CPV_PREPARE_CA") == "1":
            from mitmproxy import ctx
            ctx.master.shutdown()
            return
        from mitmproxy import ctx
        self.revocation_service = LocalRevocationService(ctx.master.addons.get("tlsconfig").certstore)
        # Use the official custom-cert option so a later TLSConfig configure
        # event cannot replace our session certificate with one without a CDP.
        cert_path = self.plan_path.parent / "session-api-cert.pem"
        cert_path.write_bytes(self.revocation_service.certificate)
        ctx.options.update(certs=[HOST + "=" + str(cert_path)])
        if os.environ.get("CPV_WAR_MITM_PORT"):
            self.api_router = ApiOnlyRouter(int(os.environ["CPV_WAR_MITM_PORT"]))
        self.ready = True
        self.health("捕获服务已就绪，等待游戏连接")
        async def watch():
            ticks = 0
            while not self.shutting_down:
                self.tick()
                ticks += 1
                if ticks % 20 == 0:
                    self.health(self.last_message)
                await asyncio.sleep(0.25)
        asyncio.create_task(watch())

    def done(self):
        self.shutting_down = True
        self.ready = False
        if self.revocation_service:
            self.revocation_service.close()
            self.revocation_service = None
        if self.api_router:
            self.api_router.close()
            self.api_router = None

    @staticmethod
    def api_tls(data):
        context = getattr(data, "context", None)
        client = getattr(context, "client", None)
        server = getattr(context, "server", None)
        return getattr(client, "sni", None) == HOST or getattr(server, "sni", None) == HOST

    def tls_failed_client(self, data):
        if self.api_tls(data):
            self.failures["client_tls"] += 1
            self.connection["failure_kind"] = self.tls_failure_kind(data)
            self.health("游戏 API 的客户端 TLS 握手失败；当前用户信任 CA 不代表游戏的 TLS 后端接受该 CA")

    def tls_failed_server(self, data):
        if self.api_tls(data):
            self.failures["server_tls"] += 1
            self.connection["failure_kind"] = self.tls_failure_kind(data)
            self.health("游戏 API 的上游 TLS 握手失败；未关闭服务器证书验证，请检查上游代理或路由")

    @staticmethod
    def tls_failure_kind(data):
        # Persist only an allowlisted category, never the raw connection error:
        # third-party errors may include addresses, request URLs or credentials.
        context = getattr(data, "context", None)
        text = " ".join(str(getattr(getattr(context, side, None), "error", "") or "") for side in ("client", "server")).lower()
        for needles, category in ((["revocation", "revoked"], "吊销检查失败"), (["unknown ca", "certificate verify", "certificate_unknown", "unknown_ca"], "证书信任失败"), (["timeout", "timed out"], "连接超时"), (["protocol version", "no shared cipher"], "TLS 协议不兼容"), (["reset", "closed", "eof"], "对端断开连接")):
            if any(word in text for word in needles):
                return category
        return "TLS 握手失败（原因未分类）"

    def tls_established_client(self, data):
        if self.api_tls(data):
            self.connection["client_tls"] += 1
            self.health("游戏 API 的客户端 TLS 已连接，等待 API 响应")

    def tls_established_server(self, data):
        if self.api_tls(data):
            self.connection["server_tls"] += 1
            self.health("游戏 API 的上游 TLS 已连接，等待 API 响应")

    def server_connect_error(self, data):
        server = getattr(data, "server", None)
        address = getattr(server, "address", None)
        if getattr(server, "sni", None) == HOST or (address and address[0] == HOST):
            self.failures["connect"] += 1
            self.health("无法建立到游戏 API 的上游连接；请检查既有代理、TUN 或路由")

    def error(self, flow):
        request = getattr(flow, "request", None)
        if request and getattr(request, "pretty_host", "").lower() == HOST:
            self.failures["http"] += 1
            # Only fixed categories are retained. Do not expose full URLs,
            # request payloads or third-party error strings in diagnostics.
            text = str(getattr(getattr(flow, "error", None), "msg", "") or "").lower()
            kind = "HTTP 转发失败（原因未分类）"
            for words, label in ((["http/2", "http2", "stream reset"], "HTTP/2 流失败"), (["timeout", "timed out"], "请求超时"), (["certificate", "tls", "ssl"], "上游 TLS 失败"), (["reset", "closed", "eof", "disconnect"], "连接被对端关闭"), (["refused", "unreachable"], "上游不可达")):
                if any(word in text for word in words):
                    kind = label
                    break
            path = getattr(request, "path", "").split("?", 1)[0]
            category = "战况接口" if path.startswith("/api/WarSeason/") else "作战接口" if path.startswith("/api/Operation/") else "其他游戏 API"
            self.connection["failure_kind"] = kind
            self.connection["failed_endpoint"] = category
            version = getattr(request, "http_version", "")
            self.connection["failed_protocol"] = version if version in ("HTTP/1.0", "HTTP/1.1", "HTTP/2", "HTTP/3") else "未知"
            if request.method == "CONNECT":
                self.health("捕获到了既有 HTTP 代理的 CONNECT 隧道；透明捕获与现有代理链可能不兼容")
            else:
                self.health(category + "转发失败：" + kind + "。此前成功的响应不代表此请求成功。")

    def fetch_region_reference(self, war_id):
        # Public static endpoint only. No account headers, cookies or proxy loop.
        opener=urllib.request.build_opener(urllib.request.ProxyHandler({}))
        with opener.open("https://"+HOST+"/api/WarSeason/"+str(war_id)+"/WarInfo",timeout=3) as reply:
            raw=reply.read(MAX_BODY+1)
        if len(raw)>MAX_BODY:
            raise ValueError('原生分区定义响应过大')
        doc=json.loads(raw)
        if not isinstance(doc,dict) or doc.get('warId')!=war_id or not isinstance(doc.get('planetRegions'),list):
            raise ValueError('原生分区定义战争编号或结构不匹配')
        return doc

    async def response(self, flow):
        request=flow.request;response=flow.response
        path=request.path.split('?',1)[0]
        if request.method=='GET' and request.pretty_host.lower()==HOST and response.status_code==200 and STATUS.fullmatch(path):
            try:
                self.reload_plan()
                if any(t['initialize_regions'] or (t['campaign'] and t['campaign_type'] in (0, 3))
                       for t in normalize_targets(self.plan)):
                    raw=response.content
                    if raw is not None and len(raw)<=MAX_BODY:
                        document=json.loads(raw);war_id=int(path.split('/')[3])
                        if not isinstance(document,dict):
                            raise ValueError('战况不是对象')
                        layout = document.get('layoutVersion')
                        if type(layout) is int:
                            async with self.region_reference_lock:
                                key = (war_id, layout)
                                matches = (self.region_reference is not None
                                           and self.region_reference.get('warId') == war_id
                                           and self.region_reference.get('layoutVersion') == layout)
                                if not matches and time.monotonic() >= self.region_reference_retry.get(key, 0):
                                    self.region_reference_retry = {key: time.monotonic() + 15}
                                    reference = await asyncio.to_thread(self.fetch_region_reference, war_id)
                                    if reference.get('layoutVersion') != layout:
                                        raise ValueError('原生分区与战况布局不一致')
                                    self.region_reference = reference
                                    self.region_reference_error = None
                                    self.region_reference_retry.clear()
            except (ValueError,TypeError,KeyError,OSError) as error:
                self.region_reference_error=type(error).__name__
        # Concurrent startup requests can deliver inventory before the catalogue.
        # Never grant a pair until this session actually served its definition.
        if (request.method == "GET" and request.pretty_host.lower() == HOST
                and path.lower().rstrip('/') == INVENTORY.lower() and response.status_code == 200
                and not self.permit_catalog_seen.is_set()):
            plan, _ = self.read_preview_plan()
            if plan and plan.get("enabled") and plan.get("localPermits"):
                try:
                    await asyncio.wait_for(self.permit_catalog_seen.wait(), timeout=1.5)
                except asyncio.TimeoutError:
                    pass
        self.process_response(flow)

    def terrain(self, response, document, war_id):
        reference = terrain_reference(document, war_id)
        if reference:
            self.snapshot("terrain-reference.json", reference)
        plan = None
        if self.plan_path:
            try:
                with self.plan_path.with_name("terrain-plan.json").open("rb") as f:
                    raw = f.read(32769)
                plan = json.loads(raw) if len(raw) <= 32768 else False
            except FileNotFoundError:
                pass
            except (OSError, ValueError, RecursionError):
                plan = False
        changed, report = apply_terrain(document, reference, plan, self.terrain_hashes)
        if not reference:
            self.terrain_report = {"status": "incompatible", "http": 200}
            self.health("WarInfo 星球定义不兼容，保留原响应")
            return
        # Reserve dedicated targets even when stale: never silently fall back
        # to a different legacy map template after a layout change.
        reserved = set()
        if isinstance(plan, dict) and isinstance(plan.get("changes"), list):
            reserved = {r["targetIndex"] for r in plan["changes"]
                        if isinstance(r, dict) and type(r.get("targetIndex")) is int}
        edits = active_maps(self.plan or {})
        legacy = {i: e["terrain"] for i, e in edits.items() if "terrain" in e}
        if edits:
            changed = map_definitions(changed, self.plan, reserved)
        native = {row["index"]: row["settingsHash"] for row in reference["planetInfos"]}
        tracked = reserved.union(legacy)
        returned = {r["index"]: r["settingsHash"] for r in changed["planetInfos"]
                    if r["index"] in tracked}
        applied = {i: h for i, h in returned.items() if h != native.get(i)}
        if changed != document:
            local_body(response, changed)
            if edits:
                self.region_reference = changed
        report.update(http=200, warId=war_id, layoutVersion=reference["layoutVersion"],
                      original={i: native[i] for i in returned if i in native},
                      returned=returned, applied=applied,
                      ignoredAtlas={i: legacy[i] for i in reserved.intersection(legacy)})
        if report["status"] == "off" and applied:
            report["status"] = "local_response"
        self.terrain_report = report
        if report["status"] in ("invalid", "incompatible", "stale"):
            self.health("地形方案校验失败，已跳过地形切换。请刷新并核对战局和原地形")
        elif applied:
            self.health("已替换本机 WarInfo 地形哈希，请在新行动中确认地貌")
        else:
            self.health("已收到 WarInfo，未替换地形")

    def read_preview_plan(self):
        """Read the inventory plan; a missing file simply means no plan is stored."""
        if not self.plan_path:
            return None, "missing_plan"
        try:
            with self.plan_path.with_name("inventory-preview.json").open("rb") as config:
                raw_plan = config.read(65537)
        except FileNotFoundError:
            return None, "missing_plan"
        except OSError:
            return None, "invalid_plan"
        if len(raw_plan) > 65536:
            return None, "invalid_plan"
        try:
            plan = json.loads(raw_plan)
        except ValueError:
            return None, "invalid_plan"
        if not isinstance(plan, dict) or type(plan.get("enabled")) is not bool:
            return None, "invalid_plan"
        return plan, None

    def capture_season_pass(self, response):
        """Remember every warbond entry the game published, for the progression rewrite."""
        try:
            raw = response.content
            if raw is None or len(raw) > MAX_BODY:
                return
            document = json.loads(raw)
        except (ValueError, TypeError):
            return
        found = set()
        stack = [document]
        while stack:
            node = stack.pop()
            if isinstance(node, dict):
                for key, value in node.items():
                    if key in ("itemIds", "purchasedSeasonPassItems", "itemMixId") and \
                            isinstance(value, (int, list)):
                        values = value if isinstance(value, list) else [value]
                        found.update(v for v in values if item_id(v))
                    elif isinstance(value, (dict, list)):
                        stack.append(value)
            elif isinstance(node, list):
                stack.extend(node)
        if not found:
            return
        self.warbond_items |= found
        self.progression["warbonds"] = len(self.warbond_items)
        self.snapshot("warbond-items.json", {"updated": time.time(),
                                             "itemIds": sorted(self.warbond_items)})

    def apply_progression(self, response):
        """Claim every warbond entry: the armory reads ownership from this list."""
        plan, status = self.read_preview_plan()
        if plan is None or not plan["enabled"]:
            return status or "disabled"
        if not (plan.get("unlockAllStratagems") or plan.get("unlockEverything")):
            return "disabled"
        if not self.warbond_items:
            return "no_warbonds"
        try:
            raw = response.content
            if raw is None or len(raw) > MAX_BODY:
                return "unsupported_response"
            document = json.loads(raw)
        except (ValueError, TypeError):
            return "unsupported_response"
        if not isinstance(document, dict):
            return "unsupported_response"
        claimed = document.get("purchasedSeasonPassItems")
        if claimed is None:
            claimed = []
        if not isinstance(claimed, list):
            return "unsupported_response"
        have = {value for value in claimed if item_id(value)}
        missing = sorted(self.warbond_items - have)
        changed = len(missing)
        if plan.get("unlockEverything"):
            changed += patch_package_progress(document)
        if not changed:
            return "unchanged"
        if missing:
            document["purchasedSeasonPassItems"] = list(claimed) + missing
        response.content = json.dumps(document, separators=(",", ":")).encode("utf-8")
        for name in ("etag", "last-modified", "content-md5", "digest"):
            response.headers.pop(name, None)
        response.headers["cache-control"] = "no-store"
        self.progression["added"] = changed
        return "applied"

    def serve_local_permits(self, response, report):
        """Publish only validated pairs, without touching the persistent catalogue."""
        self.local_permits.clear()
        self.permit_catalog_seen.set()
        for key in ("localRegistered", "localBlocked", "localReplaced", "localState"):
            report.pop(key, None)
        plan, _ = self.read_preview_plan()
        try:
            bindings = checked_local_permits(plan)
            if not bindings:
                return
            report['localState'] = 'incompatible'
            if response.status_code != 200 or not response.content or len(response.content) > MAX_BODY:
                return
            doc = json.loads(response.content)
            rows = doc.get("items") if isinstance(doc, dict) else doc
            new, registered, blocked, replaced = append_local_permits(rows, bindings)
            if registered:
                changed = {**doc, "items": new} if isinstance(doc, dict) else new
                if len(json.dumps(changed, separators=(',', ':')).encode()) > MAX_BODY:
                    return
                local_body(response, changed)
                report["added"] += 2 * len(registered)
                report["status"] = "applied"
                self.local_permits = registered
            report.update(localRegistered=sorted(r[0] for r in registered),
                          localBlocked=blocked, localReplaced=replaced, localState="checked")
        except (ValueError, TypeError, RecursionError):
            report["localState"] = "invalid"

    def preview_armory(self, response, endpoint, report):
        plan, status = self.read_preview_plan()
        if plan is None and status == "invalid_plan":
            return status
        if plan is None or not plan["enabled"]:
            return status or "disabled"
        try:
            raw = response.content
            if raw is None or len(raw) > MAX_BODY:
                return "unsupported_response"
            original = json.loads(raw)
            if endpoint == "item_catalog":
                # Personal preview needs the item definition even in selected-only mode.
                # It never adds a planet effect or changes the user's saved rewards.
                if isinstance(plan.get('items'),list):
                    chosen={r['mixId'] for r in plan['items'] if isinstance(r,dict) and type(r.get('mixId')) is int}
                    self.buzzard.extensions.update(i for i in range(9001,9006) if EXTENDED[i][1] in chosen)
                rows = original.get("items") if isinstance(original, dict) else original
                items, attachments = progression_ids(rows)
                if items or attachments:
                    self.armory_item_ids = items
                    self.armory_attachment_ids = attachments
                    report["categories"] = {key: len(value) for key, value in items.items()}
                    report["permits"] = len(items.get("11", ()))
                    # Persist only ids and counts: the UI builds its armory list
                    # from whatever the game itself catalogued.
                    self.snapshot("item-catalog.json", {
                        "updated": time.time(),
                        "weapons": items.get("1", []),
                        "stratagems": sorted({i for i, _ in trial_items(rows)}),
                        "trialItems": trial_items(rows),
                        "licenseLinks": public_links(rows),
                        "categories": {key: len(value) for key, value in items.items()},
                    })
                changed_rows, report["missing_templates"] = rewrite_weapon_catalog(rows, plan, self.armory_weapons)
                injected = 0
                if plan.get("unlockAllStratagems") or plan.get("unlockEverything"):
                    changed_rows, injected = inject_catalog_rows(
                        changed_rows, self.warbond_items, self.item_categories)
                report["injected"] = injected
                if changed_rows is rows and not injected:
                    return "missing_template" if report["missing_templates"] else "unchanged"
                changed = {**original, "items": changed_rows} if isinstance(original, dict) else changed_rows
                added = len(changed_rows) - len(rows)
            else:
                wanted = checked_local_permits(plan)
                approved = [b for b in wanted if b in self.local_permits]
                local_ids = tuple(n for b in approved for n in b[2:])
                changed = rewrite_inventory(original, plan, self.armory_weapons,
                                            self.armory_item_ids, self.armory_attachment_ids,
                                            self.armory_stratagems, tuple(self.warbond_items), local_ids)
                if wanted:
                    held = {r.get('mixId') for r in changed.get('items', []) if isinstance(r, dict)}
                    report['localOwned'] = [b[0] for b in approved if b[2] in held and b[3] in held]
                    report['localWaiting'] = [b[0] for b in wanted if b not in self.local_permits]
                added = len(changed["items"]) - len(original["items"]) if changed is not original else 0
        except (ValueError, TypeError):
            return "unsupported_response"
        if changed is original:
            return "missing_template" if report.get("missing_templates") else "unchanged"
        response.content = json.dumps(changed, separators=(",", ":")).encode("utf-8")
        for name in ("etag", "last-modified", "content-md5", "digest"):
            response.headers.pop(name, None)
        response.headers["cache-control"] = "no-store"
        report["added"] = added
        return "applied"

    def process_response(self, flow):
        request, response = flow.request, flow.response
        path = request.path.split("?", 1)[0]
        war_info = WAR_INFO.fullmatch(path)
        if war_info and request.method == "GET" and request.pretty_host.lower() == HOST:
            # Reset before parsing so a failed refresh cannot report a previous success.
            self.terrain_report = {
                "status": {200: "incompatible", 304: "not_modified"}.get(response.status_code, "http_error"),
                "http": response.status_code,
            }
            if response.status_code == 304:
                self.health("WarInfo 返回 304，没有收到可替换的星球定义")
        if request.pretty_host.lower() == HOST:
            self.connection["responses"] += 1
            self.connection["last_status"] = int(response.status_code)
            if response.status_code >= 400:
                self.health("游戏 API 返回 HTTP " + str(int(response.status_code)) + "；未修改此响应")
        if request.method != "GET" or request.pretty_host.lower() != HOST:
            return
        if path.rstrip('/')=='/api/Configuration/GameClient' and response.status_code==200:
            interval=(self.plan or {}).get('galaxy',{}).get('poll',300)
            self.poll_seconds=300
            if interval in (15,30,60):
                try:
                    client=json.loads(response.content)
                    for entry in client.get('pollingConfiguration',[]):
                        if entry.get('id32')==1370749971 and type(entry.get('interval')) is int:
                            entry['interval']=interval
                            local_body(response,client)
                            self.poll_seconds=interval
                except (TypeError,AttributeError,ValueError):
                    pass
            return
        endpoint = ARMORY_ENDPOINTS.get(path.lower().removesuffix('/'))
        if path.lower().startswith(SEASON_PASS.lower()) and response.status_code == 200:
            # /api/SeasonPass and its per-warbond detail both publish item ids.
            if "/item/buy" not in path.lower():
                self.capture_season_pass(response)
            return
        if path.removesuffix('/') == PROGRESSION and response.status_code == 200:
            self.progression["responses"] += 1
            self.progression["http_status"] = int(response.status_code)
            self.progression["status"] = self.apply_progression(response)
            self.health(self.last_message)
            return
        is_gwe = path == "/api/WarSeason/GalacticWarEffects"
        if endpoint == "item_catalog" or is_gwe or STATUS.fullmatch(path):
            if self.plan_path and self.plan_path.is_file():
                try:
                    self.reload_plan()
                except (ValueError,OSError):
                    self.health("新方案未通过校验，继续使用上次有效方案")
            self.buzzard.refresh(self.plan_path)
            self.buzzard.sync_extended(self.plan or {})
        if is_gwe:
            self.buzzard.invalidate("effects")
            self.buzzard.official={}
        if is_gwe and (self.buzzard.types or self.buzzard.manual):
            # Do not retain a successful result across a failed catalog refresh.
            self.buzzard.report.update(effects="incompatible", status="waiting")
        if endpoint:
            report = self.item_catalog if endpoint == "item_catalog" else self.inventory
            report.update(responses=report["responses"] + 1, http_status=response.status_code, added=0)
            if endpoint == "inventory":
                report.pop('localOwned', None)
                report.pop('localWaiting', None)
            if endpoint == "item_catalog":
                report["missing_templates"] = 0
                if response.status_code==200:
                    try:
                        payload=json.loads(response.content)
                        items=payload.get('items',[]) if isinstance(payload,dict) else payload
                        snap={k:sorted({r['itemId'] for r in items if isinstance(r,dict)
                            and r.get('progressionCategory')==cat and type(r.get('itemId')) is int})
                            for k,cat in [('weapons',1),('stratagems',10)]}
                        snap['trialItems']=trial_items(items)
                        snap['licenseLinks']=public_links(items)
                        snap['updated']=time.time()
                        self.snapshot('item-catalog.json',snap)
                    except (ValueError,TypeError,RecursionError):
                        pass
            report["status"] = self.preview_armory(response, endpoint, report) if response.status_code == 200 else "http_error"
            if endpoint == "item_catalog":
                self.buzzard.catalog(response, "items")
                self.serve_local_permits(response, report)
            self.health(self.last_message)
            return
        if response.status_code != 200:
            return
        if path != "/api/WarSeason/GalacticWarEffects" and not STATUS.fullmatch(path) and not war_info:
            return
        try:
            if path == "/api/WarSeason/GalacticWarEffects":
                self.allowed = None
                self.effect_types = {}
                self.effect_hashes = {}
                self.effect_report = {}
                self.catalog_count = 0
            raw = response.content
            if raw is None or len(raw) > MAX_BODY:
                raise ValueError("响应为空或过大，已保持原样")
            document = json.loads(raw)
            if war_info:
                self.status_cache=None
                if not isinstance(document,dict):
                    raise ValueError("WarInfo 不是对象")
                war_id = int(war_info.group(1))
                regions=document.get('planetRegions',[])
                if not isinstance(regions,list):
                    raise ValueError("WarInfo 分区定义格式不兼容")
                fields=('planetIndex','regionIndex','settingsHash','maxHealth','regionSize','flags','damageMultiplier')
                self.snapshot('planet-region-definitions.json',{'war_id':war_id,'regions':[
                    {k:r[k] for k in fields if type(r.get(k)) in (int,float)} for r in regions if isinstance(r,dict)],'updated':time.time()})
                if document.get('warId') != war_id:
                    raise ValueError("WarInfo 战局编号不匹配")
                if self.plan_path and self.plan_path.is_file():
                    self.reload_plan()
                if type(document.get('layoutVersion')) is int:
                    self.region_reference = document
                    self.region_reference_error = None
                    self.region_reference_retry.clear()
                infos = document.get("planetInfos")
                if isinstance(infos, list):
                    observed = {row["index"] for row in infos
                                if isinstance(row, dict) and type(row.get("index")) is int}
                    if observed:
                        self.planet_ids = observed
                    self.snapshot("atlas-live.json", compact_worlds(document))
                self.terrain(response, document, war_id)
                return
            if path == "/api/WarSeason/GalacticWarEffects":
                rows = document.get("galacticEffects") if isinstance(document, dict) else document
                if not isinstance(rows, list) or not rows or any(not isinstance(r, dict) or type(r.get("id")) is not int for r in rows):
                    self.allowed = None
                    raise ValueError("效果目录结构不兼容，禁止改写")
                if any(r['id']<=0 or ('effectType' in r and (type(r['effectType']) is not int or r['effectType']<0)) for r in rows) or len({r['id'] for r in rows}) != len(rows):
                    raise ValueError("效果目录 ID 重复或类型无效，禁止改写")
                self.allowed = {r["id"] for r in rows}
                self.effect_types = {r['id']: r.get('effectType') for r in rows}
                self.effect_hashes = {r['id']: r['nameHash'] for r in rows if type(r.get('nameHash')) is int}
                self.catalog_count = len(rows)
                public = [public_effect(row) for row in rows]
                self.snapshot("catalog.json", {"effects": public, "updated": time.time()})
                # Only the client sees this overlay. Keep the original allowlist
                # and the stored effect catalog free of local trial IDs.
                bindings = (self.plan or {}).get('galaxy',{}).get('values',{})
                if numeric_effects(rows,bindings):
                    local_body(response,document)
                self.buzzard.catalog(response, "effects")
                self.buzzard.official={r['id']:r['stratagemMixId'] for r in public if 'stratagemMixId' in r}
                self.health("已收到本次效果目录，等待战况响应")
                return
            self.reload_plan()
            war_id = int(path.split("/")[3])
            if self.war_id is not None and self.war_id != war_id:
                self.campaign_ids.clear()
                self.defense_states.clear()
            self.war_id = war_id
            self.statuses += 1
            planets = document.get("planetStatus", []) if isinstance(document, dict) else []
            public = [{k: p[k] for k in ("index", "owner", "health", "players") if type(p.get(k)) in (int, float)} for p in planets if isinstance(p, dict) and type(p.get("index")) is int]
            region_error = None
            region_skips = []
            recovery = {}
            changed, count = rewrite_status(
                document, self.plan, ((self.allowed - self.buzzard.extended.keys()) | self.buzzard.available()) if self.allowed is not None else None, self.campaign_ids, self.effect_types,
                self.region_reference, self.defense_states, region_skips, recovery, self.effect_hashes,
                reward_mix=self.buzzard.official, planet_ids=self.planet_ids)
            # A locally replayed response must not advance the server timestamp.
            cached = bool(getattr(flow, 'metadata', {}).get('cpv_cached'))
            if not cached:
                events = document.get('globalEvents')
                stations = document.get('spaceStations', [])
                if isinstance(events, list) and isinstance(stations, list) and all(
                    isinstance(row, dict) and all(
                        isinstance(row.get(key, []), list) and all(type(v) is int for v in row.get(key, []))
                        for key in ('effectIds', 'planetIndices')
                    ) for row in events
                ) and all(
                    isinstance(row, dict) and type(row.get('planetIndex')) is int
                    and isinstance(row.get('activeEffectIds', []), list)
                    and all(type(v) is int for v in row.get('activeEffectIds', []))
                    for row in stations
                ):
                    self.snapshot('atlas-events.json', {
                        'warId': war_id, 'updated': time.time(),
                        'events': [{k: r.get(k, []) for k in ('effectIds', 'planetIndices')} for r in events],
                        'stations': [{'planetIndex':r['planetIndex'], 'activeEffectIds':r.get('activeEffectIds', [])}
                                     for r in stations],
                    })
                if (self.plan or {}).get('galaxy',{}).get('poll',300)<300:
                    self.status_cache=(request.path,time.monotonic(),raw)
            changed, trial_count = self.buzzard.overlay(changed)
            count += trial_count
            original = {}
            for entry in document['planetActiveEffects']:
                original.setdefault(entry['index'], set()).add(entry['galacticEffectId'])
            for row in public:
                row['originalEffects'] = sorted(original.get(row['index'], ()))
            if not cached:
                self.snapshot("planets.json", {"planets": public, "war_id": war_id, "updated": time.time()})
            self.effect_report = {k: recovery[k] for k in (
                'unavailable_effects', 'changed_effects', 'effect_overflow', 'skipped_groups',
                'excluded_effects', 'absent_exclusions', 'skipped_exclusions',
                'replaced_effects', 'deferred_replacements','global_skipped','duplicate_rewards'
            ) if recovery.get(k)}
            if recovery.get('pending_regions'):
                self.effect_report['pending_regions']={pid:[] for pid in recovery['pending_regions']}
            if region_skips:
                skipped = dict(region_skips)
                region_error = '；'.join('星球 #'+str(pid)+'：'+reason for pid, reason in sorted(skipped.items()))
            if count:
                try:
                    self.dormant = max(0, len(changed.get("planetStatus") or [])
                                       - len(document.get("planetStatus") or []))
                    self.planets_opened = max(0, len(changed.get("campaigns") or [])
                                              - len(document.get("campaigns") or []))
                except (TypeError, ValueError):
                    pass
                response.content = json.dumps(changed, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
                if trial_count or recovery.get('excluded_effects') or recovery.get('replaced_effects'):
                    response.headers["cache-control"] = "no-store"
                for header in ("etag", "content-md5", "digest"):
                    response.headers.pop(header, None)
                self.rewrites += 1
            target_ids = {t['planet'] for t in normalize_targets(self.plan)}
            # Optional diagnostics must tolerate missing/null metadata. They
            # must not turn a successfully rewritten response into an error.
            event_rows = document.get('planetEvents')
            event_rows = [e for e in event_rows if isinstance(e,dict)] if isinstance(event_rows,list) else []
            joint_rows = document.get('jointOperations')
            joint_rows = [e for e in joint_rows if isinstance(e,dict)] if isinstance(joint_rows,list) else []
            # Public structural diagnostics only, never Operation requests or accounts.
            self.snapshot('campaign-diagnostics.json', {'war_id': war_id, 'targets': [
                {'planet': pid,
                 'input_owner': next((p.get('owner') for p in document.get('planetStatus',[]) if p.get('index')==pid),None),
                 'output_owner': next((p.get('owner') for p in changed.get('planetStatus',[]) if p.get('index')==pid),None),
                 'server_campaigns': [{k:c[k] for k in ('id','planetIndex','type','count','race') if k in c}
                  for c in document.get('campaigns',[]) if c.get('planetIndex')==pid],
                 'server_effects': [e['galacticEffectId'] for e in document.get('planetActiveEffects',[]) if e.get('index')==pid],
                 'server_regions': [{k:r[k] for k in ('planetIndex','regionIndex','owner','health','isAvailable','availabilityFactor') if type(r.get(k)) in (int,float,bool)} for r in document.get('planetRegions',[]) if isinstance(r,dict) and r.get('planetIndex')==pid] if isinstance(document.get('planetRegions'),list) else [],
                 'output_regions': [{k:r[k] for k in ('planetIndex','regionIndex','owner','health','isAvailable','availabilityFactor') if type(r.get(k)) in (int,float,bool)} for r in changed.get('planetRegions',[]) if isinstance(r,dict) and r.get('planetIndex')==pid] if isinstance(changed.get('planetRegions'),list) else [],
                 'server_events': [{k:e[k] for k in ('id','planetIndex','eventType','campaignId','race','health','maxHealth','startTime','expireTime') if type(e.get(k)) in (int,float)}
                  for e in event_rows if e.get('planetIndex')==pid],
                 'server_joint_operations': [{k:e[k] for k in ('id','planetIndex','hqNodeIndex') if type(e.get(k)) is int}
                  for e in joint_rows if e.get('planetIndex')==pid],
                 'campaigns': [{k:c[k] for k in ('id','planetIndex','type','count','race') if k in c}
                  for c in changed.get('campaigns',[]) if c.get('planetIndex')==pid],
                 'effects': [e['galacticEffectId'] for e in changed.get('planetActiveEffects',[]) if e.get('index')==pid]}
                for pid in sorted(target_ids)],
                'server_schema':{name: sorted({key for row in document.get(name,[]) if isinstance(row,dict) for key in row}) for name in ('campaigns','planetEvents','jointOperations') if isinstance(document.get(name,[]),list)},
                'status_fields':sorted(document.keys()),
                'region_schemas':{name:sorted({key for row in rows if isinstance(row,dict) for key in row}) for name,rows in document.items() if 'region' in name.lower() and isinstance(rows,list)},
                'region_error':region_error, 'region_reference_error':self.region_reference_error,
                'initialized_region_planets':recovery.get('initialized', []),
                'campaign_fallbacks':recovery.get('campaign_fallbacks', {}),
                'missing_planets':recovery.get('missing_planets', []),
                'unavailable_effects':recovery.get('unavailable_effects', {}), **self.effect_report,
                'skipped_region_planets':sorted({pid for pid,_ in region_skips}), 'plan_digest':self.plan_digest, 'operation_generation_verified':False, 'updated': time.time()})
            self.applied_plan_digest = self.plan_digest
            self.last_status_at = time.time()
            notes = []
            if region_error:
                notes.append("分区实验未应用："+region_error)
            for pid, reason in recovery.get('campaign_fallbacks', {}).items():
                notes.append(f'星球 #{pid}：{reason}')
            if recovery.get('missing_planets'):
                notes.append('本次战况缺少星球：' + ', '.join(f'#{pid}' for pid in recovery['missing_planets']))
            if recovery.get('unavailable_effects'):
                notes.append('已跳过当前目录不支持的效果')
            if recovery.get('changed_effects'):
                notes.append('已跳过定义不匹配的变种')
            if recovery.get('effect_overflow'):
                notes.append('已跳过合并后超出 32 项的词条')
            self.health(("；".join(notes)+"；其余战役与效果已应用") if notes else "方案已应用到本次战况响应；已生成作战和局内效果仍需游戏验证")
        except (ValueError, KeyError, TypeError, UnicodeError, OSError) as error:
            self.health("校验未通过，响应保持原样："+str(error)[:140])


addons = [WarStatusAddon()]
