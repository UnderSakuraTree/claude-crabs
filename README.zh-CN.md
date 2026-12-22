# Crabs 🦀

**每个 Claude Code 会话对应一只 Clawd，在屏幕边上爬。**
同时开几个长任务，然后去干别的：在蹦跳的那只说明跑完了，变红发抖的那只在等你。点它就直接跳到对应的 iTerm2 标签页。

[English](README.md)

![所有状态](docs/animations.png)

- **一个会话一只**：开 8 个 Claude Code 会话就有 8 只 Clawd。每只用 Claude Code 写进标签页标题的对话主题当名字
- **看得出在干什么**：思考、跑 Bash、改文件、读文件和搜索、联网、MCP 工具、子代理、压缩上下文，各有对应的动画
- **轮到你时不会漏**：授权请求、`AskUserQuestion` 提问、确认计划、MCP 要你输入，都会让 Clawd 变红并响提示音
- **一眼认出是哪个会话**：每只 Clawd 脚下有彩色名牌，写着它所在的文件夹（在 worktree 里就是 worktree 名）；同时在场的会话颜色互不相同
- **点一下就跳过去**：精确跳到对应的 iTerm2 标签页。鼠标停在上面可以看名字、状态和耗时
- **原生实现，体积小，不用 Electron**：一个约 2 MB 的 Swift/AppKit 应用加一个 bash hook，数据不出本机

## 系统要求

- macOS 13 及以上
- [Claude Code](https://docs.claude.com/en/docs/claude-code)
- `jq`（macOS 15 及以上自带；更早的系统运行 `brew install jq`）
- iTerm2：点击跳转和读取标签页标题需要它。其他终端只有基本支持，见下文
- 从源码构建需要 Xcode 命令行工具（`xcode-select --install`）

## 安装

**从源码安装**

```bash
git clone https://github.com/UnderSakuraTree/claude-crabs.git
cd claude-crabs
./install.sh
```

**从 Release 安装**：在 [Releases](https://github.com/UnderSakuraTree/claude-crabs/releases) 下载 `Crabs-x.y.z.zip`，解压后在文件夹里运行 `./install.sh`。

`install.sh` 会做三件事：

- 把 `Crabs.app` 复制到 `~/Applications`
- 把 hook 脚本放到 `~/.claude/crabs/bin/`
- 在 `~/.claude/settings.json` 里**追加** hook 条目。改之前会先备份一份带时间戳的副本，你原有的 hook 不会被动到

已经在跑的会话几秒内就会出现，新开的会话一启动就出现。不需要手动打开 App，会话开始或你发消息时，hook 会自动把它拉起来。不想让它自动启动，就运行 `touch ~/.claude/crabs/no-autostart`，要用时自己打开 `~/Applications/Crabs.app`；删掉这个文件就恢复自动启动。

第一次点 Clawd 时，macOS 会询问是否允许 Crabs 控制 iTerm2，选允许。如果错过了，可以到"系统设置 → 隐私与安全性 → 自动化"里打开。

## Clawd 的各种状态

| Clawd | 含义 |
|---|---|
| 思考泡泡 | 刚提问，或者在两次工具调用之间思考（偶尔会溜达几步） |
| 搭建 · 打字 · 放大镜 · 信号塔 · 魔法师 | 在跑 Bash · 改文件 · 读文件或搜索 · 联网 · 用 MCP 工具 |
| 指挥 · 杂耍 | 1 个 · 2 个以上子代理在跑 |
| 扫地 | 压缩上下文 |
| 晕一下 | 工具调用刚失败 |
| 蹦跳 + 绿色 ✓ | 这一轮跑完了，你还没看（响提示音） |
| 变红发抖 + 红色 ! | 等你处理：授权、提问、确认计划、MCP 要你输入（响提示音） |
| 橙色 ! | 还在等你处理，但你已经点过了 |
| 晕头 + × | 这一轮出错了（API 错误等） |
| 睡觉 · 待命 | 会话刚开 · 已读，等你下一句 |
| 走开 | 会话结束了 |

一轮结束时如果你正在看那个标签页，Clawd 不会响也不会蹦，会直接算作已读。

## 用法

- **左键点击** Clawd：跳到它的 iTerm2 标签页。**右键**：标记已读、重命名、赶走、退出。
- **拖动**任意一只 Clawd 到任意显示器的任意一条边，整排就搬过去。在左右两边时会竖着爬墙，在顶边时会倒挂。
- **菜单栏里的 Clawd 图标**：
  - 列出所有会话（状态、耗时），点一下跳过去
  - 位置、对齐、偏移、显示器、大小（滑块 50%–200% 无极调节，另有常用档位）
  - 语言：跟随系统 / 中文 / English
  - 提示音（10 秒冷却）、"短回合不提醒"（默认短于 20 秒不响）
  - 演示模式：5 只假 Clawd 轮流切换所有状态，适合先看看效果

![四条边](docs/edges.png)

名字的取用顺序：你的自定义名（右键 → 重命名）> iTerm2 标签页标题（Claude Code 会把对话主题写在这里）> 项目目录名。

设置保存在 `~/.claude/crabs/config.json`，手动修改后 1 秒内生效：

```json
{ "edge": "bottom", "anchor": "end", "offset": 0, "screen": null, "sound": true,
  "size": 3.2, "minTurnSeconds": 20, "aliases": {}, "language": "system" }
```

## 工作原理

```
Claude Code ──hook 事件──▶ crab-hook.sh ──▶ ~/.claude/crabs/sessions/<session_id>.json
                                                           │（每 0.4 秒读取一次）
iTerm2 标签页 + claude 进程 ──每 5 秒扫描──▶   Crabs.app ──▶ 每个会话一个悬浮窗口
```

- `hooks/crab-hook.sh` 把 hook 事件转成每个会话一个的小 JSON 状态文件。每次调用约 40 毫秒，从不往 stdout 输出，总是返回 0。
- `Crabs.app` 监视这个目录，claude 进程退出的会话会被自动清理。它还会扫描 iTerm2 标签页里在跑的 claude 进程，所以在 Crabs 启动之前就已经开着的会话也会有 Clawd。
- 后台会话（`/background`、`claude --bg`）真正开始干活后才会有 Clawd。Claude Code 的 daemon 预热的空白会话，以及转到后台后没再用过的副本，都不会显示。标签页正看着某个后台会话时，两者只算一只。
- 加载 GIF 时会自动测出 Clawd 的"像素单位"（也就是腿的宽度），让所有动画显示成同样大小、脚踩在同一条线上。你自己放进去的 GIF 也会自动适配。

```
hooks/crab-hook.sh     hook：事件 → 会话状态文件
app/Sources/
  main.swift           主控制器：同步、排队、提醒、重命名
  Crab.swift           单只螃蟹：状态 → 动画、气泡、右键菜单
  Sprites.swift        GIF 加载，自动统一缩放和脚底对齐
  Config.swift         设置 + 沿边几何（旋转、定位、拖拽落点）
  StatusMenu.swift     菜单栏图标、会话列表、演示模式
  CrabWindow.swift     Clawd 视图（旋转、拖拽）、点击穿透的悬浮窗、气泡
  Discovery.swift      扫描在跑的 claude 进程（libproc + iTerm2 的 tty）
  Background.swift     把标签页和它正在看的后台会话合并成一只
  Terminals.swift      终端适配层
  Store.swift, Model.swift
```

### 其他终端

hook 会记录 `TERM_PROGRAM`、`__CFBundleIdentifier`、`ITERM_SESSION_ID`、`TMUX` 和 `TMUX_PANE`。没有专门适配的终端，点击时只会把对应的终端 App 切到前台。

要支持新终端（Ghostty、WezTerm、Terminal.app、tmux……），在 `Terminals.swift` 里实现 `TerminalAdapter` 协议（`handles` / `focus` / `isFocused`），再注册到 `Terminals.adapters`。欢迎提 PR。

## 开发

```bash
scripts/dev.sh               # 构建，并替换掉正在运行的 Crabs（真实会话照常显示）
scripts/dev.sh --demo        # 同上，再加 5 只轮流切换所有状态的假 Clawd
scripts/package.sh           # 打包通用二进制的发布 zip，输出到 dist/
scripts/setup-signing.sh     # 可选：固定本地代码签名（见下）

build/Crabs.app/Contents/MacOS/Crabs --preview out.png        # 所有动画统一缩放后的对照图
build/Crabs.app/Contents/MacOS/Crabs --preview-edges out.png  # 四条边的朝向
build/Crabs.app/Contents/MacOS/Crabs --discover               # 列出在 iTerm2 里找到的会话
```

- **固定签名**：临时签名的构建每次身份都不一样，所以重新构建后 macOS 可能会再问一次 iTerm2 的权限。`scripts/setup-signing.sh` 会在登录钥匙串里创建一个自签名证书 "Crabs Local Signing"，之后 `build.sh` 会自动用它签名。第一次钥匙串询问时选 **"始终允许"**。
- **调试 hook**：运行 `touch ~/.claude/crabs/debug` 后，每种事件最近一次的原始数据会保存到 `~/.claude/crabs/payloads/`。
- **发布**：推送一个 `v*` 标签，GitHub Actions 会构建通用二进制的 App，并把 zip 附到 Release 上。

## 卸载

```bash
./uninstall.sh
```

只会从 `~/.claude/settings.json` 里删掉 Crabs 自己的条目（删之前先备份），以及 App、`~/.claude/crabs/` 和本地签名证书（如果你创建过的话）。

## 说明

- 界面支持中文和英文（菜单栏 → Language / 语言）。hook 生成的活动描述目前仍是中文。
- Release 里的构建是临时签名，没有经过 Apple 公证。`install.sh` 会帮你去掉下载文件的隔离标记。

## 致谢

- Clawd 动画素材来自 [marciogranzotto/clawd-tank](https://github.com/marciogranzotto/clawd-tank)（MIT）。
- 灵感来自 [rullerzhou-afk/clawd-on-desk](https://github.com/rullerzhou-afk/clawd-on-desk)，一个支持多种编程 Agent、功能完整的桌宠。Crabs 是"一个会话一只螃蟹"的极简版本。
- Clawd 是 Anthropic 旗下 Claude Code 的吉祥物。本项目是非官方的爱好者作品，与 Anthropic 没有关联，也未获其认可。

## 许可证

[MIT](LICENSE)
