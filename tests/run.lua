-- Runs each test in real Nvims: a UI in a terminal, and the servers it switches between.
-- nvim --clean --headless -l tests/run.lua [filter]
local root = vim.fn.getcwd()
local base -- everything of one test: run/ (sockets), config/ (loads the plugin), dir/ and home/

local function addr(name)
    return base .. '/run/' .. name
end

--- Runs Lua `code` in the server `name`.
local function ask(name, code)
    local chan = vim.fn.sockconnect('pipe', addr(name), { rpc = true })
    local result = vim.rpcrequest(chan, 'nvim_exec_lua', code, {})
    vim.fn.chanclose(chan)
    return result
end

local function wait(what, cond)
    assert(vim.wait(8000, cond, 20), 'timed out: ' .. what)
end

local function eq(want, got)
    assert(vim.deep_equal(want, got), ('want %s, got %s'):format(vim.inspect(want), vim.inspect(got)))
end

--- Number of UIs showing the server `name`, once it has loaded its config. nil if it is not running.
local function uis(name)
    local ok, count = pcall(ask, name, 'return vim.v.vim_did_enter == 1 and #vim.api.nvim_list_uis()')
    return ok and count or nil
end

--- Starts Nvim in a terminal, as a user would. Returns its job.
local function open_ui(name)
    local job = vim.fn.jobstart({ vim.v.progpath, '--listen', addr(name) }, {
        pty = true,
        width = 80,
        height = 24,
        cwd = base .. '/home',
        env = {
            TERM = 'xterm-256color',
            XDG_RUNTIME_DIR = base .. '/run',
            XDG_CONFIG_HOME = base .. '/config',
            XDG_STATE_HOME = base .. '/state', -- not the user's shada
        },
    })
    wait('UI on ' .. name, function() return uis(name) == 1 end)
    return job
end

local function keys(job, text)
    vim.fn.chansend(job, text)
end

--- Runs an Ex command in the UI and waits until the UI shows the server `name`.
local function switch(job, command, name)
    keys(job, ':' .. command .. '\r')
    wait(command .. ' shows ' .. name, function() return uis(name) == 1 end)
end

--- Runs an Ex command in the UI, which shows `name`, and waits for the error `err`.
local function fails(job, command, name, err)
    keys(job, ':' .. command .. '\r')
    wait(command .. ' fails with ' .. err, function()
        return ask(name, "return vim.fn.execute('messages')"):find(err, 1, true)
    end)
    keys(job, '\r') -- leave a possible "Press ENTER"
    eq(1, uis(name))
end

local function rename(job, from, to)
    keys(job, ':WorkspaceRename ' .. to .. '\r')
    wait('renamed to ' .. to, function()
        return uis('nvim-' .. to) and ask('nvim-' .. to, 'return vim.v.servername') == addr('nvim-' .. to)
    end)
    eq(1, uis('nvim-' .. from)) -- the old address still leads here
end

local function shell_pid(name)
    ask(name, "vim.cmd('terminal')")
    return ask(name, 'return vim.b.terminal_job_pid')
end

local function alive(pid)
    return vim.uv.kill(pid, 0) == 0
end

--- The statusline as drawn on the screen, up to the first space.
local function statusline_start(name)
    return ask(name, [[
        local row, text = vim.o.lines - 1, ''
        for col = 1, vim.o.columns do text = text .. vim.fn.screenstring(row, col) end
        return text:match('^%S*')
    ]])
end

--- Writes the init.lua of the Nvims started from now on.
local function config(lua)
    vim.fn.writefile({ ('vim.opt.rtp:prepend(%q)'):format(root), lua }, base .. '/config/nvim/init.lua')
end

local tests = {
    { 'creates in the given directory, or the current one', function()
        local ui = open_ui('nvim.1.0')
        switch(ui, 'Workspace blog ../dir', 'nvim-blog')
        eq(base .. '/dir', ask('nvim-blog', 'return vim.fn.getcwd()'))
        switch(ui, 'Workspace api', 'nvim-api')
        eq(base .. '/dir', ask('nvim-api', 'return vim.fn.getcwd()'))
    end },
    { 'switching keeps both workspaces and their shells', function()
        local ui = open_ui('nvim-one')
        local pid = shell_pid('nvim-one')
        switch(ui, 'Workspace two', 'nvim-two')
        eq(0, uis('nvim-one'))
        switch(ui, 'Workspace one /ignored', 'nvim-one')
        eq(0, uis('nvim-two'))
        eq(pid, ask('nvim-one', 'return vim.b.terminal_job_pid'))
        assert(alive(pid))
    end },
    { '- goes to the last used workspace, even without a name', function()
        local ui = open_ui('nvim.1.0')
        fails(ui, 'Workspace -', 'nvim.1.0', 'no other workspace')
        fails(ui, 'WorkspaceRename -', 'nvim.1.0', 'a name cannot be')
        switch(ui, 'Workspace temp', 'nvim-temp')
        switch(ui, 'Workspace -', 'nvim.1.0')
        switch(ui, 'Workspace -', 'nvim-temp')
        eq(0, uis('nvim.1.0'))
    end },
    { 'the menu keeps the workspace left behind', function()
        open_ui('nvim-two')
        local ui = open_ui('nvim-one') -- never switched before, so nothing else has kept it alive
        keys(ui, ':Workspace\r')
        vim.wait(500)
        keys(ui, '1\r')
        wait('menu shows two', function() return uis('nvim-two') == 2 end)
        vim.wait(300) -- time for it to stop, if it was going to
        eq(0, uis('nvim-one'))
    end },
    { 'completes workspaces, then directories', function()
        local ui = open_ui('nvim-one')
        switch(ui, 'Workspace two', 'nvim-two')
        eq({ 'one' }, ask('nvim-two', "return vim.fn.getcompletion('Workspace o', 'cmdline')"))
        eq({ '../dir/' }, ask('nvim-two', "return vim.fn.getcompletion('Workspace x ../d', 'cmdline')"))
    end },
    { 'completion looks for running workspaces once per command line', function()
        local dead = vim.uv.new_pipe()
        dead:bind(addr('nvim-dead')) -- a socket that nothing listens on, as after a crash
        local ui = open_ui('nvim-one')
        ask('nvim-one', [[
            lookups = 0
            local serverlist = vim.fn.serverlist
            vim.fn.serverlist = function(...) lookups = lookups + 1 return serverlist(...) end
        ]])
        local function complete_twice()
            for _ = 1, 2 do
                eq({ 'one' }, ask('nvim-one', "return vim.fn.getcompletion('Workspace ', 'cmdline')"))
            end
            return ask('nvim-one', 'return lookups')
        end
        local function wait_mode(mode)
            wait('mode ' .. mode, function() return ask('nvim-one', 'return vim.fn.mode()') == mode end)
        end
        keys(ui, ':Workspace ')
        wait_mode('c')
        eq(1, complete_twice())
        keys(ui, '\3')
        wait_mode('n')
        eq(2, complete_twice())
        dead:close()
    end },
    { 'errors stay in the current workspace', function()
        local ui = open_ui('nvim-one')
        fails(ui, 'Workspace x /nope', 'nvim-one', 'not a directory: /nope')
        fails(ui, 'Workspace a/b', 'nvim-one', 'a name cannot be')
        fails(ui, 'Workspace a:b', 'nvim-one', 'could not start a:b') -- Nvim takes it for a TCP address
    end },
    { 'rename: only the new name is listed, the old one is freed on exit', function()
        local ui = open_ui('nvim-one')
        rename(ui, 'one', 'api')
        eq({ addr('nvim-api') }, ask('nvim-api', 'return vim.fn.serverlist({ peer = true })'))
        switch(ui, 'Workspace two', 'nvim-two')
        switch(ui, 'Workspace api', 'nvim-api')
        keys(ui, ':qa\r')
        wait('old name freed', function() return not vim.uv.fs_lstat(addr('nvim-one')) end)
    end },
    { 'rename back to an earlier name', function()
        local ui = open_ui('nvim-one')
        rename(ui, 'one', 'api')
        rename(ui, 'api', 'one')
    end },
    { 'rename to a name in use fails', function()
        local ui = open_ui('nvim-one')
        switch(ui, 'Workspace two', 'nvim-two')
        fails(ui, 'WorkspaceRename one', 'nvim-two', 'address already in use')
        eq(addr('nvim-two'), ask('nvim-two', 'return vim.v.servername'))
        eq(addr('nvim-one'), ask('nvim-one', 'return vim.v.servername'))
    end },
    { 'the statusline shows the name, also after a rename', function()
        open_ui('nvim.1.0')
        eq('', ask('nvim.1.0', "return require('workspace').name()"))
        wait('no name', function() return statusline_start('nvim.1.0') == '[No' end) -- "[No Name]"
        ask('nvim.1.0', "require('workspace').rename('blog')") -- unlike a typed command, does not redraw by itself
        wait('new name', function() return statusline_start('nvim.1.0') == '[blog]' end)
        eq('blog', ask('nvim-blog', "return require('workspace').name()"))
    end },
    { 'the statusline is left alone when turned off or your own', function()
        local default = vim.o.statusline
        config("require('workspace').setup({ statusline = false })")
        open_ui('nvim-off')
        eq(default, ask('nvim-off', 'return vim.o.statusline'))
        config("vim.o.statusline = '%f' require('workspace').setup()")
        open_ui('nvim-own')
        eq('%f', ask('nvim-own', 'return vim.o.statusline'))
    end },
    { 'close stops the shells and moves to the last used free server', function()
        local ui = open_ui('nvim-old')
        switch(ui, 'Workspace recent', 'nvim-recent')
        switch(ui, 'Workspace current', 'nvim-current')
        local other = open_ui('nvim-other') -- the most recent one, but open in another terminal
        keys(other, 'l')
        local pid = shell_pid('nvim-current')
        switch(ui, 'WorkspaceClose', 'nvim-recent')
        wait('current stopped', function() return not uis('nvim-current') and not alive(pid) end)
        eq(1, uis('nvim-other'))
        eq(0, uis('nvim-old'))
    end },
    { 'close refuses unsaved changes, then quits when nothing is left', function()
        local ui = open_ui('nvim-one')
        ask('nvim-one', "vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'text' })")
        fails(ui, 'WorkspaceClose', 'nvim-one', 'unsaved changes')
        keys(ui, ':WorkspaceClose!\r')
        eq(0, vim.fn.jobwait({ ui }, 5000)[1])
        eq(nil, uis('nvim-one'))
    end },
}

local failed = 0
for _, test in ipairs(tests) do
    if test[1]:find(arg[1] or '', 1, true) then
        base = vim.uv.fs_realpath(vim.fs.dirname(vim.fn.tempname())) .. '/' .. test[1]:match('%w+') .. vim.uv.hrtime()
        for _, dir in ipairs({ 'run', 'dir', 'home', 'config/nvim' }) do
            vim.fn.mkdir(base .. '/' .. dir, 'p')
        end
        config("require('workspace').setup()")
        local ok, err = xpcall(test[2], debug.traceback)
        failed = failed + (ok and 0 or 1)
        print((ok and 'ok   ' or 'FAIL ') .. test[1] .. (ok and '' or '\n' .. err) .. '\n')
        for name in vim.fs.dir(base .. '/run') do
            pcall(ask, name, "vim.schedule(function() vim.cmd('qall!') end)")
        end
    end
end
os.exit(failed == 0 and 0 or 1)
