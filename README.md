# My Dotfiles

This repository contains my dotfiles, configurations and command line scripts.
Each top-level directory is a [GNU Stow](https://www.gnu.org/software/stow/)
package that mirrors the layout of `$HOME`.

## What's Inside

| Package     | Installs                                          | What it is                                                         |
| ----------- | ------------------------------------------------- | ------------------------------------------------------------------ |
| `bash`      | `~/.bashrc`, `~/.bash_profile`                    | Prompt, `PATH`, Go paths, completions and a `k` alias for kubectl  |
| `git`       | `~/.gitconfig`, `~/.gitignore_global`, `~/.gitmessage` | Identity, defaults, global ignores and a commit message template |
| `nvim`      | `~/.config/nvim`                                  | LazyVim-based Neovim config, with pinned plugin versions           |
| `scripts`   | `~/.local/bin`, `~/.local/share/dotfiles`, fish completions | Command line tools, listed under [Scripts](#scripts)     |
| `tmux`      | `~/.tmux.conf`                                    | Vim-style pane movement, mouse support, status bar and colours     |

## Install

Install GNU Stow (`brew install stow`), then run this from the project root:

```sh
mkdir -p ~/.local/bin ~/.local/share ~/.config/fish/completions
stow -t ~ */
```

- To install only some packages, name them: `stow -t ~ scripts tmux`.
- `-t ~` is needed unless the repo is cloned directly under `$HOME`.
- The `mkdir` makes stow link individual files instead of whole directories.
- Stow changes nothing if any file it would link already exists. Move that file
  away, or leave its package out.

To uninstall a package, run `stow -D -t ~ [package]`.

To replace a package's saved config with the files currently in `$HOME`, run
`stow --adopt -t ~ [package]`. This overwrites the files in the repo, so check
`git diff` afterwards.

## Scripts

`~/.local/bin` needs to be on your `PATH`.

### claudectl

Manages Claude Code instances on a remote server over ssh. Each one runs in its
own tmux session, so it keeps going after you disconnect.

The server needs tmux 3.0+ and `claude`, signed in to your account. Cloning also
needs git, with access to the repo from the server.

```sh
claudectl use devbox                             # save the default ssh host
claudectl start ~/code/api                       # start in a directory on the server
claudectl clone git@github.com:me/app.git        # start from a git repo
claudectl list                                   # see what is running
claudectl attach app                             # open one
claudectl restart app                            # restart, keeping the conversation
claudectl stop app                               # stop, and print how to resume
claudectl update --restart                       # update Claude Code, restart outdated ones
```

- **Detach** from an instance with the tmux prefix, then `d`. It keeps running.
- **Names** default to the directory or repo name. Give your own with
  `claudectl start [name] [dir]` or `claudectl clone <git-url> [name]`.
- **Remote control** is on by default, so instances also show up in the Claude
  apps. Turn it off with `--no-remote-control`.
- **Claude flags** go after `--` and are reused on every restart:
  `claudectl start api ~/code/api -- --model opus`.
- **Cloned repos** live at `~/Development/<host>/<path>` on the server. If the
  repo is already there, it is fetched, and fast-forwarded when that cannot
  disturb local work.
- **The host** comes from `--host`, then `$CLAUDECTL_HOST`, then
  `claudectl use`.
- Only instances started by `claudectl` are listed or managed.

Run `claudectl --help` for every option.

### Adding a script

Put it in `scripts/.local/bin`. Shared bash helpers (colours, messages, tables,
quoting) are in `scripts/.local/share/dotfiles/lib/ui.sh`. Tests live in
`scripts/tests`, which stow does not install:

```sh
scripts/tests/claudectl_test.sh
```
