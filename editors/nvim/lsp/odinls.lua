local function start_rename(command, context)
  local place = command.arguments[1]
  local client = assert(vim.lsp.get_client_by_id(context.client_id))
  vim.lsp.util.show_document({
    uri = place.textDocument.uri,
    range = { start = place.position, ['end'] = place.position },
  }, client.offset_encoding, { focus = true })
  vim.lsp.buf.rename(nil, { name = client.name })
end

return {
  cmd = { 'odinls' },
  filetypes = { 'odin' },
  root_markers = { 'odinls.json', '.git' },
  commands = { ['odinls.rename'] = start_rename },
}
