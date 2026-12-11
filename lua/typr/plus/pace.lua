-- The pace caret: one softly tinted letter that waits on the first letter
-- and, from the first key, moves at the pace's WPM (a word = 5 characters
-- with its space). vim.g.typr_pace_wpm: "auto" (the mode's target,
-- lua/typr/plus/progress.lua), a number (fixed), or 0 (off).
-- Ghost: on a text you have typed before (r retries), the caret replays your
-- best run of it, letter by letter, instead (vim.g.typr_ghost = false: off).
local S = require "typr.plus.shared"
local M = {}

local ns = vim.api.nvim_create_namespace "typr_pace"
M.ns = ns
local pace = { timer = nil, started = nil, idx = 0 }
M.pace = pace

function M.auto()
  return vim.g.typr_pace_wpm == "auto"
end

-- Your best run of the text on screen (one-text tests only).
function M.ghost(state)
  if vim.g.typr_ghost == false or S.duration() or not M.on() then
    return nil
  end
  state = state or S.state()
  return require("typr.plus.stats").run(S.mode_key(), table.concat(state.default_lines))
end

function M.on()
  local w = vim.g.typr_pace_wpm
  return w == "auto" or (tonumber(w) or 0) > 0
end

function M.wpm()
  if not M.on() then
    return nil
  end
  if M.auto() then
    return require("typr.plus.progress").target(S.mode_key())
  end
  local w = tonumber(vim.g.typr_pace_wpm) or 0
  return w > 0 and w or nil
end

function M.label()
  local ghost = M.ghost()
  if ghost then
    return "Ghost " .. ghost.wpm
  end
  local w = M.wpm()
  if not w then
    return "Pace off"
  end
  return "Pace " .. w .. (M.auto() and "↑" or "")
end

-- t: on / off (back to the last setting); T: auto / fixed.
function M.toggle()
  if M.on() then
    vim.g.typr_pace_last = vim.g.typr_pace_wpm
    vim.g.typr_pace_wpm = 0
  else
    vim.g.typr_pace_wpm = vim.g.typr_pace_last or "auto"
  end
end
function M.toggle_auto()
  if M.auto() then
    vim.g.typr_pace_wpm = vim.g.typr_pace_fixed or 90
  else
    if tonumber(vim.g.typr_pace_wpm) and vim.g.typr_pace_wpm > 0 then
      vim.g.typr_pace_fixed = vim.g.typr_pace_wpm
    end
    vim.g.typr_pace_wpm = "auto"
  end
end

local function clear(state)
  if state.buf and vim.api.nvim_buf_is_valid(state.buf) then
    vim.api.nvim_buf_clear_namespace(state.buf, ns, 0, -1)
  end
end

local utf8_char = "[%z\1-\127\194-\244][\128-\191]*"

-- Byte n (0-based, the start of a character) of the text on screen: row
-- (0-based), screen column, the character.
local function pos(state, n)
  for li, line in ipairs(state.default_lines) do
    if n < #line then
      return state.words_row + li - 1, state.xpad + vim.api.nvim_strwidth(line:sub(1, n)), line:match(utf8_char, n + 1)
    end
    n = n - #line
  end
end

-- Over typr's overlay (priority 4096), under the stop-on-error flash.
function M.draw(state)
  clear(state)
  if not M.on() or not state.buf or not vim.api.nvim_buf_is_valid(state.buf) then
    return
  end
  -- in a timed test the caret counts from the first sentence
  local n = pace.idx - S.acc.chars_done
  local whole = table.concat(state.default_lines)
  if n < 0 or n >= #whole then
    return
  end
  -- back to the start of a character (ghost times are per byte)
  while n > 0 and whole:byte(n + 1) >= 0x80 and whole:byte(n + 1) < 0xC0 do
    n = n - 1
  end
  local row, col, char = pos(state, n)
  -- the letter keeps its own colour: not typed yet, typed right, typed wrong
  local typed = S.typed(state)
  local group, text = "TyprPaceUntyped", char
  -- gaps / dictation: the caret doesn't give a hidden letter away
  if n >= #typed and S.masked(#S.chars(whole:sub(1, n)) + 1) then
    text = S.glyph(char)
  end
  if n < #typed then
    text = typed:match(utf8_char, n + 1) or char
    group = text == char and "TyprPaceRight" or "TyprPaceWrong"
  end
  vim.api.nvim_buf_set_extmark(state.buf, ns, row, 0, {
    virt_text = { { text, group } },
    virt_text_win_col = col,
    priority = 9000,
  })
end

function M.stop(state)
  if pace.timer then
    pace.timer:stop()
    pace.timer:close()
    pace.timer = nil
  end
  pace.started, pace.idx = nil, 0
  if state then
    clear(state)
  end
end

-- New test: waiting on the first letter.
function M.arm(state)
  M.stop(state)
  M.draw(state)
end

-- First key: moving; redrawn every 30 ms until the test ends.
function M.go(state)
  local wpm = M.wpm()
  if not wpm or pace.started then
    return
  end
  local ghost = M.ghost(state)
  local times = ghost and ghost.times
  local ms_per_char = 60000 / (wpm * 5)
  -- byte offset of each character (accented letters are 2 bytes); a timed
  -- test's rollover adds whole sentences, so the offsets run on past the text
  local offsets, b = {}, S.acc.chars_done
  for _, ch in ipairs(S.chars(table.concat(state.default_lines))) do
    offsets[#offsets + 1] = b
    b = b + #ch
  end
  offsets[#offsets + 1] = b
  for k = #offsets + 1, 4000 do
    offsets[k] = offsets[k - 1] + 1
  end
  pace.started = vim.uv.hrtime()
  pace.timer = vim.uv.new_timer()
  pace.timer:start(
    0,
    30,
    vim.schedule_wrap(function()
      if not pace.started then
        return
      end
      local ms = (vim.uv.hrtime() - pace.started) / 1e6
      if times then
        -- the ghost is on the letter after the last one it had typed by now
        while times[pace.idx + 1] and times[pace.idx + 1] <= ms do
          pace.idx = pace.idx + 1
        end
        if not times[pace.idx + 1] then
          pace.idx = #times
        end
      else
        -- characters at the pace, as a byte offset into the text
        local k = math.floor(ms / ms_per_char)
        pace.idx = offsets[k + 1] or (offsets[#offsets] + 1)
      end
      M.draw(state)
    end)
  )
end

function M.highlights()
  -- a soft yellow tint (a third of the way from the background to yellow)
  local tint = S.mix(S.hl("DiagnosticWarn", "fg") or S.hl("WarningMsg", "fg"), S.hl("Normal", "bg") or 0, 0.33)
  vim.api.nvim_set_hl(0, "TyprPaceUntyped", { fg = S.hl("Comment", "fg"), bg = tint })
  vim.api.nvim_set_hl(0, "TyprPaceRight", { fg = S.hl("Added", "fg"), bg = tint })
  vim.api.nvim_set_hl(0, "TyprPaceWrong", { fg = S.hl("Removed", "fg"), bg = tint })
end

return M
