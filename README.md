<p align="center"><img src="assets/cpv.png" width="112" alt="CPV"></p>
<h1 align="center">自定义星球和变种</h1>
<p align="center">Custom Planets & Variants · Rust / Flutter</p>
<p align="center"><b>简体中文</b> · <a href="README.en.md">English</a></p>

独立的《绝地潜兵 2》星球与变种方案工具。搜索星球、组合效果、配置作战与分区，在同一个界面保存和管理方案。

[下载 Windows x64 版](https://github.com/cainiao524/custom-planets-variants/releases/latest) · [更新记录](https://github.com/cainiao524/custom-planets-variants/releases)

## 从总览开始

- 在 **奖励战备 → 全局** 查看官方试用与自选全局战备。关闭开关只影响本机，原行仍可见。用「全部恢复」重新启用当前官方试用。数据来源会标明离线样本或上次读取时间。
- 在 **奖励战备 → 单星** 选择星球，查看继承、自选和实际来源。两页分别保存。「全部覆盖」会替换星球原生词条，跳过全局普通追加，但保留可用的全局奖励。相同 MixID 只计一项。若已停用官方 #1438 仍有热狗，可在「查看战备来源」检查自选 #9034。
- 在 **全星系规则** 调整普通词条、数值、事件、DSS 和拉取间隔。登录时默认预注册 100 项扩展战备。物品与效果目录都就绪后，可在两局之间更改已注册项，等待下一次战况拉取。预注册开关、数值或刷新间隔变更需重新进入游戏。
- 在 **方案库** 预览 JSON 导入、合并或替换、导出已保存内容。可单独分享星球、全局设置或地形。导入后若又保存了其他改动，撤销导入会提示冲突。奖励和规则草稿只保留到关闭程序，星球编辑器可暂存到本机。
- 在 **连接与诊断** 检查本机状态。已保存表示方案写入本机，已送达表示当前方案已用于处理战况响应。实际任务中的配发仍需进游戏确认。

![全局奖励战备与来源预览](ui/test/previews/13-rewards-global.png)

## 星球与工具

- **星图与星球** 支持名称和 ID 搜索、变种组合、地图筛选、城市与工厂、批量修改和方案模板。
- **地形切换** 内置 27243501 目录，提供隐藏地形筛选、来源对照与离线预览。隐藏地形和特殊任务的兼容性需逐项验证。
- **效果目录**：中英文搜索、分类筛选、多选、仅显示已选；分类栏支持鼠标拖拽、滚轮和横向滚动条。
- **按 ID 添加效果**：在星球方案的「效果」页直接输入编号。未收录的 ID 可以保存，当前战况目录包含该 ID 时才会生效。
- **作战配置**：作战类型、作战数量、敌人阵营、分区初始化及防守参数。城市与特殊星球战役需要足够的作战槽（默认 20）。
- **奖励战备** 支持按名称、词条编号或 MixID 搜索。未来的临时配发会优先匹配游戏目录，无法确认的保留编号。扩展战备预览会显示名称，选择秃鹫不会额外补入 #155。超过 6 项会显示风险提醒，实际可用数量取决于任务和组合。
- **天气预设**：已有依据的异界风暴效果；实验性候选在界面内标注。
- **个性化**：自定义图片或视频背景、选择 Wallpaper Engine 视频壁纸、中英文切换、主题方案、配色以及磨砂或实色卡片。
- **军械库**：按名称、型号或 ID 多选主武器、副武器和投掷物，也可批量解锁。方案在游戏重新登录并读取物品目录及库存时写入解锁项。缺少目录条目的装备使用同类模板，未命名条目属于实验性解锁。配件替换匹配武器已有方案中的原配件。 [物品目录数据](https://github.com/deepseekv41flash/hd2-datamined/blob/master/docs/tables/WEAPON-CUSTOMIZATION-26251122.md) · [解锁总览](https://github.com/deepseekv41flash/hd2-network-proxy/blob/master/docs/UNLOCK-MAP-2026-11-06.md)
- **军械库与试验** 将本机试验与星球方案分开保存，试验选择不随方案导出。可查阅隐藏战备资料。
- **连接管理**：生成本机证书、确认后加入当前用户信任、Steam 启动桥接和可选上游 HTTP 代理。
- **诊断模式**：检查配置目录、程序完整性、证书和代理状态，导出本地 JSON 日志。

## 安装与使用

需要 Windows 10 / 11，64 位。

1. 运行发行页中的 **CPV_2.2.0.exe**，或先完整解压 Windows ZIP 再运行 **自定义星球和变种.exe**。单文件版会在本机校验和释放运行时。
2. 在「星图与星球」添加星球，选择效果、作战与分区参数并保存。全局试用可从总览直接进入「奖励战备」。
3. 在「连接与诊断」生成本机证书。确认用途后点击「安装信任」，在 Windows UAC 中授权后自动安装，仅写入**当前用户**证书库；不会让整个应用长期以管理员身份运行。
4. 复制界面提供的 Steam 启动选项，粘贴到游戏属性 → 通用 → 启动选项。
5. 完全退出游戏，开启代理，然后从 Steam 启动游戏。

关闭代理后请完全重启游戏。没有有效会话时，桥接程序按普通方式启动游戏。软件不会默认开启代理、安装证书、修改系统代理或 hosts，也不安装网络捕获驱动。

### 加速器与上游代理

只处理 `api.live.prod.thehelldiversgame.com` 的必要游戏 API；登录与反作弊连接排除在 HTTPS 解密之外。需要经现有 HTTP 代理访问游戏 API 时，在停止代理后开启对应选项。配置仅影响本程序进程，不修改 Windows 全局代理。

### 诊断与排错

在「设置 → 诊断与日志」开启诊断模式，点击「运行诊断」检查状态，再点击「导出诊断日志」。报告不会自动上传，不含账号、认证头、请求正文、证书私钥或截图。

窗口打不开时，可用命令行启动：

```powershell
& '.\CPV_2.2.0.exe' --diagnostic
```

配置默认保存在 `%LOCALAPPDATA%/CPV/RustProfile`，日志位于其 `diagnostics` 子目录。默认目录不可写时尝试 EXE 旁的 `.CPV/Profile`。可用 `CPV_PROFILE` 指定配置目录。

证书安装如被 Windows 策略拒绝，界面会显示系统错误；不要通过全局更改系统信任策略解决。移除信任仅针对本程序记录的证书。


### 自动更新

每次启动都会在后台检查一次正式发行版，有新版时弹窗展示更新日志。GitHub 不可访问时会依次尝试 GH-Proxy 和 GHFast 镜像；弹窗提供原站与两条镜像下载按钮，点击后在默认浏览器下载。设置的“关于”中也可手动检查更新，并查看作者与当前项目地址。软件不会自动运行下载的安装包。

发布新版本时，使用 `tools/release-manifest.py` 生成 `latest.json`，与 EXE 一起上传到同一个正式发行版，镜像更新检测依赖此文件。

## 从源码构建

需要 Rust stable（支持 edition 2024）、Flutter stable、Python 3，以及 Visual Studio 2022 的 C++ 桌面开发组件和 Windows SDK。开发验证使用 Flutter 3.47.9 / Dart 3.13.7。

```powershell
.\tools\build-rust.ps1 -Test
.\tools\build-rust.ps1
cd ui
flutter pub get
flutter analyze
flutter test
cd ..
.\tools\build-flutter.ps1
```

准备基于官方 mitmproxy 的 Windows Python 运行时（`python.exe`、`proxy_main.py`、依赖与 `runtime.json` 文件哈希清单），然后打包：

```powershell
python tools/package-rust.py --output dist/release --proxy-runtime C:/path/to/mitmproxy-runtime --solid-payload build/cpv-payload.xz --launcher-only
.\tools\build-rust.ps1 -Payload build/cpv-payload.xz -PayloadManifest dist/release/CPV_2.2.0/manifest.json
```

启动器输出为 `backend/target/release/cpv-launcher.exe`，可复制并命名为 `自定义星球和变种.exe`。源码不提交 Python 运行时或生成的二进制文件。打包会校验运行时哈希和关键图标字形；出现图标缺失提示时，请先 `flutter clean` 后重新构建。

## 目录

| 目录 | 用途 |
| --- | --- |
| `backend/` | Rust 主机、Steam 桥接与单文件启动器 |
| `ui/` | Flutter 界面和主题设置 |
| `proxy/` | 必要游戏 API 的代理插件 |
| `assets/` | 图标与效果目录 |
| `tools/` | 构建、打包与校验脚本 |
| `tests/` | 代理、目录及打包回归检查 |

## 特别鸣谢

- [hd2-network-proxy](https://github.com/deepseekv41flash/hd2-network-proxy) — 网络接口与变种研究。
- [hd2-datamined](https://github.com/deepseekv41flash/hd2-datamined) — 游戏数据结构与资源研究。
- [hd2-srkit](https://github.com/deepseekv41flash/hd2-srkit) — 相关工具与技术资料。
- [Morrow](https://github.com/StarrySky7D4/morrow) — 界面设计参考。
- [HD2 Strain Lab](https://github.com/BitterG/hd2-strain-lab) 提供了 #1404 与 #1405 的参考名称。两者在工具中分别标为利维坦封锁屏障（效果 A、B）。#1406 沿用寂域内部星球。名称依据与实机效果分开记录。
- [SHODAN Stat Editor](https://github.com/127MU/SHODAN-Stat-Editor) 是独立工具的历史来源。当前 Windows 版不包含该编辑器、其菜单或运行时组件。
- [mitmproxy](https://github.com/mitmproxy/mitmproxy)、Flutter、Rust 及所有相关开源项目。

## 许可

本项目采用 **AGPL-3.0-only**。第三方来源、版本与许可见 [`licenses/`](licenses/)。本项目与游戏官方无关联；目录候选与实验性选项不代表已在所有游戏版本和组合中验证。
