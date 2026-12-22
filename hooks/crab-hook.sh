#!/bin/bash
# crab-hook: Claude Code hook -> 写会话状态文件，供 Crabs.app 显示螃蟹。
# 约定：绝不向 stdout 输出（UserPromptSubmit/SessionStart 的 stdout 会进上下文），永远 exit 0。

exec 1>/dev/null 2>/dev/null

CRABS_HOME="${CRABS_HOME:-$HOME/.claude/crabs}"
SESS_DIR="$CRABS_HOME/sessions"
mkdir -p "$SESS_DIR" || exit 0

input=$(cat)
[ -n "$input" ] || exit 0

# 调试：touch ~/.claude/crabs/debug 后会记录每种事件最近一次的原始 payload
if [ -e "$CRABS_HOME/debug" ]; then
  mkdir -p "$CRABS_HOME/payloads"
  ev=$(jq -r '.hook_event_name // "unknown"' <<<"$input")
  printf '%s\n' "$input" >"$CRABS_HOME/payloads/$ev.json"
fi

sid=$(jq -r '.session_id // empty' <<<"$input")
[ -n "$sid" ] || exit 0
event=$(jq -r '.hook_event_name // empty' <<<"$input")
file="$SESS_DIR/$sid.json"

case "$event" in
  SessionEnd) rm -f "$file"; exit 0 ;;
  "") exit 0 ;;
esac

prev='{}'
if [ -f "$file" ]; then
  prev=$(cat "$file")
  jq -e . >/dev/null <<<"$prev" || prev='{}'
fi

# 找 claude 主进程 pid（只在第一次记录），供 App 判断会话是否还活着。
# 后台会话（/background、claude --bg）的进程链是 daemon → bg-pty-host → 会话进程，会话进程名是
# "claude bg-spare" 或 ".../claude/versions/x.y.z"。这两种都得认，否则会一路找到常驻的 daemon，会话结束了也清不掉
pid=$(jq -r '.pid // empty' <<<"$prev")
if [ -z "$pid" ]; then
  p=$PPID
  for _ in 1 2 3 4 5 6; do
    [ -n "$p" ] && [ "$p" -gt 1 ] 2>/dev/null || break
    comm=$(ps -o comm= -p "$p")
    case "$comm" in */claude|claude|"claude "*|*/claude/versions/*) pid=$p; break ;; esac
    p=$(ps -o ppid= -p "$p" | tr -d ' ')
  done

  # 后台会话真正干活了才显示：daemon 会预热空白会话，/background 也会留下没人用的副本，它们同样触发 SessionStart
  if [ -n "$pid" ]; then
    case "$(ps -o args= -p "$pid"; ps -o args= -p "$(ps -o ppid= -p "$pid" | tr -d ' ')")" in
      *bg-pty-host*)
        case "$event" in
          UserPromptSubmit|PreToolUse|PermissionRequest|Elicitation|Stop|StopFailure) ;;
          *) exit 0 ;;
        esac ;;
    esac
  fi
  [ -n "$pid" ] || pid=$PPID
fi

# Stop 时取最后一条回复：优先用 payload 自带字段，否则读 transcript 尾部
last_msg=""
if [ "$event" = Stop ]; then
  last_msg=$(jq -r '.last_assistant_message // empty' <<<"$input")
  if [ -z "$last_msg" ]; then
    tp=$(jq -r '.transcript_path // empty' <<<"$input")
    if [ -f "$tp" ]; then
      last_msg=$(tail -n 200 "$tp" | jq -rs '
        [ .[] | select(.type == "assistant")
          | .message.content
          | if type == "array" then [ .[] | select(.type == "text") | .text ] | join("\n") else (. // "") end
          | select(length > 0) ] | last // ""')
    fi
  fi
fi

tmp="$file.tmp.$$"
jq -c -n \
  --argjson in "$input" \
  --argjson prev "$prev" \
  --arg pid "$pid" \
  --arg lastMsg "$last_msg" \
  --arg now "$(date +%s)" \
  --arg termProgram "${TERM_PROGRAM:-}" \
  --arg itermSession "${ITERM_SESSION_ID:-}" \
  --arg bundleId "${__CFBundleIdentifier:-}" \
  --arg tmux "${TMUX:-}" \
  --arg tmuxPane "${TMUX_PANE:-}" '
  def short($s; $n): ($s // "" | tostring | gsub("\\s+"; " ") | if length > $n then .[0:$n] + "…" else . end);
  def base($p): ($p // "" | tostring | split("/") | last);
  def tooldetail($name; $i):
    if $name == "Bash" then "$ " + short($i.command; 60)
    elif ($name | test("^(Edit|Write|MultiEdit|NotebookEdit|Read)$")) then $name + " " + base($i.file_path // $i.notebook_path)
    elif ($name == "Grep" or $name == "Glob") then $name + " " + short($i.pattern; 40)
    elif $name == "WebFetch" then "WebFetch " + short($i.url; 50)
    elif $name == "WebSearch" then "WebSearch " + short($i.query; 50)
    elif ($name == "Task" or $name == "Agent") then "子代理：" + short($i.description // $i.subagent_type; 40)
    else "🔧 " + $name end;
  ($now | tonumber) as $t
  | $in.hook_event_name as $ev
  | ($prev.state // "idle") as $ps
  | ($in.tool_name // "") as $tool
  | ($in.tool_input // {}) as $ti
  | $prev
  + {
      sessionId: $in.session_id,
      cwd: ($in.cwd // $prev.cwd),
      pid: ($pid | tonumber? // null),
      updatedAt: $t,
      startedAt: ($prev.startedAt // $t),
      event: $ev,
      terminal: ($prev.terminal // {
        program: $termProgram, itermSessionId: $itermSession,
        bundleId: $bundleId, tmux: $tmux, tmuxPane: $tmuxPane
      })
    }
  + ( if $ev == "SessionStart" then
        (if ($in.source // "") == "compact" then {}
         else {state: "idle", detail: "", activity: null, tool: null, subagents: []} end)
      elif $ev == "UserPromptSubmit" then
        {state: "working", activity: "thinking", tool: null, turnStartedAt: $t, detail: "思考中…",
         lastPrompt: ($in.prompt // ""),
         firstPrompt: ($prev.firstPrompt // $in.prompt // "")}
      elif $ev == "PreToolUse" then
        ( if $tool == "AskUserQuestion" then
            {state: "attention", tool: $tool, detail: ("❓ " + short($ti.questions[0].question // "Claude 有问题问你"; 120))}
          elif $tool == "ExitPlanMode" then
            {state: "attention", tool: $tool, detail: "📋 计划写好了，等你确认"}
          else
            {state: "working", activity: "tool", tool: $tool, detail: tooldetail($tool; $ti)} end )
      elif $ev == "PostToolUse" then
        {state: "working", activity: "thinking", tool: null,
         detail: (if $ps == "attention" then "继续干活…" else $prev.detail end)}
      elif $ev == "PostToolUseFailure" then
        {state: "working", activity: "thinking", tool: null, lastFailureAt: $t,
         detail: ("❌ " + $tool + " 失败" + (if ($in.error // "") != "" then "：" + short($in.error; 60) else "" end))}
      elif $ev == "SubagentStart" then
        {subagents: ((($prev.subagents // []) + [($in.agent_id // ("anon-" + ($t | tostring)))]) | unique)}
      elif $ev == "SubagentStop" then
        ( ($prev.subagents // []) as $sa
          | {subagents: (if ($in.agent_id // "") != "" then ($sa - [$in.agent_id]) else $sa[1:] end)} )
      elif $ev == "PreCompact" then
        {state: "working", activity: "compacting", tool: null, detail: "🧹 压缩上下文…"}
      elif $ev == "PostCompact" then
        (if ($in.trigger // "") == "manual" then {state: "done", activity: null, detail: "🧹 上下文已压缩"}
         else {activity: "thinking", detail: "压缩完成，继续…"} end)
      elif $ev == "Elicitation" then
        {state: "attention", detail: ("❓ " + short($in.message // "MCP 工具需要你输入"; 120))}
      elif $ev == "PermissionRequest" then
        {state: "attention", detail: ("需要授权：" + tooldetail($tool; $ti))}
      elif $ev == "Notification" then
        ( ($in.notification_type // "") as $nt
          | ($in.message // "") as $m
          | if ($nt == "idle_prompt" or ($m | test("waiting for your input"; "i")))
            then (if $ps == "working" then {state: "done"} else {} end)
            else {state: "attention", detail: $m} end )
      elif $ev == "Stop" then
        {state: "done", activity: null, tool: null, detail: $lastMsg, lastMessage: $lastMsg,
         turnDuration: ($t - ($prev.turnStartedAt // $t))}
      elif $ev == "StopFailure" then
        {state: "error", activity: null, tool: null, detail: ($in.error // $in.message // "出错了"),
         turnDuration: ($t - ($prev.turnStartedAt // $t))}
      else {} end )
  | .state = (.state // "idle")
  | .stateSince = (if .state != $ps or ($prev.stateSince == null) then $t else $prev.stateSince end)
' >"$tmp" && mv -f "$tmp" "$file"
rm -f "$tmp"

# 按需拉起 Crabs.app（只在会话开始/提问时检查，避免拖慢工具调用）。不想自动启动：touch ~/.claude/crabs/no-autostart
case "$event" in
  SessionStart|UserPromptSubmit)
    if [ ! -e "$CRABS_HOME/no-autostart" ] && ! pgrep -xq Crabs; then
      app="${CRABS_APP:-$HOME/Applications/Crabs.app}"
      [ -d "$app" ] && open -g "$app"
    fi
    ;;
esac
exit 0
