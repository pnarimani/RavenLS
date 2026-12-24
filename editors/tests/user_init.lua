vim.opt.runtimepath:append(vim.env.ODINLS_EDITORS .. '/nvim')
vim.lsp.config('odinls', { cmd = { vim.env.ODINLS_BINARY } })
vim.lsp.enable('odinls')
require('odinls.suggested')
