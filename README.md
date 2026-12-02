# openbot-desktop-pet

Native macOS floating AI desktop pet for [OpenBot](https://openbot.run) — built with pure AppKit + SwiftUI (`swiftc`, zero third-party dependencies).

一款原生 macOS 透明悬浮桌面宠物，以**纯只读、零侵入**的方式实时连接本机 OpenBot，在你和智能体对话时动态展示当前模型、思考步骤、工具执行状态与实时生成速度曲线（`tok/s` 与 `字/s`），并自带命令行透明抠图工具，方便一键换成你喜欢的任意二次元/自定义角色立绘。

## 核心特性

- **实时双通道监听（纯只读、不改动 OpenBot 数据）**
  - 只读监听本机 `~/Library/Application Support/OpenBot/openbot.db`（WAL 模式），支持自动跟随当前最活跃智能体或在菜单中锁定指定智能体，兼容 Gemini / Claude / Codex 等所有模型。
  - 在 Antigravity 会话下自动融合 `~/.gemini/antigravity-acp/brain/<session>/.system_generated/logs/transcript.jsonl` 与 `transcript_full.jsonl`，实时展示具体调用的工具名、官方精确 `output_tokens` 速度，以及终端指令执行流。
- **实时终端指令可视化窗口**
  - 可在右键/菜单栏的「实时终端指令」二级菜单（或思考 HUD 右下角「终端」按钮）随时打开独立悬浮终端监控窗，支持「执行指令时自动弹出」、窗口始终置顶与位置尺寸记忆。
  - 实时捕获当前会话发起的终端指令（`run_command`、`run_checks`、`manage_task` 等），展示完整命令行、动态运行计时、退出码以及自动清理 ANSI 转义码后的标准输出。
  - 支持按「全部 / 运行中 / 失败」筛选、关键词搜索、长命令/长输出折叠展开、一键复制命令或输出、自动滚动到底部与仅清空视图（纯只读不删原日志）。
- **实时思考与速度 HUD**
  - 动态展示运行状态（思考中 / 工具执行 / 回复生成 / 完成 / 待机）、当前模型与思考档位、本轮计时器。
  - 实时速度仪表（点击即可在 `tok/s` 与 `字/s` 之间切换）+ 樱粉渐变实时速度曲线图（Sparkline）+ 本轮与今日词元消耗统计。
  - 最近 5 步思考摘要、工具动作、字数/词元与耗时时间线。
  - 默认「仅工作时自动显示、待机时纯净隐藏卡片」，双击桌宠可随时手动展开或收起。
- **自然轻交互与全屏避让**
  - 双透明窗体设计（桌宠窗 + 独立 HUD 窗），不抢焦点、不遮挡其他窗口点击。
  - 自由拖拽自动记忆位置、单击轻抚冒泡台词、右键及顶部菜单栏小图标打开设置菜单（切换智能体、尺寸档位、置顶悬浮、开机自启）。
  - 支持全屏自动隐藏（适配刘海屏与无边框全屏），同时自动为 OpenBot 全屏窗口放行。
- **开箱即用 + 一键换皮**
  - 仓库内置原创极简默认精灵图（`assets/default_pet.png`），克隆后直接编译即可运行；不含任何受版权保护的第三方动漫素材。
  - 附带 macOS 原生 Vision 抠图工具 `tools/cutout.swift`，可一键将你自己的角色立绘处理为透明底桌面宠物图与圆形菜单栏图标。

## 环境要求

- macOS 13.0+（Apple Silicon / Intel 均可）
- Xcode Command Line Tools（系统自带 `swiftc`、`sips`、`iconutil`、`codesign`）
- 本机已安装并运行 [OpenBot](https://openbot.run)

## 快速开始

```bash
git clone https://github.com/bhwh56/openbot-desktop-pet.git
cd openbot-desktop-pet
./build.sh
open ~/Applications/InoriPet.app
```

编译脚本会自动用 `swiftc` 编译原生应用包到 `~/Applications/InoriPet.app` 并完成本地自签名，无需安装 Xcode 完整 IDE 或任何第三方包管理器。

## 更换自定义角色皮肤

1. 准备一张带纯色/简单背景的角色立绘（例如 `my_character.png`）。
2. 编译并运行自带的 Vision 抠图工具，生成透明底立绘与圆形菜单栏头像：

```bash
swiftc -O tools/cutout.swift -o tools/cutout -framework AppKit -framework Vision -framework CoreImage
./tools/cutout my_character.png assets/custom_pet.png assets/preview.png assets/custom_icon.png
```

3. 重新编译并重启应用：

```bash
./build.sh
pkill -x InoriPet 2>/dev/null || true
open ~/Applications/InoriPet.app
```

`build.sh` 会自动优先打包 `assets/custom_pet.png` 与 `assets/custom_icon.png`（这两个文件已在 `.gitignore` 中忽略，不会误提交到你的仓库）；若不存在则回退到内置的 `assets/default_pet.png`。

## 项目结构

```text
openbot-desktop-pet/
├── Sources/
│   ├── main.swift               # 应用入口
│   ├── AppDelegate.swift        # 双透明浮窗、实时终端窗口、二级菜单与全屏避让逻辑
│   ├── OpenBotMonitor.swift     # 只读 SQLite WAL + transcript/transcript_full 监听与指令解析
│   ├── PetConfig.swift          # 本地偏好配置与 LaunchAgent 开机自启
│   ├── PetViews.swift           # SwiftUI 呼吸光环、粒子动画与毛玻璃思考 HUD
│   └── TerminalWindowView.swift # 实时终端指令悬浮窗（搜索、筛选、复制与输出折叠）
├── tools/
│   └── cutout.swift           # 基于 macOS Vision 的透明抠图与圆形头像生成工具
├── assets/
│   ├── default_pet.png        # 原创默认占位精灵图（MIT）
│   └── default_icon.png       # 原创默认菜单栏图标（MIT）
├── build.sh                   # 一键编译、打包与自签名脚本
└── LICENSE                    # MIT License
```

## 隐私与安全说明

- 本程序**完全离线运行**，无任何网络请求或遥测上报。
- 对 OpenBot 数据库与日志采用**纯只读模式**打开，不会修改或写入任何 OpenBot 数据。
- 配置文件仅保存在本机 `~/Library/Application Support/InoriPet/config.json`，开机自启项为 `~/Library/LaunchAgents/com.openbotpet.app.plist`。

## License

[MIT License](./LICENSE)
