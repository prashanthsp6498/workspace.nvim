local command = vim.api.nvim_create_user_command

command('Workspace', function(o)
    local name, dir = o.args:match('^(%S+)%s*(.*)$')
    if name then
        require('workspace').open(name, dir ~= '' and dir or '.')
    else
        require('workspace').select()
    end
end, {
    nargs = '*',
    complete = function(...) return require('workspace').complete(...) end,
    desc = 'Switch to a workspace, creating it if needed',
})

command('WorkspaceRename', function(o)
    require('workspace').rename(o.args)
end, { nargs = 1, desc = 'Rename the current workspace' })

command('WorkspaceClose', function(o)
    require('workspace').close(o.bang)
end, { bang = true, desc = 'Stop the current workspace and move to the last used one' })
