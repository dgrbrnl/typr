-- State and helpers shared by the extensions (lua/typr/plus/, README "Extensions").
local M = {}

-- Refused keys (stop on error) of the current test, by the letter wanted.
M.miss = { total = 0, by = {}, at = {} } -- at: character indices (text on screen)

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
M.sentences = nil -- the sentences on screen: { entry, from, to } (character indices)
M.mask = nil -- gaps / dictation: { style = "gap" | "dictation", at = set of hidden character indices }
M.revealed = false -- the test is over: hidden letters shown
M.done = {} -- sentences typed to the end this test: { entry, wrong, gaps, gaps_ok }
M.missed_words = {} -- words with a mistake this test, in order, each once
M.overflow = {} -- gaps: letters typed past a gap word's end (dropped), by its last index
M.accepted = {} -- gaps: { expected, typed } answers that are also right
M.force_topic = nil -- the daily plan: sentences of this grammar point only
M.review_hit = false -- the sentence on screen came back for review
M.spoken = nil -- S after a test: { heard, right, total, missed } or { err }
M.speaking = nil -- "recording" / "writing" while S is at work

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
  -- (4th: its character index in the whole text)
  local before = 0
  for r = 1, row - state.words_row - 1 do
    before = before + #M.chars(state.default_lines[r])
  end
  return ch, row, state.xpad + vim.api.nvim_strwidth(line:sub(1, i - 1)), before + #M.chars(line:sub(1, i))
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

-- Gaps and dictation ---------------------------------------------------------

-- Is character i of the text on screen hidden?
function M.masked(i)
  local m = M.mask
  if not m or M.revealed then
    return false
  end
  return m.style == "dictation" or m.at[i] == true
end

-- Characters before row (1-based) of the text on screen.
function M.row_offset(state, row)
  local n = 0
  for r = 1, row - 1 do
    n = n + #M.chars(state.default_lines[r] or "")
  end
  return n
end

-- What a hidden character looks like: _ in a gap, · in dictation.
function M.glyph(ch)
  if ch == " " then
    return " "
  end
  return M.mask and M.mask.style == "gap" and "_" or "·"
end

-- The untyped rest of row (characters from..#exp), hidden letters masked.
function M.rest_chunks(state, row, exp, from)
  local out = {}
  if not M.mask or M.revealed then
    out[1] = { table.concat(exp, "", from), "commentfg" }
    return out
  end
  local off = M.row_offset(state, row)
  for i = from, #exp do
    local hidden = M.masked(off + i)
    local text, group = hidden and M.glyph(exp[i]) or exp[i], hidden and "TyprGap" or "commentfg"
    local last = out[#out]
    if last and last[2] == group then
      last[1] = last[1] .. text
    else
      out[#out + 1] = { text, group }
    end
  end
  if #out == 0 then
    out[1] = { "", "commentfg" }
  end
  return out
end

-- The test is over: every row shows the right text, green where you typed
-- it right, red where not (instead of what you typed). Before typr scores:
-- it counts the same right / wrong letters.
function M.reveal(state)
  if not M.mask or M.revealed then
    return
  end
  -- (typo positions are settled by now: text_done kept them)
  local wrong = M.last_wrong or M.wrong_positions(state)
  M.revealed = true
  local typed = M.chars(M.typed(state))
  local k = 0
  for row, line in ipairs(state.default_lines) do
    local chunks = {}
    for _, ch in ipairs(M.chars(line)) do
      k = k + 1
      local group = (typed[k] == ch and not wrong[k]) and "Added" or "Removed"
      local last = chunks[#chunks]
      if last and last[2] == group then
        last[1] = last[1] .. ch
      else
        chunks[#chunks + 1] = { ch, group }
      end
    end
    state.ui_lines[row] = chunks
  end
end

-- Gaps / dictation keep words aligned. In a hidden word (a gap; in
-- dictation any word), typing the character that follows it ends it early:
-- the letters skipped are filled with ~ (wrong). Past its end, an extra
-- letter is dropped and the word marked wrong. Returns what to insert
-- instead of the key, or nil to insert it as typed.
function M.align(state, idx, key)
  local m = M.mask
  if not m or M.revealed then
    return nil
  end
  local exp = M.chars(table.concat(state.default_lines))
  local e = exp[idx]
  if not e or key == e then
    return nil
  end
  local function in_word(i)
    if m.style == "gap" then
      return m.at[i] == true
    end
    return exp[i] ~= nil and exp[i] ~= " "
  end
  if in_word(idx) then
    local j = idx
    while in_word(j) do
      j = j + 1
    end
    -- dictation: the word ends at the space (its punctuation is in it)
    local after = exp[j]
    if after and key == after then
      for k = idx, j - 1 do
        M.typo[k] = exp[k]
      end
      return string.rep("~", j - idx) .. key
    end
    return nil
  end
  if idx > 1 and in_word(idx - 1) and key ~= " " then
    M.typo[idx - 1] = exp[idx - 1]
    -- (kept: a longer word may still be a right one, could for may)
    M.overflow[idx - 1] = (M.overflow[idx - 1] or "") .. key
    return ""
  end
  return nil
end

-- Where the text on screen went wrong: typed wrong now, a typo fixed with
-- Backspace, or a refused key (character indices).
function M.wrong_positions(state)
  local exp, typ = M.diff(state)
  local wrong = {}
  for i = 1, math.min(#typ, #exp) do
    if typ[i] ~= exp[i] then
      wrong[i] = true
    end
  end
  for i in pairs(M.typo) do
    wrong[i] = true
  end
  for i in pairs(M.miss.at) do
    wrong[i] = true
  end
  return wrong, exp, typ
end

local sentence_modes =
  { phrases = true, gaps = true, dictation = true, collocations = true, passage = true, writing = true, replay = true }

-- Gaps: a hidden word answered with another right word (might for could)
-- is right: its positions leave `wrong`, and it is listed in M.accepted.
function M.accept_alternatives(_, wrong, exp, typ)
  local m = M.mask
  if not m or m.style ~= "gap" or not M.sentences then
    return
  end
  local grammar = require "typr.plus.grammar"
  local i = 1
  while i <= #exp do
    if m.at[i] then
      local s = i
      while m.at[i] do
        i = i + 1
      end
      local e = i - 1
      local bad = false
      for k = s, e do
        bad = bad or wrong[k]
      end
      if bad then
        local typed = table.concat(typ, "", s, math.min(e, #typ)):gsub("~", "") .. (M.overflow[e] or "")
        local expected = table.concat(exp, "", s, e)
        local topic
        for _, sn in ipairs(M.sentences) do
          if s >= sn.from and e <= sn.to then
            topic = sn.entry[3]
          end
        end
        if topic and grammar.also_right(topic, expected, typed) then
          for k = s, e do
            wrong[k] = nil
            M.typo[k] = nil -- (not a miss either)
          end
          M.accepted[#M.accepted + 1] = { expected, typed }
        end
      end
    else
      i = i + 1
    end
  end
end

-- The text on screen is done (finished, or a timed test rolls over): its
-- missed words, and each sentence typed to the end for the grammar record.
-- Before settle_typos (which forgets the typo positions).
function M.text_done(state)
  local wrong, exp, typ = M.wrong_positions(state)
  M.accept_alternatives(state, wrong, exp, typ)
  M.last_wrong = wrong
  local mode = state.config.mode
  local prose = sentence_modes[mode]
  local seen = {}
  for _, w in ipairs(M.missed_words) do
    seen[w] = true
  end
  local i = 1
  while i <= #exp and i <= #typ do
    while i <= #exp and exp[i] == " " do
      i = i + 1
    end
    local s = i
    while i <= #exp and exp[i] ~= " " do
      i = i + 1
    end
    local bad = false
    for k = s, i - 1 do
      bad = bad or wrong[k]
    end
    if bad and s <= #typ then
      local w = table.concat(exp, "", s, i - 1)
      if prose then
        w = w:gsub("^[%p]+", ""):gsub('[%.,;:!%?"%)]+$', "")
      end
      if #w > 0 and not seen[w] then
        seen[w] = true
        M.missed_words[#M.missed_words + 1] = w
      end
    end
  end
  if M.sentences and #typ >= #exp then
    for _, sn in ipairs(M.sentences) do
      local nwrong, gaps, gaps_ok = 0, 0, 0
      for k = sn.from, sn.to do
        if wrong[k] then
          nwrong = nwrong + 1
        end
        if M.mask and M.mask.style == "gap" and M.mask.at[k] then
          gaps = gaps + 1
          if not wrong[k] then
            gaps_ok = gaps_ok + 1
          end
        end
      end
      local is_wrong
      if mode == "gaps" or mode == "collocations" then
        is_wrong = gaps_ok < gaps
      elseif mode == "dictation" then
        is_wrong = nwrong > 0
      else
        is_wrong = nwrong >= 2 -- a typing slip is not a grammar mistake
      end
      M.done[#M.done + 1] = { entry = sn.entry, wrong = is_wrong, gaps = gaps, gaps_ok = gaps_ok }
    end
  end
  M.miss.at = {}
end

-- How even the speed was, 0 to 100: 100 minus the spread of the word
-- speeds (coefficient of variation, in %). nil under 4 words.
function M.steadiness(speeds)
  if not speeds or #speeds < 4 then
    return nil
  end
  local sum = 0
  for _, v in ipairs(speeds) do
    sum = sum + v
  end
  local mean = sum / #speeds
  if mean <= 0 then
    return nil
  end
  local var = 0
  for _, v in ipairs(speeds) do
    var = var + (v - mean) ^ 2
  end
  local cv = math.sqrt(var / #speeds) / mean
  return math.max(0, math.floor(100 - cv * 100 + 0.5))
end

-- Test length: nil = one text, or seconds.
function M.duration()
  local d = tonumber(vim.g.typr_duration)
  return d and d > 0 and d or nil
end

return M
