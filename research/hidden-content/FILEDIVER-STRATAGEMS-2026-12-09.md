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

升级表来源处的原始可读文件仍待取得。独立的 `generated_add_resource_dependencies` 已有 8.0 的长度与结构记录（196 字节、两组、七行），各行的资源引用仍待核实。

在这份 `generated_entities.dl_bin` 中搜索两个已知 Shredder LocID 的 32 位小端表示，命中数均为 0。若名称通过其他字段或注册表绑定，还需要额外证据定位其实体。

补查该修订内嵌的全部 21 张生成表。每张表的解压长度和 SHA-256 前缀均与 26926980 清单匹配。搜索两个 LocID 的 32 位小端表示和 ASCII `shredder`，均未命中。这次范围覆盖上游清单的 21/56 张表，包含实体、实体增量、伤害及区域等表。其余表和间接引用仍待核实。

## 进度目录对照

同版 typelib 将战备行 `+136` 定义为 `uint64` 数组。从 167 条 8.0 战备记录读取实体引用，其中 158 条非空，156 条至少命中一个 `EntitySettingsHashmap` 实体键。整组引用在 205 个 `LoadoutEntryComponentData` 有效键中全部未命中，包含已有正常配装用法的飞鹰 500 千克炸弹、飞鹰空袭和轨道电磁炮。三个对照项的 `LoadoutPackage` 也和各自战备行 `+152` 一致。

战备行 `+4` 的 32 位数据 ID 可与进度目录 `progressionCategory=10` 的 `itemId` 对照。用 8.0 战备表对照本机 HellForge 的 **25480438 历史进度目录**，旧目录的类别 10 有 105 行，共命中 99 条 8.0 战备定义。三个对照项如下。

| TypeID | 战备 | 数据 ID／目录 itemId | 历史 mixId |
| ---: | --- | --- | ---: |
| 3 | 飞鹰 500 千克炸弹 | `0xF583B70B` | 1982351727 |
| 19 | 飞鹰空袭 | `0x49CFDA04` | 700547364 |
| 63 | 轨道电磁炮 | `0xA39552A5` | 2197477188 |

同一历史目录中，TypeID 126 的 `itemId=2265180087` 对应两个 `mixId`（1247082912、2265180087）。九条 Buzzard 的数据 ID 在该历史目录中的直接命中数为 0。CPV 继续将九条的许可证 MixID 留空。核实 8.0 的注册关系需要同版进度目录和可核验的配装映射。

复现时执行 `verify_stratagem_table.py <26926980 可读战备表> --progression-catalog <本地 item-catalog.json>`。报告记录目录声明的 build，并保留同一 itemId 的所有不同 mixId。本次历史目录 SHA-256 为 `9a15d535539b942dbb81cd1af90529ffbc63350e34d9331ace43d9dad1066be4`。

## Shredder 的 8.0 描述 LocID

从 Steam build `26926980` 的 265 份 FileDiver 字符串导出中，Shredder 的两个名称和任务描述都在英文（美国）`0x9524ed24479d06f5` 和英文（英国）`0x43fe5f173e75974d` 命中。三条记录在已核对的简中和日文包里有键但内容为空。

| LocID | 本地化用途 |
| ---: | --- |
| `1559561860` | Shredder Missile Strike |
| `3081508762` | SHREDDER MISSILE STRIKE |
| `2659811575` | 描述任务期间配发 Tactical Micro-Nuclear Tracking 导弹战备 |

新描述 LocID 在 167 条同版战备定义、21 张经版本校验的 FileDiver 内嵌表和 315 条历史 GalacticWarEffects 快照中均没有直接引用。第三个 LocID 可在 CPV 军械库用于筛选只读条目。独立 TypeID、实体键、当版词条注册和配装仍待核实。

作为导弹名称对照，TypeID `125`（`BOMBER. CARPET (WASP)`）的名称 LocID `1753118391`、`3454572581` 和描述 LocID `1753524252` 均在同版美英及英英包命中，名称为 Buzzard Pursuit Missile Strike。该定义使用自己的本地化记录。
