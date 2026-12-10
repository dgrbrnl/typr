local ui = require "typr.ui"
local plus_ui = require "typr.plus.ui"

local empty_line = {
  lines = function()
    return { {} }
  end,
  name = "emptyline",
}

return {
  {
    -- the settings of the test type on screen, with their keys
    lines = plus_ui.header,
    name = "headerbtns",
  },

  empty_line,

  {
    lines = ui.words,
    name = "words",
  },

  empty_line,

  {
    -- live: time, WPM, misses; finished: the result, keyboard, notes
    lines = plus_ui.stats,
    name = "stats",
  },

  {
    -- the keys that apply now, today's tests and the streak
    lines = plus_ui.mappings,
    name = "mappings",
  },
}
