--- Named Neovim servers that the UI can switch between.
local fn = vim.fn

local M = {}

---@param msg string
local function fail(msg)
    vim.notify('workspace: ' .. msg, vim.log.levels.ERROR)
end

--- Socket of the workspace called `name`. |:connect| only lists sockets with "nvim" in the name.
---@param name string
---@return string? address nil after showing an error
local function address(name)
    if name == '-' or name:find('[/%s]') then
        return fail('a name cannot be "-" or contain "/" or spaces: ' .. name)
    end
    -- Without it every Nvim has a private stdpath('run'), so workspaces cannot find each other.
    if not vim.env.XDG_RUNTIME_DIR then
        return fail('$XDG_RUNTIME_DIR is not set')
    end
    return vim.fs.joinpath(fn.stdpath('run'), 'nvim-' .. name)
end

--- Workspace name in the socket path `addr`, the reverse of address().
---@param addr string
---@return string?
local function name_of(addr)
    return vim.fs.basename(addr):match('^nvim%-(.+)')
end

--- Name of the current workspace, for a statusline for example.
---@return string name '' if this Nvim has none
function M.name()
    return name_of(vim.v.servername) or ''
end

--- Evaluates `expr` in the Nvim listening on `addr`.
---@param addr string
---@param expr string
---@return any result nil if nothing listens there
local function remote_eval(addr, expr)
    local ok, chan = pcall(fn.sockconnect, 'pipe', addr, { rpc = true })
    if not ok then
        return nil
    end
    local result = vim.rpcrequest(chan, 'nvim_eval', expr)
    fn.chanclose(chan)
    return result
end

---@param addr string
---@return boolean
local function is_running(addr)
    return remote_eval(addr, '1') ~= nil
end

--- Moves the UI to `addr`, or to the server chosen from the |:connect| menu.
---@param addr? string
local function connect(addr)
    -- Otherwise :connect stops this server, even with a shell running.
    vim.cmd('silent detach!')
    vim.cmd.connect({ addr, magic = { file = false } })
end

--- Starts a server on `addr` that outlives this Nvim.
---@param addr string
---@param dir string
---@return boolean started
local function start(addr, dir)
    local job = fn.jobstart({ vim.v.progpath, '--headless', '--listen', addr }, { cwd = dir, detach = true })
    vim.wait(5000, function()
        local exited = fn.jobwait({ job }, 0)[1] ~= -1
        return exited or is_running(addr)
    end, 20)
    return is_running(addr)
end

--- Switches to the workspace `name`, creating it in `dir` if it is not running.
---@param name string
---@param dir string
function M.open(name, dir)
    local addr = address(name)
    if not addr then
        return
    end
    if not is_running(addr) then
        dir = vim.fs.normalize(dir)
        if fn.isdirectory(dir) == 0 then
            return fail('not a directory: ' .. dir)
        end
        if not start(addr, dir) then
            return fail('could not start ' .. name)
        end
    end
    connect(addr)
end

--- Chooses a server from the |:connect| menu.
function M.select()
    connect()
end

--- Renames the current workspace.
---@param name string
function M.rename(name)
    local new = address(name)
    if not new then
        return
    end
    local old = vim.v.servername
    -- An earlier name of this workspace is a link to it (see below): free it, to allow going back.
    if new ~= old and vim.uv.fs_realpath(new) == vim.uv.fs_realpath(old) then
        os.remove(new)
    end
    local ok, err = pcall(fn.serverstart, new)
    if not ok then
        return fail(('could not rename to %s: %s'):format(name, err))
    end
    fn.serverstop(old)
    -- Programs running in terminals keep the old address in $NVIM, so it must still lead here.
    vim.uv.fs_symlink(new, old)
    vim.api.nvim_create_autocmd('VimLeavePre', {
        desc = 'Free the old workspace name',
        callback = function()
            os.remove(old)
        end,
    })
    vim.cmd('redrawstatus!')
end

--- The most recently used other server that no UI is attached to.
---@return string? address
local function last_used()
    local servers = vim.tbl_filter(function(server)
        return not server.own and server.active > 0
    end, fn.serverlist({ info = true }))
    table.sort(servers, function(a, b)
        return a.active > b.active
    end)
    for _, server in ipairs(servers) do
        if remote_eval(server.addr, 'len(nvim_list_uis())') == 0 then
            return server.addr
        end
    end
end

--- Switches to the last used workspace, even one without a name.
function M.last()
    local addr = last_used()
    if not addr then
        return fail('no other workspace to go to')
    end
    connect(addr)
end

--- Stops the current workspace and moves to the last used one, or quits if there is none.
---@param force boolean discard unsaved changes
function M.close(force)
    for _, buf in ipairs(fn.getbufinfo({ bufmodified = 1 })) do
        -- As :qall does, ignore buffers that are never written, such as terminals.
        if not force and vim.list_contains({ '', 'acwrite' }, vim.bo[buf.bufnr].buftype) then
            return fail('unsaved changes in ' .. (buf.name ~= '' and buf.name or '[No Name]') .. ' (add ! to discard)')
        end
    end
    local addr = last_used()
    if addr then
        connect(addr)
    end
    -- Later, so that the UI has moved before this server stops.
    vim.schedule(function()
        vim.cmd('qall!')
    end)
end

-- Kept while the command line is open: serverlist() is too slow to call for every key.
local names ---@type string[]?

---@return string[]
local function running_names()
    local found = {}
    for _, addr in ipairs(fn.serverlist({ peer = true })) do
        local name = name_of(addr)
        if name then
            table.insert(found, name)
        end
    end
    return found
end

--- Completes the arguments of :Workspace: a running workspace, then a directory.
---@param arg string
---@param line string
---@param pos integer
---@return string[]
function M.complete(arg, line, pos)
    if line:sub(1, pos):find('Workspace%s+%S+%s') then
        return fn.getcompletion(arg, 'dir')
    end
    if not names then
        names = running_names()
        vim.api.nvim_create_autocmd('CmdlineLeave', {
            desc = 'Forget the workspace names',
            once = true,
            callback = function()
                names = nil
            end,
        })
    end
    return vim.tbl_filter(function(name)
        return vim.startswith(name, arg)
    end, names)
end

local function show_name_in_statusline()
    -- Someone's own statusline is left alone: adding to one that starts with "%!" would break it.
    if not vim.api.nvim_get_option_info2('statusline', {}).was_set then
        vim.o.statusline = "%([%{v:lua.require'workspace'.name()}] %)" .. vim.o.statusline
    end
end

--- Creates the commands.
---@param opts? { statusline?: boolean } statusline: show the workspace name in it (default true)
function M.setup(opts)
    local command = vim.api.nvim_create_user_command

    command('Workspace', function(o)
        local name, dir = o.args:match('^(%S+)%s*(.*)$')
        if name == '-' then
            M.last()
        elseif name then
            M.open(name, dir ~= '' and dir or '.')
        else
            M.select()
        end
    end, { nargs = '*', complete = M.complete, desc = 'Switch to a workspace, creating it if needed' })

    command('WorkspaceRename', function(o)
        M.rename(o.args)
    end, { nargs = 1, desc = 'Rename the current workspace' })

    command('WorkspaceClose', function(o)
        M.close(o.bang)
    end, { bang = true, desc = 'Stop the current workspace and move to the last used one' })

    if not opts or opts.statusline ~= false then
        show_name_in_statusline()
    end
end

return M
