# 隐藏内容研究交接 · 26926980

目标是调查 CPV 隐藏生态（先针叶林）、Buzzard 秃鹫轰炸机和 Shredder Missile Strike 撕裂者。军械库的隐藏战备入口只供浏览。

## 已完成
- 核对 CPV 主分支的 WarInfo 处理、现有战备许可证目录与库存预览机制。
- 核对上游生态替换研究：绿洲、红色落叶林已由上游实机确认；针叶林未验证。
- 用上传的 SavedStratagem.csv 和新增实体哈希 CSV 运行审计：9 项 BOMBER、8 项有匹配实体、8 项关联 REARM 155；撕裂者两个 LocID 无直接命中。
- 5 个离线地形预览测试通过（合成样本，并非实机）：保持输入不变、拒绝错误 build、拒绝缺失哈希、拒绝歧义来源、拒绝缺失目标。
- Windows Steam 安装的 buildId 为 `26926980`，已找到并记录所需九张原始表的 SHA-256。当前星球表的可读版本仍待核验。见 [Windows 复核记录](WINDOWS-REVIEW-2026-12-09.md)。

## 复现
在仓库根目录运行：
```
python research/hidden-content/hidden_content_audit.py <ID数据8.0.0.zip> <新增实体哈希-8.0.csv>
python -m unittest discover -s research/hidden-content -v
```
审计结果见 audit-26926980.json。64 位实体哈希保留为十进制字符串，避免 JS 精度丢失。未知许可证与地形哈希保留 null。脚本按本次已知 build 编写，输入来源和版本需人工核对。

## 隐藏地形
FileDiver 已核对 Steam 8.0 归档和 26926980 可读星球表。PINE TAR 在表内绑定 `planet_277` 和 `settingsHash=2994862260`。见 [PINE TAR · Steam build 26926980](PINE-TAR-26926980.md)。

旧版数据表候选：WORTHY I、PINE TAR、SUPERIORIA LV、AQUILA XXXII、FAMILY-FRIEND、NASCENCE、LYNX LYNX、CIVILITY、PENNYBRIDGE，另有基础模板。PlanetType=15，forest_coniferous_base，region_coniferous。旧版行号不能当作当前游戏索引。
上游证据：WarInfo planetInfos 的 settingsHash 是内容身份，换地形也可能换名字及固有天气。CPV 当前只读 WarInfo 作分区参考；后续先建立真实来源目录，再做配置、UI 与离线代理 fixture 集成。不要把模拟哈希当成游戏哈希。

用 FileDiver build `26926980` 的 373044 字节可读表生成目录、查找针叶林，并对本地 WarInfo 查看原哈希和候选哈希。工具校验完整 SHA-256。LocID 文件和 WarInfo 均为可选。提供 WarInfo 时，索引由其哈希关联，表行号仅用于定位原始数据。筛选结果中的「不在快照」仅表示该快照没有该哈希。

```powershell
python research/hidden-content/terrain_catalog.py <planet_data> --locids <names.json>
python research/hidden-content/terrain_catalog.py <planet_data> --planet-type 15 --query coniferous
python research/hidden-content/terrain_catalog.py <planet_data> --warinfo <WarInfo.json> --preview <目标索引> <来源哈希>
```

生成器和预览仅输出 JSON。真实版本的 438 行、632 字节行大小及 3504 字节表尾已与上游结构目录交叉核对，并已导出完整目录。合成测试覆盖指纹拒绝、来源唯一性、搜索、快照索引及保留原始输入。 [26926980 结构目录](https://github.com/deepseekv41flash/hd2-datamined/blob/master/exports/tables-map-26926980.json)

用 `--rehearse <plan.json>` 对本地 WarInfo 演练地形配置和回滚。配置的 build、warId、layoutVersion 和目标原哈希必须与输入对应。复制快照后按星图索引替换指定哈希，再回滚并比较整份快照的数据。命令输出变更记录和回滚结果。

```json
{
  "build": 26926980,
  "warId": 801,
  "layoutVersion": 727,
  "changes": [{"targetIndex": 100, "expectedSettingsHash": 123, "sourceSettingsHash": 789}]
}
```

上面的哈希为合成示例。实测数据须取自同版目录与本地 WarInfo。游戏内的名称、天气、地貌和恢复仍需隔离验收。

CPV 的「星球方案 → 地形预览」可分开导入完整目录 JSON 和本地 WarInfo，分别选择入口星球、地形来源。用首条目录生成命令输出完整 JSON，导入时需要 438 条地形记录。可搜索名称、内部名、地区和哈希，也可筛选快照中未出现的地形。「保留原地形」清除选择。「导出离线方案」生成上述 `--rehearse` 可读的 JSON。

## 隐藏战备
BOMBER TypeID：20/46/79/109/115/125/140/155/156。名称依据本地化库，未命中的英文名保持空值。TypeID、实体哈希、许可证 MixID、配装注册是不同标识。
Shredder 名称 LocID 为 1559561860、3081508762，任务描述 LocID 为 2659811575。147（MISSIONS CLAN STATION. Nuke）和 156（BOMBER. NUKE）不是已证实的独立 Shredder。
下一步需要真正的注册映射及完整资源依赖；无证据不伪造许可证、不宣称解锁。

已从上游 [26926980 可读战备表](https://github.com/deepseekv41flash/hd2-datamined/blob/878c28aa79e93b6c1175e7e0742e6f70ca28dfe1/tables/generated_stratagem_settings.dl_bin) 独立复核 14 组、167 条记录。九条 BOMBER 的内部名、名称 LocID、次数和冷却均与既有目录相符。八条攻击各有一个可对照的实体引用，并关联 REARM 155。整表按内部名和 LocID 搜索，未找到 Shredder；147 与 156 的名称 LocID 都能读出且不同。原生许可、配装与隔离实机结果仍待验证。

```powershell
python research/hidden-content/verify_stratagem_table.py <可读战备表>
```

默认输出见 [本版战备复核结果](stratagem-table-26926980.json)。可选 `--progression-catalog <本地 item-catalog.json>` 将 32 位数据 ID 与进度目录的 `itemId` 对照，并报告目录版本和所有匹配的 `mixId`。历史目录只用于对照。

可选 `--upgrade-csv <上游 stratagem_upgrade_settings.csv>` 按 8.0 typelib 重建升级表并核对上游指纹。需要本地二进制副本时同时传入 `--upgrade-out <本地输出路径>`。

从 Steam build `26926980` 用 FileDiver 读取 265 份 `.strings`。按战备表的名称 LocID 精确匹配，46、79、109、125、155、156 六条同时有英文、简中、繁中文本。简中用作 CPV 显示名，繁中用作搜索别名。156 的 LocID `228043880` 对应 Buzzard Mini-Nuke Strike。20、115、140 的两种名称 LocID 在这三种语言的导出都未命中，保留内部名译名。

Shredder 的两个 LocID 在英文都有文本，简中有空条目，繁中未命中。CPV 将「撕裂者导弹打击」标为社区译名。8.0 美英与英英还包含任务配发描述。该名称与描述目前仅在本地化证据中直接匹配。

同版重跑时，用 FileDiver 从 Steam 游戏路径导出 `--types strings --include '*' --text-format json`。Buzzard 主名称分别来自 `0x7c7587b563f10985`（英文）、`0x95ee90e8062250a6`（简中）、`0xc77bd9f384829ca2`（繁中），Shredder 名称记录来自 `0x9524ed24479d06f5`（英文）、`0x6d37a3f038829c3c`（简中）。

八条 Buzzard 攻击已关联至 Steam 8.0 实体表中的资源包，并与归档逐一核实。见 [FileDiver 战备资源复核](FILEDIVER-STRATAGEMS-2026-12-09.md)。

## 当前验收进度
- [x] 清点当前 Steam build 九张原始 dl_bin，并记录文件指纹。
- [x] 取得并校验当前 build 的可读星球表，生成新版地形目录。
- [x] 取得当前 build 可读实体表并核对八条攻击的资源包。
- [x] 取得同版独立资源依赖表，并核对其实体增量及九项归档资源。
- [x] 用真实 8.0 WarInfo 与 Status（801 / layout 730）在独立后端验收 PINE TAR 的应用与回滚，并核对阵营与分区状态。
- [ ] 取得可核验的同版进度目录及物品注册，补当前 build 的许可证索引。
- [x] 完成 CPV 离线地形预览、配置导出与模拟响应复核。
- [ ] 在隔离游戏环境检验针叶林局内地貌、天气、名字、阵营和恢复。
- [ ] 验证战备身份、配装注册及单项资源加载。未知开发战备不在正式多人对局测试。
- [x] 完成两个草稿 PR 的本机合并验证及 Windows Release 构建。
- [ ] 完成隔离游戏实机回归。

## 证据
- [上游地形实测 §10–11](https://github.com/deepseekv41flash/hd2-network-proxy/blob/master/docs/E8-REACHABILITY.md)
- [生态工具](https://github.com/deepseekv41flash/hd2-network-proxy/blob/master/tools/planet_eco_swap.py)
- [星球数据结构与 26926980 复核](https://github.com/deepseekv41flash/hd2-datamined/blob/master/docs/tables/PLANET-DATA-FIELDS-26088801.md)
- [行星索引（旧版）](https://github.com/deepseekv41flash/hd2-datamined/blob/master/docs/tables/PLANET-INDEX-26088801.md)
- [本地化字符串](https://github.com/deepseekv41flash/hd2-datamined/blob/master/exports/locid-strings-us-full.json)
- [CPV 代理](../../proxy/war_status_addon.py)
- [CPV 军械库](../../ui/assets/armory_catalog.json)

截至 2026-12-09，#2、#3、#4、#5 与草稿 PR #1、#6 均开放，待补同版许可证、战备注册和隔离实机结果。
