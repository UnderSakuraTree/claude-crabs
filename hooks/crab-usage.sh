#!/bin/bash
# Claude Code 的 statusLine 命令：把账号额度记到 ~/.claude/crabs/usage/，供 Crabs 菜单显示。
# Claude Code 只把额度（rate_limits）给状态栏脚本，hook 里没有。不输出任何内容，所以状态栏看起来和没设一样。
# 你已经有自己的状态栏：把它的命令写在后面，如  crab-usage.sh ~/my-statusline.sh   显示的仍是它的输出

raw=$(cat)
{
  dir="${CRABS_HOME:-$HOME/.claude/crabs}/usage"
  # 多账号靠 CLAUDE_CONFIG_DIR 区分
  account=
  if [ -n "${CLAUDE_CONFIG_DIR:-}" ] && [ "${CLAUDE_CONFIG_DIR%/}" != "$HOME/.claude" ]; then account=$(basename "$CLAUDE_CONFIG_DIR"); fi
  out="$dir/claude-$(printf '%s' "${account:-default}" | tr -c 'A-Za-z0-9._-' '_').json"
  mkdir -p "$dir"
  now=$(date +%s)
  # 每个会话只知道自己上次请求时的额度，闲着的会话重画状态栏时报的是旧数字。只信刚有动静的会话（看会话记录的修改时间）
  tp=$(jq -r '.transcript_path // empty' <<<"$raw")
  if [ -f "$tp" ] && [ $((now - $(stat -f %m "$tp"))) -gt 120 ]; then fresh=false; else fresh=true; fi
  old=$(jq -c . "$out") || old=null
  jq -c --arg account "$account" --argjson now "$now" --argjson fresh "$fresh" --argjson old "${old:-null}" '
    def win($n; $w): $w | select(type == "object" and .used_percentage != null) | {name: $n, used: .used_percentage, resetsAt: .resets_at};
    {agent: "claude", windows: [win("5h"; .rate_limits.five_hour), win("7d"; .rate_limits.seven_day)], updatedAt: $now}
    | if $account != "" then .account = $account else . end
    # 同一个周期里用量只增不减，取大的；周期不同时听有动静的会话
    | .windows |= map(. as $w | ([$old.windows[]? | select(.name == $w.name)] | first) as $o
        | if $o != null and ((($w.resetsAt // 0) - ($o.resetsAt // 0)) | fabs) < 600 and $o.used > $w.used then $w + {used: $o.used} else . end)
    | select((.windows | length > 0) and ($fresh or $old == null))' <<<"$raw" >"$out.$$" && [ -s "$out.$$" ] && mv -f "$out.$$" "$out"
  rm -f "$out.$$"
} >/dev/null 2>&1

[ $# -gt 0 ] && printf '%s' "$raw" | "$@"
exit 0
