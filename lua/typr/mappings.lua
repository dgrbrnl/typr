local state = require "typr.state"
local map = vim.keymap.set
local myapi = require "typr.api"

-- The test window's keys (? lists them all): the test types, settings and
-- next / retry are in lua/typr/plus/init.lua (keys()).
return function()
  for _, v in ipairs { 3, 6, 9 } do
    map("n", tostring(v), function()
      myapi.set_linecount(v)
    end, { buffer = state.buf })
  end

  map("n", "o", "", { buffer = state.buf })
  map("i", "<cr>", "", { buffer = state.buf })

  require("typr.plus").keys(state.buf)

  if state.config.mappings then
    state.config.mappings(state.buf)
  end
end
