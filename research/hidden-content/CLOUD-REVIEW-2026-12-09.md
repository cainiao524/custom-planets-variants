# 2026-12-09 云端复核记录

关联 #2（隐藏地形）、#3（Buzzard）、#4（Shredder），草稿 PR #1。

## 本次实际执行
- 使用上传的 ID数据8.0.0.zip 和新增实体哈希-8.0.csv 重新运行审计，结果与原有本地审计结果逐字节一致。
- SavedStratagem.csv 共 167 行；BOMBER 9 行，8 个攻击实体通过 ID + 内部名称匹配，8 个攻击定义关联 REARM 155。
- 与第二个 ZIP 中战备冷却-165条.csv 独立比较，9/9 BOMBER 名称与冷却对应一致（8 项 45 秒，REARM 300 秒）。
- 两个 ZIP 内可读 CSV/MD/JSON 文本未找到 Shredder Missile Strike / 撕裂者 / 两个已知名称 LocID 的直接命中；不等于游戏不存在对应资源。
- 本地执行 python -m unittest discover -s research/hidden-content -v 对应的独立研究测试，8/8 通过（5 个预览、3 个提取清单测试）。没有运行 CPV 整体构建、真实游戏或线上代理。

## 文件溯源 SHA-256
- ID数据8.0.0.zip: 6edd554eda463b20bc8d7a87762abd4412fe188525ba4d3fe45a777c1aac5735
- HD2-26926980-数据包.zip: 5519642f914099386558a37e4e103b6c2845b1a70a6ff78483ed69a2619ddee5
- 新增实体哈希-8.0.csv: 692aab6cba8364c57d5621c04e8d67a455e23768f77e669f9c38e7353f994c0a

## 白天操作
提取 FileDiver 的原始表及可读导出后，运行：
```powershell
python research/hidden-content/check_inputs.py "D:\HD2_Research" > input-manifest.json
python -m unittest discover -s research/hidden-content -v
```
check_inputs 仅按九个已知表名清点、计算校验和，区分原始二进制与导出；不能自动验证 build 或解密成功。另需保留本地化字符串、物品注册数据与工具版本。不要把未识别哈希文件当成已确认的表，也不要上传敏感抓包或密钥。

## 阻塞项
- 当前三个上传文件都是整理后的导出，不包含真实新版 planet_data 二进制，不能确定针叶林 settingsHash。
- 缺失完整真实的隐藏战备注册及许可证证据。147/156 仍不可认定为 Shredder。
- 尚无 Windows 游戏环境的结果。此分支不改动 CPV 运行时、发布版或主分支；不存在已完成的隐藏内容解锁功能。
