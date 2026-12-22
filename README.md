# Crabs 🦀

**One Clawd per Claude Code session, crawling along the edge of your screen.**
Start a few long tasks, go do something else — the Clawd that hops is the one that's done, the one shaking red needs you. Click it to jump straight to that iTerm2 tab.

[中文说明](README.zh-CN.md)

![All states](docs/animations.png)

- **One crab per session** — run eight Claude Code sessions, get eight Clawds, each labelled with the conversation topic Claude Code writes into the tab title
- **Shows what it's doing** — thinking, running Bash, editing files, reading/searching, browsing, MCP tools, subagents, compacting
- **Never misses "your turn"** — permission prompts, `AskUserQuestion`, plan approval and MCP elicitation all turn the crab red with a sound
- **Tell them apart at a glance** — each Clawd wears a colored name tag with its working folder (worktree name if it's in one); sessions on screen get distinct colors
- **Click to jump** to the exact iTerm2 tab; hover for name, state and elapsed time
- **Native, tiny, no Electron** — a ~2 MB Swift/AppKit app plus one bash hook; nothing leaves your machine

## Requirements

- macOS 13+
- [Claude Code](https://docs.claude.com/en/docs/claude-code)
- `jq` (built into macOS 15+, otherwise `brew install jq`)
- iTerm2 for click-to-jump and tab titles (other terminals get basic support, see below)
- To build from source: Xcode Command Line Tools (`xcode-select --install`)

## Install

**From source**

```bash
git clone https://github.com/UnderSakuraTree/claude-crabs.git
cd claude-crabs
./install.sh
```

**From a release** — download `Crabs-x.y.z.zip` from [Releases](https://github.com/UnderSakuraTree/claude-crabs/releases), unzip, and run `./install.sh` inside the folder.

`install.sh` copies `Crabs.app` to `~/Applications`, the hook to `~/.claude/crabs/bin/`, and **appends** hook entries to `~/.claude/settings.json` (a timestamped backup is written first; your existing hooks are left alone). Running sessions show up within seconds; new sessions appear as soon as they start. You never need to launch the app yourself — the hook starts it when a session begins or you send a prompt. To turn that off, run `touch ~/.claude/crabs/no-autostart` and open `~/Applications/Crabs.app` yourself when you want it; delete the file to turn it back on.

The first time you click a Clawd, macOS asks whether Crabs may control iTerm2. Allow it (System Settings → Privacy & Security → Automation if you missed it).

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

## Using it

- **Click** a Clawd → jump to its iTerm2 tab. **Right-click** → mark read, rename, dismiss, quit.
- **Drag** any Clawd to any edge of any display to move the whole row there. On the left/right edges they climb the wall; on the top edge they hang upside down.
- **Menu bar Clawd**:
  - every session (state, elapsed time), click to jump
  - edge, alignment, offset, display, size (slider 50–200 % plus presets)
  - language: follow system / 中文 / English
  - sound (with a 10 s cooldown), "don't alert for turns shorter than N s" (default 20 s)
  - demo mode: 5 fake Clawds cycling through every state, handy for trying it out

![Edges](docs/edges.png)

Names come from: your custom name (right-click → Rename) › the iTerm2 tab title (Claude Code puts the conversation topic there) › the project folder.

Settings live in `~/.claude/crabs/config.json` and are picked up within a second if you edit them by hand:

```json
{ "edge": "bottom", "anchor": "end", "offset": 0, "screen": null, "sound": true,
  "size": 3.2, "minTurnSeconds": 20, "aliases": {}, "language": "system" }
```

## How it works

```
Claude Code ──hook events──▶ crab-hook.sh ──▶ ~/.claude/crabs/sessions/<session_id>.json
                                                            │  (polled every 0.4 s)
iTerm2 tabs + claude processes ──scan every 5 s──▶   Crabs.app ──▶ one floating window per session
```

- `hooks/crab-hook.sh` turns hook events into a small JSON state file per session (~40 ms, never writes to stdout, always exits 0).
- `Crabs.app` watches that folder, removes sessions whose `claude` process has exited, and also scans iTerm2 tabs for `claude` processes. That scan is how sessions that were already running before Crabs started still get a Clawd.
- Background sessions (`/background`, `claude --bg`) get a Clawd once they actually do something. Blank sessions that Claude Code's daemon keeps warm, and background copies you never prompted, stay hidden. While a tab is showing a background session, the two share one Clawd.
- The Clawd GIFs are measured at load time (Clawd "pixel" = leg width) so every animation renders at the same scale with feet on the same line — drop in your own GIFs and they'll fit.

```
hooks/crab-hook.sh     hook: event → session state file
app/Sources/
  main.swift           controller: sync, layout, alerts, rename
  Crab.swift           one crab: state → animation, bubble, context menu
  Sprites.swift        GIF loading + automatic scale/feet normalization
  Config.swift         settings + edge geometry (rotation, placement, drag-drop)
  StatusMenu.swift     menu bar item, session list, demo mode
  CrabWindow.swift     sprite view (rotation, drag), click-through panels, bubble
  Discovery.swift      finds running claude processes (libproc + iTerm2 ttys)
  Background.swift     merges a tab with the background session it is showing
  Terminals.swift      terminal adapters
  Store.swift, Model.swift
```

### Other terminals

The hook records `TERM_PROGRAM`, `__CFBundleIdentifier`, `ITERM_SESSION_ID`, `TMUX` and `TMUX_PANE`. Terminals without a dedicated adapter fall back to "bring that app to the front". To add one (Ghostty, WezTerm, Terminal.app, tmux…), implement `TerminalAdapter` (`handles` / `focus` / `isFocused`) in `Terminals.swift` and register it in `Terminals.adapters`. PRs welcome.

## Development

```bash
scripts/dev.sh               # build and replace the running Crabs (real sessions keep showing)
scripts/dev.sh --demo        # plus 5 fake Clawds cycling through every state
scripts/package.sh           # universal release zip → dist/
scripts/setup-signing.sh     # optional: stable local code signature (see below)

build/Crabs.app/Contents/MacOS/Crabs --preview out.png        # every animation, normalized
build/Crabs.app/Contents/MacOS/Crabs --preview-edges out.png  # the four edge orientations
build/Crabs.app/Contents/MacOS/Crabs --discover               # running sessions found in iTerm2
```

- **Stable signature.** Ad-hoc signed builds get a new identity every time, so macOS may ask again for the iTerm2 permission after a rebuild. `scripts/setup-signing.sh` creates a self-signed "Crabs Local Signing" identity in your login keychain. `build.sh` uses it automatically. Choose **Always Allow** the first time the keychain asks.
- **Debugging hooks.** `touch ~/.claude/crabs/debug` saves the latest raw payload of each event type to `~/.claude/crabs/payloads/`.
- **Releases.** Push a `v*` tag. GitHub Actions builds the universal app and attaches the zip to a release.

## Uninstall

```bash
./uninstall.sh
```

This removes only Crabs' own entries from `~/.claude/settings.json` (it backs the file up first), plus the app, `~/.claude/crabs/`, and the local signing identity, if you created one.

## Notes

- The UI is available in Chinese and English (menu bar → Language). Hook-generated activity details are still Chinese.
- Release builds are ad-hoc signed, not notarized. `install.sh` clears the quarantine flag for you.

## Credits

- Clawd animations by [marciogranzotto/clawd-tank](https://github.com/marciogranzotto/clawd-tank) (MIT).
- Inspired by [rullerzhou-afk/clawd-on-desk](https://github.com/rullerzhou-afk/clawd-on-desk), a full-featured desktop pet for many coding agents. Crabs is the minimalist one-crab-per-session take.
- Clawd is the mascot of Claude Code by Anthropic. This is an unofficial fan project, not affiliated with or endorsed by Anthropic.

## License

[MIT](LICENSE)
