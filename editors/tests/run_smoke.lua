local finished, outcome = xpcall(dofile, debug.traceback, vim.env.RAVENLS_EDITORS .. '/tests/smoke.lua')
local messages = vim.v.errmsg == '' and '' or vim.api.nvim_exec2('messages', { output = true }).output
if not finished then
  io.stdout:write('FAILED   the tests stopped\n', tostring(outcome), '\n')
end
if messages ~= '' then
  io.stdout:write('FAILED   Neovim reports errors\n', messages, '\n')
end
vim.cmd(finished and outcome and messages == '' and 'qall!' or 'cquit')
