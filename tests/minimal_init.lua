-- nvim --headless -u tests/minimal_init.lua -c "luafile tests/typr_spec.lua"
-- typr from this checkout and volt from VOLT (default: .tests/volt, cloned by
-- tests/run.sh and CI). No user config, no other plugins.
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
local volt = vim.env.VOLT or (root .. "/.tests/volt")
vim.opt.rtp:prepend(volt)
vim.opt.rtp:prepend(root)
vim.o.swapfile = false
vim.o.shadafile = "NONE"
vim.cmd "runtime plugin/typr.lua"
