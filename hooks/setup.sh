#!/bin/bash
# 往各家 CLI 的配置里加上 / 去掉 Crabs 的 hook：setup.sh add|remove
# 只动 Crabs 自己的条目，改之前先备份；内容没变化就不写。install.sh 和 uninstall.sh 用它。
set -euo pipefail

mode="${1:?usage: setup.sh add|remove}"
BIN="$HOME/.claude/crabs/bin"
HOOK="$BIN/crab-hook.sh"
USAGE="$BIN/crab-usage.sh"
STAMP=$(date +%Y%m%d%H%M%S)

# save <文件> <新内容>：备份后整体替换；软链接写到它指向的文件，不把链接换成普通文件
save() {
  local f=$1 new=$2 tmp
  if [ -L "$f" ]; then f=$(readlink -f "$f"); fi
  if [ -f "$f" ] && [ "$(jq -S . "$f")" = "$(jq -S . <<<"$new")" ]; then return; fi
  mkdir -p "$(dirname "$f")"
  # 一次运行里同一个文件可能改两回，只留最初的那份
  if [ -f "$f" ] && [ ! -e "$f.bak.$STAMP" ]; then cp -p "$f" "$f.bak.$STAMP"; fi
  tmp=$(mktemp "$f.XXXXXX")
  jq . <<<"$new" >"$tmp"
  [ -f "$f" ] && chmod "$(stat -f %Lp "$f")" "$tmp"
  mv "$tmp" "$f"
  echo "  updated $f"
}
content() { if [ -s "$1" ]; then cat "$1"; else echo '{}'; fi; }

# Claude / Codex / Grok 的格式一样：.hooks.<事件> = [{hooks: [{type, command, timeout}]}]
JQ_HOOKS='
  def drop($cmd): if .hooks then
      .hooks |= (with_entries(.value |= (map(if any(.hooks[]?; .command == $cmd) then .hooks |= map(select(.command != $cmd)) else . end)
                                         | map(select((.hooks | length) > 0))))
                 | with_entries(select(.value | length > 0)))
    else . end;
  def put($cmd; $evs): reduce ($evs | to_entries[]) as $e (drop($cmd);
      .hooks[$e.key] = ((.hooks[$e.key] // []) + [{hooks: [{type: "command", command: $cmd, timeout: $e.value}]}]));'
hooks() {  # hooks <文件> <命令> <事件→超时秒数 JSON>
  local f=$1 cmd=$2 evs=$3
  if [ "$mode" = add ]; then
    save "$f" "$(content "$f" | jq --arg cmd "$cmd" --argjson evs "$evs" "$JQ_HOOKS put(\$cmd; \$evs)")"
  elif [ -f "$f" ]; then
    save "$f" "$(content "$f" | jq --arg cmd "$cmd" "$JQ_HOOKS drop(\$cmd)")"
  fi
}

# ---- Claude Code（Grok 默认也读这份）----
CLAUDE="$HOME/.claude/settings.json"
# PermissionRequest 要等你在螃蟹上点，超时放长；Crabs 没开时 hook 立刻返回，不会拖住 Claude
EVS='{"SessionStart":5,"UserPromptSubmit":5,"PreToolUse":5,"PostToolUse":5,"PostToolUseFailure":5,"PermissionRequest":600,
      "Notification":5,"Stop":5,"StopFailure":5,"SessionEnd":5,"SubagentStart":5,"SubagentStop":5,"PreCompact":5,"PostCompact":5,"Elicitation":5}'
# Interrupt 是 2.1.335 加的。2.1.101 之前的版本遇到不认识的事件会让整个配置文件失效，所以太旧就不写
ver=$( (claude --version 2>/dev/null || true) | grep -oE '^[0-9]+\.[0-9]+\.[0-9]+' || true)
if [ -n "$ver" ] && [ "$(printf '%s\n' 2.1.101 "$ver" | sort -V | head -1)" = 2.1.101 ]; then
  EVS=$(jq -c '. + {Interrupt: 5}' <<<"$EVS")
fi
hooks "$CLAUDE" "$HOOK" "$EVS"
# 额度要靠状态栏脚本拿；你有自己的状态栏就不动它
if [ "$mode" = add ]; then
  if jq -e '.statusLine == null' "$CLAUDE" >/dev/null; then
    save "$CLAUDE" "$(jq --arg c "$USAGE" '.statusLine = {type: "command", command: $c}' "$CLAUDE")"
  elif ! jq -e --arg c "$USAGE" '.statusLine.command // "" | contains($c)' "$CLAUDE" >/dev/null; then
    echo "  You already have a statusLine. To show Claude usage in Crabs, put this in front of its command: $USAGE"
  fi
elif [ -f "$CLAUDE" ]; then
  save "$CLAUDE" "$(jq --arg c "$USAGE" '(.statusLine.command // "") as $cur
    | if $cur == $c then del(.statusLine) elif ($cur | startswith($c + " ")) then .statusLine.command = ($cur | ltrimstr($c + " ")) else . end' "$CLAUDE")"
fi

# ---- 其他 CLI：装了才加 ----
if [ "$mode" = remove ] || [ -d "$HOME/.codex" ]; then
  # SessionEnd / Interrupt 的超时上限是 3 秒
  hooks "$HOME/.codex/hooks.json" "$HOOK codex" '{"SessionStart":5,"UserPromptSubmit":5,"PreToolUse":5,"PermissionRequest":120,"PostToolUse":5,
    "PostModelRequest":5,"PreCompact":5,"PostCompact":5,"SubagentStart":5,"SubagentStop":5,"Stop":5,"SessionEnd":3,"Interrupt":3}'
fi
if [ "$mode" = remove ] || [ -d "$HOME/.grok" ]; then
  # 其余事件 Grok 从 ~/.claude/settings.json 读；命令一字不差时 Grok 只跑一次，所以在这里重复登记也没关系
  hooks "$HOME/.grok/hooks/crabs.json" "$HOOK" '{"SessionStart":5,"UserPromptSubmit":5,"PreToolUse":5,"PostToolUse":5,"PostToolUseFailure":5,
    "Notification":5,"Stop":5,"StopFailure":5,"StopCancelled":5,"SessionEnd":5,"SubagentStart":5,"SubagentStop":5,"PreCompact":5,"PostCompact":5}'
fi
AGY="$HOME/.gemini/config/hooks.json"
if [ "$mode" = add ] && [ -d "$HOME/.gemini/antigravity-cli" ]; then
  # 不挂 PreToolUse：那个事件的回复会影响 agy 要不要执行工具
  save "$AGY" "$(content "$AGY" | jq --arg cmd "$HOOK agy" '
    {type: "command", command: $cmd, timeout: 5} as $h
    | .crabs = {SessionStart: [$h], PreInvocation: [$h], PostInvocation: [$h], Stop: [$h], PostToolUse: [{matcher: "*", hooks: [$h]}]}')"
elif [ "$mode" = remove ] && [ -f "$AGY" ]; then
  save "$AGY" "$(jq 'del(.crabs)' "$AGY")"
fi

# 这两个文件原本不存在、是 Crabs 建的：去掉自己的条目后空了就删掉
if [ "$mode" = remove ]; then
  for f in "$HOME/.grok/hooks/crabs.json" "$HOME/.codex/hooks.json" "$AGY"; do
    if [ -f "$f" ] && jq -e '. == {} or . == {hooks: {}}' "$f" >/dev/null; then rm -f "$f"; echo "  removed $f"; fi
  done
fi
