# FileDiver 地形复核

后续已取得并核验 8.0 星球表。PINE TAR 的绑定和当前 WarInfo 验证见 [PINE TAR · Steam build 26926980](PINE-TAR-26926980.md)。下文的旧版表结果保留作对照。

从 Steam build `26926980` 的归档直接导出以下针叶林资源。资源哈希与历史地形表中的引用一致。

| 归档资源 | 文件哈希 | 导出结果 |
| --- | --- | --- |
| `env_coniferous_shared.package` | `424af8359dcdaaf8` | 21 条引用，包含材质、贴图、实体和音频 |
| `region_coniferous` 共用资源包 | `d3d9c009afa6b950` | 3,221 条引用，包括 77 条关卡、94 条预制体、100 条 SpeedTree |
| 针叶林远景关卡 | `6b530ee69883d7cd` | 1 个 unit 和 32 个嵌入预制体 |
| 针叶林环境光照实体 | `6c1e90403e9c2cbe` | 可读实体 JSON |

区域包列出的 77 个关卡均从当前 Steam 归档导出，输出文件名及内部哈希与包清单逐项一致。关卡顶层共记录 2,660 个 unit、589 个预制体引用、178 个内嵌预制体、167 个 SpeedTree 和 322 条材质覆盖。历史针叶林分区配置中六个不同的 stamp 关卡哈希全部命中。这确认了资源在 8.0 仍可读取，针叶林在当前星球表中的绑定仍待验证。

## 数据表版本

FileDiver 的 JSON dumper 使用编译时内嵌的可读表，再从安装目录解析资源名。将内嵌表解压后和上游 26926980 结构记录逐一核对。 [上游版本清单](https://github.com/deepseekv41flash/hd2-datamined/blob/878c28aa79e93b6c1175e7e0742e6f70ca28dfe1/refs/build.json)

| 文件 | 导出结果 | 版本校验 |
| --- | --- | --- |
| `planet_data` | 438 个星球／模板 | 旧版 492,188 字节。8.0 可读表为 373,044 字节 |
| `planet_region_settings` | 369 条星球分区设置 | 61,485 字节，SHA-256 前缀 `ba5172a9b0ce7a32` 与 8.0 一致 |
| `region_settings` | 13 组、75 条区域变体 | 旧版 |
| `zone_data` | 90 个区域项 | 旧版 |
| `environment_settings` | 17 条环境设置 | 旧版 |

历史表中 PINE TAR 是 `planet_277`，低地与高地均为 `region_coniferous_base`，历史 `settingsHash` 为 `2994862260`。同组还有 WORTHY I、SUPERIORIA LV、AQUILA XXXII、FAMILY-FRIEND、NASCENCE、LYNX LYNX、CIVILITY、PENNYBRIDGE 和一个基础模板。当前 8.0 归档中的资源存在，但 8.0 星球表中的 PINE TAR 绑定和 `settingsHash` 仍须用该版可读表确认。

## 复现归档读取

```powershell
filediver.exe --gamedir $game --include '*coniferous*' --types package --text-format json --out $output
filediver.exe --gamedir $game --include '*d3d9c009afa6b950*' --types package --text-format json --out $output
filediver.exe --gamedir $game --include '*6b530ee69883d7cd*' --types level --level-format json --out $output
filediver.exe --gamedir $game --include '*6c1e90403e9c2cbe*' --types entity --shading-environment-format json --out $output
```
