local project = vim.uv.fs_realpath(vim.env.ODINLS_PROJECT)
local is_canned = vim.env.ODINLS_ANSWERS == 'canned'
local patience_ms = 10000

local function read(path)
  return table.concat(vim.fn.readfile(path, 'b'), '\n')
end

local function open(name)
  vim.cmd.edit(vim.fn.fnameescape(project .. '/' .. name))
  return vim.api.nvim_get_current_buf()
end

local function text_of(buffer)
  return table.concat(vim.api.nvim_buf_get_lines(buffer, 0, -1, true), '\n') .. '\n'
end

local function position_in(text, offset)
  local before = text:sub(1, offset)
  local _, line = before:gsub('\n', '')
  return line, #before:match('[^\n]*$')
end

local function attached_client(buffer)
  local client
  vim.wait(patience_ms, function()
    client = vim.lsp.get_clients({ bufnr = buffer, name = 'odinls' })[1]
    return client ~= nil and client.initialized
  end, 20)
  return assert(client, 'no odinls client is attached')
end

local function eventually(answer, expected)
  local actual
  local found = vim.wait(patience_ms, function()
    actual = answer() or ''
    return actual:find(expected, 1, true) ~= nil
  end, 50)
  assert(found, ('expected %q\nactual   %q'):format(expected, actual))
end

local function describe_line(path, line)
  return ('%s: %s'):format(vim.fs.relpath(project, vim.uv.fs_realpath(path)), vim.fn.readfile(path)[line])
end

local checks = {}

checks['diagnostics'] = function(row, buffer)
  local function messages()
    return vim.iter(vim.diagnostic.get(buffer)):map(function(diagnostic)
      return diagnostic.message
    end):join('\n')
  end
  eventually(messages, row.expect)
  vim.cmd('silent edit!')
  assert(vim.wait(patience_ms, function()
    return messages() == ''
  end, 50), 'the diagnostic stays after the text is correct again')
end

checks['definition'] = function(row, buffer)
  local start = vim.api.nvim_win_get_cursor(0)
  eventually(function()
    vim.api.nvim_set_current_buf(buffer)
    vim.api.nvim_win_set_cursor(0, start)
    vim.lsp.buf.definition()
    vim.wait(1000, function()
      return vim.api.nvim_get_current_buf() ~= buffer
    end, 10)
    return describe_line(vim.api.nvim_buf_get_name(0), vim.api.nvim_win_get_cursor(0)[1])
  end, row.expect)
end

checks['hover'] = function(row, buffer)
  eventually(function()
    vim.lsp.buf.hover()
    vim.wait(1000, function()
      return vim.b[buffer].lsp_floating_preview ~= nil
    end, 10)
    local window = vim.b[buffer].lsp_floating_preview
    return window and vim.api.nvim_win_is_valid(window) and text_of(vim.api.nvim_win_get_buf(window))
  end, row.expect)
end

checks['completion'] = function(row, buffer, client)
  eventually(function()
    local parameters = vim.lsp.util.make_position_params(0, client.offset_encoding)
    local answer = client:request_sync('textDocument/completion', parameters, patience_ms, buffer)
    local result = answer and answer.result or {}
    return vim.iter(result.items or result):map(function(item)
      return item.label
    end):join('\n')
  end, row.expect)
end

checks['rename'] = function(row, buffer)
  local before = text_of(buffer)
  eventually(function()
    if text_of(buffer) == before then
      vim.lsp.buf.rename(row.to)
      vim.wait(1000, function()
        return text_of(buffer) ~= before
      end, 10)
    end
    return vim.iter(vim.api.nvim_list_bufs()):filter(vim.api.nvim_buf_is_loaded):map(text_of):join('\n')
  end, row.expect)
end

checks['formatting'] = function(row, buffer)
  eventually(function()
    vim.lsp.buf.format({ timeout_ms = patience_ms })
    return text_of(buffer)
  end, row.expect)
end

checks['code action'] = function(row)
  local renamed
  local ask = vim.ui.input
  vim.ui.input = function(options)
    renamed = options.default
  end
  local line, column = unpack(vim.api.nvim_win_get_cursor(0))
  eventually(function()
    vim.lsp.buf.code_action({
      apply = true,
      range = { start = { line, column }, ['end'] = { line, column + row.select } },
      filter = function(action)
        return action.title == row.title
      end,
    })
    vim.wait(1000, function()
      return renamed ~= nil
    end, 10)
    return renamed and 'renaming ' .. renamed
  end, row.expect)
  vim.ui.input = ask
end

local function check_settings_problem(row)
  local buffer = open('main.odin')
  attached_client(buffer)
  local messages = {}
  local show = vim.lsp.handlers['window/showMessage']
  vim.lsp.handlers['window/showMessage'] = function(_, parameters)
    table.insert(messages, parameters.message)
  end
  local path = project .. '/' .. row.file
  local before = read(path)
  local place = row.at:gsub('|', '')
  local start = assert(before:find(place, 1, true), 'the file does not contain ' .. place) + row.at:find('|', 1, true) - 1
  local after = before:sub(1, start - 1) .. row.type .. before:sub(start)
  eventually(function()
    vim.fn.delete(path)
    vim.wait(500)
    vim.fn.writefile(vim.split(after, '\n'), path, 'b')
    vim.wait(1000, function()
      return #messages > 0
    end, 10)
    return table.concat(messages, '\n')
  end, row.expect)
  vim.fn.writefile(vim.split(before, '\n'), path, 'b')
  vim.lsp.handlers['window/showMessage'] = show
end

local function check(row)
  if row.check == 'settings problem' then
    return check_settings_problem(row)
  end
  local buffer = open(row.file)
  local client = attached_client(buffer)
  assert(client.root_dir and vim.uv.fs_realpath(client.root_dir) == project, 'the root is ' .. tostring(client.root_dir))
  local text = text_of(buffer)
  local place = row.at:gsub('|', '')
  local start = assert(text:find(place, 1, true), 'the file does not contain ' .. place)
  local line, column = position_in(text, start - 1 + row.at:find('|', 1, true) - 1)
  if row.type then
    vim.api.nvim_buf_set_text(buffer, line, column, line, column, vim.split(row.type, '\n'))
    line, column = position_in(text_of(buffer), start - 1 + row.at:find('|', 1, true) - 1 + #row.type)
  end
  vim.wo.virtualedit = 'onemore'
  vim.api.nvim_win_set_cursor(0, { line + 1, column })
  checks[row.check](row, buffer, client)
end

local function forget_edits()
  for _, buffer in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buffer) and vim.api.nvim_buf_get_name(buffer) ~= '' then
      vim.api.nvim_buf_call(buffer, function()
        vim.cmd('silent edit!')
      end)
    end
  end
end

local failures = 0
for _, row in ipairs(vim.json.decode(read(vim.env.ODINLS_FEATURES))) do
  if row.landed or is_canned then
    local passed, problem = xpcall(check, debug.traceback, row)
    io.stdout:write(('%s  %s\n'):format(passed and 'ok     ' or 'FAILED ', row.check))
    if not passed then
      failures = failures + 1
      io.stdout:write(problem, '\n')
    end
    forget_edits()
  else
    io.stdout:write(('pending  %s\n'):format(row.check))
  end
end
vim.cmd(failures == 0 and 'qall!' or 'cquit')
