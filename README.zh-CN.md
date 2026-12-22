# Crabs 🦀

**每个 Claude Code 会话对应一只 Clawd，在屏幕边上爬。Codex、Grok、Antigravity CLI 的会话也有各自的吉祥物。**
同时开几个长任务，然后去干别的：在蹦跳的那只说明跑完了，变红发抖的那只在等你。点它就直接跳到对应的终端标签页。

[English](README.md)

![所有状态](docs/animations.png)

- **一个会话一只**：开 8 个 Claude Code 会话就有 8 只 Clawd。每只用 Claude Code 写进标签页标题的对话主题当名字
- **看得出在干什么**：思考、跑 Bash、改文件、读文件和搜索、联网、MCP 工具、子代理、压缩上下文，各有对应的动画
- **轮到你时不会漏**：授权请求、`AskUserQuestion` 提问、确认计划、MCP 要你输入，都会让 Clawd 变红并响提示音
- **一眼认出是哪个会话**：每只 Clawd 脚下有彩色名牌，写着它所在的文件夹（在 worktree 里就是 worktree 名）；同时在场的会话颜色互不相同
- **也认得其他 CLI**：[Codex](https://github.com/openai/codex)、Grok、Antigravity CLI（`agy`）的会话显示成各自的吉祥物；后台、桌面 App、编辑器、脚本调用的会话，名牌上有小符号标明
- **直接在螃蟹上授权**：Claude Code 和 Codex 请求授权时，旁边会弹出完整的命令和"允许 / 拒绝"按钮
- **看得到额度**：菜单栏里列出每个账号 5 小时和每周的额度用了多少
- **点一下就跳过去**：精确跳到 iTerm2、Terminal.app、Ghostty、WezTerm、kitty、tmux 里对应的标签页或窗格。鼠标停在上面可以看名字、状态和耗时
- **原生实现，体积小，不用 Electron**：一个很小的 Swift/AppKit 应用加一个 bash hook，数据不出本机

## 系统要求

- macOS 13 及以上
- [Claude Code](https://docs.claude.com/en/docs/claude-code)
- `jq`（macOS 15 及以上自带；更早的系统运行 `brew install jq`）
- 终端不限。用标签页标题当名字需要 iTerm2；各终端点击后能跳到哪，见[终端](#终端)
- 从源码构建需要 Xcode 命令行工具（`xcode-select --install`）

## 安装

**从源码安装**

```bash
git clone https://github.com/UnderSakuraTree/claude-crabs.git
cd claude-crabs
./install.sh
```

**从 Release 安装**：在 [Releases](https://github.com/UnderSakuraTree/claude-crabs/releases) 下载 `Crabs-x.y.z.zip`，解压后在文件夹里运行 `./install.sh`。

`install.sh` 会做这些事：

- 把 `Crabs.app` 复制到 `~/Applications`
- 把 hook 脚本放到 `~/.claude/crabs/bin/`
- 在你装了的每个 CLI 的配置里**追加** hook 条目。改之前会先备份一份带时间戳的副本，你原有的 hook 不会被动到

| CLI | 文件 | 说明 |
|---|---|---|
| Claude Code | `~/.claude/settings.json` | 还会设一个什么都不显示的 `statusLine`，因为 Claude Code 只把额度告诉状态栏脚本。你已经有自己的状态栏就不动它；想要额度，把 `~/.claude/crabs/bin/crab-usage.sh` 加在你的命令前面 |
| Codex | `~/.codex/hooks.json` | **要在 Codex 里运行一次 `/hooks`，信任新加的 hook**，在那之前 Codex 不会执行它们 |
| Grok | `~/.grok/hooks/crabs.json` | |
| Antigravity CLI | `~/.gemini/config/hooks.json` | |

已经在跑的会话几秒内就会出现，新开的会话一启动就出现。不需要手动打开 App，会话开始或你发消息时，hook 会自动把它拉起来。不想让它自动启动，就运行 `touch ~/.claude/crabs/no-autostart`，要用时自己打开 `~/Applications/Crabs.app`；删掉这个文件就恢复自动启动。

第一次点 Clawd 时，macOS 会询问是否允许 Crabs 控制你的终端，选允许。如果错过了，可以到"系统设置 → 隐私与安全性 → 自动化"里打开。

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

## 其他 CLI

![各家吉祥物](docs/agents.png)

| | Codex | Grok | Antigravity（`agy`） |
|---|---|---|---|
| 干活中 / 跑完 / 出错 | ✓ | ✓ | ✓ |
| 等授权时提醒你 | ✓ | ✓ | —（没有对应的 hook） |
| 在螃蟹上允许 / 拒绝 | ✓ | —（它的 hook 不能批准） | — |
| 菜单里显示额度 | ✓ 用 ChatGPT 账号登录时 | —（没有能查的命令） | ✓ |

装了 Codex 的 VS Code、Cursor 或 Windsurf 插件时，Crabs 会显示插件自带的官方 Codex 形象。仓库里的图都是自己画的。想换形象，把 Codex 宠物格式的图放到 `~/.claude/crabs/pets/<codex|grok|agy>.png`。

脚本调用（`claude -p`、`codex exec` 等）默认不显示。菜单栏 → **显示哪些会话** 可以选看哪几家、哪几种会话。

## 在螃蟹上授权

Claude Code 或 Codex 请求授权时，那只螃蟹旁边会弹出面板，显示完整的命令或改动。面板停留 20 秒，之后把鼠标移到螃蟹上会再出来。

- **Claude Code** 终端里的授权框同时也在，哪边先答算哪边。
- **Codex** 要等螃蟹这边放手后才弹自己的授权框：你切到终端、点"去终端"，或者过了 110 秒，就会放手。
- 提问和确认计划仍然要去终端里回答。
- Crabs 没在运行，或者在菜单里关掉了这个功能时，一切和没装 Crabs 一样。

## 用法

- **左键点击** Clawd：跳到它的终端标签页。**右键**：标记已读、重命名、赶走、退出。
- **拖动**任意一只 Clawd 到任意显示器的任意一条边，整排就搬过去。在左右两边时会竖着爬墙，在顶边时会倒挂。
- **菜单栏里的 Clawd 图标**：
  - 列出所有会话（状态、耗时），点一下跳过去
  - 每个账号的额度、显示哪些会话、是否在螃蟹上授权
  - 位置、对齐、偏移、显示器、大小（滑块 50%–200% 无极调节，另有常用档位）
  - 语言：跟随系统 / 中文 / English
  - 提示音（10 秒冷却）、"短回合不提醒"（默认短于 20 秒不响）
  - 演示模式：5 个假会话轮流切换所有状态，适合先看看效果

![四条边](docs/edges.png)

名字的取用顺序：你的自定义名（右键 → 重命名）> iTerm2 标签页标题（Claude Code 会把对话主题写在这里）> 项目目录名。

设置保存在 `~/.claude/crabs/config.json`，手动修改后 1 秒内生效：

```json
{ "edge": "bottom", "anchor": "end", "offset": 0, "screen": null, "sound": true,
  "size": 3.2, "minTurnSeconds": 20, "aliases": {}, "language": "system",
  "hiddenAgents": [], "hiddenSurfaces": ["headless"], "approvals": true }
```

## 工作原理

```
Claude Code、Codex、Grok、agy ──hook 事件──▶ crab-hook.sh ──▶ ~/.claude/crabs/sessions/<session_id>.json
                                                                   │（每 0.4 秒读取一次）
终端里在跑的各家进程 ──每 5 秒扫描──▶                    Crabs.app ──▶ 每个会话一个悬浮窗口
```

- `hooks/crab-hook.sh` 把 hook 事件转成每个会话一个的小 JSON 状态文件。总是返回 0；只有你点了允许 / 拒绝时，以及 agy 要求的空 JSON 回复，才会往 stdout 输出。
- `Crabs.app` 监视这个目录，进程退出的会话会被自动清理。它还会扫描终端里在跑的各家进程，所以在 Crabs 启动之前就已经开着的会话也会有 Clawd。
- 后台会话（`/background`、`claude --bg`）真正开始干活后才会有 Clawd。Claude Code 的 daemon 预热的空白会话，以及转到后台后没再用过的副本，都不会显示。标签页正看着某个后台会话时，两者只算一只。
- 有授权请求时，hook 把它写到 `~/.claude/crabs/approvals/`（只有你自己能读），等 App 回话。App 没在运行就不等。
- 加载 GIF 时会自动测出 Clawd 的"像素单位"（也就是腿的宽度），让所有动画显示成同样大小、脚踩在同一条线上。你自己放进去的 GIF 也会自动适配。

```
hooks/crab-hook.sh     hook：事件 → 会话状态文件，授权请求
hooks/crab-usage.sh    状态栏脚本：记录 Claude 的额度
hooks/setup.sh         往各家 CLI 的配置里加上 / 去掉 hook
app/Sources/
  AppDelegate.swift    主控制器：同步、排队、提醒、重命名
  main.swift           入口和调试命令
  Crab.swift           单只螃蟹：状态 → 动画、气泡、右键菜单
  Sprites.swift        GIF 加载，自动统一缩放和脚底对齐
  Pets.swift           其他 CLI 的吉祥物（Codex 宠物图集格式）
  Approvals.swift      授权请求和"允许 / 拒绝"面板
  Usage.swift          各账号的额度
  Config.swift         设置 + 沿边几何（旋转、定位、拖拽落点）
  StatusMenu.swift     菜单栏图标、会话列表、演示模式
  CrabWindow.swift     Clawd 视图（旋转、拖拽）、点击穿透的悬浮窗、气泡
  Discovery.swift      找出在跑、但还没触发过 hook 的会话
  Background.swift     把标签页和它正在看的后台会话合并成一只
  Terminals.swift      终端适配层
  Proc.swift           进程信息（libproc、sysctl）
  Store.swift, Model.swift
```

### 终端

| 终端 | 点击后跳到 |
|---|---|
| iTerm2、Terminal.app | 对应的标签页 |
| WezTerm | 对应的窗格 |
| tmux | 对应的窗格，再切到正连着它的那个终端标签页 |
| Ghostty | Crabs 运行期间你在那个窗格里发过消息，就能精确跳到；否则按工作目录找，有几个都符合时只把 Ghostty 切到前台 |
| kitty | 配置了 `allow_remote_control` 和 `listen_on` 时跳到对应窗口，否则只切到 kitty |
| 其他 | 只把 App 切到前台 |

要支持新终端，在 `Terminals.swift` 里实现 `TerminalAdapter` 协议（`handles` / `focus` / `isFocused`），再注册到 `Terminals.adapters`。欢迎提 PR。

## 开发

```bash
scripts/dev.sh               # 构建，并替换掉正在运行的 Crabs（真实会话照常显示）
scripts/dev.sh --demo        # 同上，再加 5 个轮流切换所有状态的假会话
tests/run.sh                 # 跑全部测试：hook、安装脚本、App 逻辑
scripts/package.sh           # 打包通用二进制的发布 zip，输出到 dist/
scripts/setup-signing.sh     # 可选：固定本地代码签名（见下）

build/Crabs.app/Contents/MacOS/Crabs --preview out.png        # 所有动画统一缩放后的对照图
build/Crabs.app/Contents/MacOS/Crabs --preview-edges out.png  # 四条边的朝向
build/Crabs.app/Contents/MacOS/Crabs --preview-pets out.png   # 其他 CLI 的吉祥物
build/Crabs.app/Contents/MacOS/Crabs --discover               # 列出在各终端里找到的会话
```

- **固定签名**：临时签名的构建每次身份都不一样，所以重新构建后 macOS 可能会再问一次控制终端的权限。`scripts/setup-signing.sh` 会在登录钥匙串里创建一个自签名证书 "Crabs Local Signing"，之后 `build.sh` 会自动用它签名。第一次钥匙串询问时选 **"始终允许"**。
- **调试 hook**：运行 `touch ~/.claude/crabs/debug` 后，每种事件最近一次的原始数据会保存到 `~/.claude/crabs/payloads/`。
- **发布**：推送一个 `v*` 标签，GitHub Actions 会构建通用二进制的 App，并把 zip 附到 Release 上。

## 卸载

```bash
./uninstall.sh
```

只会从各家 CLI 的配置里删掉 Crabs 自己的条目（删之前先备份），以及 App、`~/.claude/crabs/` 和本地签名证书（如果你创建过的话）。

## 说明

- 界面支持中文和英文（菜单栏 → Language / 语言）。hook 生成的活动描述目前仍是中文。
- Release 里的构建是临时签名，没有经过 Apple 公证。`install.sh` 会帮你去掉下载文件的隔离标记。

## 致谢

- Clawd 动画素材来自 [marciogranzotto/clawd-tank](https://github.com/marciogranzotto/clawd-tank)（MIT）。
- 灵感来自 [rullerzhou-afk/clawd-on-desk](https://github.com/rullerzhou-afk/clawd-on-desk)，一个支持多种编程 Agent、功能完整的桌宠。Crabs 是"一个会话一只螃蟹"的极简版本。
- Clawd 是 Anthropic 旗下 Claude Code 的吉祥物。Codex 是 OpenAI 的产品，Grok 是 xAI 的产品，Antigravity 是 Google 的产品。本项目是非官方的爱好者作品，与它们都没有关联，也未获认可。

## 许可证

[MIT](LICENSE)
