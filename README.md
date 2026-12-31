# workspace.nvim

Named, persistent workspaces, each one its own Neovim server. Switching moves your UI to
another server; the one you leave keeps running with its buffers, splits and shells.

| Command | Does |
|---|---|
| `:Workspace {name} [dir]` | Switch to `{name}`. If it is not running, create it in `[dir]` (default: current directory). |
| `:Workspace` | Choose from Neovim's `:connect` menu, without stopping the current workspace. |
| `:WorkspaceRename {name}` | Rename the current workspace, or name a Neovim started without a name. |
| `:WorkspaceClose[!]` | Stop the current workspace and its shells, and move to the last used one. `!` discards unsaved changes. |

`:qa` is unchanged: it stops the current workspace and quits to the shell. To leave and
keep it running, use `:detach`.

After a rename, the old name still leads to the workspace until it closes, because
programs running in its terminals keep the old address in `$NVIM`.

## Install

Needs Neovim 0.13+ and `$XDG_RUNTIME_DIR`. There is no `setup()`:

```lua
vim.opt.rtp:prepend('/path/to/workspace.nvim')
```

Use `:Workspace` rather than plain `:connect` to switch: `:connect` stops the server you
leave if you started it with plain `nvim`.

## Remote use

Workspaces live on the machine where Neovim runs, and those created with `:Workspace`
survive an SSH disconnect. For one started with plain `nvim`, run `:detach!` first.
Attach again with:

```sh
nvim --server $XDG_RUNTIME_DIR/nvim-blog --remote-ui
```

If Neovim runs as a systemd service, workspaces created from it stop with that service.
To make one that does not, start it in its own scope from a shell in the project, then
switch to it with `:Workspace blog`:

```sh
setsid -f systemd-run --user --scope --quiet \
    nvim --headless --listen $XDG_RUNTIME_DIR/nvim-blog
```

Run the tests with `make test`.
