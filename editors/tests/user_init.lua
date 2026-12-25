vim.opt.runtimepath:append(vim.env.RAVENLS_EDITORS .. '/nvim')
vim.lsp.config('ravenls', { cmd = { vim.env.RAVENLS_BINARY } })
vim.lsp.enable('ravenls')
require('ravenls.suggested')
