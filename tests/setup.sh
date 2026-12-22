#!/bin/bash
# hooks/setup.sh：在假的 HOME 里加、重复加、去掉，检查不碰别人的配置
set -euo pipefail
cd "$(dirname "$0")/.."
fails=0
ok() { if [ "$2" = "$3" ]; then echo "PASS $1"; else echo "FAIL $1: got $2, want $3"; fails=1; fi; }
export HOME; HOME=$(mktemp -d); trap 'rm -rf "$HOME"' EXIT
H="$HOME/.claude/crabs/bin/crab-hook.sh"
mkdir -p "$HOME/.claude" "$HOME/real" "$HOME/.codex" "$HOME/.grok" "$HOME/.gemini/antigravity-cli" "$HOME/.gemini/config"
# 旧版安装留下的条目（超时 5 秒）+ 用户自己的 hook；配置文件是软链接
jq -n --arg h "$H" '{model:"opus", hooks:{Stop:[{hooks:[{type:"command",command:"mine.sh"}]}],
  PermissionRequest:[{hooks:[{type:"command",command:$h,timeout:5}]}, {matcher:"Bash",hooks:[{type:"command",command:"guard.sh"}]}]}}' >"$HOME/real/settings.json"
cp "$HOME/real/settings.json" "$HOME/before.json"
ln -s "$HOME/real/settings.json" "$HOME/.claude/settings.json"
echo '{"other":{"Stop":[]}}' >"$HOME/.gemini/config/hooks.json"
S="$HOME/.claude/settings.json"

hooks/setup.sh add >/dev/null
ok "备份的是改之前的内容" "$(cat "$HOME"/real/settings.json.bak.*)" "$(cat "$HOME/before.json")"
ok "软链接还是软链接" "$([ -L "$S" ] && echo yes)" yes
ok "授权超时改长，且只有一条" "$(jq -c --arg h "$H" '[.hooks.PermissionRequest[].hooks[] | select(.command==$h) | .timeout]' "$S")" "[600]"
ok "用户自己的 hook 还在" "$(jq -c '[.hooks[][].hooks[].command | select(. == "mine.sh" or . == "guard.sh")] | sort' "$S")" '["guard.sh","mine.sh"]'
ok "额度脚本挂上状态栏" "$(jq -r '.statusLine.command | split("/") | last' "$S")" crab-usage.sh
ok "Codex 的命令带参数" "$(jq -r '.hooks.PermissionRequest[0].hooks[0] | "\(.command | split("/") | last) \(.timeout)"' "$HOME/.codex/hooks.json")" "crab-hook.sh codex 120"
ok "agy 不挂 PreToolUse" "$(jq -c '[(.crabs | has("PreToolUse")), has("other")]' "$HOME/.gemini/config/hooks.json")" "[false,true]"
n=$(ls "$HOME/real" | wc -l | tr -d ' '); hooks/setup.sh add >/dev/null
ok "再装一次什么都不改" "$(ls "$HOME/real" | wc -l | tr -d ' ')" "$n"

hooks/setup.sh remove >/dev/null
ok "卸载后没有 Crabs 的条目" "$(grep -c crab- "$S" || true)" 0
ok "其余内容不变" "$(jq -cS 'del(.hooks.PermissionRequest)' "$S")" "$(jq -cS 'del(.hooks.PermissionRequest)' "$HOME/before.json")"
ok "Codex / Grok 的空文件删掉，别人的留着" "$(cd "$HOME" && ls .codex .grok/hooks .gemini/config | grep -cE '^(hooks|crabs).json$')" 1
jq '.statusLine={type:"command",command:"my-line.sh"}' "$S" >"$HOME/x" && cat "$HOME/x" >"$HOME/real/settings.json"
hooks/setup.sh add >/dev/null
ok "已有状态栏不动" "$(jq -r .statusLine.command "$S")" my-line.sh
exit $fails
