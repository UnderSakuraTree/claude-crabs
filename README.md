# Crabs 🦀

**One Clawd per Claude Code session, crawling along the edge of your screen. Codex, Grok and Antigravity CLI sessions get their own mascots.**
Start a few long tasks, go do something else — the Clawd that hops is the one that's done, the one shaking red needs you. Click it to jump straight to that terminal tab.

[中文说明](README.zh-CN.md)

![All states](docs/animations.png)

- **One crab per session** — run eight Claude Code sessions, get eight Clawds, each labelled with the conversation topic Claude Code writes into the tab title
- **Shows what it's doing** — thinking, running Bash, editing files, reading/searching, browsing, MCP tools, subagents, compacting
- **Never misses "your turn"** — permission prompts, `AskUserQuestion`, plan approval and MCP elicitation all turn the crab red with a sound
- **Tell them apart at a glance** — each Clawd wears a colored name tag with its working folder (worktree name if it's in one); sessions on screen get distinct colors
- **Other agents too** — [Codex](https://github.com/openai/codex), Grok and Antigravity CLI (`agy`) sessions show up as their own mascots; a small symbol on the name tag marks background, desktop-app, editor and headless sessions
- **Approve from the crab** — Claude Code and Codex permission requests pop up next to it with the full command and Allow / Deny buttons
- **Usage at a glance** — how much of each account's 5-hour and weekly limits is used, in the menu bar
- **Click to jump** to the exact tab or pane in iTerm2, Terminal.app, Ghostty, WezTerm, kitty or tmux; hover for name, state and elapsed time
- **Native, tiny, no Electron** — a small Swift/AppKit app plus a bash hook; nothing leaves your machine

## Requirements

- macOS 13+
- [Claude Code](https://docs.claude.com/en/docs/claude-code)
- `jq` (built into macOS 15+, otherwise `brew install jq`)
- Any terminal. Tab titles as names need iTerm2; see [Terminals](#terminals) for what click-to-jump can do where
- To build from source: Xcode Command Line Tools (`xcode-select --install`)

## Install

**From source**

```bash
git clone https://github.com/UnderSakuraTree/claude-crabs.git
cd claude-crabs
./install.sh
```

**From a release** — download `Crabs-x.y.z.zip` from [Releases](https://github.com/UnderSakuraTree/claude-crabs/releases), unzip, and run `./install.sh` inside the folder.

`install.sh` copies `Crabs.app` to `~/Applications`, the hooks to `~/.claude/crabs/bin/`, and adds hook entries to the config of each CLI you have (a timestamped backup is written first; your existing hooks are left alone):

| CLI | File | Note |
|---|---|---|
| Claude Code | `~/.claude/settings.json` | Also sets a `statusLine` that prints nothing, because Claude Code only tells status lines about usage. If you already have a status line it is left alone; put `~/.claude/crabs/bin/crab-usage.sh` in front of its command to get usage too |
| Codex | `~/.codex/hooks.json` | **Run `/hooks` inside Codex once and trust the new hooks** — Codex ignores them until you do |
| Grok | `~/.grok/hooks/crabs.json` | |
| Antigravity CLI | `~/.gemini/config/hooks.json` | |

 Running sessions show up within seconds; new sessions appear as soon as they start. You never need to launch the app yourself — the hook starts it when a session begins or you send a prompt. To turn that off, run `touch ~/.claude/crabs/no-autostart` and open `~/Applications/Crabs.app` yourself when you want it; delete the file to turn it back on.

The first time you click a Clawd, macOS asks whether Crabs may control your terminal. Allow it (System Settings → Privacy & Security → Automation if you missed it).

## What the Clawds mean

| Clawd | Meaning |
|---|---|
| Thought bubble | Just prompted / thinking between tools (occasionally strolls around) |
| Building · typing · magnifier · beacon · wizard | Running Bash · editing files · reading/searching · web · MCP tool |
| Conducting · juggling | 1 · 2+ subagents running |
| Sweeping | Compacting context |
| Dizzy for a moment | A tool call just failed |
| Hopping + green ✓ | Turn finished and you haven't looked yet (sound) |
| Shaking red + ! | Needs you: permission, a question, plan approval, MCP input (sound) |
| Orange ! | Still needs you, but you've already clicked it |
| Dizzy + × | Turn failed (API error etc.) |
| Sleeping · idle | New session · seen / waiting for your next prompt |
| Walking away | Session ended |

If you're already looking at that tab when a turn ends, the Clawd stays quiet and marks itself read.

## Other agents

![Mascots](docs/agents.png)

| | Codex | Grok | Antigravity (`agy`) |
|---|---|---|---|
| Working / done / error | ✓ | ✓ | ✓ |
| Tells you when it needs permission | ✓ | ✓ | — (no hook for it) |
| Allow / Deny from the crab | ✓ | — (its hooks can't approve) | — |
| Usage in the menu | ✓ with a ChatGPT login | — (no command for it) | ✓ |

If you have the Codex extension for VS Code, Cursor or Windsurf, Crabs shows the official Codex mascot from it. The drawings in this repo are our own. To use another look, put a Codex-style pet sheet at `~/.claude/crabs/pets/<codex|grok|agy>.png`.

Headless runs (`claude -p`, `codex exec`, …) are hidden by default. Menu bar → **Show sessions from** picks which agents and kinds of session you see.

## Approving from the crab

When Claude Code or Codex asks for permission, a panel opens next to that crab with the complete command or edit. It stays for 20 seconds; after that, hover the crab to bring it back.

- **Claude Code** keeps its own prompt open in the terminal at the same time. Whichever you answer first counts.
- **Codex** shows its own prompt only after the crab gives up. That happens as soon as you switch to the terminal, click **Terminal**, or after 110 seconds.
- Questions and plan approvals still have to be answered in the terminal.
- When Crabs isn't running, or you turn this off in the menu, everything works as if Crabs weren't there.

## Using it

- **Click** a Clawd → jump to its terminal tab. **Right-click** → mark read, rename, dismiss, quit.
- **Drag** any Clawd to any edge of any display to move the whole row there. On the left/right edges they climb the wall; on the top edge they hang upside down.
- **Menu bar Clawd**:
  - every session (state, elapsed time), click to jump
  - usage of each account, which sessions to show, approving from the crab on/off
  - edge, alignment, offset, display, size (slider 50–200 % plus presets)
  - language: follow system / 中文 / English
  - sound (with a 10 s cooldown), "don't alert for turns shorter than N s" (default 20 s)
  - demo mode: 5 fake sessions cycling through every state, handy for trying it out

![Edges](docs/edges.png)

Names come from: your custom name (right-click → Rename) › the iTerm2 tab title (Claude Code puts the conversation topic there) › the project folder.

Settings live in `~/.claude/crabs/config.json` and are picked up within a second if you edit them by hand:

```json
{ "edge": "bottom", "anchor": "end", "offset": 0, "screen": null, "sound": true,
  "size": 3.2, "minTurnSeconds": 20, "aliases": {}, "language": "system",
  "hiddenAgents": [], "hiddenSurfaces": ["headless"], "approvals": true }
```

## How it works

```
Claude Code, Codex, Grok, agy ──hook events──▶ crab-hook.sh ──▶ ~/.claude/crabs/sessions/<session_id>.json
                                                                     │  (polled every 0.4 s)
running agent processes in terminals ──scan every 5 s──▶       Crabs.app ──▶ one floating window per session
```

- `hooks/crab-hook.sh` turns hook events into a small JSON state file per session (always exits 0; writes to stdout only for a decision you clicked, and the empty JSON reply agy expects).
- `Crabs.app` watches that folder, removes sessions whose process has exited, and also scans terminals for running agents. That scan is how sessions that were already running before Crabs started still get a Clawd.
- Background sessions (`/background`, `claude --bg`) get a Clawd once they actually do something. Blank sessions that Claude Code's daemon keeps warm, and background copies you never prompted, stay hidden. While a tab is showing a background session, the two share one Clawd.
- For a permission request the hook writes it to `~/.claude/crabs/approvals/` (readable only by you) and waits for the app to answer. It only waits while the app is running.
- The Clawd GIFs are measured at load time (Clawd "pixel" = leg width) so every animation renders at the same scale with feet on the same line — drop in your own GIFs and they'll fit.

```
hooks/crab-hook.sh     hook: event → session state file, permission requests
hooks/crab-usage.sh    status line: records Claude usage
hooks/setup.sh         adds/removes the hook entries of every CLI
app/Sources/
  AppDelegate.swift    controller: sync, layout, alerts, rename
  main.swift           entry point and debug commands
  Crab.swift           one crab: state → animation, bubble, context menu
  Sprites.swift        GIF loading + automatic scale/feet normalization
  Pets.swift           mascots of the other agents (Codex pet sheet format)
  Approvals.swift      permission requests and the Allow / Deny panel
  Usage.swift          usage of each account
  Config.swift         settings + edge geometry (rotation, placement, drag-drop)
  StatusMenu.swift     menu bar item, session list, demo mode
  CrabWindow.swift     sprite view (rotation, drag), click-through panels, bubble
  Discovery.swift      finds running agents that haven't fired a hook yet
  Background.swift     merges a tab with the background session it is showing
  Terminals.swift      terminal adapters
  Proc.swift           process info (libproc, sysctl)
  Store.swift, Model.swift
```

### Terminals

| Terminal | Click jumps to |
|---|---|
| iTerm2, Terminal.app | the exact tab |
| WezTerm | the exact pane |
| tmux | the exact pane, then the tab of whichever terminal is attached to it |
| Ghostty | the exact split once you've sent a prompt from it while Crabs was running. Before that it goes by working directory, and only brings Ghostty to the front if several match |
| kitty | the exact window if `allow_remote_control` and `listen_on` are set, otherwise just kitty |
| anything else | the app |

To add one, implement `TerminalAdapter` (`handles` / `focus` / `isFocused`) in `Terminals.swift` and register it in `Terminals.adapters`. PRs welcome.

## Development

```bash
scripts/dev.sh               # build and replace the running Crabs (real sessions keep showing)
scripts/dev.sh --demo        # plus 5 fake sessions cycling through every state
tests/run.sh                 # all tests: hook, setup script, app logic
scripts/package.sh           # universal release zip → dist/
scripts/setup-signing.sh     # optional: stable local code signature (see below)

build/Crabs.app/Contents/MacOS/Crabs --preview out.png        # every animation, normalized
build/Crabs.app/Contents/MacOS/Crabs --preview-edges out.png  # the four edge orientations
build/Crabs.app/Contents/MacOS/Crabs --preview-pets out.png   # the other agents' mascots
build/Crabs.app/Contents/MacOS/Crabs --discover               # running sessions found in terminals
```

- **Stable signature.** Ad-hoc signed builds get a new identity every time, so macOS may ask again for permission to control your terminal after a rebuild. `scripts/setup-signing.sh` creates a self-signed "Crabs Local Signing" identity in your login keychain. `build.sh` uses it automatically. Choose **Always Allow** the first time the keychain asks.
- **Debugging hooks.** `touch ~/.claude/crabs/debug` saves the latest raw payload of each event type to `~/.claude/crabs/payloads/`.
- **Releases.** Push a `v*` tag. GitHub Actions builds the universal app and attaches the zip to a release.

## Uninstall

```bash
./uninstall.sh
```

This removes only Crabs' own entries from the CLIs' config files (it backs them up first), plus the app, `~/.claude/crabs/`, and the local signing identity, if you created one.

## Notes

- The UI is available in Chinese and English (menu bar → Language). Hook-generated activity details are still Chinese.
- Release builds are ad-hoc signed, not notarized. `install.sh` clears the quarantine flag for you.

## Credits

- Clawd animations by [marciogranzotto/clawd-tank](https://github.com/marciogranzotto/clawd-tank) (MIT).
- Inspired by [rullerzhou-afk/clawd-on-desk](https://github.com/rullerzhou-afk/clawd-on-desk), a full-featured desktop pet for many coding agents. Crabs is the minimalist one-crab-per-session take.
- Clawd is the mascot of Claude Code by Anthropic. Codex is by OpenAI, Grok by xAI and Antigravity by Google. This is an unofficial fan project, not affiliated with or endorsed by any of them.

## License

[MIT](LICENSE)
