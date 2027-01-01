local function start_rename(command, context)
  local place = command.arguments[1]
  local client = assert(vim.lsp.get_client_by_id(context.client_id))
  vim.lsp.util.show_document({
    uri = place.textDocument.uri,
    range = { start = place.position, ['end'] = place.position },
  }, client.offset_encoding, { focus = true })
  vim.lsp.buf.rename(nil, { name = client.name })
end

local function is_below_odin_root(path)
  return vim.iter(vim.fs.parents(path)):any(function(directory)
    return vim.fn.isdirectory(directory .. '/base/runtime') == 1 and vim.fn.isdirectory(directory .. '/core') == 1
  end)
end

local function running_client()
  local origin = vim.fn.bufnr('#')
  local clients = origin > 0 and vim.lsp.get_clients({ name = 'ravenls', bufnr = origin }) or {}
  return clients[1] or vim.lsp.get_clients({ name = 'ravenls' })[1]
end

local function choose_root(buffer, use_root)
  local project = vim.fs.root(buffer, 'ravenls.json5') or vim.fs.root(buffer, '.git')
  local client = running_client()
  if client and (not project or is_below_odin_root(vim.api.nvim_buf_get_name(buffer))) then
    use_root(client.root_dir)
  else
    use_root(project)
  end
end

local function watching_capabilities()
  if vim.fn.executable('inotifywait') == 1 then
    return { workspace = { didChangeWatchedFiles = { dynamicRegistration = true } } }
  end
end

return {
  cmd = { 'ravenls' },
  filetypes = { 'odin' },
  root_dir = choose_root,
  capabilities = watching_capabilities(),
  commands = { ['ravenls.rename'] = start_rename },
}
