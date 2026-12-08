# 隐藏内容研究交接 · 26926980

目标：CPV 隐藏生态（先针叶林）、Buzzard 秃鹫轰炸机、Shredder Missile Strike 撕裂者。此分支是只读研究原型，不是已实现的解锁功能，不改代理运行路径、游戏文件或账号。

## 已完成
- 核对 CPV 主分支的 WarInfo 处理、现有战备许可证目录与库存预览机制。
- 核对上游生态替换研究：绿洲、红色落叶林已由上游实机确认；针叶林未验证。
- 用上传的 SavedStratagem.csv 和新增实体哈希 CSV 运行审计：9 项 BOMBER、8 项有匹配实体、8 项关联 REARM 155；撕裂者两个 LocID 无直接命中。
- 5 个离线地形预览测试通过（合成样本，并非实机）：保持输入不变、拒绝错误 build、拒绝缺失哈希、拒绝歧义来源、拒绝缺失目标。

## 复现
在仓库根目录运行：
```
python research/hidden-content/hidden_content_audit.py <ID数据8.0.0.zip> <新增实体哈希-8.0.csv>
python -m unittest discover -s research/hidden-content -v
```
审计结果见 audit-26926980.json。64 位实体哈希保留为十进制字符串，避免 JS 精度丢失。未知许可证与地形哈希保留 null。脚本按本次已知 build 编写，输入来源和版本需人工核对。

## 隐藏地形
旧版数据表候选：WORTHY I、PINE TAR、SUPERIORIA LV、AQUILA XXXII、FAMILY-FRIEND、NASCENCE、LYNX LYNX、CIVILITY、PENNYBRIDGE，另有基础模板。PlanetType=15，forest_coniferous_base，region_coniferous。旧版行号不能当作当前游戏索引。
上游证据：WarInfo planetInfos 的 settingsHash 是内容身份，换地形也可能换名字及固有天气。CPV 当前只读 WarInfo 作分区参考；后续先建立真实来源目录，再做配置、UI 与离线代理 fixture 集成。不要把模拟哈希当成游戏哈希。

## 隐藏战备
BOMBER TypeID：20/46/79/109/115/125/140/155/156。名称依据本地化库，未命中的英文名保持空值。TypeID、实体哈希、许可证 MixID、配装注册是不同标识。
Shredder 名称 LocID：1559561860、3081508762。147（MISSIONS CLAN STATION. Nuke）和 156（BOMBER. NUKE）不是已证实的独立 Shredder。
下一步需要真正的注册映射及完整资源依赖；无证据不伪造许可证、不宣称解锁。

## 白天补充
- [ ] FileDiver 提取当前 build 原始 dl_bin、strings 及清单；尤其 planet_data、planet_region_settings、region_settings、zone_data、generation_settings、environment_settings、stratagem_settings、stratagem_upgrade_settings、entities 和物品注册相关表。
- [ ] 补真实、已去敏的 WarInfo 与合法可访问的物品目录资料；勿上传认证头、账号信息、证书私钥。
- [ ] 建立当前 build 哈希与许可证索引，拒绝未知或歧义值。
- [ ] 完成 CPV 环境 UI/配置及模拟响应测试；再在隔离游戏环境检验针叶林局内地貌、天气、名字、阵营和恢复。
- [ ] 验证战备身份、配装注册及单项资源加载。未知开发战备不在正式多人对局测试。
- [ ] Windows 构建和实机回归。主分支、正式 Release 保持不变。

## 证据
- [上游地形实测 §10–11](https://github.com/deepseekv41flash/hd2-network-proxy/blob/master/docs/E8-REACHABILITY.md)
- [生态工具](https://github.com/deepseekv41flash/hd2-network-proxy/blob/master/tools/planet_eco_swap.py)
- [星球数据结构与 26926980 复核](https://github.com/deepseekv41flash/hd2-datamined/blob/master/docs/tables/PLANET-DATA-FIELDS-26088801.md)
- [行星索引（旧版）](https://github.com/deepseekv41flash/hd2-datamined/blob/master/docs/tables/PLANET-INDEX-26088801.md)
- [本地化字符串](https://github.com/deepseekv41flash/hd2-datamined/blob/master/exports/locid-strings-us-full.json)
- [CPV 代理](../../proxy/war_status_addon.py)
- [CPV 军械库](../../ui/assets/armory_catalog.json)

2026-12-09：当前 build 原始星球表与隐藏战备注册映射仍缺；无 Windows 实机结果。Issues 已关闭（创建返回 410），故以此文档和草稿 PR 接续。
