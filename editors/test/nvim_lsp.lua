-- Runs in Neovim. It opens the counter example with the language server and
-- prints one JSON line with the results.
local function wait(name, condition)
  if not vim.wait(40000, condition, 50) then
    error('timeout: ' .. name)
  end
end

local function result()
  vim.lsp.enable('gleamfc')
  vim.cmd.edit('src/components/counter.gleamfc')
  local buffer = vim.api.nvim_get_current_buf()
  wait('attach', function()
    return #vim.lsp.get_clients({ bufnr = buffer, name = 'gleamfc' }) == 1
  end)
  local client = vim.lsp.get_clients({ bufnr = buffer })[1]
  wait('initialize', function() return client.initialized end)

  local function at(text, offset)
    local line = vim.fn.search('\\V' .. text, 'cw')
    vim.api.nvim_win_set_cursor(0, { line, vim.fn.col('.') - 1 + offset })
    return vim.lsp.util.make_position_params(0, client.offset_encoding)
  end
  local function ask(method, params)
    local answer = client:request_sync(method, params, 40000, buffer)
    return answer and answer.result
  end

  -- An edit that is not saved.
  local start = vim.fn.search('\\VCount: {int.to_string(model.count)}', 'cw')
  local line = vim.fn.getline(start)
  vim.fn.setline(start, '    Count: {model.count}')
  wait('error', function() return #vim.diagnostic.get(buffer) > 0 end)
  local found = vim.diagnostic.get(buffer)[1]
  local text = vim.api.nvim_buf_get_text(
    buffer, found.lnum, found.col, found.end_lnum, found.end_col, {})[1]
  vim.fn.setline(start, line)
  wait('no error', function() return #vim.diagnostic.get(buffer) == 0 end)

  local hover = ask('textDocument/hover', at('to_string(model.count)', 17))
  local place = ask('textDocument/definition', at('panel.view', 7))

  -- A class goes to its rule, with the default key of Neovim.
  at('class:negative', 8)
  vim.cmd.normal({ vim.keycode('<C-]>'), bang = true })
  local rule = vim.api.nvim_get_current_line()

  -- The outline opens in a list, with the default key of Neovim.
  vim.cmd('normal gO')
  wait('outline', function() return #vim.fn.getloclist(0) > 0 end)
  local outline = vim.tbl_map(function(item) return item.text end, vim.fn.getloclist(0))
  vim.cmd('lclose')
  vim.api.nvim_set_current_win(vim.fn.bufwinid(buffer))

  -- Formatting, as in a function that runs before each save.
  local lines = vim.api.nvim_buf_get_lines(buffer, 0, -1, false)
  vim.fn.setline(vim.fn.search('^import gleam/int$', 'cw'), 'import   gleam/int')
  vim.lsp.buf.format({ name = 'gleamfc', timeout_ms = 40000 })
  local formatted = vim.deep_equal(lines, vim.api.nvim_buf_get_lines(buffer, 0, -1, false))

  -- A code action adds an import that is not there.
  local int = vim.fn.search('^import gleam/int$', 'cw')
  vim.api.nvim_buf_set_lines(buffer, int - 1, int, false, {})
  wait('import error', function() return #vim.diagnostic.get(buffer) > 0 end)
  at('{int.to_string(model.count)}', 1)
  vim.lsp.buf.code_action({
    apply = true,
    filter = function(action) return action.title == 'Import `gleam/int`' end,
  })
  wait('import', function() return vim.fn.search('^import gleam/int$', 'cnw') > 0 end)
  wait('no import error', function() return #vim.diagnostic.get(buffer) == 0 end)
  local imported = vim.api.nvim_buf_line_count(buffer) == #lines

  -- The selected lines become a new view. Then the text is the same as before.
  local function has_line(pattern)
    return vim.fn.search(pattern, 'cnw') > 0
  end
  at('{#if model.note is', 0)
  vim.cmd('normal! V4j')
  vim.lsp.buf.code_action({
    apply = true,
    filter = function(action) return action.title == 'Move to a new view `part`' end,
  })
  wait('view', function() return has_line('^{#view part(model: Model)}$') end)
  local moved = has_line('^  <.part model={model} />$')
  vim.cmd.undo()
  wait('undo', function() return not has_line('^{#view part') end)

  -- A rename of a class changes the markup and the style.
  at('"count"', 2)
  vim.lsp.buf.rename('total', { name = 'gleamfc' })
  wait('class', function() return vim.fn.search('^\\.total {', 'cnw') > 0 end)
  local class_renamed = {}
  for _, text in ipairs(vim.api.nvim_buf_get_lines(buffer, 0, -1, false)) do
    local found = text:match('^ *<p class="total"') or text:match('^%.total.*')
    if found then table.insert(class_renamed, found) end
  end

  -- A rename also changes the other file. Neovim opens it and does not save it.
  at('<panel.view items', 14)
  vim.lsp.buf.rename('values', { name = 'gleamfc' })
  local renamed = {}
  local function has(name, text)
    local found = vim.fn.bufnr(name)
    if found < 0 then return false end
    local all = table.concat(vim.api.nvim_buf_get_lines(found, 0, -1, false), '\n')
    renamed[name] = all:find(text, 1, true) ~= nil
    return renamed[name]
  end
  wait('rename', function()
    return has('counter.gleamfc', '<panel.view values') and has('panel.gleamfc', 'values: ')
  end)
  client:stop()
  return {
    formatted = formatted,
    imported = imported,
    moved = moved,
    renamed = renamed,
    error = { text = text, message = found.message },
    hover = hover and hover.contents,
    definition = place and vim.fs.basename(place.uri),
    outline = outline,
    rule = rule,
    classRenamed = class_renamed,
  }
end

local ok, value = pcall(result)
io.stdout:write(vim.json.encode(ok and value or { failed = value }) .. '\n')
vim.cmd('qall!')
