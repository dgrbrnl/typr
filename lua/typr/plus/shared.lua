-- State and helpers shared by the extensions (lua/typr/plus/, README "Extensions").
local M = {}

-- Refused keys (stop on error) of the current test, by the letter wanted.
M.miss = { total = 0, by = {} }

-- Letters typed so far this test, across sentences (timed tests roll over to
-- a new sentence): right / wrong by expected letter, words done / wrong, and
-- the expected characters of sentences already finished (chars_done).
function M.new_acc()
  return { right = {}, wrong = {}, correct = 0, typed = 0, words = 0, words_wrong = 0, chars_done = 0 }
end
M.acc = M.new_acc()

M.clock_t0 = nil -- hrtime of the first key
M.timeline = {} -- ms after the first key at which letter i was typed right
M.typo = {} -- positions of the text on screen that held a wrong letter: the letter wanted
M.extra_h = 0 -- result rows added under typr's own (keyboard heatmap)
M.routine = nil -- warm-up: { steps, i, results, saved }
M.result = nil -- notes for the finished test (slow pairs, raised pace ...)
M.final = false -- stats already computed (timed test): typr's own are skipped
M.time_up = false
M.retry = nil -- lines to show again (r)
M.pace_raised = nil -- new auto pace target reached in this test
M.code_src = nil -- "file:line" of the code line on screen
M.sentence = nil -- { text, level, topic } of the sentence on screen

function M.state()
  return require "typr.state"
end

function M.hl(name, key)
  local h = vim.api.nvim_get_hl(0, { name = name, link = false })
  return h[key]
end

-- a * t + b * (1 - t), per RGB channel
function M.mix(a, b, t)
  if not a or not b then
    return a or b
  end
  local function ch(x, sh)
    return math.floor(x / 2 ^ sh) % 256
  end
  local function m(sh)
    return math.floor(ch(a, sh) * t + ch(b, sh) * (1 - t) + 0.5)
  end
  return m(16) * 65536 + m(8) * 256 + m(0)
end

-- What has been typed of the text on screen, across its rows.
function M.typed(state)
  if not state.buf or not vim.api.nvim_buf_is_valid(state.buf) then
    return ""
  end
  local rows = vim.api.nvim_buf_get_lines(state.buf, state.words_row, state.words_row + #state.default_lines, false)
  local out = {}
  for i, l in ipairs(rows) do
    out[i] = l:sub(state.xpad + 1)
  end
  return table.concat(out)
end

-- UTF-8 characters of a string (accented letters, ñ, ¿, ¡ are 2 bytes):
-- everything below compares whole characters, not bytes.
local utf8_char = "[%z\1-\127\194-\244][\128-\191]*"
function M.chars(str)
  local out = {}
  for ch in str:gmatch(utf8_char) do
    out[#out + 1] = ch
  end
  return out
end

-- The letter the cursor is waiting for, its row (1-based) and screen column.
function M.expected_char(state)
  -- virtual column: a fresh row is empty and the cursor sits at the indent
  -- only through 'virtualedit' (byte col 0, offset xpad)
  local pos = vim.fn.getcurpos(state.win)
  local row, col = pos[2], pos[3] - 1 + pos[4]
  local line = state.default_lines[row - state.words_row]
  if not line then
    return nil
  end
  local i = col - state.xpad + 1 -- byte index: typed bytes match the text's
  if i < 1 or i > #line then
    return nil
  end
  local ch = line:match(utf8_char, i)
  return ch, row, state.xpad + vim.api.nvim_strwidth(line:sub(1, i - 1))
end

-- Expected and typed characters of the text on screen, side by side.
function M.diff(state)
  return M.chars(table.concat(state.default_lines)), M.chars(M.typed(state))
end

-- Add the text on screen (what has been typed of it) to the test's totals.
function M.acc_add(state)
  local a = M.acc
  local exp, typ = M.diff(state)
  for j = 1, math.min(#typ, #exp) do
    local e = exp[j]
    a.typed = a.typed + 1
    if typ[j] == e then
      a.right[e] = (a.right[e] or 0) + 1
      a.correct = a.correct + 1
    else
      a.wrong[e] = (a.wrong[e] or 0) + 1
    end
  end
  -- words: a word counts once all of it has been typed
  local j = 1
  while j <= #exp do
    while j <= #exp and exp[j] == " " do
      j = j + 1
    end
    local s = j
    while j <= #exp and exp[j] ~= " " do
      j = j + 1
    end
    local e = j - 1
    if s > #exp or e > #typ then
      break
    end
    a.words = a.words + 1
    for k = s, e do
      if typ[k] ~= exp[k] then
        a.words_wrong = a.words_wrong + 1
        break
      end
    end
  end
end

-- Stop on error off: remember every position (character) that held a wrong
-- letter.
function M.note_typos(state)
  local exp, typ = M.diff(state)
  for i = 1, math.min(#typ, #exp) do
    if not M.typo[i] and typ[i] ~= exp[i] then
      M.typo[i] = exp[i]
    end
  end
end

-- Typos fixed with Backspace (right now, wrong before): positions still
-- wrong are counted with the text itself.
function M.corrected(state)
  local exp, typ = M.diff(state)
  local out = {}
  for i, e in pairs(M.typo) do
    if typ[i] == exp[i] then
      out[#out + 1] = e
    end
  end
  return out
end

-- At the end of a text: corrected typos become misses of the wanted letter.
function M.settle_typos(state)
  for _, e in ipairs(M.corrected(state)) do
    M.miss.total = M.miss.total + 1
    M.miss.by[e] = (M.miss.by[e] or 0) + 1
  end
  M.typo = {}
end

-- Correct letters so far (finished sentences plus the one on screen).
function M.correct_so_far(state)
  local exp, typ = M.diff(state)
  local n = M.acc.correct
  for j = 1, math.min(#typ, #exp) do
    if typ[j] == exp[j] then
      n = n + 1
    end
  end
  return n
end

-- Wrong characters on screen right now.
function M.wrong_now(state)
  local exp, typ = M.diff(state)
  local n = 0
  for j = 1, math.min(#typ, #exp) do
    if typ[j] ~= exp[j] then
      n = n + 1
    end
  end
  return n
end

-- Seconds since the first key.
function M.elapsed()
  return M.clock_t0 and (vim.uv.hrtime() - M.clock_t0) / 1e9 or 0
end

function M.redraw(part)
  local state = M.state()
  if state.buf and vim.api.nvim_buf_is_valid(state.buf) then
    require("volt").redraw(state.buf, part)
  end
end

-- Key for per-mode stats: the mode, plus the length of a timed test.
function M.mode_key()
  local d = M.duration()
  return M.state().config.mode .. (d and ("@" .. d .. "s") or "")
end

-- Letters typed right since the last call, stamped (ms after the first key).
function M.stamp(state)
  if not M.clock_t0 or M.duration() then
    return
  end
  local typed, expected = M.typed(state), table.concat(state.default_lines)
  local ms = math.floor((vim.uv.hrtime() - M.clock_t0) / 1e6)
  for i = 1, math.min(#typed, #expected) do
    if not M.timeline[i] and typed:sub(i, i) == expected:sub(i, i) then
      M.timeline[i] = ms
    end
  end
end

-- One block per value, scaled between the lowest and highest; false = a gap.
local blocks = { "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█" }
function M.sparkline(values)
  local lo, hi = math.huge, -math.huge
  for _, v in ipairs(values) do
    if v then
      lo, hi = math.min(lo, v), math.max(hi, v)
    end
  end
  local out = {}
  for _, v in ipairs(values) do
    if not v then
      out[#out + 1] = "·"
    else
      local i = hi == lo and 4 or math.floor((v - lo) / (hi - lo) * 7 + 1.5)
      out[#out + 1] = blocks[math.max(1, math.min(8, i))]
    end
  end
  return table.concat(out)
end

-- Speed per word of the text on screen (WPM, from the timeline), in order.
function M.word_speeds(state)
  local t, text, out = M.timeline, table.concat(state.default_lines), {}
  -- the clock starts on the first letter, so the first word counts from it
  -- (its own letter took no measured time)
  local prev_end, prev_t = 1, t[1] or 0
  for after in text:gmatch "%S+()" do
    local e = after - 1
    if not t[e] then
      break
    end
    local dt = t[e] - prev_t
    if dt > 0 then
      out[#out + 1] = math.floor((e - prev_end) / 5 / (dt / 60000) + 0.5)
    end
    prev_end, prev_t = e, t[e]
  end
  return out
end

-- Test length: nil = one text, or seconds.
function M.duration()
  local d = tonumber(vim.g.typr_duration)
  return d and d > 0 and d or nil
end

return M
