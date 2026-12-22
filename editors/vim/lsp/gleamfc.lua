-- The gleamfc language server for Neovim 0.11 and later. To use it, add this
-- line to your init.lua:
--
--   vim.lsp.enable('gleamfc')

return {
  cmd = function(dispatchers, config)
    -- gleamfc is a dependency of the project, so the command must run there.
    local command = { 'gleam', 'run', '--no-print-progress', '-m', 'gleamfc', '--', 'lsp' }
    return vim.lsp.rpc.start(command, dispatchers, { cwd = config.root_dir })
  end,
  filetypes = { 'gleamfc' },
  root_markers = { 'gleam.toml' },
}
