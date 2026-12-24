-- Runs in Neovim. It starts a second Neovim, types text into it as a person
-- does, and prints one JSON line with the results.
local vim_package = vim.fs.normalize(vim.fn.getcwd() .. '/../../editors/vim')
local other = vim.fn.jobstart({
  'nvim', '--embed', '--headless', '-u', 'NONE', '-n',
  '--cmd', 'set rtp^=' .. vim_package, '--cmd', 'filetype plugin on',
}, { rpc = true })

local function lua(code, ...)
  return vim.rpcrequest(other, 'nvim_exec_lua', code, { ... })
end

local function wait(name, condition)
  if not vim.wait(40000, condition, 30) then
    error('timeout: ' .. name)
  end
end

-- Types text on a new line, selects the first item, and types XYZ after it.
-- The result is the new line.
local function type(text, label)
  lua([[
    vim.cmd('silent! undo 0')
    vim.fn.search('\\VCount: {int', 'cw')
  ]])
  vim.rpcrequest(other, 'nvim_input', 'o' .. text:gsub('<', '<lt>'))
  wait('list for ' .. text, function()
    return lua([[
      local label = ...
      if vim.fn.pumvisible() == 0 then vim.lsp.completion.get() end
      vim.wait(200, function() return vim.fn.pumvisible() == 1 end, 10)
      local info = vim.fn.complete_info({ 'items' })
      return info.items[1] ~= nil and info.items[1].abbr == label
    ]], label)
  end)
  vim.rpcrequest(other, 'nvim_input', '<C-n><C-y>')
  vim.wait(400)
  -- The cursor is at the place that needs text.
  vim.rpcrequest(other, 'nvim_input', 'XYZ')
  vim.wait(100)
  local result = lua('return vim.trim(vim.api.nvim_get_current_line())')
  vim.rpcrequest(other, 'nvim_input', '<Esc><Esc>')
  return result
end

local function result()
  lua([[
    vim.o.completeopt = 'menuone,noselect'
    vim.lsp.enable('gleamfc')
    vim.api.nvim_create_autocmd('LspAttach', { callback = function(event)
      vim.lsp.completion.enable(true, event.data.client_id, event.buf, { autotrigger = true })
    end })
    vim.cmd.edit('src/components/counter.gleamfc')
  ]])
  wait('initialize', function()
    return lua([[
      local client = vim.lsp.get_clients({ name = 'gleamfc' })[1]
      return client ~= nil and client.initialized == true
    ]])
  end)
  return {
    tag = type('<panel.v', 'panel.view'),
    argument = type('<button.view la', 'label'),
    event = type('<button on:cl', 'on:click'),
    block = type('{#i', '{#if}'),
    class = type('<p class="war', 'warn'),
  }
end

local ok, value = pcall(result)
io.stdout:write(vim.json.encode(ok and value or { failed = value }) .. '\n')
vim.fn.jobstop(other)
vim.cmd('qall!')
