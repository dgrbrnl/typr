-- typr's extensions: test types, pace caret, stop on error, timed tests,
-- warm-up, per-mode stats (README "Extensions"). typr's own modules call in
-- here at fixed points: setup() → defaults, open() → attach() / keys(),
-- start_timer() → on_clock_start(), reset_vars() → on_reset(), on_finish()
-- → before_finish() / after_finish(), stats save() → after_save().
local S = require "typr.plus.shared"
local pace = require "typr.plus.pace"
local content = require "typr.plus.content"
local ui = require "typr.plus.ui"
local progress = require "typr.plus.progress"
local stats = require "typr.plus.stats"

local M = {}
M.durations = { 0, 15, 30, 60 } -- l cycles; 0 = one text
-- W: a short routine; vim.g.typr_warmup to change it
M.warmup_steps = {
  { mode = "phrases" },
  { mode = "phrases" },
  { mode = "phrases" },
  { mode = "code" },
  { mode = "phrases", duration = 30 },
}

-- This test's slowest letter pairs (both letters, 30% over its median pair).
local function slow_pairs_now(state)
  local t, text = S.timeline, table.concat(state.default_lines)
  local list = {}
  for i = 2, #text do
    local a, b = text:sub(i - 1, i - 1), text:sub(i, i)
    if t[i] and t[i - 1] and a:match "%a" and b:match "%a" then
      list[#list + 1] = { (a .. b):lower(), t[i] - t[i - 1] }
    end
  end
  if #list < 4 then
    return {}
  end
  local sorted = vim.tbl_map(function(p)
    return p[2]
  end, list)
  table.sort(sorted)
  local median = sorted[math.ceil(#sorted / 2)]
  table.sort(list, function(a, b)
    return a[2] > b[2]
  end)
  local out = {}
  for _, p in ipairs(list) do
    if p[2] > median * 1.3 and #out < 3 then
      out[#out + 1] = p
    end
  end
  return out
end

local function apply_step(state, step)
  state.config.mode = step.mode
  vim.g.typr_duration = step.duration or 0
end

local flash_ns = vim.api.nvim_create_namespace "typr_stop_on_error"
local timed_timer

local function timed_stop()
  if timed_timer then
    timed_timer:stop()
    timed_timer:close()
    timed_timer = nil
  end
end

-- Timed test over: score everything typed (all sentences), then let typr
-- show and save it with those numbers.
local function time_up(state)
  if state.finished or S.time_up then
    return
  end
  S.time_up = true
  timed_stop()
  S.settle_typos(state)
  S.acc_add(state)
  local a, d, st = S.acc, S.duration() or 1, state.stats
  local mins, attempts = d / 60, a.typed + S.miss.total
  st.wpm = math.floor(a.correct / 5 / mins)
  st.rawpm = math.floor(attempts / 5 / mins)
  st.accuracy = attempts > 0 and math.floor(a.correct / attempts * 100) or 0
  st.correct_word_ratio = (a.words - a.words_wrong) .. " / " .. a.words
  st.word_stats = { all = a.words, wrong = a.words_wrong }
  st.total_char_count, st.typed_char_count = a.typed, a.correct
  state.secs = d
  S.final = true
  require("typr.utils").on_finish()
end

local function timed_start(state)
  local d = S.duration()
  if not d then
    return
  end
  timed_timer = vim.uv.new_timer()
  timed_timer:start(
    100,
    100,
    vim.schedule_wrap(function()
      if S.elapsed() >= d then
        time_up(state)
      end
    end)
  )
end

-- Timed test, text done with time left: next sentence on the same row.
local function rollover(state)
  if state.finished or S.time_up then
    return
  end
  local utils = require "typr.utils"
  S.settle_typos(state)
  S.acc_add(state)
  S.acc.chars_done = S.acc.chars_done + #table.concat(state.default_lines)
  utils.gen_default_lines()
  utils.set_emptylines()
  require("typr").initialize_volt()
  require("volt").redraw(state.buf, "all")
  vim.api.nvim_win_set_cursor(state.win, { state.words_row + 1, state.xpad })
end

-- setup(): the defaults of the extensions' switches.
function M.defaults()
  if vim.g.typr_pace_wpm == nil then
    vim.g.typr_pace_wpm = "auto"
  end
  if vim.g.typr_stop_on_error == nil then
    vim.g.typr_stop_on_error = true
  end
  if vim.g.typr_capitals == nil then
    vim.g.typr_capitals = true
  end
  if vim.g.typr_weak_keys == nil then
    vim.g.typr_weak_keys = true
  end
end

-- start_timer(): the first key of a test (once per test); the pace caret
-- and a timed test start with the clock.
function M.on_clock_start(state)
  S.clock_t0 = vim.uv.hrtime()
  pace.go(state)
  timed_start(state)
end

-- reset_vars(): a new test.
function M.on_reset(state)
  pace.stop(state)
  timed_stop()
  state.clock_started = false
  S.miss.total, S.miss.by = 0, {}
  S.acc = S.new_acc()
  S.clock_t0, S.final, S.time_up, S.pace_raised = nil, false, false, nil
  S.timeline, S.result, S.typo = {}, nil, {}
  state.finished = false
end

-- on_finish(), before typr scores: false = not over (a timed test with time
-- left rolls over to the next sentence instead).
function M.before_finish(state)
  if S.duration() and not S.time_up then
    vim.schedule(function()
      rollover(state)
    end)
    return false
  end
  -- the last letter ends the test before TextChangedI stamps it
  S.stamp(state)
  if not S.final then
    S.settle_typos(state)
    S.acc_add(state)
  end
  pace.stop(state)
  timed_stop()
  state.finished = true
  return true
end

-- on_finish(), after: the result is 2 rows taller (the keyboard rows).
function M.after_finish(state)
  S.extra_h = 2
  state.h = state.h + S.extra_h
  vim.api.nvim_win_set_height(state.win, state.h)
end

-- stats save(): this typr_plus record, auto pace, warm-up, the result notes.
function M.after_save(state)
  local st, key = state.stats, S.mode_key()
  local text = table.concat(state.default_lines)
  local had = not S.duration() and stats.run(key, text)
  local wrong = vim.deepcopy(S.acc.wrong)
  for c, n in pairs(S.miss.by) do
    wrong[c] = (wrong[c] or 0) + n
  end
  local res = { slow = slow_pairs_now(state), speeds = not S.duration() and S.word_speeds(state) or nil }
  local recorded = stats.record(key, {
    wpm = st.wpm,
    accuracy = st.accuracy,
    secs = state.secs,
    right = S.acc.right,
    wrong = wrong,
    timeline = not S.duration() and S.timeline or nil,
    text = text,
    -- your shell commands are not kept as ghost runs
    no_run = state.config.mode == "shell",
  })
  if not recorded then
    res.outlier = true
  else
    if pace.auto() then
      res.raised = progress.record(key, st.wpm, st.accuracy)
    end
    if had and st.wpm > had.wpm then
      res.ghost_beaten = true
    end
  end
  if S.routine then
    local r = S.routine
    r.results[#r.results + 1] = { wpm = st.wpm, acc = st.accuracy }
    if r.i == #r.steps then
      local w, a = 0, 0
      for _, x in ipairs(r.results) do
        w, a = w + x.wpm, a + x.acc
      end
      res.routine_done = { n = #r.results, wpm = math.floor(w / #r.results), acc = math.floor(a / #r.results) }
    end
  end
  S.result = res
  S.redraw "headerbtns"
  S.redraw "stats"
  S.redraw "mappings"
end

-- A new text at any time (also mid-test), in insert mode. how.retry: the
-- same text, and a warm-up stays on its step.
function M.next_test(how)
  how = how or {}
  local state, utils, api = require "typr.state", require "typr.utils", require "typr.api"
  -- warm-up: the next step after a finished test; after the last, back to
  -- the settings from before
  local r = S.routine
  if r and state.finished and not how.retry then
    if r.i < #r.steps then
      r.i = r.i + 1
      apply_step(state, r.steps[r.i])
    else
      state.config.mode, vim.g.typr_duration = r.saved.mode, r.saved.duration
      S.routine = nil
    end
  end
  if state.finished then
    state.h = state.h - S.extra_h
    S.extra_h = 0
    state.stats.rawpm = math.max(state.stats.rawpm, 1) -- restart() removes the result rows
    api.restart()
  else
    state.reset_vars()
    utils.gen_default_lines()
    utils.set_emptylines()
    require("typr").initialize_volt()
    require("volt").redraw(state.buf, "all")
  end
  vim.api.nvim_win_set_cursor(state.win, { state.words_row + 1, state.xpad })
  pace.arm(state)
  vim.cmd.startinsert()
end

function M.retry()
  S.retry = vim.deepcopy(require("typr.state").default_lines)
  M.next_test { retry = true }
end

function M.warmup()
  local state = require "typr.state"
  if S.routine then
    state.config.mode, vim.g.typr_duration = S.routine.saved.mode, S.routine.saved.duration
    S.routine = nil
  else
    local steps = vim.g.typr_warmup or M.warmup_steps
    S.routine =
      { steps = steps, i = 1, results = {}, saved = { mode = state.config.mode, duration = vim.g.typr_duration } }
    apply_step(state, steps[1])
  end
  M.next_test { retry = true } -- (not a step change)
end

-- Test types by name (keys <Leader>z… and :TyprTest): typr's mode names.
M.test_types = {}
for _, t in ipairs(content.catalog) do
  M.test_types[t.name] = t.mode
end

-- Start a test of a type, or switch the open test window to it. seconds:
-- a timed test; without, one text.
function M.start(kind, seconds)
  local mode = M.test_types[kind or "sentences"]
  if not mode then
    vim.notify(
      "TyprTest: " .. tostring(kind) .. "? " .. table.concat(vim.tbl_keys(M.test_types), ", "),
      vim.log.levels.WARN
    )
    return
  end
  local state, api = require "typr.state", require "typr.api"
  local open = state.buf and vim.api.nvim_buf_is_valid(state.buf)
  if S.routine then
    S.routine = nil -- another test type ends a warm-up
  end
  if mode == "warmup" then
    if not open then
      require("typr").open()
    end
    return M.warmup()
  end
  state.config.mode = mode
  vim.g.typr_duration = seconds or 0
  local lines = (content.type_of(mode) or {}).lines or 1 -- passage: 4
  if open then
    vim.api.nvim_set_current_win(state.win)
    if state.linecount ~= lines then
      api.set_linecount(lines)
    end
    M.next_test()
  else
    state.linecount = lines
    require("typr").open()
  end
end

-- ? in the test window: every key, grouped. Any key closes it.
M.help_lines = {
  { "Test", "⏎ / C-r  new text      r  retry this text     i  keep typing     q  quit" },
  { "", "Esc  leave insert mode to use the keys below" },
  { "Type", "p  sentences/words/drill/code    m  every type (menu)    W  warm-up" },
  { "", "l  one text / 15 / 30 / 60 s     1 3 6 9  lines" },
  { "Words", "n  numbers    c  capitals    s  symbols" },
  { "Code", "f  language    >  indentation" },
  { "Help", "e  stop on error    t  pace caret on/off    T  auto / fixed pace" },
  { "", "w  weak-key focus    g  level: all / B1 / B2 / C1  (sentences)" },
  { "Keys", "<Leader>zy zw zd zc zm  sentences / words / drill / code / menu" },
  { "", "<Leader>zT  30 s    <Leader>zW  warm-up    <Leader>zp  progress" },
}

function M.help()
  local state = require "typr.state"
  local lines, hls = {}, {}
  for i, l in ipairs(M.help_lines) do
    lines[i] = (" %-6s %s"):format(l[1], l[2])
    if l[1] ~= "" then
      hls[#hls + 1] = { i - 1, 1, 1 + #l[1], "Title" }
    end
  end
  local width = 0
  for _, l in ipairs(lines) do
    width = math.max(width, vim.api.nvim_strwidth(l))
  end
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  local ns = vim.api.nvim_create_namespace "typr_plus_help"
  for _, h in ipairs(hls) do
    vim.api.nvim_buf_set_extmark(buf, ns, h[1], h[2], { end_col = h[3], hl_group = h[4] })
  end
  vim.bo[buf].modifiable = false
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].filetype = "typrhelp"
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    width = width + 1,
    height = #lines,
    row = math.floor((vim.o.lines - #lines) / 2),
    col = math.floor((vim.o.columns - width) / 2),
    style = "minimal",
    border = "rounded",
    title = " typr keys ",
    title_pos = "center",
    zindex = 150,
  })
  local function close()
    if vim.api.nvim_win_is_valid(win) then
      vim.api.nvim_win_close(win, true)
    end
    if state.win and vim.api.nvim_win_is_valid(state.win) then
      vim.api.nvim_set_current_win(state.win)
    end
  end
  vim.api.nvim_create_autocmd("BufLeave", { buffer = buf, once = true, callback = close })
  -- any key closes it
  vim.on_key(function(_, typed)
    if typed ~= "" and vim.api.nvim_get_current_buf() == buf then
      vim.schedule(close)
    end
  end, ns)
  vim.api.nvim_create_autocmd("WinClosed", {
    pattern = tostring(win),
    once = true,
    callback = function()
      vim.on_key(nil, ns)
    end,
  })
  return buf, win
end

-- m / <Leader>zm: pick any test type.
function M.pick()
  local items = {}
  for _, t in ipairs(require("typr.plus.content").catalog) do
    items[#items + 1] = t
  end
  vim.ui.select(items, {
    prompt = "Typing test",
    format_item = function(t)
      return ("%-11s %s"):format(t.name, t.desc)
    end,
  }, function(choice)
    if choice then
      M.start(choice.name)
    end
  end)
end

-- open(): the test window's helpers, after typr's own buffer setup.
function M.attach(buf)
  local state, utils = require "typr.state", require "typr.utils"
  local win = vim.fn.bufwinid(buf)

  -- nothing but the user's keys writes into the buffer
  vim.b[buf].completion = false -- blink.cmp
  vim.b[buf].copilot_disabled = true
  vim.b[buf].minipairs_disable = true
  if win ~= -1 then
    vim.wo[win].spell = false
  end
  -- Copilot is an LSP client (vim.lsp.inline_completion): off this buffer
  for _, client in ipairs(vim.lsp.get_clients { name = "copilot" }) do
    if vim.lsp.buf_is_attached(buf, client.id) then
      vim.lsp.buf_detach_client(buf, client.id)
    end
  end

  vim.api.nvim_create_autocmd("InsertCharPre", {
    buffer = buf,
    callback = function()
      -- the first key starts the clock (even one stop on error refuses)
      if not state.clock_started and not state.finished then
        utils.start_timer()
      end
      -- stop on error: refuse a wrong key, count it, flash the wanted letter
      if not vim.g.typr_stop_on_error then
        return
      end
      local want, row, col = S.expected_char(state)
      if not want or vim.v.char == want then
        return
      end
      vim.v.char = ""
      S.miss.total = S.miss.total + 1
      S.miss.by[want] = (S.miss.by[want] or 0) + 1
      local id = vim.api.nvim_buf_set_extmark(buf, flash_ns, row - 1, 0, {
        virt_text = { { want == " " and "␣" or want, "DiffDelete" } },
        virt_text_win_col = col,
        priority = 10000,
      })
      vim.defer_fn(function()
        pcall(vim.api.nvim_buf_del_extmark, buf, flash_ns, id)
      end, 180)
      vim.schedule(function()
        S.redraw "stats"
      end)
    end,
  })
  -- the live line follows every key, not just typr's once-a-second tick
  vim.api.nvim_create_autocmd("TextChangedI", {
    buffer = buf,
    callback = function()
      if S.clock_t0 and not state.finished then
        S.redraw "stats"
      end
    end,
  })

  -- underline cursor under the next letter while in this buffer
  local saved
  local function underline()
    if saved then
      return
    end
    -- never keep smear-cursor's temporary "hide the cursor" entry
    saved = vim.o.guicursor:gsub(",?a:SmearCursorHide", "")
    vim.o.guicursor = saved .. ",i-ci-ve:hor20-CursorInsert"
  end
  local function restore()
    if not saved then
      return
    end
    vim.o.guicursor = saved
    saved = nil
  end
  underline()
  vim.api.nvim_create_autocmd("BufEnter", { buffer = buf, callback = underline })
  vim.api.nvim_create_autocmd({ "BufLeave", "BufWipeout", "BufUnload" }, { buffer = buf, callback = restore })

  pace.highlights()
  ui.solid_backdrop(state)
  vim.schedule(function()
    pace.arm(state)
  end)
  if state.config.insert_on_start then
    vim.cmd.startinsert()
  end
end

-- typr.mappings: the keys of the test window (? lists them).
function M.keys(buf)
  local state, api = require "typr.state", require "typr.api"
  local function map(lhs, fn, desc)
    vim.keymap.set("n", lhs, fn, { buffer = buf, desc = desc })
  end
  local function header()
    S.redraw "headerbtns"
  end
  -- a setting that changes the text: new text in the words mode only
  local function words_setting(fn)
    return function()
      fn()
      if state.config.mode == "words" then
        M.next_test()
      else
        header()
      end
    end
  end
  local function repace()
    if S.clock_t0 and not state.finished then
      pace.stop(state)
      pace.go(state)
    else
      pace.arm(state)
    end
    header()
  end

  map("p", function()
    state.config.mode = content.next_mode(state.config.mode)
    M.next_test()
  end, "Sentences / words / code")
  map(
    "n",
    words_setting(function()
      state.config.numbers = not state.config.numbers
    end),
    "Numbers (words)"
  )
  map(
    "s",
    words_setting(function()
      state.config.symbols = not state.config.symbols
    end),
    "Symbols (words)"
  )
  map(
    "c",
    words_setting(function()
      vim.g.typr_capitals = not vim.g.typr_capitals
    end),
    "Capitals (words)"
  )
  map("e", function()
    vim.g.typr_stop_on_error = not vim.g.typr_stop_on_error
    header()
  end, "Stop on error")
  map("w", function()
    vim.g.typr_weak_keys = not vim.g.typr_weak_keys
    header()
  end, "Weak-key focus (sentences)")
  map("g", function()
    local levels, cur = { "B1", "B2", "C1" }, vim.g.typr_level
    local nxt = levels[1]
    for i, l in ipairs(levels) do
      if l == cur then
        nxt = levels[i + 1]
      end -- after C1: all
    end
    vim.g.typr_level = nxt
    if state.config.mode == "phrases" then
      M.next_test()
    else
      S.redraw "topic"
    end
  end, "Sentences: level all / B1 / B2 / C1")
  map("t", function()
    pace.toggle()
    repace()
  end, "Pace caret on / off")
  map("T", function()
    pace.toggle_auto()
    repace()
  end, "Pace: auto / fixed")
  map("l", function()
    local cur = S.duration() or 0
    for i, d in ipairs(M.durations) do
      if d == cur then
        vim.g.typr_duration = M.durations[i % #M.durations + 1]
        break
      end
    end
    M.next_test()
  end, "Length: one text / 15 / 30 / 60 s")
  map("r", M.retry, "Retry this text")
  map("?", function()
    M.help()
  end, "All keys")
  map("m", function()
    M.pick()
  end, "Pick a test type")
  map("1", function()
    api.set_linecount(1)
  end, "One line")
  map("W", M.warmup, "Warm-up routine (again: stop)")
  local function code_setting(fn)
    return function()
      fn()
      if state.config.mode == "code" then
        M.next_test()
      else
        header()
      end
    end
  end
  map(
    "f",
    code_setting(function()
      local langs, cur = content.code_langs(), vim.g.typr_code_lang
      local nxt = langs[1]
      for i, l in ipairs(langs) do
        if l == cur then
          nxt = langs[i + 1]
        end
      end
      vim.g.typr_code_lang = nxt -- after the last: all
    end),
    "Code: language"
  )
  map(
    ">",
    code_setting(function()
      vim.g.typr_code_indent = not vim.g.typr_code_indent
    end),
    "Code: indentation"
  )
  map("<CR>", M.next_test, "Next test")
  map("<C-r>", M.next_test, "Next test")
  map("i", function()
    if state.finished then
      return M.next_test()
    end
    vim.api.nvim_win_set_cursor(state.win, { state.words_row + 1, state.xpad })
    vim.cmd.startinsert()
  end, "Keep typing (new test once finished)")
end

return M
