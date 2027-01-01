# Used by both the CLI and remote.sh, so keep it POSIX sh.

# repo_path URL - where a repo belongs under ~/Development, as HOST/PATH:
#   git@github.com:me/app.git            -> github.com/me/app
#   ssh://git@example.com:2222/me/app    -> example.com/me/app
#   https://user:token@github.com/me/app -> github.com/me/app
repo_path() {
  printf '%s\n' "$1" | sed -E '
    s|/+$||
    s|\.git$||
    /^[a-z]+:\/\//{
      s|^[a-z]+://||
      s|^[^/]*@||
      s|^([^/:]+):[0-9]+/|\1/|
      b
    }
    s|^[^/@]*@||
    s|^([^/:]+):/*|\1/|'
}
