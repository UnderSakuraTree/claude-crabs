#!/bin/bash
# crab-hook [codex|agy]：Claude Code / Codex / Grok / Antigravity CLI 的 hook -> 写会话状态文件，供 Crabs.app 显示。
# 约定：除了授权结果和 agy 要求的空回复，绝不向 stdout 输出（SessionStart 等的 stdout 会进上下文），永远 exit 0。

exec 3>&1 1>/dev/null 2>/dev/null

CRABS_HOME="${CRABS_HOME:-$HOME/.claude/crabs}"
SESS_DIR="$CRABS_HOME/sessions"
APPROVALS="$CRABS_HOME/approvals"
mkdir -p "$SESS_DIR" || exit 0

raw=$(cat)
[ -n "$raw" ] || exit 0

# Grok 会直接读 ~/.claude/settings.json 里的 hook，命令和 Claude 完全一样，只能靠环境变量认。
# 还要对上会话 id：在 Grok 里跑的 claude 也会继承到这个变量
agent="${1:-claude}"
[ -n "${GROK_SESSION_ID:-}" ] && [[ "$raw" == *"$GROK_SESSION_ID"* ]] && agent=grok

# agy 要求 stdout 是 JSON。只回"没意见"；PreToolUse 的默认回复等于放行，所以不挂那个事件
if [ "$agent" = agy ]; then
  case "$raw" in
    *'"hookEventName":"Stop"'*|*'"hookEventName": "Stop"'*) printf '{"decision":"stop"}' >&3 ;;
    *) printf '{}' >&3 ;;
  esac
fi

# 各家字段名和事件名不同，先统一成 Claude Code 的写法；第一行是给 shell 用的字段
norm=$(jq -c --arg agent "$agent" '
  def tool($n): ({
      run_terminal_command:"Bash", run_command:"Bash", shell:"Bash", exec_command:"Bash",
      read_file:"Read", view_file:"Read", list_dir:"Read", grep:"Grep", grep_search:"Grep", find_by_name:"Glob",
      write:"Write", write_file:"Write", write_to_file:"Write", search_replace:"Edit", replace_file_content:"Edit",
      multi_replace_file_content:"Edit", apply_patch:"Edit", Delete:"Edit",
      web_search:"WebSearch", search_web:"WebSearch", web_fetch:"WebFetch", read_url_content:"WebFetch"
    }[$n] // $n);
  def pick(f): [f | select(type == "string" and length > 0)] | first // null;
  (.hook_event_name // .hookEventName // "") as $ev
  | (.tool_name // .toolName // .toolCall.name // "") as $tool
  | (.tool_input // .toolInput // .toolCall.args // {}) as $ti
  | . + {
      session_id: (.session_id // .sessionId // .conversationId // ""),
      tool_name: tool($tool),
      tool_input: (if ($ti | type) == "object" then $ti + ({
          command: pick($ti.command, $ti.cmd, $ti.CommandLine),
          file_path: pick($ti.file_path, $ti.path, $ti.target_file, $ti.TargetFile, $ti.AbsolutePath),
          pattern: pick($ti.pattern, $ti.Query), query: pick($ti.query), url: pick($ti.url, $ti.Url)
        } | with_entries(select(.value != null))) else {} end),
      notification_type: (.notification_type // .notificationType),
      last_assistant_message: (.last_assistant_message // .lastAssistantMessage),
      hook_event_name: (
        if $agent == "agy" then
          # 子代理有自己的 conversationId，不单独算一个会话
          if (.rootConversationId // .conversationId) != .conversationId then "Skip"
          elif $ev == "PreInvocation" then (if (.invocationNum // 0) == 0 then "UserPromptSubmit" else "Thinking" end)
          elif $ev == "PostToolUse" and (.error // "") != "" then "PostToolUseFailure"
          elif $ev == "Stop" then
            (if .terminationReason == "ERROR" then "StopFailure"
             elif .terminationReason == "USER_CANCELED" then "Interrupt"
             elif .fullyIdle == false then "Thinking" else "Stop" end)
          else $ev end
        elif $ev == "StopCancelled" then "Interrupt"
        elif $ev == "PostModelRequest" then (if (.error // null) != null then "StopFailure" else "Skip" end)
        else $ev end)
    }
  | if $agent == "agy" then .prompt = (.lastUserInput // "") else . end
  | if (.error | type) == "object" then .error = (.error.message // (.error | tostring)) else . end
  # 空字段写成 "-"：shell 的 read 会把连续的制表符当成一个，字段就错位了
  | ([.hook_event_name, .session_id, .tool_name] | map(if . == "" then "-" else . end) | join("\t")), .
' <<<"$raw")
[ -n "$norm" ] || exit 0
IFS=$'\t' read -r event sid tool <<<"$(jq -r 'select(type == "string")' <<<"${norm%%$'\n'*}")"
input="${norm#*$'\n'}"

# 调试：touch ~/.claude/crabs/debug 后会记录每种事件最近一次的原始 payload
if [ -e "$CRABS_HOME/debug" ]; then
  mkdir -p "$CRABS_HOME/payloads"
  case "$agent" in claude) pre= ;; *) pre="$agent-" ;; esac
  printf '%s\n' "$raw" >"$CRABS_HOME/payloads/$pre${event:-unknown}.json"
fi

# sid 会用作文件名
case "$sid" in ""|-|.*|*[!A-Za-z0-9._-]*) exit 0 ;; esac
file="$SESS_DIR/$sid.json"

# 授权请求的指纹：同一条命令执行完，说明已经在终端里批过了
approval_key() { jq -cS '[.tool_name, (.tool_input.command // .tool_input)]' <<<"$input" | md5 -q; }
case "$event" in
  SessionEnd) rm -f "$file" "$APPROVALS/$sid".*; exit 0 ;;
  ""|-|Skip) exit 0 ;;
  SessionStart|UserPromptSubmit|Stop|StopFailure|Interrupt) rm -f "$APPROVALS/$sid".* ;;
  PostToolUse|PostToolUseFailure)
    for f in "$APPROVALS/$sid".*; do [ -e "$f" ] && rm -f "$APPROVALS/$sid.$(approval_key)".*; break; done ;;
esac

prev='{}'
if [ -f "$file" ]; then
  prev=$(cat "$file")
  jq -e . >/dev/null <<<"$prev" || prev='{}'
fi

# 找会话主进程 pid（只在第一次记录），供 App 判断会话是否还活着。
# Claude 后台会话（/background、claude --bg）的进程链是 daemon → bg-pty-host → 会话进程，会话进程名是
# "claude bg-spare" 或 ".../claude/versions/x.y.z"。这两种都得认，否则会一路找到常驻的 daemon，会话结束了也清不掉
IFS=$'\t' read -r pid surface tty <<<"$(jq -r '[.pid // "-", .surface // "-", .tty // "-"] | @tsv' <<<"$prev")"
[ "$pid" = - ] && pid=
if [ -z "$pid" ] || [ "$surface" = - ]; then
  if [ -z "$pid" ]; then
    p=$PPID
    for _ in 1 2 3 4 5 6; do
      [ -n "$p" ] && [ "$p" -gt 1 ] 2>/dev/null || break
      comm=$(ps -o comm= -p "$p")
      case "$agent:$comm" in
        claude:*/claude|claude:claude|claude:"claude "*|claude:*/claude/versions/*) pid=$p; break ;;
        codex:codex|codex:*/codex|agy:agy|agy:*/agy|grok:grok|grok:*/grok|grok:*/grok-*) pid=$p; break ;;
      esac
      p=$(ps -o ppid= -p "$p" | tr -d ' ')
    done
  fi

  # 会话从哪来：terminal 终端 / background 后台 / app 桌面 App / ide 编辑器插件 / headless 脚本调用（claude -p、codex exec…）
  surface=terminal tty=
  if [ -n "$pid" ]; then
    args=$(ps -o args= -p "$pid")
    parent=$(ps -o args= -p "$(ps -o ppid= -p "$pid" | tr -d ' ')")
    tty=$(ps -o tty= -p "$pid" | tr -d ' ')
    case "$tty" in ""|"??") tty= ;; *) tty="/dev/$tty" ;; esac
    case "$agent:${CLAUDE_CODE_ENTRYPOINT:-}" in
      claude:claude-desktop*) surface=app ;;
      claude:*vscode*|claude:*jetbrains*) surface=ide ;;
      claude:sdk*) surface=headless ;;
      *) if [ "$agent" = codex ] && [[ "$args" == *" app-server"* ]]; then
           case "${__CFBundleIdentifier:-}" in com.openai.*) surface=app ;; *) surface=ide ;; esac
         elif [ "$agent" = codex ] && [[ "$args" =~ ^[^\ ]*codex\ (exec|e|review)(\ |$) ]]; then surface=headless
         elif [ "$agent" = grok ] && [[ "$args" =~ ^[^\ ]*\ agent(\ |$) ]]; then surface=headless
         elif [ "$agent" = grok ] || [ "$agent" = agy ] && [[ " $args " =~ \ (-p|--print|--prompt|--single)[\ =] ]]; then surface=headless
         elif [ -z "$tty" ]; then
           case "${__CFBundleIdentifier:-}" in com.anthropic.claudefordesktop) surface=app ;; *) surface=headless ;; esac
         fi ;;
    esac
    # 后台会话真正干活了才显示：daemon 会预热空白会话，/background 也会留下没人用的副本，它们同样触发 SessionStart
    case "$args$parent" in
      *bg-pty-host*)
        surface=background tty=
        case "$event" in
          UserPromptSubmit|PreToolUse|PermissionRequest|Elicitation|Stop|StopFailure) ;;
          *) exit 0 ;;
        esac ;;
    esac
  fi
  [ -n "$pid" ] || pid=$PPID
fi
[ "$tty" = - ] && tty=

# Stop 时取最后一条回复：优先用 payload 自带字段，否则读 transcript 尾部
last_msg=""
if [ "$event" = Stop ]; then
  last_msg=$(jq -r '.last_assistant_message // empty' <<<"$input")
  if [ -z "$last_msg" ] && [ "$agent" = claude ]; then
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

# Codex 的额度只写在它自己的会话记录里，每轮结束时取最近一次（用自定义接口时是 null，就不写）
if [ "$agent" = codex ] && [ "$event" = Stop ]; then
  tp=$(jq -r '.transcript_path // empty' <<<"$input")
  if [ -f "$tp" ]; then
    mkdir -p "$CRABS_HOME/usage"
    u="$CRABS_HOME/usage/codex.json"
    tail -c 400000 "$tp" | grep -F '"rate_limits"' | tail -n 5 | jq -cs --argjson now "$(date +%s)" '
      def win: select(type == "object" and .used_percent != null)
        | {name: ({"300": "5h", "10080": "7d"}[.window_minutes // 0 | tostring] // "\(((.window_minutes // 0) / 60) | round)h"),
           used: .used_percent, resetsAt: .resets_at};
      [.[] | (.payload.rate_limits // .rate_limits) | select(type == "object")] | last // empty
      | {agent: "codex", windows: [(.primary | win), (.secondary | win)], updatedAt: $now}
      | select(.windows | length > 0)' >"$u.$$" && [ -s "$u.$$" ] && mv -f "$u.$$" "$u"
    rm -f "$u.$$"
  fi
fi

# tmux 里的 ITERM_SESSION_ID 等是启动 tmux 时留下的，不代表现在在哪个标签页，不能用
if [ -n "${TMUX:-}" ]; then unset ITERM_SESSION_ID WEZTERM_PANE KITTY_WINDOW_ID; fi

tmp="$file.tmp.$$"
jq -c -n \
  --argjson in "$input" \
  --argjson prev "$prev" \
  --arg agent "$agent" --arg surface "$surface" --arg tty "$tty" \
  --arg pid "$pid" \
  --arg lastMsg "$last_msg" \
  --arg now "$(date +%s)" \
  --arg termProgram "${TERM_PROGRAM:-}" \
  --arg itermSession "${ITERM_SESSION_ID:-}" \
  --arg bundleId "${__CFBundleIdentifier:-}" \
  --arg tmux "${TMUX:-}" \
  --arg tmuxPane "${TMUX_PANE:-}" \
  --arg weztermPane "${WEZTERM_PANE:-}" --arg weztermSocket "${WEZTERM_UNIX_SOCKET:-}" \
  --arg kittyWindow "${KITTY_WINDOW_ID:-}" --arg kittyListen "${KITTY_LISTEN_ON:-}" '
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
      agent: $agent, surface: $surface, tty: $tty,
      cwd: ($in.cwd // $prev.cwd),
      pid: ($pid | tonumber? // null),
      updatedAt: $t,
      startedAt: ($prev.startedAt // $t),
      event: $ev,
      terminal: ($prev.terminal // {
        program: $termProgram, itermSessionId: $itermSession,
        bundleId: $bundleId, tmux: $tmux, tmuxPane: $tmuxPane,
        weztermPane: $weztermPane, weztermSocket: $weztermSocket,
        kittyWindow: $kittyWindow, kittyListen: $kittyListen
      })
    }
  + ( if $ev == "SessionStart" then
        (if ($in.source // "") == "compact" then {}
         else {state: "idle", detail: "", activity: null, tool: null, subagents: []} end)
      elif $ev == "UserPromptSubmit" then
        {state: "working", activity: "thinking", tool: null, turnStartedAt: $t, detail: "思考中…",
         lastPrompt: ($in.prompt // ""),
         firstPrompt: ($prev.firstPrompt // $in.prompt // "")}
      elif $ev == "Thinking" then
        {state: "working", activity: "thinking", tool: null}
      elif $ev == "PreToolUse" then
        ( if $tool == "AskUserQuestion" then
            {state: "attention", tool: $tool, detail: ("❓ " + short($ti.questions[0].question // "Claude 有问题问你"; 120))}
          elif $tool == "ExitPlanMode" then
            {state: "attention", tool: $tool, detail: "📋 计划写好了，等你确认"}
          else
            {state: "working", activity: "tool", tool: $tool, detail: tooldetail($tool; $ti)} end )
      elif $ev == "PostToolUse" then
        {state: "working", activity: "thinking", tool: null,
         detail: (if $agent == "agy" then tooldetail($tool; $ti) elif $ps == "attention" then "继续干活…" else $prev.detail end)}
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
          | if ($nt == "idle_prompt" or $nt == "task_complete" or ($m | test("waiting for your input"; "i")))
            then (if $ps == "working" then {state: "done"} else {} end)
            elif ($agent == "grok" and $nt != "permission_prompt") then {}
            elif $agent == "grok" then {state: "attention", detail: ("需要授权：" + ($prev.detail // $m))}
            else {state: "attention", detail: $m} end )
      elif $ev == "Interrupt" then
        {state: "idle", activity: null, tool: null, subagents: [], detail: "已中断"}
      elif $ev == "Stop" then
        {state: "done", activity: null, tool: null, detail: $lastMsg, lastMessage: $lastMsg,
         turnDuration: ($t - ($prev.turnStartedAt // $t))}
      elif $ev == "StopFailure" then
        {state: "error", activity: null, tool: null, detail: short($in.error // $in.message // "出错了"; 200),
         turnDuration: ($t - ($prev.turnStartedAt // $t))}
      else {} end )
  | .state = (.state // "idle")
  | .stateSince = (if .state != $ps or ($prev.stateSince == null) then $t else $prev.stateSince end)
' >"$tmp" && mv -f "$tmp" "$file"
rm -f "$tmp"

# 按需拉起 Crabs.app（只在会话开始/提问时检查，避免拖慢工具调用）。不想自动启动：touch ~/.claude/crabs/no-autostart
case "$event:$surface" in
  *:headless) ;;
  SessionStart:*|UserPromptSubmit:*)
    if [ ! -e "$CRABS_HOME/no-autostart" ] && ! pgrep -xq Crabs; then
      app="${CRABS_APP:-$HOME/Applications/Crabs.app}"
      [ -d "$app" ] && open -g "$app"
    fi
    ;;
esac

# ---- 在螃蟹上授权 ----
# 把请求写给 Crabs.app，等它回 allow / deny / pass。App 没开、关了这个功能、超时，都等于没回答，走终端里原来的授权流程。
# Claude：等待期间终端里的授权框照常可用，先答的算数。Codex：hook 返回之前终端不弹授权框，所以你一看向那个终端 App 就回 pass。
# Grok 不接受 hook 批准，agy 没有对应事件，都只提醒。
[ "$event" = PermissionRequest ] || exit 0
# 脚本调用和桌面 App 没有终端里的授权框兜底，不能让它们干等
case "$agent:$surface" in claude:terminal|claude:background) limit=590 ;; codex:terminal) limit=110 ;; *) exit 0 ;; esac
case "$tool" in AskUserQuestion|ExitPlanMode|request_user_input*) exit 0 ;; esac
read -r app <"$APPROVALS/.ready" || exit 0
case "$app" in ""|*[!0-9]*) exit 0 ;; esac
case "$(ps -o comm= -p "$app")" in Crabs|*/Crabs) ;; *) exit 0 ;; esac

umask 077
req="$APPROVALS/$sid.$(approval_key).$$.json"
ans="${req%.json}.answer"
trap 'rm -f "$req" "$ans"; exit 0' TERM HUP INT
jq -c --arg agent "$agent" --arg hook "$$" --arg now "$(date +%s)" '
  {sessionId: .session_id, agent: $agent, hookPid: ($hook | tonumber), createdAt: ($now | tonumber), cwd: .cwd,
   tool: .tool_name, command: (.tool_input.command // null | if type == "string" then . else null end),
   filePath: (.tool_input.file_path // null | if type == "string" then . else null end),
   reason: (.tool_input.description // null | if type == "string" then . else null end),
   input: (.tool_input | tojson)}' <<<"$input" >"$req.tmp" && mv -f "$req.tmp" "$req" || exit 0

decision= end=$((SECONDS + limit)) n=0
while [ $SECONDS -lt $end ]; do
  if [ -f "$ans" ]; then read -r decision <"$ans"; break; fi
  [ -f "$req" ] || exit 0                       # 已经在终端里答过，或 App 撤回了
  n=$((n + 1)); [ $((n % 10)) = 0 ] && ! kill -0 "$app" && break
  sleep 0.2
done
rm -f "$req" "$ans"
case "$decision" in
  allow) body='{"behavior":"allow"}' ;;
  deny) body='{"behavior":"deny","message":"The user denied this request from Crabs."}' ;;
  *) exit 0 ;;
esac
# 命令可能要跑很久，先把"等你处理"改回"干活中"
if [ -f "$file" ]; then
  jq -c --argjson t "$(date +%s)" 'if .state == "attention" then .state = "working" | .activity = "tool" | .stateSince = $t else . end' \
    "$file" >"$tmp" && mv -f "$tmp" "$file"
fi
printf '{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":%s}}' "$body" >&3
exit 0
