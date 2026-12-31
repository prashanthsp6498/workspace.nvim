# workspace.nvim

Named, persistent workspaces for Neovim. Switch projects without losing your buffers,
splits or running shells, even over SSH.

![demo](./assets/demo.gif)

Each workspace is its own Neovim server. Switching moves your UI to another server, and
the one you leave keeps running.

## Install

Needs Neovim 0.13+ and `$XDG_RUNTIME_DIR`.

```lua
vim.pack.add({ 'https://github.com/prashanthsp6498/workspace.nvim' })
require('workspace').setup()
```

## Usage

```vim
:Workspace replication ~/code/replication   " create a workspace in a directory
:Workspace migration ~/code/migration       " create another one and switch to it
:Workspace replication                      " go back, everything is as you left it
:Workspace -                                " switch to the last used one
```

| Command | Does |
|---|---|
| `:Workspace {name} [dir]` | Switch to `{name}`. If it is not running, create it in `[dir]` (default: current directory). |
| `:Workspace -` | Switch to the last used workspace, even a Neovim without a name. |
| `:Workspace` | Choose from a menu of running Neovim servers. |
| `:WorkspaceRename {name}` | Name or rename the current workspace. |
| `:WorkspaceClose[!]` | Stop the current workspace and its shells, and move to the last used one. `!` discards unsaved changes. |

`:qa` stops the current workspace and quits Neovim. To quit and keep it running, use
`:detach`.

Switch with `:Workspace` rather than Neovim's own `:connect`, which can stop the workspace
you leave.

## Options

```lua
require('workspace').setup({
  statusline = true, -- show the workspace name in the default statusline
})
```

If you set your own 'statusline', it is left alone. Add the name to it with
`require('workspace').name()`, which returns `''` outside a workspace:

```lua
vim.o.statusline = "%f %m%=%{v:lua.require'workspace'.name()}"
```

## Remote use

Workspaces created with `:Workspace` keep running when your SSH connection drops. Log in
again and attach to one by name:

```sh
nvim --server $XDG_RUNTIME_DIR/nvim-replication --remote-ui
```

If you run Neovim as a systemd service, workspaces created from it stop with that service.
