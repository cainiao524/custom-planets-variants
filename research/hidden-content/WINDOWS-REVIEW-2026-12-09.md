# 2026-12-09 Windows 数据复核

## #2 隐藏地形

Steam 本机 app manifest 记录 build `26926980`，安装状态为 `4`。HellForge 的独立安装仍为 `25480438`，因此只用 Steam 安装核对 8.0 原始文件。运行 `check_inputs.py` 清点出九张原始表。每张表的文件长度均比上游 26926980 可读表记录长 48 字节。

| 原始表 | 字节 | 原始文件 SHA-256 |
| --- | ---: | --- |
| planet_data | 373092 | `4b44ad7bbff3b185f8d62e75dfbe0acd783a88ac50c209d82b4901bac3481c72` |
| planet_region_settings | 61533 | `996110675cfc0fafe5314217c6ab0dd05fba1904fb4e42af3b4f0cdc41a0b75d` |
| region_settings | 3182431 | `d04df35b1c79dcd59fbb19824d3279c83b935534a933f42771fca04f687a34b8` |
| zone_data | 505572 | `7aa0615c6f40134dacc3d5444454b13d3430db0761015635805668568bd5b9e9` |
| generation_settings | 50524 | `b248958cfc4f73bb8f720d17d4302bdb46f193d69f51c5becccdb02c9eba95de` |
| environment_settings | 11010 | `ab73eadaa7a276c4d1231ebae08e9f0c819fa8b7aa34da0ad6f2e1eca43d67ad` |
| stratagem_settings | 78360 | `5b734aeeae07d1bc25952a7e75ea9e2c43f2b2c2ca20bc4521417bfcf953e5be` |
| stratagem_upgrade_settings | 181 | `980e994024f8c65c4c549efc36d1a83915f24aa851e0f0fc3be88096fa185aef` |
| entities | 48884874 | `fc089b515262879df881b4734191cae5ec7aa67a810891fde5070e454da6bc68` |

本机 FileDiver 自带的可读 `planet_region_settings` 长度为 61485，SHA-256 前缀 `ba5172a9b0ce7a32` 与 26926980 记录一致。其自带的可读 `planet_data` 长度为 492188，包含 438 个 LDLD 块，文件尾 3504 字节里的 438 个不重复哈希与历史 HostOps 候选集合完全一致。26926980 的星球表可读记录为 373044 字节和 438 行，每行 632 字节。仍须用该版可读字节逐项核对，包括针叶林哈希以及星图索引映射。 [上游 26926980 表结构](https://github.com/deepseekv41flash/hd2-datamined/blob/master/docs/tables/TABLE-GEOMETRY-26926980.md)

## #3 Buzzard 与 #4 Shredder

当前战备表上游结构记录 14 组 167 行，与之前审计使用的 8.0 CSV 行数一致。仓库的独立 CSV 导出只有 153 行，属于旧版本，不能用其缺项作 8.0 注册证据。上游英文字符串复核确认 LocID `1559561860` 为 Shredder Missile Strike，`3081508762` 为其全大写版本。当前资料仍缺 Shredder 的独立 TypeID 与资源注册证据，也缺 Buzzard 原生许可证与配装注册的对应关系。 [战备表结构](https://github.com/deepseekv41flash/hd2-datamined/blob/master/docs/tables/UNRELEASED-STRATAGEMS-26088801.md) · [英文字符串库](https://github.com/deepseekv41flash/hd2-datamined/blob/master/exports/locid-strings-us-full.json)
