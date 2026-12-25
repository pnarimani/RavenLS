local mappings = {
  { 'n', 'gd', 'textDocument/definition', vim.lsp.buf.definition, 'Go to definition' },
  { 'n', 'gW', 'workspace/symbol', vim.lsp.buf.workspace_symbol, 'Find a symbol in the workspace' },
  { 'n', '<leader>f', 'textDocument/formatting', vim.lsp.buf.format, 'Format the file' },
  { 'x', '<leader>f', 'textDocument/rangeFormatting', vim.lsp.buf.format, 'Format the selection' },
}

vim.api.nvim_create_autocmd('LspAttach', {
  group = vim.api.nvim_create_augroup('ravenls.suggested', {}),
  callback = function(event)
    local client = assert(vim.lsp.get_client_by_id(event.data.client_id))
    if client.name ~= 'ravenls' then
      return
    end
    for _, mapping in ipairs(mappings) do
      local mode, keys, method, action, description = unpack(mapping)
      if client:supports_method(method) then
        vim.keymap.set(mode, keys, function()
          action()
        end, { buffer = event.buf, desc = description })
      end
    end
    if client:supports_method('textDocument/inlayHint') then
      vim.lsp.inlay_hint.enable(true, { bufnr = event.buf })
    end
    if client:supports_method('textDocument/completion') then
      vim.lsp.completion.enable(true, client.id, event.buf, { autotrigger = true })
    end
  end,
})
