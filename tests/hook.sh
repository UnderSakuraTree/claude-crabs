#!/bin/bash
# hooks/crab-hook.sh 和 crab-usage.sh：喂各家 CLI 的真实格式 payload，检查写出的状态、stdout 和授权流程
set -uo pipefail
cd "$(dirname "$0")/.."
export CRABS_HOME; CRABS_HOME=$(mktemp -d)
export CRABS_APP=/nonexistent
trap 'rm -rf "$CRABS_HOME"; [ -n "${fake:-}" ] && kill $fake 2>/dev/null' EXIT
unset TMUX TMUX_PANE GROK_SESSION_ID CLAUDE_CODE_ENTRYPOINT ITERM_SESSION_ID CLAUDE_CONFIG_DIR
S="$CRABS_HOME/sessions"; A="$CRABS_HOME/approvals"
fails=0
ok() { if [ "$2" = "$3" ]; then echo "PASS $1"; else echo "FAIL $1: got [$2], want [$3]"; fails=1; fi; }
get() { jq -r "$2" "$S/$1.json" 2>/dev/null; }

# ---- Claude ----
out=
for ev in SessionStart UserPromptSubmit PreToolUse; do
  out+=$(printf '{"session_id":"c","hook_event_name":"%s","cwd":"/tmp/p","prompt":"hi","tool_name":"Bash","tool_input":{"command":"ls  -l"}}' $ev | hooks/crab-hook.sh)
done
ok "Claude 用工具" "$(get c '[.agent,.state,.tool,.detail]|join("|")')" 'claude|working|Bash|$ ls -l'
out+=$(echo '{"session_id":"c","hook_event_name":"Interrupt","cwd":"/tmp/p"}' | hooks/crab-hook.sh)
ok "Claude 被中断" "$(get c .state)" idle
out+=$(echo '{"session_id":"c","hook_event_name":"Stop","cwd":"/tmp/p","last_assistant_message":"done\tok"}' | hooks/crab-hook.sh)
ok "Claude 跑完" "$(get c '.state + "|" + .detail')" $'done|done\tok'
ok "Claude 的 stdout 为空" "$out" ""
echo '{"session_id":"","hook_event_name":"PreToolUse","tool_name":"Bash"}' | hooks/crab-hook.sh
ok "没有会话 id 就不写" "$(ls "$S")" c.json
echo '{"session_id":"../x","hook_event_name":"Stop"}' | hooks/crab-hook.sh
ok "会话 id 不能带路径" "$(ls "$S")" c.json

# ---- Grok（命令和 Claude 一样，靠环境变量认）----
g() { printf '{"session_id":"g1","sessionId":"g1","hook_event_name":"%s","cwd":"/tmp/p","tool_name":"run_terminal_command","tool_input":{"command":"make"},"notificationType":"%s","message":"%s"}' "$1" "${2:-}" "${3:-}" | GROK_SESSION_ID=g1 hooks/crab-hook.sh; }
g PreToolUse
ok "Grok 用工具" "$(get g1 '[.agent,.state,.tool,.detail]|join("|")')" 'grok|working|Bash|$ make'
g Notification permission_prompt "Tool permission requested"
ok "Grok 等授权" "$(get g1 '.state + "|" + .detail')" 'attention|需要授权：$ make'
g StopCancelled
ok "Grok 被拒绝/中断" "$(get g1 .state)" idle
echo '{"session_id":"nested","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{}}' | GROK_SESSION_ID=g1 hooks/crab-hook.sh
ok "在 Grok 里跑的 claude 不算 Grok" "$(get nested .agent)" claude

# ---- Codex ----
T="$CRABS_HOME/rollout.jsonl"
echo '{"payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":12.5,"window_minutes":300,"resets_at":1900000000},"secondary":{"used_percent":40,"window_minutes":10080,"resets_at":1900500000}}}}' >"$T"
echo '{"payload":{"type":"token_count","rate_limits":{"primary":null,"secondary":null}}}' >"$T.null"
x() { printf '{"session_id":"x1","hook_event_name":"%s","cwd":"/tmp/p","transcript_path":"%s","tool_name":"Bash","tool_input":{"command":"ls"}}' "$1" "$2" | hooks/crab-hook.sh codex; }
x UserPromptSubmit "$T"; ok "Codex 开始" "$(get x1 '.agent + "|" + .state')" "codex|working"
x Stop "$T.null"; ok "Codex 没有额度数据就不写" "$(ls "$CRABS_HOME/usage" 2>/dev/null)" ""
x Stop "$T"; ok "Codex 额度" "$(jq -c '[.windows[]|[.name,.used]]' "$CRABS_HOME/usage/codex.json")" '[["5h",12.5],["7d",40]]'
echo '{"session_id":"x1","hook_event_name":"PostModelRequest","error":{"message":"401 bad key"}}' | hooks/crab-hook.sh codex
ok "Codex 接口报错" "$(get x1 '.state + "|" + .detail')" "error|401 bad key"

# ---- agy ----
y() { printf '{"conversationId":"y1","rootConversationId":"%s","hookEventName":"%s","cwd":"/tmp/p","lastUserInput":"hey","invocationNum":%s,"toolCall":{"name":"view_file","args":{"AbsolutePath":"/a/b.txt"}},"terminationReason":"%s","fullyIdle":true}' "${4:-y1}" "$1" "${2:-0}" "${3:-}" | hooks/crab-hook.sh agy; }
ok "agy 的回复是合法 JSON" "$(y PreInvocation 0)$(y Stop 1 DONE)" '{}{"decision":"stop"}'
y PreInvocation 0 >/dev/null; ok "agy 开始" "$(get y1 '[.agent,.state,.lastPrompt]|join("|")')" "agy|working|hey"
y PostToolUse 0 >/dev/null; ok "agy 工具" "$(get y1 .detail)" "Read b.txt"
y Stop 1 ERROR >/dev/null; ok "agy 出错" "$(get y1 .state)" error
printf '{"conversationId":"sub","rootConversationId":"y1","hookEventName":"PreInvocation"}' | hooks/crab-hook.sh agy >/dev/null
ok "agy 子代理不单独算" "$([ -e "$S/sub.json" ] && echo yes || echo no)" no

# ---- 授权 ----
seed() { jq -n --arg a "$2" --arg s "$3" --argjson p $$ '{sessionId:"p",agent:$a,surface:$s,tty:"",pid:$p,state:"working",updatedAt:1}' >"$S/$1.json"; }
pr() { printf '{"session_id":"%s","hook_event_name":"PermissionRequest","cwd":"/tmp/p","tool_name":"%s","tool_input":{"command":"echo \\"a\\nb\\"","description":"why"}}' "$1" "${3:-Bash}" | hooks/crab-hook.sh ${2:-}; }
seed p1 claude terminal
ok "App 没开：立刻放行给终端" "$(SECONDS=0; pr p1; [ $SECONDS -le 2 ] || echo slow)" ""
mkdir -p "$A"; # 假的 Crabs：hook 会核对 .ready 里的 pid 是不是真叫 Crabs
echo '#include <unistd.h>
int main(void) { sleep(60); return 0; }' | cc -x c -o "$CRABS_HOME/Crabs" -
"$CRABS_HOME/Crabs" & fake=$!
echo $fake >"$A/.ready"
wait_req() { for _ in $(seq 50); do r=$(ls "$A" | grep "^$1\..*json$" | head -1); [ -n "$r" ] && return; sleep 0.1; done; r=none; }

pr p1 >"$CRABS_HOME/out1" & h=$!; wait_req p1
ok "请求内容完整" "$(jq -r '[.agent,.tool,.command,.reason]|join("|")' "$A/$r")" $'claude|Bash|echo "a\nb"|why'
ok "请求文件只有自己能读" "$(stat -f %Lp "$A/$r")" 600
echo allow >"$A/${r%.json}.answer"; wait $h
ok "允许" "$(jq -r .hookSpecificOutput.decision.behavior "$CRABS_HOME/out1")" allow
ok "允许后变回干活中，文件清干净" "$(get p1 .state) $(ls "$A" | wc -l | tr -d ' ')" "working 0"
seed p2 codex terminal; pr p2 codex >"$CRABS_HOME/out2" & h=$!; wait_req p2; echo deny >"$A/${r%.json}.answer"; wait $h
ok "拒绝（Codex）" "$(jq -r .hookSpecificOutput.decision.behavior "$CRABS_HOME/out2")" deny
pr p2 codex >"$CRABS_HOME/out3" & h=$!; wait_req p2; echo pass >"$A/${r%.json}.answer"; wait $h
ok "去终端：不表态" "$(cat "$CRABS_HOME/out3")" ""
pr p1 >"$CRABS_HOME/out4" & h=$!; wait_req p1
echo '{"session_id":"p1","hook_event_name":"PostToolUse","tool_name":"Bash","tool_input":{"command":"other"}}' | hooks/crab-hook.sh
ok "别的命令跑完，请求还在" "$(ls "$A" | grep -c '^p1')" 1
echo '{"session_id":"p1","hook_event_name":"PostToolUse","tool_name":"Bash","tool_input":{"command":"echo \"a\nb\"","description":"why"}}' | hooks/crab-hook.sh; wait $h
ok "在终端里批过了：hook 自己退出" "$(cat "$CRABS_HOME/out4")$(ls "$A" | grep -c '^p1')" 0
ok "提问类工具不代答" "$(pr p1 "" AskUserQuestion; ls "$A" | grep -c '^p1')" 0
seed p3 claude headless; ok "脚本调用不等" "$(SECONDS=0; pr p3; [ $SECONDS -le 2 ] || echo slow)" ""
pr p1 >"$CRABS_HOME/out5" & h=$!; wait_req p1; kill $fake; wait $fake 2>/dev/null; wait $h; fake=
ok "App 中途退出：放行给终端" "$(cat "$CRABS_HOME/out5")" ""

# ---- Claude 额度 ----
j='{"rate_limits":{"five_hour":{"used_percentage":31,"resets_at":1900000000},"seven_day":{"used_percentage":28,"resets_at":1900500000}}}'
ok "状态栏默认不显示东西" "$(echo "$j" | CLAUDE_CONFIG_DIR=/x/work hooks/crab-usage.sh)" ""
ok "Claude 额度分账号" "$(jq -c '[.account,.windows[].used]' "$CRABS_HOME/usage/claude-work.json")" '["work",31,28]'
u() { printf '{"transcript_path":"%s","rate_limits":{"five_hour":{"used_percentage":%s,"resets_at":%s}}}' "$1" "$2" "$3" | CLAUDE_CONFIG_DIR=/x/home hooks/crab-usage.sh; jq -c '.windows[0].used' "$CRABS_HOME/usage/claude-home.json"; }
touch "$CRABS_HOME/new.jsonl"; touch -t 202001010000 "$CRABS_HOME/idle.jsonl"
ok "额度：正常更新" "$(u "$CRABS_HOME/new.jsonl" 60 1900000000)" 60
ok "额度：闲置会话的旧数字不算" "$(u "$CRABS_HOME/idle.jsonl" 10 1900000000)$(u "$CRABS_HOME/idle.jsonl" 90 1800000000)" 6060
ok "额度：同一周期不会变少" "$(u "$CRABS_HOME/new.jsonl" 55 1900000003)" 60
ok "额度：新周期从头算" "$(u "$CRABS_HOME/new.jsonl" 2 1900018000)" 2
rm -f "$CRABS_HOME/usage/claude-home.json"
ok "保留自己的状态栏" "$(echo '{"a":1}' | hooks/crab-usage.sh jq .a)" 1
ok "没有额度就不写" "$(ls "$CRABS_HOME/usage" | tr '\n' ' ')" "claude-work.json codex.json "
exit $fails
