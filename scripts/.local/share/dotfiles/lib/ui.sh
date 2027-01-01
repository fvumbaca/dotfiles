# Shared terminal helpers for scripts in this repo. Source it, don't run it.
# Works with the bash 3.2 that ships with macOS.

if [[ -t 1 && -z "${NO_COLOR:-}" && "${TERM:-dumb}" != dumb ]]; then
  BOLD=$'\e[1m' DIM=$'\e[2m' RED=$'\e[31m' GREEN=$'\e[32m'
  YELLOW=$'\e[33m' CYAN=$'\e[36m' RESET=$'\e[0m'
else
  BOLD='' DIM='' RED='' GREEN='' YELLOW='' CYAN='' RESET=''
fi

ok()   { printf '%s✓%s %s\n' "$GREEN" "$RESET" "$*"; }
step() { printf '%s→%s %s\n' "$CYAN" "$RESET" "$*"; }
hint() { printf '  %s%s%s\n' "$DIM" "$*" "$RESET"; }
warn() { printf '%s!%s %s\n' "$YELLOW" "$RESET" "$*" >&2; }
fail() { printf '%s✗%s %s\n' "$RED" "$RESET" "$*" >&2; }
die()  { fail "$@"; exit 1; }

# shquote WORD... - quote words so any POSIX shell reads them back unchanged.
shquote() {
  local word sep=''
  for word in "$@"; do
    printf "%s'%s'" "$sep" "$(printf '%s' "$word" | sed "s/'/'\\\\''/g")"
    sep=' '
  done
}

# duration SECONDS - 42s, 5m, 3h 12m, 2d 4h
duration() {
  local s=$1
  if   (( s < 60 ));    then printf '%ds' "$s"
  elif (( s < 3600 ));  then printf '%dm' $(( s / 60 ))
  elif (( s < 86400 )); then printf '%dh %dm' $(( s / 3600 )) $(( s % 3600 / 60 ))
  else printf '%dd %dh' $(( s / 86400 )) $(( s % 86400 / 3600 ))
  fi
}

# table ROW... - align tab-separated rows; the first row is the header.
# The first cell of each row is a one-column gutter printed as is, so it can
# hold a coloured glyph. Other cells must be plain text and not empty.
table() {
  local row i cells widths=()
  for row in "$@"; do
    IFS=$'\t' read -r -a cells <<< "$row"
    for (( i = 1; i < ${#cells[@]}; i++ )); do
      (( ${#cells[i]} > ${widths[i]:-0} )) && widths[i]=${#cells[i]}
    done
  done
  local style=$DIM
  for row in "$@"; do
    IFS=$'\t' read -r -a cells <<< "$row"
    printf '%s%s' "${cells[0]}" "$style"
    for (( i = 1; i < ${#cells[@]} - 1; i++ )); do
      printf ' %-*s ' "${widths[i]}" "${cells[i]}"
    done
    printf ' %s%s\n' "${cells[i]}" "$RESET"
    style=''
  done
}
