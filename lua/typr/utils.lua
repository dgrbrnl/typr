local M = {}
local state = require "typr.state"
local words = require "typr.constants.words"
local phrases = require "typr.constants.phrases"
local volt = require "volt"
-- the extensions' shared state (misses, timeline, timed totals)
local function plus() return require "typr.plus.shared" end

local symbols = {
  "!",
  '"',
  "#",
  "$",
  "%",
  "&",
  "'",
  "(",
  ")",
  "*",
  "+",
  ",",
  "-",
  ".",
  "/",
  ":",
  ";",
  "<",
  "=",
  ">",
  "?",
  "@",
  "[",
  "\\",
  "]",
  "^",
  "_",
  "`",
  "{",
  "|",
  "}",
  "~",
}

local punct_symbolslen = #symbols

local gen_random_word = function()
  local word = ""
  local length = math.random(1, 7)

  for _ = 1, length do
    local randomChar = string.char(math.random(97, 122))
    word = word .. randomChar
  end

  return word
end

M.gen_word = function()
  local word
  local frequency = math.random(1, 4)
  local config = state.config
  local wordslen = #words

  if frequency == 4 and state.config.numbers then
    word = tostring(math.random(1, 1000))
  else
    word = config.random and gen_random_word() or words[math.random(1, wordslen)]
  end

  if state.config.symbols then
    local tmp_i = math.random(0, punct_symbolslen)
    local symbol = tmp_i > 0 and symbols[tmp_i] or ""
    word = word .. symbol
  end

  -- capitals (c): about one word in four starts with a capital letter
  local content = require "typr.plus.content"
  if vim.g.typr_capitals and word:match "^%l" and math.random() < content.capitals_share then
    word = word:sub(1, 1):upper() .. word:sub(2)
  end

  return word
end

-- words_per_test words (10) spread over the lines, a line wider than the
-- window drawn again; a space after every line but the last.
M.words_to_lines = function()
  local per_test = require("typr.plus.content").words_per_test
  local count = math.min(state.linecount, per_test)
  local lines = {}
  for i = 1, state.linecount do
    local n = i <= count and math.floor(per_test / count) + (i <= per_test % count and 1 or 0) or 0
    local line
    for _ = 1, 100 do
      local lineWords = {}
      for _ = 1, n do
        lineWords[#lineWords + 1] = M.gen_word()
      end
      line = table.concat(lineWords, " ")
      if #line < state.w_with_pad then
        break
      end
    end
    lines[i] = line .. (i < count and " " or "")
  end
  return lines
end

M.phrases_to_lines = function()
  local data = state.config.phrases or phrases
  local maxw = state.w_with_pad
  local datalen = #data
  local phrase = data[math.random(1, datalen)]
  local lines = { "" }

  while state.linecount >= #lines do
    for _, v in ipairs(vim.split(phrase, " ")) do
      local arrlen = #lines
      local lastline_len = #lines[arrlen]

      if lastline_len + #v + 2 > maxw then
        local space =  arrlen == state.linecount and "" or " "
        lines[arrlen] = lines[arrlen] .. space
        table.insert(lines, v)
      else
        local space = lastline_len == 0 and "" or " "
        lines[arrlen] = lines[arrlen] .. space .. v
      end
    end

    phrase = data[math.random(1, datalen)]
  end

  return vim.list_slice(lines, 1, state.linecount)
end

-- every test type's lines (lua/typr/plus/content.lua)
M.mode_funcs = setmetatable({}, {
  __index = function(_, mode) return require("typr.plus.content").mode_func(mode) end,
})

M.gen_default_lines = function()
  state.default_lines = M.mode_funcs[state.config.mode]()

  local ui_lines = {}

  for _, v in ipairs(state.default_lines) do
    local line = {}
    for word in string.gmatch(v, "%S+") do
      table.insert(line, { word .. " ", "commentfg" })
    end

    table.insert(ui_lines, line)
  end

  -- gaps / dictation: the hidden letters masked from the start
  local S = plus()
  if S.mask then
    for i, v in ipairs(state.default_lines) do
      ui_lines[i] = S.rest_chunks(state, i, S.chars(v), 1)
    end
  end

  state.ui_lines = ui_lines
end

-- Typed against expected, per character (an accented letter is 2 bytes;
-- comparing bytes could split it between colours).
M.gen_lines_diff = function(line, userline, row)
  local S = plus()
  local exp, typ = S.chars(line), S.chars(userline)
  local result = {}
  for i = 1, math.min(#typ, #exp) do
    local status = typ[i] == exp[i] and "Added" or "Removed"
    local shown = (status == "Removed" and typ[i] == " ") and "x" or typ[i]
    local last = result[#result]
    if last and last[2] == status then
      last[1] = last[1] .. shown
    else
      result[#result + 1] = { shown, status }
    end
  end
  -- the rest; gaps / dictation hide letters of it
  vim.list_extend(result, S.rest_chunks(state, row or 1, exp, #typ + 1))
  return result
end

M.count_correct_words = function()
  if plus().final then
    return -- a timed test brings its own totals
  end
  local count = 0
  local unmatched_count = 0
  local curchar_count = 0
  local total_char_count = 0
  local userlines = {}

  for _, line in ipairs(state.ui_lines) do
    userlines = vim.list_extend(userlines, line)
  end

  for _, v in ipairs(userlines) do
    -- words in the chunk (split on " " also counted the empty piece after
    -- a trailing space: one word too many, e.g. "Words : 11 / 11" for 10)
    local wordslen = select(2, v[1]:gsub("%S+", ""))

    if v[2] == "Added" then
      count = count + wordslen
      curchar_count = curchar_count + #v[1]
    elseif v[2] == "Removed" and v[1] ~= " " and v[1] ~= "" then
      unmatched_count = unmatched_count + wordslen
    end

    total_char_count = total_char_count + #v[1]
  end

  local total_words = count + unmatched_count
  state.stats.correct_word_ratio = count .. " / " .. total_words
  state.stats.word_stats = { all = total_words, wrong = unmatched_count }
  state.stats.wpm = math.floor(((curchar_count / 5) / state.secs) * 60)
  state.stats.rawpm = math.floor(((total_char_count / 5) / state.secs) * 60)
end

M.get_accuracy = function()
  if plus().final then
    return -- a timed test brings its own totals
  end
  local lines = state.ui_lines
  local mystr = ""

  for _, line in ipairs(lines) do
    for _, val in ipairs(line) do
      if val[2] == "Added" then
        mystr = mystr .. val[1]
      end
    end
  end

  local mystrlen = #mystr
  local total_char_count = #table.concat(state.default_lines)
  local accuracy = (mystrlen / total_char_count) * 100

  -- refused keys (stop on error) and fixed typos count as misses
  local attempts = total_char_count + plus().miss.total
  state.stats.accuracy = math.floor(mystrlen / attempts * 100)
  state.stats.total_char_count = total_char_count
  state.stats.typed_char_count = mystrlen
end

-- Accuracy per expected letter, from every text of the test (a timed test
-- has several), with refused keys and fixed typos as misses.
M.char_accuracy = function()
  local S = plus()
  local a, right, wrong = S.acc, S.acc.right, vim.deepcopy(S.acc.wrong)
  for c, n in pairs(S.miss.by) do
    wrong[c] = (wrong[c] or 0) + n
  end
  local result = {}
  for c in pairs(vim.tbl_extend("force", {}, right, wrong)) do
    result[c] = math.floor((right[c] or 0) / ((right[c] or 0) + (wrong[c] or 0)) * 100)
  end
  state.stats.char_stats = { all = a.typed + S.miss.total, wrong = a.typed - a.correct + S.miss.total }
  state.stats.char_accuracy = result
end

M.char_times_calc = function()
  -- the last byte typed is timed: half of an accented letter is not valid
  -- UTF-8 (and would break the stats file), so those are dropped
  local t = vim.tbl_filter(function(v)
    return type(v[1]) == "string" and v[1]:byte() ~= nil and v[1]:byte() < 0x80
  end, state.stats.char_times)

  local chars = {}
  local pressed = {}

  for _, v in ipairs(t) do
    if v[1] ~= "" and v[1] ~= " " then
      chars[v[1]] = (chars[v[1]] or 0) + v[2]
      pressed[v[1]] = (pressed[v[1]] or 0) + 1
    end
  end

  for k, v in pairs(chars) do
    chars[k] = v / pressed[k]
  end

  state.stats.char_times = chars
end

-- once per test: the first key (even one stop on error refuses) or the
-- first landed letter; the pace caret and a timed test start with it
M.start_timer = function()
  if state.clock_started then
    return
  end
  state.clock_started = true
  require("typr.plus").on_clock_start(state)
  state.timer:start(
    0,
    1000,
    vim.schedule_wrap(function()
      state.secs = state.secs + 1
      -- a tick queued before the test ended: the window is being resized
      -- for the result (redrawing now hits rows that don't exist yet)
      if not state.finished then
        volt.redraw(state.buf, "stats")
      end
    end)
  )
end

M.set_emptylines = function()
  local maxline = (state.linecount + state.words_row)
  state.words_row_end = maxline

  local lines = {}

  for i = 1, state.h do
    local str = (i > state.words_row and i <= maxline) and "" or string.rep(" ", state.w_with_pad)
    table.insert(lines, str)
  end

  vim.api.nvim_buf_set_lines(state.buf, 0, -1, false, lines)
end

M.on_finish = function()
  if not require("typr.plus").before_finish(state) then
    return -- a timed test with time left: the next sentence
  end
  state.timer:stop()
  vim.cmd.stopinsert()

  state.h = state.h + 2
  vim.api.nvim_win_set_height(state.win, state.h)

  vim.schedule(function()
    M.get_accuracy()
    M.count_correct_words()
    M.char_accuracy()
    M.char_times_calc()

    M.set_emptylines()
    require("typr").initialize_volt()
    volt.redraw(state.buf, "all")

    require("typr.stats.utils").save()
  end)
  require("typr.plus").after_finish(state)
end

M.handle_test_end = function()
  -- every change of the typing rows: letter timestamps (ghost, pairs) and
  -- typo positions
  local S = plus()
  if S.clock_t0 and not state.finished then
    S.stamp(state)
    S.note_typos(state)
  end
  local pos = vim.api.nvim_win_get_cursor(state.win)
  local curline_endcol = #state.default_lines[pos[1] - state.words_row]
  local cur_col = pos[2] - 1

  if cur_col == curline_endcol then
    if state.words_row_end == pos[1] then
      M.on_finish()
      return
    end

    vim.schedule(function()
      vim.api.nvim_win_set_cursor(state.win, { pos[1] + 1, state.xpad })
    end)
  end
end

return M
