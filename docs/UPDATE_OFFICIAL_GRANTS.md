# CPV 官方词条更新教程

支持「刷新词条文案」的 CPV 客户端会自动读取主分支 `assets/war_catalog.json` 的普通词条名称和说明。仅更新中英文文案无需发版。Type 32 配发仍按本文维护，两个来源分开校验。持续维护请读 [Muse 任务书](MUSE_OFFICIAL_SYNC.md)。

适用于 CPV 2.5.0 起的维护流程。只想更新自己电脑上的数据，请看第一节。需要检查 GitHub 有没有漏收官方配发，或更新下一版 EXE 的内置数据，请看第二节。

## 1. 只用 Windows 程序

1. 打开 **总览 → 官方同步 → 立即同步**。查看最新快照时间、战局和布局。默认启动时更新，之后每 30 分钟一次。仅手动模式下需要自己点击。
2. 在同一窗口点 **读取公开归档**，可单独补齐其他时间收录的配发。正常同步也会自动读取。网络失败时保留之前的有效记录。
3. 在 **总览 → 官方配发** 搜索 `1439` 或「秃鹫」。先看官方定义，再看当前涉及的星球。官方登记了一条战备，不代表现在每颗星球都在配发。
4. 要选以前收录的战备，打开 **奖励战备 → 添加全局战备（或添加单星战备）→ 永久归档**，搜原编号或本机扩展编号，再按需要保存全局或单星方案。先查「查看战备来源」避免重复。新编号首次生效可能需要重新登录游戏。
5. 如果目标是照明弹之类的军械库自选，进入 **军械库与试验 → 军械库 → 战备对照与自选**，筛选「可生成许可」。生成后点「加入草稿」，回到军械库保存。自选许可只在本机使用，不能作为官方记录上传。

**数据来源有三处。** 游戏公开接口反映当前战局。GitHub 的 [official-grants.json](https://github.com/cainiao524/custom-planets-variants/blob/official-grants/official-grants.json) 保存历史配发。主分支的 [assets/grant_archive.json](https://github.com/cainiao524/custom-planets-variants/blob/main/assets/grant_archive.json) 随程序打包，供首次离线启动使用。公开版可匿名读取并合并到本机。只有维护者专版有仓库写入功能。

最近 12 份有变化的快照保存在配置目录的 `official-history.json`。长期记录另存于 `grant-archive.json`，备份为 `grant-archive.backup.json`。历史快照滚动清理不会删除已归档的配发。若一次活动期间没有任何设备成功抓取，且官方和公开归档都已无此记录，就无法仅靠下一次同步补回。

## 2. 直接复制给其他模型的任务

```text
请在 CPV 仓库根目录阅读 docs/UPDATE_OFFICIAL_GRANTS.md。
先执行 git status --short，不覆盖别人未提交的改动。
运行 dart tools/check_official_grants.dart，保留退出码和 JSON。
对照官方当前定义、official-grants 分支和 main 内置文件，列出战局、布局、
总数、新增、同编号变化、已撤下、许可映射变化、未识别项和内置缺失数。
普通词条按 catalog 三个字段另列，不要把它们当临时战备。
若有新官方配发尚未入库，按原 ID、MixID 和次数报告给维护者。不要猜扩展编号。
若任务明确要求更新内置数据，且仓库已收录、检查无冲突，按第 4 节执行刷新和测试。
保留退役记录，不上传玩家配置、原始响应、令牌或专版程序。不要自行发布。
最后列出实际改动、测试结果、仍需维护者处理的部分和未进行的实机验证。
```

从 [主分支源码](https://github.com/cainiao524/custom-planets-variants/tree/main) 打开 PowerShell。根目录里应同时有 `assets`、`backend`、`tools` 和 `ui`。普通检查只需 Dart 3（Flutter 自带），不用启动游戏、代理或登录 GitHub。

```powershell
Get-Command dart
git status --short
dart tools/check_official_grants.dart
$code = $LASTEXITCODE
"检查退出码 = $code"
```

只有 EXE 或 Windows ZIP 时，请先取得源码。使用源码 ZIP 时可跳过 Git 命令，保留一份原始 ZIP 供对照。没有网络时只能运行 `dart tools/check_official_grants.dart --offline` 检查内置记录，结果不能证明官方已是最新。

## 3. 读懂检查结果

| JSON 字段 | 应怎样处理 |
| --- | --- |
| `checkedAt`、`warId`、`layout`、`totalEffects` | UTC 采样时间、战局、布局、全部效果数。布局变化本身不足以证明出现新战备。 |
| `catalogAddedIds`、`catalogRemovedIds`、`catalogChangedTypeIds` | 官方全部词条与 `assets/war_catalog.json` 的编号及类型差异。这里也包含 Type 32。普通效果的同类型参数、翻译和星球分布需要另查。 |
| `grantDefinitions`、`repositoryDefinitions`、`bundledDefinitions` | 当前官方、仓库历史、程序内置的 Type 32 定义数。历史数量可以大于当前数量。 |
| `repositoryPicks`、`bundledPicks` | 按 `MixID + 次数` 合并后的可选数。同一战备可以有多条官方定义。 |
| `addedIds`、`changedIds`、`newParameters` | 仓库尚未记录的官方新编号或同编号新版本。逐条核对 ID、MixID、次数、类型和哈希，保留旧版本。 |
| `retiredIds` | 本次官方列表没出现的历史编号。继续保留，以便活动结束后自选。 |
| `changedItemMixIds`、`unresolvedItemMixIds` | 前者需要核对物品或父许可绑定。后者表示找不到当前物品，保留未确认状态，不自行推测。 |
| `missingInBundle` | 公开归档已有而当前源码内置缺少的定义数。即使为 0，也应留意物品信息是否变化。 |

- **退出码 0** 表示本次检查成功，未发现待入库的新配发或绑定变化。仍要阅读普通词条、未识别和退役清单。
- **退出码 2** 表示公开归档待更新。把报告交给维护者。维护者在专版「总览 → 官方同步 → 立即同步」抓取，确认「同步词条仓库」成功。等公开文件可见后再检查。只有普通版时停在报告这一步。
- **退出码 1** 表示网络、格式、历史完整性或核心校验出错。保留原文件，检查网络和接口结构。整理异常字段时去掉个人路径，不关闭 HTTPS 校验，也不要用空数据覆盖。
- **退出码 64** 表示参数用错。执行 `dart tools/check_official_grants.dart --help` 查看用法，两个模式不能同时使用。

例如 2026-12-23 的一次检查为战局 801、布局 732、321 条效果、92 条 Type 32、71 个归档选项，`missingInBundle` 为 0。数量会变，不要把示例数字写成更新条件。

## 4. 维护源码中的离线归档

只有在需要更新下一个构建的内置文件时执行。安装 Windows x64 的 Rust MSVC 工具链、Visual Studio C++ 工具和 Windows SDK。在干净的工作目录下先编译当前源码的核心。若已有未提交的归档修改，先单独保留并核对。

```powershell
if (-not $env:CARGO_HOME) { $env:CARGO_HOME = Join-Path $HOME ".cargo" }
Get-Command cargo, dart
.\tools\build-rust.ps1
dart tools/check_official_grants.dart --refresh-bundled
if ($LASTEXITCODE -ne 0) { throw "检查未通过，先处理上面的报告" }
git status --short
git diff --stat -- assets/grant_archive.json
git diff -- assets/grant_archive.json
```

工具只接受固定地址下载的公开归档。它会核对旧编号和历史定义，并用临时配置调用 Rust 核心校验。`coreVerified: true` 表示核心已接受。`modified: false` 表示没有改文件。`modified: true` 时只有 `assets/grant_archive.json` 应发生数据变化。此命令不会推送 GitHub，不修改玩家的配置。

**验证修改。** 重新编译才能把新 JSON 嵌入核心。以下完整测试还需 Python 和 Flutter。每条命令都需成功，失败先定位对应日志。

```powershell
.\tools\build-rust.ps1
.\tools\build-rust.ps1 -Test
python -m unittest discover -s tests
if ($LASTEXITCODE -ne 0) { throw "Python 检查失败" }
Push-Location ui
try {
    flutter pub get
    if ($LASTEXITCODE -ne 0) { throw "Flutter 依赖安装失败" }
    flutter test --no-pub
    if ($LASTEXITCODE -ne 0) { throw "Flutter 测试失败" }
} finally { Pop-Location }
dart tools/check_official_grants.dart
git diff --check
```

再确认 `missingInBundle` 为 0，旧编号仍可搜索，程序离线时也能打开归档。若恰好又发生官方更新，保留新报告，重新走检查流程。仅在受托提交时暂存审核过的数据文件。打包步骤见 [项目说明](../README.md)。

## 5. 手工核对容易混淆的编号

以游戏公开接口和 [官方读取代码](https://github.com/cainiao524/custom-planets-variants/blob/main/ui/lib/official_client.dart) 为准。先取 `WarSeason/current/WarID`，再读取同一战局的 `WarInfo`、`Status`、`WarSeason/GalacticWarEffects` 和 `Progression/items`。战局或布局不一致时重新采样。

| 例子 | 官方 ID | 战备 MixID | 次数原值 | 本机扩展 ID |
| --- | ---: | ---: | ---: | ---: |
| 热狗 | 1438 | 4252990341 | 0 | 9034 |
| 秃鹫·迷你核打击 | 1439 | 2257364273 | 3 | 1501858 |
| 秃鹫·凝固汽油弹 | 1440 | 1402882285 | 3 | 1668302 |

- `effectType = 32` 的 `values` 依次是战备 MixID 和次数。保留原始 0。相同组合复用扩展编号，不同次数可对应不同选项。不要把旧秃鹫的 1 次或 2 次设定写回 3 次的官方记录。
- 物品目录用 `mixId` 匹配子项。只有类别 10 的 `parentId` 对上类别 11 的 `mixId` 才可认定对应父许可。稳定 `itemId`、试验编号、本机扩展编号和父许可不能互换。轨道照明弹的 `1695682779` 是 ItemID，`9046` 是本机扩展，二者都不能证明官方已经发放许可。
- 普通星球词条先在「官方同步与历史」里看变化，核对官方编号、`effectType`、`valueTypes`、`values`、哈希和星球实际来源。需要更新离线目录时，仅把有证据的字段合并进 `assets/war_catalog.json` 对应的 `effects` 项，保留已核实的中英文名称和历史翻译。没有名称依据就标未确认。只变了星球上的启用范围时，不新增效果定义。
- `assets/registration_history.json` 用于战备登记对照。`assets/terrain_reference.json` 属于地形样本。这两份文件都不应由配发更新命令改写。遇到全新字段或类型，先增加样本测试并审核解析逻辑。
- 公开配发分支仅存经过校验的数字数据。请勿提交整个配置目录、对局日志、原始战况、个人方案、密钥或专版文件。检查报告应分开写明已登记、当前星球生效、能加入草稿、游戏出卡、实际调用和多人同步的验证情况。
