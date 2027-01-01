local project = vim.uv.fs_realpath(vim.env.RAVENLS_PROJECT)
local is_canned = vim.env.RAVENLS_ANSWERS == 'canned'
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
    client = vim.lsp.get_clients({ bufnr = buffer, name = 'ravenls' })[1]
    return client ~= nil and client.initialized
  end, 20)
  return assert(client, 'no ravenls client is attached')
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

checks['inactive code'] = checks['diagnostics']

checks['semantic tokens'] = function(row, buffer)
  local line, column = unpack(vim.api.nvim_win_get_cursor(0))
  eventually(function()
    vim.lsp.semantic_tokens.force_refresh(buffer)
    vim.wait(200)
    return vim.iter(vim.lsp.semantic_tokens.get_at_pos(buffer, line - 1, column) or {}):map(function(token)
      return token.type
    end):join('\n')
  end, row.expect)
end

checks['inlay hints'] = function(row, buffer)
  vim.lsp.inlay_hint.enable(true, { bufnr = buffer })
  eventually(function()
    return vim.iter(vim.lsp.inlay_hint.get({ bufnr = buffer })):map(function(found)
      local label = found.inlay_hint.label
      if type(label) == 'string' then
        return label
      end
      return vim.iter(label):map(function(part)
        return part.value
      end):join('')
    end):join('\n')
  end, row.expect)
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

checks['references'] = function(row, buffer)
  eventually(function()
    local lines
    vim.lsp.buf.references({ includeDeclaration = true }, {
      on_list = function(found)
        lines = vim.iter(found.items):map(function(item)
          return describe_line(item.filename, item.lnum)
        end):join('\n')
      end,
    })
    vim.wait(1000, function()
      return lines ~= nil
    end, 10)
    return lines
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
      range = { start = { line, column }, ['end'] = { line, column + row.select - 1 } },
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

checks['collection'] = function(row, buffer)
  local path = project .. '/ravenls.json5'
  local before = read(path)
  local function messages()
    return vim.iter(vim.diagnostic.get(buffer)):map(function(diagnostic)
      return diagnostic.message
    end):join('\n')
  end
  eventually(messages, 'Unknown library collection')
  eventually(function()
    vim.lsp.buf.code_action({
      apply = true,
      filter = function(action)
        return action.title == row.title
      end,
    })
    vim.wait(1000, function()
      return read(path) ~= before
    end, 10)
    return read(path)
  end, row.expect)
  assert(vim.wait(patience_ms, function()
    return messages() == ''
  end, 50), 'the error stays after the collection is added: ' .. messages())
  vim.fn.writefile(vim.split(before, '\n'), path, 'b')
end

checks['refactoring'] = function(row, buffer)
  local before = text_of(buffer)
  eventually(function()
    if text_of(buffer) == before then
      vim.lsp.buf.code_action({
        apply = true,
        filter = function(action)
          return action.title == row.title
        end,
      })
      vim.wait(1000, function()
        return text_of(buffer) ~= before
      end, 10)
    end
    return text_of(buffer)
  end, row.expect)
end

checks['rewrite'] = function(row, buffer)
  local before = text_of(buffer)
  eventually(function()
    if text_of(buffer) == before then
      vim.lsp.buf.code_action({
        apply = true,
        filter = function(action)
          return action.title == row.title
        end,
      })
      vim.wait(1000, function()
        return text_of(buffer) ~= before
      end, 10)
    end
    return text_of(buffer)
  end, row.expect)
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

local function press(keys)
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, false, true), 'x', false)
end

local editor_checks = {}

editor_checks['gd goes to the definition'] = function(buffer)
  vim.api.nvim_win_set_cursor(0, { 6, 6 })
  press('gd')
  eventually(function()
    return vim.api.nvim_get_current_buf() ~= buffer and vim.api.nvim_get_current_line()
  end, 'heal :: proc')
end

editor_checks['gW finds a symbol'] = function()
  press('gWheal<CR>')
  eventually(function()
    return vim.iter(vim.fn.getqflist()):map(function(item)
      return item.text
    end):join('\n')
  end, 'heal')
  vim.cmd('silent cclose')
end

editor_checks['the leader key and f format the file'] = function(buffer)
  vim.api.nvim_buf_set_lines(buffer, 5, 6, true, { '\tgame.heal(5)    // now' })
  press('<leader>f')
  eventually(function()
    return text_of(buffer)
  end, '\tgame.heal(5) // now')
end

editor_checks['the leader key and f format the selection'] = function(buffer)
  vim.api.nvim_buf_set_lines(buffer, 4, 6, true, { 'main   :: proc() {', '\tgame.heal(5)    // now' })
  vim.api.nvim_win_set_cursor(0, { 6, 0 })
  press('V<leader>f')
  eventually(function()
    return text_of(buffer)
  end, 'main   :: proc() {\n\tgame.heal(5) // now')
end

local function in_child_editor(action)
  local child = vim.fn.jobstart({ vim.v.progpath, '-n', '-i', 'NONE', '--clean', '--embed', '--headless', '-u', vim.env.RAVENLS_EDITORS .. '/tests/user_init.lua' }, { rpc = true, cwd = project })
  local passed, problem = xpcall(function()
    vim.rpcrequest(child, 'nvim_command', 'set completeopt=menu,menuone,noselect')
    vim.rpcrequest(child, 'nvim_command', 'edit main.odin')
    assert(vim.wait(patience_ms, function()
      return vim.rpcrequest(child, 'nvim_exec_lua', 'return #vim.lsp.get_clients({ bufnr = 0, name = "ravenls" })', {}) > 0
    end, 50), 'no ravenls client is attached')
    action(child)
  end, debug.traceback)
  vim.fn.jobstop(child)
  assert(passed, problem)
end

editor_checks['completion opens while typing'] = function()
  in_child_editor(function(child)
    vim.rpcrequest(child, 'nvim_input', 'Gogame.')
    assert(vim.wait(patience_ms, function()
      return vim.rpcrequest(child, 'nvim_exec_lua', 'return vim.fn.pumvisible()', {}) == 1
    end, 20), 'no menu opens')
  end)
end

editor_checks['mappings appear only if the server supports them'] = function(buffer, client)
  local function mapped()
    local keys = {}
    for _, mode in ipairs({ 'n', 'x' }) do
      for _, mapping in ipairs(vim.api.nvim_buf_get_keymap(buffer, mode)) do
        if mapping.lhs ~= 'K' then
          table.insert(keys, mode .. ' ' .. mapping.lhs)
          vim.keymap.del(mode, mapping.lhs, { buffer = buffer })
        end
      end
    end
    table.sort(keys)
    return table.concat(keys, ', ')
  end
  assert(mapped() == 'n \\f, n gW, n gd, x \\f')
  local capabilities = client.server_capabilities
  client.server_capabilities = {}
  vim.api.nvim_exec_autocmds('LspAttach', { group = 'ravenls.suggested', buffer = buffer, data = { client_id = client.id } })
  client.server_capabilities = capabilities
  local unexpected = mapped()
  vim.api.nvim_exec_autocmds('LspAttach', { group = 'ravenls.suggested', buffer = buffer, data = { client_id = client.id } })
  assert(unexpected == '', unexpected .. ' is mapped although the server supports nothing')
end

local function answers_hover_in(path, client)
  vim.cmd.edit(vim.fn.fnameescape(path))
  local buffer = vim.api.nvim_get_current_buf()
  local other = attached_client(buffer)
  assert(other.id == client.id, 'a second server runs for ' .. path)
  vim.api.nvim_win_set_cursor(0, { 3, 0 })
  checks['hover']({ expect = 'heal :: proc' }, buffer)
end

editor_checks['library files use the running server'] = function(_, client)
  answers_hover_in(vim.env.RAVENLS_LIBRARIES .. '/odin/core/health/health.odin', client)
  answers_hover_in(vim.env.RAVENLS_LIBRARIES .. '/loose/health.odin', client)
end

editor_checks['another project gets its own server'] = function(_, client)
  vim.cmd.edit(vim.fn.fnameescape(vim.env.RAVENLS_LIBRARIES .. '/other/health.odin'))
  local other = attached_client(vim.api.nvim_get_current_buf())
  assert(other.id ~= client.id, 'the server of the first project is used')
  answers_hover_in(vim.env.RAVENLS_LIBRARIES .. '/odin/core/health/other.odin', other)
  other:stop(true)
  assert(vim.wait(patience_ms, function()
    return other:is_stopped()
  end, 10))
end

local server_checks = {}

local function health_definitions()
  local buffer = open('main.odin')
  local client = attached_client(buffer)
  vim.api.nvim_buf_set_lines(buffer, 0, -1, true, {
    'package main',
    '',
    'import "engine:health"',
    '',
    'main :: proc() {',
    '\thealth.heal()',
    '}',
  })
  local function definition()
    local parameters = { textDocument = { uri = vim.uri_from_bufnr(buffer) }, position = { line = 5, character = 9 } }
    local answer = assert(client:request_sync('textDocument/definition', parameters, patience_ms, buffer))
    assert(not answer.err, vim.inspect(answer.err))
    local result = answer.result or {}
    local place = result.uri and result or result[1]
    return place and vim.uri_to_fname(place.uri or place.targetUri) or 'none'
  end
  return definition, client
end

server_checks['ravenls.json5 is created, changed, deleted and created again'] = function()
  local path = project .. '/ravenls.json5'
  local before = read(path)
  local definition = health_definitions()
  local function use(collection)
    vim.fn.writefile({ ('{"collections": {"engine": "../libraries/%s"}}'):format(collection) }, path)
  end
  vim.fn.delete(path)
  eventually(definition, 'none')
  eventually(function()
    use('first')
    vim.wait(500)
    return definition()
  end, 'first/health/health.odin')
  use('second')
  eventually(definition, 'second/health/health.odin')
  vim.fn.delete(path)
  eventually(definition, 'none')
  use('first')
  eventually(definition, 'first/health/health.odin')
  vim.fn.writefile(vim.split(before, '\n'), path, 'b')
  eventually(definition, 'none')
end

server_checks['a workspace folder is added and removed'] = function()
  local path = project .. '/ravenls.json5'
  local before = read(path)
  local definition, client = health_definitions()
  vim.fn.delete(path)
  eventually(definition, 'none')
  local folder = vim.env.RAVENLS_LIBRARIES .. '/configured'
  vim.lsp.buf.add_workspace_folder(folder)
  eventually(definition, 'first/health/health.odin')
  vim.lsp.buf.remove_workspace_folder(folder)
  eventually(definition, 'none')
  assert(attached_client(vim.api.nvim_get_current_buf()).id == client.id, 'another server is running')
  vim.fn.writefile(vim.split(before, '\n'), path, 'b')
end

local accepted = {
  { line = '\tname.to_u|', label = 'to_upper', expect = '\tstrings.to_upper(name)', import = 'import "core:strings"' },
  { line = '\tn.h|', typed = 'ea', label = 'heal', expect = '\tgame.heal(n)' },
  { line = '\tname.repea|', label = 'repeat', has_placeholders = true, expect = '\tstrings.repeat(name, count)', import = 'import "core:strings"' },
  { line = '\tn.hea|()', label = 'heal', expect = '\tgame.heal(n)', before_parenthesis = true },
  { line = '\t_ = name.conta|("x")', typed = 'in', label = 'contains', expect = '\t_ = strings.contains(name, "x")', import = 'import "core:strings"', before_parenthesis = true },
}

local function accept(child, case)
  local function run(code, ...)
    return vim.rpcrequest(child, 'nvim_exec_lua', code, { ... })
  end
  local column = case.line:find('|', 1, true) - 1
  local line = case.line:gsub('|', '')
  run('vim.api.nvim_buf_set_lines(0, 0, -1, true, ...)', { 'package main', '', 'import "game"', '', 'main :: proc() {', '\tname := "odin"', '\tn := 5', line, '\tgame.heal(n)', '\t_ = name', '}' })
  local at_end = column == #line
  run('vim.api.nvim_win_set_cursor(0, { 8, ... })', at_end and column - 1 or column)
  vim.rpcrequest(child, 'nvim_input', at_end and 'a' or 'i')
  local function offered()
    return run([[
      local position = vim.lsp.util.make_position_params(0, 'utf-8')
      local answer = vim.lsp.get_clients({ bufnr = 0, name = 'ravenls' })[1]:request_sync('textDocument/completion', position, 10000, 0)
      local result = answer and answer.result or {}
      return vim.iter(result.items or result):map(function(item)
        return item.label
      end):totable()
    ]])
  end
  local function index_of(label)
    local items = run('return vim.fn.complete_info({ "items" }).items')
    for i, item in ipairs(items) do
      if item.abbr:match('^[%w_]+') == label then
        return i - 1
      end
    end
  end
  if case.before_parenthesis then
    assert(not vim.list_contains(offered(), case.label), case.label .. ' is offered before a parenthesis')
  else
    assert(vim.wait(patience_ms, function()
      return vim.list_contains(offered(), case.label)
    end, 100), case.label .. ' is not offered in ' .. case.line)
    run('vim.lsp.completion.get()')
    assert(vim.wait(patience_ms, function()
      return index_of(case.label) ~= nil
    end, 20), case.label .. ' is not in the menu for ' .. case.line)
    for character in (case.typed or ''):gmatch('.') do
      vim.rpcrequest(child, 'nvim_input', character)
      vim.wait(100)
    end
    vim.wait(200)
    local found = index_of(case.label)
    assert(found, case.label .. ' leaves the menu after typing ' .. (case.typed or ''))
    run('vim.api.nvim_select_popupmenu_item(..., true, false, {})', found)
    vim.rpcrequest(child, 'nvim_input', '<C-y>')
    local lines
    local written = vim.wait(patience_ms, function()
      lines = run('return vim.api.nvim_buf_get_lines(0, 0, -1, true)')
      return vim.list_contains(lines, case.expect) and (not case.import or vim.list_contains(lines, case.import))
    end, 50)
    assert(written, table.concat(lines, '\n'))
    if not case.has_placeholders then
      local row, at = unpack(run('return vim.api.nvim_win_get_cursor(0)'))
      assert(lines[row] == case.expect and at == #case.expect, 'the cursor is left at ' .. at .. ' of ' .. lines[row])
    end
  end
  vim.rpcrequest(child, 'nvim_input', '<Esc>')
  vim.wait(100)
end

server_checks['an accepted method is written as a call'] = function()
  in_child_editor(function(child)
    for _, case in ipairs(accepted) do
      accept(child, case)
    end
  end)
end

local failures = 0
local function run(name, action)
  local passed, problem = xpcall(action, debug.traceback)
  io.stdout:write(('%s  %s\n'):format(passed and 'ok     ' or 'FAILED ', name))
  if not passed then
    failures = failures + 1
    io.stdout:write(problem, '\n')
  end
  forget_edits()
end

if is_canned then
  for name, editor_check in vim.spairs(editor_checks) do
    run(name, function()
      local buffer = open('main.odin')
      editor_check(buffer, attached_client(buffer))
    end)
  end
else
  for _, row in ipairs(vim.json.decode(read(vim.env.RAVENLS_FEATURES))) do
    if row.landed then
      run(row.check, function()
        check(row)
      end)
    else
      io.stdout:write(('pending  %s\n'):format(row.check))
    end
  end
  for name, server_check in vim.spairs(server_checks) do
    run(name, server_check)
  end
end
return failures == 0
