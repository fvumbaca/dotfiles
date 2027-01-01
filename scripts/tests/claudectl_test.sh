#!/usr/bin/env bash
# End-to-end test for claudectl with a fake ssh, a fake claude and a private tmux
# server. Runs once per login shell the "server" might use, all in parallel.
# Set TEST_SHELL to run just one.
set -uo pipefail

if [[ -z ${TEST_SHELL:-} ]]; then
  logs=$(mktemp -d) pids=() shells=() rc=0
  for name in bash zsh fish; do
    shell=$(command -v "$name") || continue
    TEST_SHELL=$shell "$0" > "$logs/$name" 2>&1 &
    pids+=($!) shells+=("$name")
  done
  for i in "${!pids[@]}"; do
    wait "${pids[i]}" || rc=1
    echo "== ${shells[i]}"; cat "$logs/${shells[i]}"
  done
  rm -rf "$logs"
  exit $rc
fi

claudectl=$(cd "$(dirname "$0")/.." && pwd)/.local/bin/claudectl
# Short path: tmux socket paths have a length limit.
tmp=$(mktemp -d /tmp/claudectl.XXXXXX)
export HOME=$tmp/home TMUX_TMPDIR=$tmp CLAUDECTL_HOST=fake SHELL=$TEST_SHELL
export PATH=$tmp/bin:/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin
unset TMUX TMUX_PANE XDG_CONFIG_HOME CLAUDE_CONFIG_DIR
trap 'tmux kill-server 2>/dev/null; rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$HOME/.local/bin" "$HOME/code/my.api" "$HOME/code/api2" "$HOME/.claude/projects/p"
echo 1.0.0 > "$HOME/version"

cat > "$tmp/bin/ssh" <<'SH'
#!/bin/sh
while [ "$1" != -- ]; do shift; done
exec "$SHELL" -c "$3"
SH
cat > "$HOME/.local/bin/claude" <<'SH'
#!/bin/sh
case $1 in
  --version) echo "$(cat "$HOME/version") (Claude Code)"; exit ;;
  update) echo 2.0.0 > "$HOME/version"; exit ;;
esac
printf '<%s>' "$@" > "$HOME/argv"
for a in "$@"; do [ "$a" = --crash ] && { echo boom; exit 3; }; done
exec sleep 1000
SH
chmod +x "$tmp/bin/ssh" "$HOME/.local/bin/claude"

failures=0
check() { # DESCRIPTION WANT_STATUS PATTERN COMMAND...
  local what=$1 want=$2 pattern=$3 out rc; shift 3
  out=$("$@" 2>&1); rc=$?
  if [[ $rc == "$want" && $out == *"$pattern"* ]]; then echo "ok   $what"
  else echo "FAIL $what (status $rc)"; printf '%s\n' "$out" | sed 's/^/     /'; failures=$((failures + 1)); fi
}

check 'list when empty'         0 'No instances on fake'    "$claudectl"
check 'name from dir, local ~'  0 'Started my-api in ~/code/my.api' "$claudectl" start -d "$HOME/code/my.api" -- --model "it's \\ \"odd\" \$x"
check 'claude args intact'      0 "<--model><it's \\ \"odd\" \$x>" cat "$HOME/argv"
check 'new conversation'        0 '<--session-id>'          cat "$HOME/argv"
check 'remote control on'       0 '<--remote-control><my-api>' cat "$HOME/argv"
check 'refuses duplicate'       1 'already running'         "$claudectl" start my-api
check 'missing directory'       1 'No such directory'       "$claudectl" start x -d nope
check 'startup crash reported'  1 'boom'                    "$claudectl" start bad -- --crash
check 'list shows instance'     0 'running'                 "$claudectl" ls
check 'update reports stale'    0 'older version: my-api'   "$claudectl" update

id=$(tmux show-options -v -t =cc-my-api: @claudectl_session)
touch "$HOME/.claude/projects/p/$id.jsonl"
check 'update restarts stale'   0 'Restarted my-api on 2.0.0' "$claudectl" update --restart
check 'restart resumes'         0 "<--resume><$id>"         cat "$HOME/argv"
check 'restart keeps remote'    0 '<--remote-control><my-api>' cat "$HOME/argv"
check 'restart keeps args'      0 "<it's \\ \"odd\" \$x>"   cat "$HOME/argv"
check 'remote control opt-out'  0 'Started quiet'           "$claudectl" start quiet --no-remote-control
check 'no remote flag'          1 ''                        grep -e --remote-control "$HOME/argv"
check 'path only'               0 'Started api2 in ~/code/api2' "$claudectl" start "$HOME/code/api2"
check 'name then path'          0 'Started named in ~/code/api2' "$claudectl" start named code/api2
check 'runs in that directory'  0 "$HOME/code/api2"         tmux display-message -p -t =cc-named: '#{pane_start_path}'
check 'extra argument'          2 'Unexpected argument'     "$claudectl" start a b/c d

# Serve git@example.com: from a local directory.
export GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
git config --global url."$tmp/remotes/".insteadOf git@example.com:
git init -q "$tmp/remotes/team/app.git"
commit() { git -C "$tmp/remotes/team/app.git" commit -q --allow-empty -m "$1"; }
url=git@example.com:team/app.git repo=$HOME/Development/example.com/team/app
head_of() { git -C "$repo" log -1 --format=%s "$@"; }
commit one
check 'clone'                   0 'Started app in ~/Development/example.com/team/app' "$claudectl" clone $url
check 'clone checks out'        0 'one'                     head_of
commit two
check 'clone refuses duplicate' 1 'already running'         "$claudectl" clone $url
check 'clone beside instance'   0 'another instance'        "$claudectl" clone $url app-b
check 'files left alone'        0 'one'                     head_of
check 'but fetched'             0 'two'                     head_of '@{upstream}'
"$claudectl" stop app app-b >/dev/null
check 'clone fast-forwards'     0 'Up to date with origin'  "$claudectl" clone $url
check 'has latest'              0 'two'                     head_of
"$claudectl" stop app >/dev/null
echo x > "$repo/f"; git -C "$repo" add f; commit three
check 'clone keeps local edits' 0 'uncommitted changes'     "$claudectl" clone $url app-c -- --model opus
check 'edits still there'       0 'x'                       cat "$repo/f"
git -C "$repo" config remote.origin.url git@example.com:other/app.git
check 'different origin'        1 'different repo'          "$claudectl" clone $url app-d
mkdir -p "$HOME/Development/example.com/team/plain/x"
check 'not a git repo'          1 'is not a git repo'       "$claudectl" clone git@example.com:team/plain
check 'clone failure reported'  1 'git clone failed'        "$claudectl" clone git@example.com:team/missing
check 'rejects path escape'     2 'Cannot work out'         "$claudectl" clone git@example.com:../../x
check 'rejects non-url'         2 'Not a git URL'           "$claudectl" clone ./x
check 'rejects ext transport'   2 'Not a git URL'           "$claudectl" clone 'ext::sh -c id'
source "$(dirname "$claudectl")/../share/dotfiles/claudectl/repo_path.sh"
check 'github ssh path'         0 'github.com/fvumbaca/dotfiles' repo_path git@github.com:fvumbaca/dotfiles.git
check 'https with token'        0 ''    test "$(repo_path https://u:t@h.com/a/b/c.git/)" = h.com/a/b/c
check 'ssh with port'           0 ''    test "$(repo_path ssh://git@h.com:2222/a/b)" = h.com/a/b

check 'unknown name'            1 'No instance named nope'  "$claudectl" restart nope
check 'tracking --resume'       2 'claudectl tracks'             "$claudectl" start y -- --continue

tmux new-session -d -s other 'sleep 1000'
check 'stop prints resume'      0 "-r $id"                  "$claudectl" stop --all
check 'other tmux left alone'   0 ''                        tmux has-session -t =other
check 'stopped'                 0 'No instances'            "$claudectl" list

exit $(( failures > 0 ))
