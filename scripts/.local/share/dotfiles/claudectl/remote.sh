# Remote half of claudectl. The CLI pipes this to `sh -s` over ssh, so it must stay
# POSIX sh and nothing has to be installed on the server.
#
# Each instance is a tmux session named cc-NAME. All state lives in that
# session's @claudectl_* options, so there are no files to go stale.
#
# Results go to stdout as tab-separated records: a tag, then its fields.
# The CLI ignores lines without a known tag (e.g. noise from shell profiles).

PATH="$PATH:$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin"
version=
TAB=$(printf '\t')

emit() {
  rec=$1; shift
  for field in "$@"; do rec="$rec$TAB$field"; done
  printf '%s\n' "$rec"
}
abort() { emit err "$*"; exit 1; }

# Run $1 (sh code) in the user's login environment, so claude sees the same
# PATH and API keys it would in a normal terminal. The code travels in a
# variable because login shells such as fish have different quoting rules.
LOGIN_EXEC='exec sh -c '\''PATH="$PATH:$HOME/.local/bin"; c=$CLAUDECTL_CMD; unset CLAUDECTL_CMD; eval "$c"'\'
LOGIN_SHELL=${SHELL:-/bin/sh}
login_run() { CLAUDECTL_CMD=$1 "$LOGIN_SHELL" -lc "$LOGIN_EXEC"; }

claude_version() {
  login_run 'claude --version' 2>/dev/null |
    sed -n 's/^\([0-9][0-9.]*[0-9]\) (Claude Code).*/\1/p' | tail -n 1
}

get()    { tmux show-options -qv -t "=cc-$1:" "@claudectl_$2" 2>/dev/null; }
put()    { tmux set-option -t "=cc-$1:" "@claudectl_$2" "$3"; }
# Some tmux versions add backslashes to option values containing "$", so
# free-form text is stored as base64.
get_text() { get "$1" "$2" | base64 -d; }
put_text() { put "$1" "$2" "$(printf '%s' "$3" | base64 | tr -d '\n')"; }
exists() { tmux has-session -t "=cc-$1" 2>/dev/null; }
names()  { tmux list-sessions -F '#{session_name}' 2>/dev/null | sed -n 's/^cc-//p'; }

# pane_info NAME FORMAT - about the pane claude was started in, which may not
# be the active one. Prints nothing if that pane is gone.
pane_info() {
  pane=$(get "$1" pane)
  [ -n "$pane" ] || return 0
  tmux list-panes -s -t "=cc-$1" -F "#{pane_id} $2" 2>/dev/null |
    sed -n "s/^$pane //p"
}
running() { [ "$(pane_info "$1" '#{pane_dead}')" = 0 ]; }

# Claude's conversation id changes on /clear and /resume. This hook keeps
# @claudectl_session current, so restart picks up the right conversation.
session_hook() {
  cat <<'JSON'
{"hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"tmux set-option -t \"$TMUX_PANE\" @claudectl_session \"$(grep -oE 'session_id\": *\"[^\"]+' | head -n 1 | cut -d'\"' -f3)\""}]}]}}
JSON
}

quote() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }

new_uuid() {
  cat /proc/sys/kernel/random/uuid 2>/dev/null || uuidgen | tr 'A-Z' 'a-z'
}

# launch NAME DIR SESSION ARGS VERSION MODE
# ARGS is already shell-quoted. MODE "resume" insists that the conversation
# exists; "auto" resumes it if it was ever saved, and otherwise starts it.
launch() {
  flags="--name $(quote "$1") --settings $(quote "$(session_hook)") $4"
  id=$(quote "$3")
  cmd="exec claude --resume $id $flags"
  if [ "$6" = auto ]; then
    cmd="if ls \"\${CLAUDE_CONFIG_DIR:-\$HOME/.claude}\"/projects/*/$id.jsonl >/dev/null 2>&1
      then $cmd; else exec claude --session-id $id $flags; fi"
  fi

  # Start with a placeholder so the options are set before claude runs.
  if [ -z "$(pane_info "$1" '#{pane_pid}')" ]; then
    exists "$1" && tmux kill-session -t "=cc-$1"
    pane=$(tmux -u new-session -d -P -F '#{pane_id}' -s "cc-$1" -c "$2" 'sleep 60') ||
      return 1
    put "$1" pane "$pane"
  fi
  put_text "$1" dir "$2"
  put "$1" session "$3"
  put_text "$1" args "$4"
  put "$1" version "$5"
  put "$1" started "$(date +%s)"
  pane=$(get "$1" pane)

  # Keep the pane if claude crashes; close it on a normal exit. "failed" needs
  # a newer tmux than the rest of this script does.
  tmux set-option -p -t "$pane" remain-on-exit failed 2>/dev/null ||
    tmux set-option -p -t "$pane" remain-on-exit on

  tmux respawn-pane -k -t "$pane" -c "$2" -e "CLAUDECTL_CMD=$cmd" \
    "$LOGIN_SHELL" -lc "$LOGIN_EXEC" || return 1

  # Catch failures at startup.
  i=0
  while [ $i -lt 4 ]; do
    sleep 0.5
    running "$1" || return 1
    i=$((i + 1))
  done
}

# Report the last thing a dead instance printed.
emit_output() {
  pane=$(get "$1" pane)
  [ -n "$pane" ] || return 0
  tmux capture-pane -p -S - -t "$pane" 2>/dev/null |
    grep -v -e '^ *$' -e '^Pane is dead' | tail -n 5 |
    while IFS= read -r line; do emit hint "$line"; done
}

# Ask claude to exit and give it a few seconds. Leaves the pane in place.
terminate() {
  running "$1" || return 0
  tmux set-option -p -t "$(get "$1" pane)" remain-on-exit on
  kill -TERM "$(pane_info "$1" '#{pane_pid}')" 2>/dev/null
  i=0
  while running "$1" && [ $i -lt 25 ]; do sleep 0.2; i=$((i + 1)); done
}

need_claude() {
  [ -z "$version" ] || return 0
  version=$(claude_version)
  [ -n "$version" ] || abort "claude is not installed on the server, or not on its PATH"
}

need_free_name() {
  exists "$1" || return 0
  running "$1" && abort "$1 is already running"
  abort "$1 has exited. Use 'claudectl restart $1' or 'claudectl stop $1'"
}

do_list() {
  now=$(date +%s)
  names | while IFS= read -r name; do
    [ -n "$(get "$name" pane)" ] || continue   # not ours
    if running "$name"; then
      status=running
      attached=$(tmux list-clients -t "=cc-$name" 2>/dev/null)
      [ -n "$attached" ] && status=attached
    else
      status=exited
    fi
    emit row "$name" "$status" "$((now - $(get "$name" started)))" \
      "$(get "$name" version)" "$(get_text "$name" dir | sed "s|^$HOME|~|")"
  done
}

do_start() {
  name=$1 dir=$2 resume=$3 args=$4
  case $dir in
    '~' | '') dir=$HOME ;;
    '~/'*) dir=$HOME/${dir#??} ;;
    /*) ;;
    *) dir=$HOME/$dir ;;
  esac
  [ -d "$dir" ] || abort "No such directory on the server: $dir"
  need_free_name "$name"
  need_claude
  mode=auto
  [ -n "$resume" ] && mode=resume
  if launch "$name" "$dir" "${resume:-$(new_uuid)}" "$args" "$version" "$mode"; then
    emit ok "Started $name in $(printf '%s' "$dir" | sed "s|^$HOME|~|")"
  else
    emit err "$name exited right after starting"
    emit_output "$name"
    tmux kill-session -t "=cc-$name" 2>/dev/null
    return 1
  fi
}

# in_use DIR - is a running instance working in DIR?
in_use() {
  for other in $(names); do
    [ "$(get_text "$other" dir)" = "$1" ] && running "$other" && return 0
  done
  return 1
}

# git_run FAILURE_MESSAGE ARG... - run git in the login environment, without
# prompts. On failure, show what git said and stop.
git_run() {
  failure=$1; shift
  cmd='GIT_TERMINAL_PROMPT=0 git'
  for arg in "$@"; do cmd="$cmd $(quote "$arg")"; done
  output=$(login_run "$cmd" 2>&1) && return 0
  emit err "$failure"
  printf '%s\n' "$output" | tail -n 5 |
    while IFS= read -r line; do emit hint "$line"; done
  exit 1
}

# Move the checked out branch to the latest commit, but only if that cannot
# disturb anyone's work. Otherwise say why not.
fast_forward() {
  if in_use "$1"; then
    why='another instance is running there'
  elif [ -n "$(git -C "$1" status --porcelain --untracked-files=no)" ]; then
    why='it has uncommitted changes'
  elif ! git -C "$1" rev-parse -q --verify '@{upstream}' >/dev/null 2>&1; then
    why='the current branch has no upstream'
  elif ! git -C "$1" merge -q --ff-only '@{upstream}' >/dev/null 2>&1; then
    why='it cannot be fast-forwarded'
  else
    emit ok "Up to date with origin"
    return
  fi
  emit warn "Fetched, but left the checked out files alone: $why"
}

# do_clone NAME URL RESUME ARGS
do_clone() {
  path=$(repo_path "$2")
  dir=$HOME/Development/$path
  need_free_name "$1"
  need_claude
  command -v git >/dev/null || abort "git is not installed on the server"
  if [ -e "$dir/.git" ]; then
    origin=$(git -C "$dir" config --get remote.origin.url)
    [ "$(repo_path "$origin")" = "$path" ] ||
      abort "~/Development/$path is a clone of a different repo"
    emit step "Fetching ~/Development/$path"
    git_run "git fetch failed" -C "$dir" fetch origin
    fast_forward "$dir"
  elif [ -e "$dir" ] && [ -n "$(ls -A "$dir")" ]; then
    abort "~/Development/$path exists but is not a git repo"
  else
    emit step "Cloning into ~/Development/$path"
    git_run "git clone failed" clone -- "$2" "$dir"
  fi
  do_start "$1" "$dir" "$3" "$4"
}

do_stop() {
  terminate "$1"
  session=$(get "$1" session) dir=$(get_text "$1" dir)
  tmux kill-session -t "=cc-$1" || return 1
  emit ok "Stopped $1"
  emit resume "$1" "$dir" "$session"
}

do_restart() {
  terminate "$1"
  if launch "$1" "$(get_text "$1" dir)" "$(get "$1" session)" "$(get_text "$1" args)" "$version" auto; then
    emit ok "Restarted $1 on $version"
  else
    emit err "$1 exited right after restarting"
    emit_output "$1"
    return 1
  fi
}

# each ACTION NAME... - apply to every name; no names means all instances.
each() {
  action=$1; shift
  if [ $# -eq 0 ]; then
    set -- $(names)
    [ $# -gt 0 ] || emit note "Nothing running"
  fi
  rc=0
  for target in "$@"; do
    if [ -z "$(get "$target" pane)" ]; then
      emit err "No instance named $target"; rc=1
    else
      "$action" "$target" || rc=1
    fi
  done
  return $rc
}

do_update() {
  need_claude
  before=$version
  if ! output=$(login_run 'claude update' 2>&1); then
    emit err "claude update failed"
    printf '%s\n' "$output" | tail -n 5 |
      while IFS= read -r line; do emit hint "$line"; done
    return 1
  fi
  version=
  need_claude
  if [ "$before" = "$version" ]; then
    emit ok "Claude Code is up to date ($version)"
  else
    emit ok "Updated Claude Code $before → $version"
  fi

  stale=
  for target in $(names); do
    [ -n "$(get "$target" pane)" ] || continue
    [ "$(get "$target" version)" = "$version" ] || stale="$stale $target"
  done
  [ -n "$stale" ] || return 0
  if [ "$1" = restart ]; then
    each do_restart $stale
  else
    emit stale "${stale# }"
  fi
}

main() {
  command -v tmux >/dev/null || abort "tmux is not installed on the server"
  command=$1; shift
  case $command in
    list)    do_list ;;
    start)   do_start "$@" ;;
    clone)   do_clone "$@" ;;
    stop)    each do_stop "$@" ;;
    restart) need_claude; each do_restart "$@" ;;
    update)  do_update "$@" ;;
  esac
}
