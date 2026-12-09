# FileDiver 战备资源复核

从 [8.0 可读战备表](stratagem-table-26926980.json) 的八个 Buzzard 攻击记录读取行内 `+152` 的 64 位值，再与 FileDiver 对 Steam build `26926980` 的归档枚举逐项比对。下表的八个归档都能找到，而且都包含对应音效及模型、动画、材质和粒子资源。

| TypeID | 归档哈希 | 音效资源名后缀 | 归档引用条目数 |
| ---: | --- | --- | ---: |
| 20 | `d9e955849d8c500e` | `wasp_cluster` | 34 |
| 46 | `07845048e3f5b64c` | `napalm` | 39 |
| 79 | `853468ecb8b2b3bd` | `carpet_bomb` | 38 |
| 109 | `ca0f147128f5889b` | `gunpods` | 34 |
| 115 | `106265968562bfab` | `wasp_cluster` | 37 |
| 125 | `20603956c12a6b3f` | `wasp_cluster` | 46 |
| 140 | `7765bd5fa929ac5d` | `wasp_cluster` | 32 |
| 156 | `a32d541a12c6af80` | `nuke` | 33 |

四个归档共用 `wasp_cluster` 音效，所以资源名不能单独用来识别战备。所有八行在战备表中都引用 REARM 155。归档检查证明资源存在，仍缺原生许可证、配装和实机调用证据。

直接按上述实体键搜索独立归档资源未命中。下节通过生成实体表核实实体与资源包的关联。FileDiver 的本次名称库覆盖 47.39%，按资源名搜索 Shredder 未命中。

复现时用 FileDiver 的 `--archives` 指定上述哈希，并按输出行尾的归档成员关系复核。枚举结果包含其他归档的文件，直接统计总行数会高估。

## 8.0 实体表与资源包

FileDiver 修订 `44ff783c26b70453b592949a099eedd9f7739699` 内嵌的 `generated_entities.dl_bin` 为 48,884,826 字节，SHA-256 为 `a668370512f18561f2dd20dc2d50f4b0d37972251f64a836b73f1b147d03fa97`。长度和指纹前缀与 26926980 清单一致。 [FileDiver 源码](https://github.com/xypwn/filediver/blob/44ff783c26b70453b592949a099eedd9f7739699/datalibrary/loadout_package_component.go) · [版本清单](https://github.com/deepseekv41flash/hd2-datamined/blob/878c28aa79e93b6c1175e7e0742e6f70ca28dfe1/refs/build.json)

| TypeID | 实体键 | GameObjectID | LoadoutPackage |
| ---: | --- | --- | --- |
| 20 | `c01bc29b92e204f2` | `503405c4` | `d9e955849d8c500e` |
| 46 | `96e9e6ec17c750d7` | `db125e48` | `07845048e3f5b64c` |
| 79 | `575428472b5e37f4` | `df9f610a` | `853468ecb8b2b3bd` |
| 109 | `39974f898014ebc4` | `583acc47` | `ca0f147128f5889b` |
| 115 | `cf16a8a87b80ceff` | `1779ab5d` | `106265968562bfab` |
| 125 | `867e6a333846323c` | `acb9974e` | `20603956c12a6b3f` |
| 140 | `568631a3df0cad8c` | `40458673` | `7765bd5fa929ac5d` |
| 156 | `58249e9455fd41fc` | `7089a764` | `a32d541a12c6af80` |

八条战备引用均在 `EntitySettingsHashmap` 中命中，每条均列出 22 个组件索引。FileDiver 将索引 `32` 解析为 `LoadoutPackageComponentData`，将 `326` 解析为 `EagleComponentData`。`ParseLoadoutPackageComponents()` 对八个键解析出的资源包与战备行 `+152` 和 Steam 归档一致。REARM 155 没有战备行实体引用，关联来自八条攻击的重新武装字段。

`LoadoutEntryComponentData` 的 205 个有效货架键未直接引用以上八个实体键，许可证和原生战备配装映射仍待核实。复现时按当前 typelib 读取 `0x4F2CF417` 块的 410 个 16 字节槽，只收集非零键且行索引小于 205 的记录。 [上游表结构](https://github.com/deepseekv41flash/hd2-datamined/blob/878c28aa79e93b6c1175e7e0742e6f70ca28dfe1/tools/loadout_entry.py)

用公开升级 CSV 的 12 个十六进制字段、行名及 FileDiver 8.0 typelib 重建 `generated_stratagem_upgrade_settings` 的可读字节。容器 `0x56E1C594` 有一组，元素 `0x6F0A448D` 行宽 64 字节。重建结果为 133 字节，SHA-256 为 `6632186bd3f3407422d20f63a0faecbaee3641aaffaf24d37b6080e38e6489a9`，前 16 个十六进制字符与 26926980 上游版本清单一致。唯一记录为 `AMMO RACK MOUNTED TURRET`，同表无 Buzzard 条目。 [升级字段导出](https://github.com/deepseekv41flash/hd2-datamined/blob/878c28aa79e93b6c1175e7e0742e6f70ca28dfe1/refs/exports/stratagem_upgrade_settings.md) · [版本清单](https://github.com/deepseekv41flash/hd2-datamined/blob/878c28aa79e93b6c1175e7e0742e6f70ca28dfe1/refs/build.json)

从本机 Steam 26926980 原始文件读取的升级表，与前述重建的 133 字节逐字节相同。同版独立资源依赖表的核对见下节。

在这份 `generated_entities.dl_bin` 中搜索两个已知 Shredder LocID 的 32 位小端表示，命中数均为 0。若名称通过其他字段或注册表绑定，还需要额外证据定位其实体。

补查该修订内嵌的全部 21 张生成表。每张表的解压长度和 SHA-256 前缀均与 26926980 清单匹配。搜索两个 LocID 的 32 位小端表示和 ASCII `shredder`，均未命中。这次范围覆盖上游清单的 21/56 张表，包含实体、实体增量、伤害及区域等表。其余表和间接引用仍待核实。

## 8.0 独立资源依赖

从 Steam 原始文件读取的 `generated_add_resource_dependencies` 为 196 字节，SHA-256 为 `f7be6620bc77a62b6ad6456ffccd0018680e9b7c1acaca0341cca9ee93a6b474`。FileDiver typelib 的容器 `0x06F9ABD0` 含动态数组，两组分别有三行和四行。元素类型 `0x1F0B6202` 行宽 16，`+0` 为 32 位键，`+8` 为 64 位实体增量哈希。

| 组 | 32 位键 | 实体增量哈希 | 同版被动表 `+48` 命中 |
| ---: | --- | --- | --- |
| 0 | `644f8a3b` | `0c06351be8570b01` | Integrated Explosives |
| 0 | `638b9586` | `62f8ee063e4a1ddc` | Adreno-Defibrillator |
| 0 | `d4051c83` | `08d993a66e16c02f` | Personal Shield |
| 1 | `6667bdaa` | `9c902c8afc0d102e` | — |
| 1 | `904f9ded` | `eb0eded67ea415cb` | — |
| 1 | `d4384ebe` | `4ca40323370fa18d` | — |
| 1 | `8e28d6fc` | `264a87d3aed1ecb0` | — |

七个 64 位值均为 FileDiver `ParseEntityDeltas` 可读取的 `ResourceID`，每个增量只修改 `ResourceDependencyComponentData`（组件索引 34）。该组件元素行宽 88 字节，`+0` 为十个 64 位值，`+80` 为独立的 64 位值。两个增量在 `+0` 写入粒子哈希；全部七个增量都在 `+80` 写入音效库哈希。FileDiver 在 Steam 8.0 归档找到九项资源。 [FileDiver 实体增量解析](https://github.com/xypwn/filediver/blob/44ff783c26b70453b592949a099eedd9f7739699/datalibrary/entity_deltas.go)

| 32 位键 | `+80` 音效库哈希 | 资源名或音效库 ID |
| --- | --- | --- |
| `644f8a3b` | `73c70badcb10ea0b` | `passive_armor_postmortem_explosion` |
| `638b9586` | `bb121a2d5802cd04` | `passive_armor_constitution` |
| `d4051c83` | `eb73b092c6bf160a` | `passive_armor_holtzman_shield`，Wwise ID `2405633414` |
| `6667bdaa` | `a8aee68881828f22` | `passive_booster_combatdrugs`，Wwise ID `2130147697` |
| `904f9ded` | `d86ffc47024214e5` | `passive_booster_hellpod_firebomb` |
| `d4384ebe` | `dd7b8b0f9fa6a6a3` | `passive_booster_hellpod_smokepods` |
| `8e28d6fc` | `737565290cf867c1` | `passive_booster_hellpod_stun` |

七个库名均可复算归档路径哈希和 Wwise ID。粒子 `89b5505e263b09ed` 与 `c4f07ca5bcbd52fd` 出现在爆炸设置表，后者可解析为 `illuminate_shield_tripod_break`。同版战备表中，七条增量与九个资源哈希的直接命中均为零。 [FileDiver Wwise 读取](https://github.com/xypwn/filediver/blob/44ff783c26b70453b592949a099eedd9f7739699/stingray/wwise/wwise.go)

从 Steam 8.0 的 3,597 个归档读取七个 `wwise_bank` 原始头，解出的版本均为 154。Personal Shield 对应增量 `08d993a66e16c02f` 写入的库 `2405633414` 位于归档 `e555687b0adbadd1`，有 13 个 HIRC Event。`packages/generated/deltas/booster_combat_drugs`（`1a9e1e280e0112d8`）的 32 字节资源列表只有音效库 `2130147697` 一个成员。该库有两个 HIRC Event（`1626303972`、`3755055384`），在 `content/audio/project.wwise_metadata` 和 `content/audio/custom.wwise_properties` 均可复核。对照的 `booster_fiery_drop`、`booster_smoke_pods`、`booster_shock_pods` 包也各只列出其对应的音效库。504 个 `wwise_dep` 路径中未提供这七个库名，因此用资源包成员和双哈希确认名称。 [FileDiver 音效路径读取](https://github.com/xypwn/filediver/blob/44ff783c26b70453b592949a099eedd9f7739699/hashes/generate/wwise/deps/deps.go) · [FileDiver 资源包读取](https://github.com/xypwn/filediver/blob/44ff783c26b70453b592949a099eedd9f7739699/stingray/package/package.go) · [Audiokinetic 名称哈希](https://github.com/audiokinetic/WwiseIncludes/blob/master/SDK/include/AK/SoundEngine/Common/AkSoundEngine.h)

对已校验的 56 张 8.0 生成表搜索第二组四个键的 32 位小端值，四个键各只命中独立资源依赖表。`d4051c83` 另有一个被动表命中，对应 Personal Shield。资源包已经明确两组音效归属，依赖键的运行时触发条件和 Buzzard 的原生配装仍待核实。

## 8.0 机载弹体与挂点

从同一 FileDiver 修订解压 `generated_projectile_settings.dl_bin`，得到 101,500 字节及 373 条 `ProjectileInfo`。SHA-256 为 `59fdb8e0ddb948790ad8ceb4e3178730fcebc3002c94c21ddbf06411b7e02719`，长度与指纹前缀均匹配 26926980 清单。八个攻击实体的 `EagleComponent` 与 `ProjectileWeaponComponent` 均能按 `ProjectileType` 唯一匹配该表。用同版飞鹰 500 千克炸弹（TypeID 3）验证两条字段路径。弹体显示名来自同版美英字符串。 [FileDiver 弹体武器结构](https://github.com/xypwn/filediver/blob/44ff783c26b70453b592949a099eedd9f7739699/datalibrary/projectile_weapon_component.go) · [版本清单](https://github.com/deepseekv41flash/hd2-datamined/blob/878c28aa79e93b6c1175e7e0742e6f70ca28dfe1/refs/build.json)

| 战备 TypeID | EagleComponent 弹体 | ProjectileWeaponComponent 弹体 |
| ---: | --- | --- |
| 3（对照） | 257 · 500kg Bomb | 17 · 23mm HE Cannon |
| 20 | 171 · 200kg Bomb | 17 · 23mm HE Cannon |
| 46 | 296 · 100kg Bomb | 17 · 23mm HE Cannon |
| 79 | 137 · 200kg Bomb | 17 · 23mm HE Cannon |
| 109 | 180 · 40mm APHE Cannon | 180 · 40mm APHE Cannon |
| 115 | 335 · 200kg Bomb | 17 · 23mm HE Cannon |
| 125 | 34 · 名称 LocID `3409522164` | 17 · 23mm HE Cannon |
| 140 | 331 · 200kg Bomb | 17 · 23mm HE Cannon |
| 156 | 105 · SEAF Artillery: Mini Nuke | 17 · 23mm HE Cannon |

TypeID 109 的两个 `MountInfo.Path` 分别为 `02dbec8850dc40ea`、`bc48b948a795e350`。两者都在生成实体表有效，均有弹体为 180 的 `ProjectileWeaponComponent`，各自的 `UnitPath` 为 `b35a4eb56e10a870`、`0a9dcfe3fbf0e52a`。其余七条 Buzzard 攻击使用同一挂点实体键 `ce2a6cc6652237ff`。

TypeID 125（Buzzard Pursuit Missile Strike）的弹体 34 中，模型字段为 0。该机体的 `EagleComponent +32` 字段含 `fbe953fa904e2385`，能查到同时具有 `UnitComponent` 与 `ExplosiveComponent` 的实体。该实体的 `UnitPath` 为 `71e52f800636b336`，用 FileDiver 在 Steam 8.0 的 125 归档 `20603956c12a6b3f` 中确认对应的 `content/fac_helldivers/vehicles/eagle/weapons/eagle_bomb.unit` 和同名 `.physics`。该模型也由六条其他 Buzzard 的弹体行及 500 千克炸弹对照共用。`+32` 的字段语义和实际触发条件仍待验证。 [FileDiver 实体模型结构](https://github.com/xypwn/filediver/blob/44ff783c26b70453b592949a099eedd9f7739699/datalibrary/unit_component.go)

复跑时用 `ParseTypeLib(nil)` 读取 8.0 的容器布局。每个组件先按 16 字节索引槽查实体键，再用同版行宽定位记录。`EagleComponent` 行宽 336，枚举在 `+24`。`ProjectileWeaponComponent` 行宽 616，枚举在 `+0`。`MountComponent` 行宽 128，前五个挂点在每个 24 字节 `MountInfo` 的 `+0`。`UnitComponent` 行宽 136，模型哈希在 `+0`。`ProjectileInfo` 行宽 272，枚举、名称 LocID、模型哈希分别在 `+0`、`+8`、`+128`。两个组件的弹体字段与弹体表键共用枚举类型 `0xA2B5F333`。该修订的 Go 批读会以 388 与 120 字节读取武器和挂点组件，逐行读取时须使用 typelib 的 616 与 128 字节行宽。

## 进度目录对照

同版 typelib 将战备行 `+136` 定义为 `uint64` 数组。从 167 条 8.0 战备记录读取实体引用，其中 158 条非空，156 条至少命中一个 `EntitySettingsHashmap` 实体键。整组引用在 205 个 `LoadoutEntryComponentData` 有效键中全部未命中，包含已有正常配装用法的飞鹰 500 千克炸弹、飞鹰空袭和轨道电磁炮。三个对照项的 `LoadoutPackage` 也和各自战备行 `+152` 一致。

战备行 `+4` 的 32 位数据 ID 可与进度目录 `progressionCategory=10` 子项的 `itemId` 对照。子项的 `parentId` 等于类别 11 许可证的 `mixId` 时，报告列出这条父子关联。用 8.0 战备表对照本机 HellForge 的 **25480438 历史进度目录**，105 个子项与 102 个许可证中，99 条 8.0 战备有子项命中，其中 97 条有明确的许可证父项。 [HellForge 战备目录实现](https://github.com/SkyeShade/HellForge/blob/a4dd089eb56cdd5cd96c3cefe6e80eba5848d6fa/src/HellForge.LocalBackend/RegisteredItems.cs)

| TypeID | 战备 | 数据 ID／目录 itemId | 历史子项 MixID | 历史许可证 MixID |
| ---: | --- | --- | ---: | ---: |
| 3 | 飞鹰 500 千克炸弹 | `0xF583B70B` | 1982351727 | 3977158988 |
| 19 | 飞鹰空袭 | `0x49CFDA04` | 700547364 | 2474408748 |
| 63 | 轨道电磁炮 | `0xA39552A5` | 2197477188 | 201738752 |
| 126 | 战旗 | `0x8703E7B7` | 1247082912 | 240614143 |

战旗另有一个无父项的子项 `mixId=2265180087`。报告保留这两个子项，只在 `licenseLinks` 列出有明确第 11 类父项的关联。已检查本机安装与归档会话的 20 份目录文件，内容共有两种。带 build 的是上述 25480438，随附目录没有 build 字段。两份都无九条 Buzzard 的直接匹配。CPV 的许可证字段继续留空，8.0 原生注册需要同版目录及可核验的配装映射。

复现时执行 `verify_stratagem_table.py <26926980 可读战备表> --progression-catalog <本地 item-catalog.json>`。报告记录目录声明的 build，区分子项和许可证，并保留同一 itemId 的所有不同子项 MixID。历史目录 SHA-256 为 `9a15d535539b942dbb81cd1af90529ffbc63350e34d9331ace43d9dad1066be4`。

2026-12-09 04:38:27 UTC 的官方 GalacticWarEffects 有 317 条定义，其中 88 条为类型 32，在 `valueType == 4` 的字段有 64 个不同引用，62 个直接命中历史目录。九个 Buzzard 稳定数据 ID 在 `values` 的直接命中数为零。 [官方 GalacticWarEffects](https://api.live.prod.thehelldiversgame.com/api/WarSeason/galacticwareffects)

用 HellForge 的 `WeaponChild` 计算验证历史目录中 102 对已有的配装子项和许可证父项，全部一致。以 8.0 的 167 个战备数据 ID 逐个核对官方词条中可同时找到的父子引用，只有 TypeID `63`（`0xA39552A5`）配成一对。官方 `1154` 引用其配装子项 `2197477188`，`1428` 引用其许可证父项 `201738752`。CPV 将 `1428` 显示为轨道炮攻击的许可证引用。`1426` 和 `1427` 的引用仍缺进度目录对应项，关联装备留待核实。 [HellForge 战备目录实现](https://github.com/SkyeShade/HellForge/blob/a4dd089eb56cdd5cd96c3cefe6e80eba5848d6fa/src/HellForge.LocalBackend/RegisteredItems.cs)

同批官方 Status 中只有 `1279` 这条类型 32 词条处于生效列表，位于星球 `82`。其配装子项与 8.0 的 M-102 快速侦察载具（TypeID `116`）对应。九个 Buzzard 均未配成官方词条父子对。只出现一端的父子关系与其他原生注册仍需同版进度目录核对。

## Shredder 的 8.0 描述 LocID

从 Steam build `26926980` 的 265 份 FileDiver 字符串导出中，Shredder 的两个名称和任务描述都在英文（美国）`0x9524ed24479d06f5` 和英文（英国）`0x43fe5f173e75974d` 命中。三条记录在已核对的简中和日文包里有键但内容为空。

| LocID | 本地化用途 |
| ---: | --- |
| `1559561860` | Shredder Missile Strike |
| `3081508762` | SHREDDER MISSILE STRIKE |
| `2659811575` | 描述任务期间配发 Tactical Micro-Nuclear Tracking 导弹战备 |

新描述 LocID 在 167 条同版战备定义、21 张经版本校验的 FileDiver 内嵌表和 315 条历史 GalacticWarEffects 快照中均没有直接引用。第三个 LocID 可在 CPV 军械库用于筛选只读条目。独立 TypeID、实体键、当版词条注册和配装仍待核实。

作为导弹名称对照，TypeID `125`（`BOMBER. CARPET (WASP)`）的名称 LocID `1753118391`、`3454572581` 和描述 LocID `1753524252` 均在同版美英及英英包命中，名称为 Buzzard Pursuit Missile Strike。该定义使用自己的本地化记录。

从本机 Steam 26926980 读取上游清单的 56 张可读生成表（合计 60,319,170 字节）。逐表校验同版长度和 SHA-256 前缀后，搜索 Shredder 的两个名称 LocID 与描述 LocID 的 32 位小端原值，以及不区分大小写的 ASCII 和 UTF-16LE `shredder`。五种查找均为零命中。独立身份与注册仍需能从任务或配装映射追溯的引用。 [版本清单](https://github.com/deepseekv41flash/hd2-datamined/blob/878c28aa79e93b6c1175e7e0742e6f70ca28dfe1/refs/build.json)

在 2026-12-09 04:38 UTC 取得的 317 条官方 GalacticWarEffects 中，Shredder 的两个名称 LocID、任务说明 LocID 与同包的轨道导弹说明 LocID 均无数值直接匹配。 [官方 GalacticWarEffects](https://api.live.prod.thehelldiversgame.com/api/WarSeason/galacticwareffects)

另用 FileDiver 读取 Steam 8.0 归档中 `level`、`package`、`unit`、`entity`、`prefab`、`lua`、`config`、`network_config`、`hash_lookup`、`wwise_metadata` 和 `wwise_properties` 的 main 数据，覆盖 14,842 个资源、289,184,481 字节。两个 Shredder 名称 LocID、任务说明与两笔相似导弹文本 LocID 均无 32 位小端命中。ASCII 和 UTF-16LE 的 `shredder` 及 `tactical micro-nuclear tracking` 也无命中。作对照的 ICBM 火箭模型哈希和 Solo Silo 配装包哈希分别有 73 和 9 个命中，ICBM 模型可追到 `gen_prime_launch_icbm_05` 等任务 stamp 的资源包。Shredder 的文本到实际配装仍需要独立映射证据。 [FileDiver 归档格式](https://github.com/xypwn/filediver/wiki/01-Basics-of-Helldivers-2%27s-game-files)

## Shredder 相似名称与资源

与 Shredder 相同的美英、英英字符串包还含一条轨道发射核导弹的说明（LocID `2904636966`）。另一对语言包含 `TACTICAL NUCLEAR STRIKE` 标题（`1247830276`）。两者的 32 位原值在同版 56 张表均为零命中，可作为本地化线索保留。一代的 Shredder 也使用 TMNT 名称，记录于此供对照。 [一代 Shredder 条目](https://helldivers.wiki.gg/wiki/Helldivers_1%3AShredder_Missile_Strike)

任务字符串包的 `Nuclear Missile` 标题（`4280970126`）在同版生成实体表正好有两处命中。FileDiver 从 56 字节的 `EncyclopediaEntryComponent` 读出两笔 `LocName`。再按相同实体键查询 `UnitComponent`，两个模型都能在同版 Steam 归档找到。

| 实体键 | 模型哈希 | 8.0 归档模型 |
| --- | --- | --- |
| `42786dc1dd1eacad` | `42786dc1dd1eacad` | `content/objectives/obj_common/icbm_silo/icbm_rocket.unit` |
| `7839be4ede24b92d` | `2be38fe39fcd117c` | `content/env_super_earth/tutorial/cryo_rocket/cryo_rocket_horde.unit` |

这两笔百科记录的描述字段均为零，生成实体表也未给这两个键配装包。同包的核导弹说明 LocID `3334983283` 在 56 张表直接命中数为零。 [FileDiver 百科字段](https://github.com/xypwn/filediver/blob/44ff783c26b70453b592949a099eedd9f7739699/datalibrary/encyclopedia_entry_component.go) · [FileDiver 模型字段](https://github.com/xypwn/filediver/blob/44ff783c26b70453b592949a099eedd9f7739699/datalibrary/unit_component.go)

再用两项具名导弹装备验证配装关联。`mini_missile_silo` 的包哈希 `2947afe42093062f` 同时命中实体 `de18775fa447a9bf` 的配装组件及 TypeID `98`（Solo Silo）战备行 `+152`。`laser_guided_missile_launcher` 的包哈希 `c0052e5b38e18c33` 命中实体 `5990123d142b16cb`，其百科名称 LocID `2008789512` 与 TypeID `6`（Commando）的名称字段一致。两项的说明都有内容相同、使用不同 LocID 的另一份本地化文本。Shredder 的任务配发身份、TypeID 和配装注册仍待确认。

## 7.1.1 与 8.0 的本地化对照

FileDiver 从本机留存的 7.1.1（25480438）归档导出十份同名字符串包，与 Steam 8.0（26926980）对应包对照。Shredder 的两个名称、任务配发说明和同包的轨道导弹说明 LocID `1559561860`、`3081508762`、`2659811575`、`2904636966` 均已出现在 7.1.1，美英与英英译文分别和 8.0 逐字相同。标题 `TACTICAL NUCLEAR STRIKE`（`1247830276`）出现在 8.0 已核对的配装包字符串，其 7.1.1 对应包未收录这个键。任务包的 `Nuclear Missile` 名称与说明（`4280970126`、`3334983283`）两版一致。 [7.1.1 版本记录](https://steamdb.info/patchnotes/25480438/) · [8.0 版本记录](https://steamdb.info/patchnotes/26926980/)

留存的 25480438 战备表可读长度为 80,280 字节，共 11 组、149 条定义，行宽 400 字节，SHA-256 为 `6908f0cef38b7c4868a79a256dc5c846bc2c43cccacb7a4be5650df68339b808`。上述四个 Shredder 相关 LocID 的原值和 ASCII `shredder` 在旧表均为零命中。8.0 的九个 Buzzard 稳定数据 ID 在旧表的匹配数也为零。作为新增条目的对照，46、79、109、125、155、156 的英文名称及描述在 8.0 有文本，留存的 7.1.1 同名英文字串包没有相同文本。

两版 `MISSIONS CLAN STATION. Nuke` 使用相同数据 ID `0x9EC3F5AA` 和五个 LocID，TypeID 从 7.1.1 的 `132` 变为 8.0 的 `147`。比对 LocID 时分别读取旧行 `+40` 与 8.0 行 `+24`。旧版只用于确认文字和编号沿革，当前配发及注册结论以 8.0 数据为准。
