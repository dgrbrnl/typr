-- typr with the extensions (lua/typr/plus/): tests/run.sh, CI.
-- Stats files go to a temp directory; real ones are never touched.
local lib = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":h") .. "/lib.lua")

lib.run(function()
  local errors = {}
  local notify = vim.notify
  vim.notify = function(msg, level, ...)
    if level == vim.log.levels.ERROR then
      errors[#errors + 1] = msg
    end
    return notify(msg, level, ...)
  end

  local guicursor_before = vim.o.guicursor
  -- nothing speaks out loud: what would be said is kept here
  local spoken = {}
  vim.g.typr_say = function(text, slow)
    spoken[#spoken + 1] = { text = text, slow = slow }
  end
  -- the microphone and the speakers are never used: what you say is the
  -- sentence itself, playback does nothing (checks set other stand-ins)
  local function hear_right(expected)
    return expected
  end
  local function play_none() end
  vim.g.typr_hear, vim.g.typr_play = hear_right, play_none
  -- review picks only where a check asks for them (they would skew the
  -- draws the other checks count)
  require("typr.plus.grammar").review_share = 0
  -- the auto-pace file and a fixed pace for the timing checks; the real
  -- typr_pace.json is never touched
  vim.g.typr_plus_file = lib.TMP .. "/typr_plus.json"
  vim.fn.delete(vim.g.typr_plus_file)
  vim.g.typr_pace_wpm = 90
  require("typr").setup { stats_filepath = lib.TMP .. "/typrstats" }
  lib.check("level: auto by default", vim.g.typr_level == "auto")
  vim.g.typr_level = "all" -- (the draws below count over every level)
  local ok, err = pcall(vim.cmd, "Typr")
  lib.check(":Typr runs", ok, err)
  vim.wait(300)

  local state = require "typr.state"
  local buf, win = state.buf, state.win
  -- finished tests save stats: keep the real history file out of it
  state.config.stats_filepath = lib.TMP .. "/typrstats"
  lib.check("test window is current", win ~= nil and vim.api.nvim_get_current_win() == win)
  -- (startinsert from a Lua call only takes effect back in the main loop, so
  -- a headless probe can't see insert mode; the live check covers it)
  lib.check(
    "insert_on_start (the fork starts insert mode after the buffer is modifiable)",
    state.config.insert_on_start == true
  )
  lib.check("filetype typr", vim.bo[buf].filetype == "typr")
  lib.check("completion off", vim.b[buf].completion == false)
  lib.check("spell off", vim.wo[win].spell == false)

  -- the window: header with this setup's settings, footer keys, solid backdrop
  local function ui_text()
    local out = {}
    for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, state.ns, 0, -1, { details = true })) do
      local vt = m[4].virt_text
      if vt then
        out[#out + 1] = table.concat(vim.tbl_map(function(c)
          return c[1]
        end, vt))
      end
    end
    return table.concat(out, "\n")
  end
  local ui = ui_text()
  lib.check(
    "header: sentence mode and its toggles",
    ui:find("Sentences", 1, true)
      and ui:find("Stop", 1, true)
      and ui:find("Weak keys", 1, true)
      and ui:find("Pace 90", 1, true) ~= nil,
    ui
  )
  lib.check("typr's own buttons gone", not ui:find("Random", 1, true) and not ui:find("Lines", 1, true), ui)
  lib.check(
    "footer: current keys and today's count",
    ui:find(" new ", 1, true) and ui:find("retry", 1, true) and ui:find("today", 1, true) ~= nil,
    ui
  )
  local backdrop = false
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.wo[w].winhighlight:find("TyprBackdrop", 1, true) and vim.wo[w].winblend == 0 then
      backdrop = true
    end
  end
  lib.check("solid backdrop", backdrop)

  -- default: a grammar sentence (B1-C1) with its level and topic shown
  local sentences = require "typr.constants.sentences"
  local known = {}
  for _, e in ipairs(sentences) do
    known[e[1]] = e
  end
  local sentence = state.default_lines[1] or ""
  lib.check("sentence mode by default", state.config.mode == "phrases" and #state.default_lines == 1, state.config.mode)
  lib.check("a grammar sentence from the list", known[sentence] ~= nil, sentence)
  lib.check(
    "every sentence: B1/B2/C1, a topic, fits the line",
    vim.tbl_isempty(vim.tbl_filter(function(e)
      return not (e[2]:match "^[BC][12]$" and #e[3] > 0 and #e[1] < 76 and e[1]:match "^%u.*[%.%?!]$")
    end, sentences)),
    #sentences
  )
  local entry = require("typr.plus.shared").sentence
  lib.check(
    "topic row: level · grammar point",
    entry and ui_text():find(entry[2] .. " · " .. entry[3], 1, true) ~= nil,
    ui_text()
  )
  local utils = require "typr.utils"
  local weak_was = vim.g.typr_weak_keys
  vim.g.typr_weak_keys = false -- plain randomness here; weak focus is checked below
  local seen, distinct, window, close_repeat = {}, 0, {}, 0
  for _ = 1, 200 do
    local l = utils.mode_funcs.phrases()[1]
    if not seen[l] then
      distinct = distinct + 1
    end
    seen[l] = true
    for _, w in ipairs(window) do
      if w == l then
        close_repeat = close_repeat + 1
      end
    end
    table.insert(window, l)
    if #window > 50 then
      table.remove(window, 1)
    end
  end
  lib.check(
    "random, no repeat within 50",
    distinct > 140 and close_repeat == 0,
    distinct .. " distinct, " .. close_repeat
  )
  vim.g.typr_weak_keys = weak_was

  -- g: a level filter (auto → B1 → B2 → C1 → all)
  vim.g.typr_level = "auto"
  vim.api.nvim_feedkeys("g", "tx", false)
  vim.wait(100)
  local b1 = true
  for _ = 1, 30 do
    local l = utils.mode_funcs.phrases()[1]
    if known[l][2] ~= "B1" then
      b1 = false
    end
  end
  lib.check("g: B1 only", vim.g.typr_level == "B1" and b1 and ui_text():find("(B1 only)", 1, true) ~= nil, ui_text())
  for _ = 1, 3 do
    vim.api.nvim_feedkeys("g", "tx", false)
  end
  vim.wait(100)
  lib.check("g: B2, C1, then all", vim.g.typr_level == "all")
  vim.api.nvim_feedkeys("g", "tx", false)
  vim.wait(100)
  lib.check("g: then auto again (the default)", vim.g.typr_level == "auto")
  vim.g.typr_level = "all"

  local function sp_code_src()
    return require("typr.plus.shared").code_src
  end
  -- p cycles sentences → gaps → dictation → words → drill → code; numbers stay on
  vim.api.nvim_feedkeys("p", "tx", false)
  vim.wait(100)
  lib.check("p: gaps", state.config.mode == "gaps" and ui_text():find("Gaps", 1, true) ~= nil, ui_text())
  vim.api.nvim_feedkeys("p", "tx", false)
  vim.wait(100)
  lib.check("p: dictation", state.config.mode == "dictation" and ui_text():find("Dictation", 1, true) ~= nil)
  vim.api.nvim_feedkeys("p", "tx", false)
  vim.wait(100)
  lib.check("p: words, numbers on", state.config.mode == "words" and state.config.numbers == true)
  vim.api.nvim_feedkeys("p", "tx", false)
  vim.wait(100)
  lib.check("p: drill", state.config.mode == "drill" and ui_text():find("Drill", 1, true) ~= nil, ui_text())
  vim.api.nvim_feedkeys("p", "tx", false)
  vim.wait(200)
  lib.check("p: code", state.config.mode == "code" and ui_text():find("Code", 1, true) ~= nil, ui_text())
  local code = state.default_lines[1] or ""
  lib.check("code: from a file of this repo", sp_code_src() ~= nil, tostring(sp_code_src()))
  lib.check(
    "code: one trimmed line, not a comment, fits",
    #code >= 20 and #code < state.w_with_pad and not code:match "^%-%-" and not code:match "^%s",
    code
  )
  -- one key at a time: each new test starts in insert mode
  for _ = 1, 4 do
    vim.api.nvim_feedkeys("p", "tx", false)
  end
  vim.wait(200)
  lib.check("p: back to words via sentences", state.config.mode == "words" and state.config.numbers == true)

  local function utils_lines()
    return require("typr.utils").words_to_lines()
  end
  -- length: 10 words per test, whatever the line count
  local function word_total()
    local t = 0
    for _, l in ipairs(state.default_lines) do
      for _ in l:gmatch "%S+" do
        t = t + 1
      end
    end
    return t
  end
  lib.check("10 words per test", word_total() == 10, vim.inspect(state.default_lines))
  lib.check(
    "on one line, inside the window",
    #state.default_lines == 1 and #state.default_lines[1] < state.w_with_pad,
    vim.inspect(state.default_lines)
  )
  local too_wide = 0
  state.config.symbols = true -- longest words: symbols on, 300 draws
  for _ = 1, 300 do
    if #utils_lines()[1] >= state.w_with_pad then
      too_wide = too_wide + 1
    end
  end
  state.config.symbols = false
  lib.check("never wider than the window (symbols on)", too_wide == 0, too_wide)
  vim.api.nvim_feedkeys("3", "tx", false)
  vim.wait(100)
  lib.check("10 words with 3 lines", word_total() == 10 and #state.default_lines == 3, vim.inspect(state.default_lines))
  vim.api.nvim_feedkeys("6", "tx", false)
  vim.wait(100)
  lib.check("10 words with 6 lines", word_total() == 10, vim.inspect(state.default_lines))
  vim.api.nvim_feedkeys("3", "tx", false)
  vim.wait(100)

  local common = {}
  for _, w in ipairs(require "typr.constants.words") do
    common[w:lower()] = true
  end
  -- words: the 1,000 most common, ~1 in 4 capitalised, ~1 in 4 numbers
  lib.check("word list is the 1k common list", #require "typr.constants.words" == 1000 and common.the and common.would)
  local n, caps, nums, unknown = 2000, 0, 0, {}
  for _ = 1, n do
    local w = utils.gen_word()
    if w:match "^%d+$" then
      nums = nums + 1
    else
      if w:match "^%u" and w ~= "I" then
        caps = caps + 1
      end
      if not common[w:lower()] then
        unknown[#unknown + 1] = w
      end
    end
  end
  lib.check("every word is from the list", #unknown == 0, table.concat(unknown, " "))
  lib.check("about a quarter capitalised", caps > n * 0.1 and caps < n * 0.3, caps .. "/" .. n)
  lib.check("numbers mixed in", nums > n * 0.15 and nums < n * 0.35, nums .. "/" .. n)
  vim.api.nvim_feedkeys("c", "tx", false) -- (headless: already in normal mode; <Esc> would close typr)
  lib.check("c turns capitals off", vim.g.typr_capitals == false)
  caps = 0
  for _ = 1, 500 do
    if utils.gen_word():match "^%u" then
      caps = caps + 1
    end
  end
  lib.check("no capitals when off (except I)", caps < 15, caps)
  vim.api.nvim_feedkeys("c", "tx", false)
  vim.api.nvim_buf_set_lines(buf, state.words_row, state.words_row + 1, false, { "  " })

  local target = state.default_lines[1] or ""
  local word = target:match "^(%S+)" or "a"
  local row = state.words_row + 1
  local function typed_text()
    return vim.api.nvim_buf_get_lines(buf, row - 1, row, false)[1]:sub(state.xpad + 1)
  end

  -- stop on error (default on): a wrong key is refused, the right one goes in
  lib.check("stop on error on by default", vim.g.typr_stop_on_error == true)
  -- wrong first key on a fresh (empty) row, then a wrong key mid-word
  vim.api.nvim_feedkeys("i#" .. word:sub(1, 1) .. "#" .. word:sub(2, 2), "tx", false)
  vim.wait(150)
  lib.check("wrong key refused, cursor waits", typed_text() == word:sub(1, 2), vim.inspect(typed_text()))
  vim.api.nvim_feedkeys(vim.keycode "<C-r>", "tx", false) -- new words, empty row
  vim.wait(150)
  vim.api.nvim_buf_set_lines(buf, row - 1, row, false, { "  " })
  vim.api.nvim_feedkeys("e", "tx", false)
  lib.check("e turns it off", vim.g.typr_stop_on_error == false)
  target = state.default_lines[1] or ""
  word = target:match "^(%S+)" or "a"

  -- then (off) the first word right, one wrong letter and a "("
  -- typr's own `i` puts the cursor on the typing row; "x" ends with <Esc>
  vim.api.nvim_feedkeys("i" .. word .. "X(", "tx", false)
  vim.wait(200)

  local typed = typed_text()
  lib.check("buffer holds exactly what was typed", typed == word .. "X(", vim.inspect(typed))
  local first = state.ui_lines[1] and state.ui_lines[1][1]
  lib.check("first letter scored Added", first and first[2] == "Added", vim.inspect(first))
  local hl_bad = false
  for _, chunk in ipairs(state.ui_lines[1] or {}) do
    if chunk[2] == "Removed" then
      hl_bad = true
    end
  end
  lib.check("wrong letter scored Removed", hl_bad)
  lib.check("no completion menu", vim.fn.pumvisible() == 0)

  -- <CR> mid-test: a new sentence, typed text cleared, insert again
  for _ = 1, 6 do -- back to sentences
    if state.config.mode == "phrases" then
      break
    end
    vim.api.nvim_feedkeys("p", "tx", false)
    vim.wait(50)
  end
  vim.wait(100)
  local before = state.default_lines[1]
  vim.api.nvim_feedkeys(vim.keycode "<CR>", "tx", false)
  vim.wait(100)
  lib.check("<CR> mid-test: new sentence", state.default_lines[1] ~= before and typed_text() == "", typed_text())

  require("typr.api").set_linecount(1) -- (the 3/6/9 checks above left 3 lines)
  vim.api.nvim_feedkeys(vim.keycode "<CR>", "tx", false)
  vim.wait(100)
  -- pace caret: waits on the first letter, starts on the first key (even a
  -- refused one), 90 WPM = 7.5 chars/s; one softly tinted letter, no text
  local pace_ns = vim.api.nvim_create_namespace "typr_pace"
  local function pace_marks()
    local out = { n = 0 }
    for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, pace_ns, 0, -1, { details = true })) do
      local vt = m[4].virt_text or {}
      out.n = out.n + 1
      out.text = table.concat(vim.tbl_map(function(c)
        return c[1]
      end, vt))
      out.group = vt[1] and vt[1][2]
      out.caret = (m[4].virt_text_win_col or 0) - state.xpad
      out.row = m[2]
    end
    return out
  end
  local function caret()
    return pace_marks().caret
  end
  local function just_the_caret(pm)
    return pm.n == 1 and #pm.text == 1 and pm.row == state.words_row and pm.group:match "^TyprPace" ~= nil
  end
  lib.check("pace fixed at 90 for these checks", vim.g.typr_pace_wpm == 90)
  vim.g.typr_stop_on_error = true
  vim.api.nvim_feedkeys(vim.keycode "<CR>", "tx", false) -- fresh test
  vim.wait(600)
  local pm = pace_marks()
  lib.check("caret waits on the first letter", pm.caret == 0, pm.caret)
  lib.check("waiting: one letter, no other text", just_the_caret(pm), vim.inspect(pm))
  lib.check("caret letter is the text's own", pm.text == state.default_lines[1]:sub(1, 1), pm.text)
  local tint = vim.api.nvim_get_hl(0, { name = "TyprPaceUntyped" })
  local normal_bg = vim.api.nvim_get_hl(0, { name = "Normal", link = false }).bg
  local warn = vim.api.nvim_get_hl(0, { name = "DiagnosticWarn", link = false }).fg
  lib.check(
    "soft tint: not bold, bg between Normal and yellow",
    not tint.bold and tint.bg ~= nil and tint.bg ~= warn and tint.bg ~= normal_bg
  )
  local first_letter = state.default_lines[1]:sub(1, 1)
  vim.api.nvim_feedkeys("i" .. (first_letter == "#" and "%" or "#"), "tx", false) -- refused, still starts
  local t0 = vim.uv.hrtime()
  vim.wait(800)
  pm = pace_marks()
  local expect = math.floor((vim.uv.hrtime() - t0) / 1e6 / (60000 / 450))
  lib.check(
    "a refused first key starts it, 90 WPM",
    math.abs((pm.caret or -9) - expect) <= 2,
    (pm.caret or "nil") .. " vs " .. expect
  )
  lib.check("typr's clock started too", state.clock_started == true)
  lib.check("behind: one letter, no counter", just_the_caret(pm), vim.inspect(pm))
  vim.api.nvim_feedkeys("i" .. state.default_lines[1]:sub(1, (pm.caret or 0) + 12), "tx", false)
  vim.wait(60)
  pm = pace_marks()
  lib.check("ahead: one letter, no counter", just_the_caret(pm), vim.inspect(pm))
  lib.check("a typed letter under the caret shows as typed", pm.group == "TyprPaceRight", pm.group)
  vim.api.nvim_feedkeys("t", "tx", false)
  vim.wait(100)
  lib.check("t turns the caret off", caret() == nil and vim.g.typr_pace_wpm == 0)
  vim.api.nvim_feedkeys("t", "tx", false)
  vim.wait(60)
  lib.check("t turns it back on, waiting", vim.g.typr_pace_wpm == 90 and caret() == 0)
  vim.api.nvim_feedkeys(vim.keycode "<CR>", "tx", false)
  vim.wait(300)
  lib.check("next test: caret waits on the first letter", caret() == 0 and not state.clock_started, caret())
  lib.check("underline cursor in typr", vim.o.guicursor:match "i%-ci%-ve:hor20%-CursorInsert$" ~= nil, vim.o.guicursor)

  -- stop on error on, two refused keys, then the whole sentence: finished,
  -- and the misses are in the result
  vim.g.typr_stop_on_error = true
  local s1 = state.default_lines[1]
  local wrong = s1:sub(1, 1) == "#" and "%" or "#"
  vim.api.nvim_feedkeys("i" .. wrong .. s1:sub(1, 3) .. wrong .. s1:sub(4), "tx", false)
  vim.wait(400)
  lib.check("test finished", state.finished == true, typed_text())
  vim.wait(100)
  local done_ui = ui_text()
  lib.check(
    "result leads with WPM, shows avg and best",
    done_ui:find("WPM", 1, true) and done_ui:find("avg", 1, true) and done_ui:find("best", 1, true) ~= nil,
    done_ui
  )
  lib.check("footer after a test: next", done_ui:find(" next ", 1, true) ~= nil, done_ui)
  lib.check("missed letters under the result", done_ui:find("missed", 1, true) ~= nil, done_ui)
  lib.check("keyboard rows under the result", done_ui:find("q w e r t y u i o p", 1, true) ~= nil, done_ui)
  lib.check("a pasted-speed result is not recorded", done_ui:find("not recorded", 1, true) ~= nil, done_ui)

  lib.check("caret cleared at the end", caret() == nil, caret())
  local st = state.stats
  local expect_acc = math.floor(#s1 / (#s1 + 2) * 100)
  lib.check("accuracy counts refused keys", st.accuracy == expect_acc, st.accuracy .. " vs " .. expect_acc)
  lib.check("char stats count refused keys", st.char_stats.wrong == 2, vim.inspect(st.char_stats))
  local c1, c4 = s1:sub(1, 1), s1:sub(4, 4)
  lib.check(
    "missed letter below 100%",
    (st.char_accuracy[c1] or 100) < 100 and (st.char_accuracy[c4] or 100) < 100,
    vim.inspect { c1, c4, st.char_accuracy[c1], st.char_accuracy[c4] }
  )
  lib.check("saved to the stats file", vim.uv.fs_stat(state.config.stats_filepath) ~= nil)

  -- i after a finished test starts the next one
  local done_line = state.default_lines[1]
  vim.api.nvim_feedkeys("i", "tx", false)
  vim.wait(200)
  lib.check(
    "i after finish: new test",
    not state.finished and state.default_lines[1] ~= done_line and typed_text() == "",
    vim.inspect {
      finished = state.finished,
      same = state.default_lines[1] == done_line,
      typed = typed_text(),
      mode = vim.api.nvim_get_mode().mode,
      buf = vim.api.nvim_get_current_buf() == buf,
      done = done_line,
    }
  )

  -- weak-key focus: sentences lean on the weakest keys
  local utils2 = require "typr.utils"
  -- how many of ch a drawn sentence holds, on average over 300 draws
  local function share(ch)
    local hits = 0
    for _ = 1, 300 do
      hits = hits + select(2, utils2.mode_funcs.phrases()[1]:gsub(vim.pesc(ch), ""))
    end
    return hits / 300
  end
  local saved_acc = state.data.char_accuracy
  state.data.char_accuracy = { k = 40 }
  local with = share "k"
  vim.g.typr_weak_keys = false
  local without = share "k"
  vim.g.typr_weak_keys = true
  state.data.char_accuracy = saved_acc
  lib.check("weak keys picked more often", with > without * 1.3, ("%.2f vs %.2f a sentence"):format(with, without))

  -- r: the same text again
  local finished_text = state.default_lines[1]
  vim.api.nvim_feedkeys("r", "tx", false)
  vim.wait(150)
  lib.check(
    "r retries the same text",
    state.default_lines[1] == finished_text and not state.finished,
    state.default_lines[1]
  )

  -- the live line follows each key (not only typr's 1 s tick)
  vim.api.nvim_feedkeys("i" .. finished_text:sub(1, 1), "tx", false)
  vim.wait(50)
  lib.check("live line right after the first key", ui_text():find("wpm", 1, true) ~= nil, ui_text())

  -- timed test: a 2 s test rolls over to new sentences, then scores all
  vim.g.typr_duration = 2
  vim.api.nvim_feedkeys(vim.keycode "<CR>", "tx", false)
  vim.wait(100)
  lib.check("header shows the length", ui_text():find("2s", 1, true) ~= nil)
  local first_sentence = state.default_lines[1]
  vim.api.nvim_feedkeys("i" .. first_sentence, "tx", false)
  vim.wait(150)
  local sp = require "typr.plus.shared"
  lib.check(
    "timed: next sentence after the first",
    not state.finished and state.default_lines[1] ~= first_sentence and sp.acc.chars_done == #first_sentence,
    vim.inspect { state.finished, sp.acc.chars_done }
  )
  vim.api.nvim_feedkeys("i" .. state.default_lines[1]:sub(1, 5), "tx", false)
  vim.wait(2300)
  lib.check("timed: finished at the time limit", state.finished and state.secs == 2, state.secs)
  -- the WPM counts every right letter of every sentence in the 2 s
  local acc = require("typr.plus.shared").acc
  lib.check(
    "timed: WPM over everything typed",
    acc.correct >= #first_sentence and state.stats.wpm == math.floor(acc.correct / 5 / (2 / 60)),
    state.stats.wpm .. " wpm, " .. acc.correct .. " right"
  )
  vim.g.typr_duration = 0
  vim.api.nvim_feedkeys("l", "tx", false)
  vim.wait(100)
  lib.check("l: one text → 15 s", vim.g.typr_duration == 15 and ui_text():find("15s", 1, true) ~= nil)
  for _ = 1, 3 do
    vim.api.nvim_feedkeys("l", "tx", false)
  end
  vim.wait(100)
  lib.check("l cycles back to one text", vim.g.typr_duration == 0)

  -- auto pace: average + 5 (multiple of 5), up 5 after 3 tests at or above
  local progress = require "typr.plus.progress"
  local pk = "probe-mode"
  vim.g.typr_pace_wpm = "auto"
  local avg = ((state.data or {}).wpm or {}).avg or 0
  local start_target = avg > 0 and math.ceil((avg + 5) / 5) * 5 or 40
  lib.check(
    "auto pace starts at average + 5",
    progress.target(pk) == start_target,
    progress.target(pk) .. " vs " .. start_target
  )
  progress.record(pk, start_target)
  progress.record(pk, start_target - 1)
  progress.record(pk, start_target)
  progress.record(pk, start_target + 3)
  lib.check("a slower test resets the run", progress.target(pk) == start_target)
  lib.check(
    "3 in a row raise it by 5",
    progress.record(pk, start_target) == start_target + 5 and progress.target(pk) == start_target + 5
  )
  vim.api.nvim_feedkeys("T", "tx", false)
  lib.check("T: fixed 90", vim.g.typr_pace_wpm == 90)
  vim.api.nvim_feedkeys("T", "tx", false)
  vim.wait(60)
  lib.check("T: auto again, shown with ↑", vim.g.typr_pace_wpm == "auto" and ui_text():find("↑", 1, true) ~= nil)

  -- daily goal and streak from typr's activity log
  local saved_activity = state.data.activity
  state.data.activity = { [os.date "%d%m%Y"] = 2, [os.date("%d%m%Y", os.time() - 86400)] = 1 }
  local today, streak = progress.daily()
  lib.check("today and a 2-day streak", today == 2 and streak == 2, today .. " / " .. streak)
  state.data.activity = saved_activity

  -- per-mode record, letter pairs, ghost (synthetic runs: real headless
  -- typing is instant and rightly not recorded)
  local stats = require "typr.plus.stats"
  local ui_mod = require "typr.plus.ui"
  vim.g.typr_duration = 0
  state.config.mode = "phrases"
  require("typr.plus").next_test()
  vim.wait(100)
  local text = table.concat(state.default_lines)
  local times = {}
  for i = 1, #text do
    times[i] = i * 120
  end
  stats.record("phrases", { wpm = 50, accuracy = 98, secs = 10, text = text, timeline = times })
  lib.check("per-mode average and best", ui_mod.avg_best {} == "avg 50 · best 50", ui_mod.avg_best {})
  lib.check("ghost run stored for the text", stats.run("phrases", text) ~= nil)
  vim.g.typr_pace_wpm = 90
  sp.redraw "headerbtns"
  lib.check("header: Ghost 50 on this text", ui_text():find("Ghost 50", 1, true) ~= nil, ui_text())
  local fl = text:sub(1, 1)
  vim.api.nvim_feedkeys("i" .. (fl == "#" and "%" or "#"), "tx", false) -- refused: starts the clock
  local g0 = vim.uv.hrtime()
  vim.wait(700)
  local ghost_at = math.floor((vim.uv.hrtime() - g0) / 1e6 / 120)
  lib.check(
    "the caret replays the ghost (120 ms a letter)",
    math.abs((caret() or -9) - ghost_at) <= 1,
    (caret() or "nil") .. " vs " .. ghost_at
  )
  for _ = 1, 6 do
    local tt, tx = {}, "the cat sat on the mat"
    local t = 0
    for i = 1, #tx do
      t = t + ((tx:sub(i - 1, i):lower() == "th") and 400 or 100)
      tt[i] = t
    end
    stats.record("probe-pairs", { wpm = 40, accuracy = 100, secs = 5, text = tx, timeline = tt })
  end
  local slow = stats.slow_pairs(3)
  lib.check("slowest pair: th", slow[1] and slow[1][1] == "th", vim.inspect(slow))
  lib.check("over 300 wpm is not recorded", stats.record("probe-x", { wpm = 400, accuracy = 100, secs = 1 }) == false)

  -- drill: words packed with the weakest keys
  local keys_store = stats.load().keys
  keys_store.k, keys_store.z = { right = 5, wrong = 10 }, { right = 2, wrong = 8 }
  state.config.mode = "drill"
  require("typr.plus").next_test()
  vim.wait(100)
  local content_mod = require "typr.plus.content"
  local fkeys, fslow = content_mod.focus(state)
  local drill, hits, kz = state.default_lines[1], 0, 0
  for w in drill:gmatch "%S+" do
    if content_mod.score(w, fkeys, fslow) > 0 then
      hits = hits + 1
    end
    if w:find "[kz]" then
      kz = kz + 1
    end
  end
  lib.check("drill: every word holds a weak key or slow pair", hits == 10, drill)
  lib.check("drill: header names the keys", ui_text():find("z k", 1, true) ~= nil, ui_text())

  -- code: f picks a language, > keeps indentation
  state.config.mode = "code"
  require("typr.plus").next_test()
  vim.wait(150)
  local langs = require("typr.plus.content").code_langs()
  vim.api.nvim_feedkeys("f", "tx", false)
  vim.wait(150)
  lib.check(
    "f: code from one language",
    vim.g.typr_code_lang == langs[1] and (sp.code_src or ""):match("%." .. langs[1] .. ":%d+$") ~= nil,
    tostring(sp.code_src)
  )
  vim.api.nvim_feedkeys(">", "tx", false)
  lib.check("> keeps indentation", vim.g.typr_code_indent == true)
  local indented = false
  for _ = 1, 30 do
    if (require("typr.plus.content").code_line(state) or ""):match "^ +%S" then
      indented = true
    end
  end
  lib.check("indented lines come through", indented)
  vim.g.typr_code_lang, vim.g.typr_code_indent = nil, false

  -- the result is 2 rows taller (keyboard), and back to size for the next
  state.config.mode = "phrases"
  require("typr.plus").next_test()
  vim.wait(100)
  local h0 = vim.api.nvim_win_get_height(win)
  vim.api.nvim_feedkeys("i" .. state.default_lines[1], "tx", false)
  vim.wait(300)
  lib.check(
    "result window 4 rows taller",
    vim.api.nvim_win_get_height(win) == h0 + 4,
    vim.api.nvim_win_get_height(win) .. " vs " .. h0
  )
  vim.api.nvim_feedkeys(vim.keycode "<CR>", "tx", false)
  vim.wait(150)
  lib.check("next test: back to size", vim.api.nvim_win_get_height(win) == h0, vim.api.nvim_win_get_height(win))

  -- warm-up: steps, summary, settings restored
  vim.g.typr_warmup = { { mode = "phrases" }, { mode = "words" } }
  vim.api.nvim_feedkeys("W", "tx", false)
  vim.wait(100)
  lib.check("W: warm-up 1/2", sp.routine ~= nil and ui_text():find("warm-up 1/2", 1, true) ~= nil, ui_text())
  vim.api.nvim_feedkeys("i" .. state.default_lines[1], "tx", false)
  vim.wait(300)
  vim.api.nvim_feedkeys(vim.keycode "<CR>", "tx", false)
  vim.wait(150)
  lib.check(
    "step 2: words",
    state.config.mode == "words" and ui_text():find("warm-up 2/2", 1, true) ~= nil,
    vim.inspect { state.config.mode, sp.routine and sp.routine.i, state.finished, ui_text():match "warm%-up %d/%d" }
  )
  vim.api.nvim_feedkeys("i" .. state.default_lines[1], "tx", false)
  vim.wait(300)
  lib.check("summary after the last step", ui_text():find("warm-up done", 1, true) ~= nil, ui_text())
  vim.api.nvim_feedkeys(vim.keycode "<CR>", "tx", false)
  vim.wait(150)
  lib.check("warm-up over: settings back", sp.routine == nil and state.config.mode == "phrases")
  vim.g.typr_warmup = nil

  -- the pace only goes up on accurate tests
  local gk = "probe-accuracy"
  local gt = progress.target(gk)
  for _ = 1, 3 do
    progress.record(gk, gt + 10, 90)
  end
  lib.check("fast but sloppy: pace stays", progress.target(gk) == gt, progress.target(gk))
  local up
  for _ = 1, 3 do
    up = progress.record(gk, gt + 10, 97)
  end
  lib.check("fast and accurate: pace up", up == gt + 5, tostring(up))

  -- speed word by word
  sp.timeline = {}
  local wtext = table.concat(state.default_lines)
  for i = 1, #wtext do
    sp.timeline[i] = i * 100
  end
  local speeds, nwords = sp.word_speeds(state), select(2, wtext:gsub("%S+", ""))
  -- (a one-letter first word has no measured time: the clock starts on it)
  local one_letter_first = wtext:match "^%S%s" ~= nil
  lib.check("a speed per word", #speeds == nwords - (one_letter_first and 1 or 0), #speeds .. " vs " .. nwords)
  sp.timeline = {}

  -- stop on error off: a typo fixed with Backspace still counts
  vim.g.typr_stop_on_error = false
  state.config.mode = "phrases"
  require("typr.plus").next_test()
  vim.wait(100)
  local fixed = state.default_lines[1]
  local typo = fixed:sub(2, 2) == "x" and "z" or "x"
  vim.api.nvim_feedkeys("i" .. fixed:sub(1, 1) .. typo .. vim.keycode "<BS>" .. fixed:sub(2), "tx", false)
  vim.wait(400)
  lib.check(
    "corrected typo counted",
    state.finished and state.stats.char_stats.wrong == 1 and state.stats.accuracy < 100,
    vim.inspect { state.finished, state.stats.char_stats, state.stats.accuracy }
  )
  vim.g.typr_stop_on_error = true

  -- code blocks: 3 consecutive lines of one file, and 1 back to one line
  vim.api.nvim_feedkeys(vim.keycode "<CR>", "tx", false)
  vim.wait(100)
  state.config.mode = "code"
  require("typr.api").set_linecount(3)
  require("typr.plus").next_test()
  vim.wait(150)
  local src = sp.code_src or ""
  local file, lnum = src:match "^(.-):(%d+)$"
  local same = false
  if file then
    -- (several files can share the name: any of them)
    for _, path in
      ipairs(
        vim.list_extend(
          vim.fs.find(file, { path = vim.fn.getcwd(), type = "file", limit = math.huge }),
          (vim.fs.find(file, { path = vim.fn.stdpath "config", type = "file", limit = math.huge }))
        )
      )
    do
      local src_lines = vim.fn.readfile(path)
      local second = (src_lines[tonumber(lnum) + 1] or ""):gsub("^%s+", ""):gsub("%s%s+", " ")
      if vim.trim(state.default_lines[2] or "") == vim.trim(second) then
        same = true
      end
    end
  end
  lib.check("code: 3 consecutive lines", #state.default_lines == 3 and same, vim.inspect { src, state.default_lines })
  vim.api.nvim_feedkeys("1", "tx", false)
  vim.wait(100)
  lib.check("1: back to one line", state.linecount == 1)
  state.config.mode = "phrases"
  require("typr.plus").next_test()
  vim.wait(100)

  -- :TyprTest switches the open window to a test type
  vim.cmd "TyprTest code"
  vim.wait(150)
  lib.check(":TyprTest code", state.config.mode == "code" and vim.g.typr_duration == 0)
  vim.cmd "TyprTest sentences 30"
  vim.wait(150)
  lib.check(
    ":TyprTest sentences 30",
    state.config.mode == "phrases" and vim.g.typr_duration == 30 and ui_text():find("30s", 1, true) ~= nil
  )
  vim.cmd "TyprTest warmup"
  vim.wait(150)
  lib.check(":TyprTest warmup", sp.routine ~= nil and ui_text():find("warm-up 1/5", 1, true) ~= nil, ui_text())
  vim.cmd "TyprTest words"
  vim.wait(150)
  lib.check("another type ends the warm-up", sp.routine == nil and state.config.mode == "words")
  local warned = false
  local n2 = vim.notify
  vim.notify = function(msg, level)
    if level == vim.log.levels.WARN and msg:find("TyprTest", 1, true) then
      warned = true
    end
  end
  vim.cmd "TyprTest bogus"
  vim.notify = n2
  lib.check("unknown type: warning, nothing changes", warned and state.config.mode == "words")
  vim.cmd "TyprTest sentences"
  vim.wait(150)

  -- typr's stats file: keys with " \ ' survive a write and a read; an old
  -- broken file is repaired
  local su = require "typr.stats.utils"
  local real_path = state.config.stats_filepath
  state.config.stats_filepath = lib.TMP .. "/typrstats-escape"
  local saved_data = state.data
  su.save_str_tofile { char_times = { ['"'] = 1, ["\\"] = 2, ["'"] = 3, a = 4 }, times = 1 }
  su.restore_stats()
  lib.check(
    "stats file: \" \\ ' keys round-trip",
    state.data.char_times
      and state.data.char_times['"'] == 1
      and state.data.char_times["\\"] == 2
      and state.data.char_times["'"] == 3,
    vim.inspect(state.data)
  )
  local broken = 'return string.dump(function()return\'{"char_times":{""":1,"a":2},"times":5}\'end, true)'
  local fh = io.open(state.config.stats_filepath, "wb")
  fh:write(loadstring(broken)())
  fh:close()
  su.restore_stats()
  lib.check(
    "stats file: typr's old broken write repaired",
    state.data.times == 5 and state.data.char_times['"'] == 1,
    vim.inspect(state.data)
  )
  state.config.stats_filepath, state.data = real_path, saved_data

  -- accented text: colours per character, no half letters in key timings
  local tu = require "typr.utils"
  local chunks = tu.gen_lines_diff("café sí", "cafe")
  lib.check(
    "diff per character (é is one letter)",
    chunks[1][1] == "caf"
      and chunks[1][2] == "Added"
      and chunks[2][1] == "e"
      and chunks[2][2] == "Removed"
      and chunks[3][1] == " sí",
    vim.inspect(chunks)
  )
  state.stats.char_times = { { "\169", 10 }, { "a", 20 } }
  tu.char_times_calc()
  lib.check(
    "half-letter timings dropped",
    state.stats.char_times["\169"] == nil and state.stats.char_times.a == 20,
    vim.inspect(state.stats.char_times)
  )

  -- the new types: each gives text that fits
  local sources = require "typr.plus.sources"
  for _, kind in ipairs { "symbols", "names", "numbers" } do
    local l = sources[kind](state)
    lib.check(kind .. ": a line that fits", l and #l > 0 and vim.api.nvim_strwidth(l) < state.w_with_pad, tostring(l))
  end
  local w = sources.writing(state)
  lib.check("writing: a sentence from Markdown", w and w:match "^%u" and w:match "[%.!?]$", tostring(w))
  local pl = sources.passage(state, 4)
  lib.check("passage: 4 lines", #pl == 4 and pl[1]:sub(-1) == " " and pl[4]:sub(-1) ~= " ", vim.inspect(pl))
  lib.check(
    "shell: every line passes the secret filter",
    vim.tbl_isempty(vim.tbl_filter(sources.is_secret, sources.shell_lines()))
  )
  for _, bad_cmd in ipairs {
    "curl -H 'Authorization: Bearer abc'",
    "export GITHUB_TOKEN=x",
    "mysql -uroot -psecretpass db",
    "git clone https://x:ghp_aaaaaaaaaaaaaaaaaaaaaaaa@github.com/a/b",
    "aws configure set aws_secret_access_key AKIAABCDEFGH12345678",
    "mail someone@example.com",
    "echo 9f86d081884c7d659a2feaa0c55ad015a3bf4f1b",
  } do
    lib.check("secret filtered: " .. bad_cmd:sub(1, 20), sources.is_secret(bad_cmd))
  end
  lib.check("ordinary command kept", not sources.is_secret "git log --oneline -20")

  -- :TyprTest passage → 4 lines, back to 1 for sentences; m / <Leader>zm pick
  vim.cmd "TyprTest passage"
  vim.wait(150)
  lib.check(":TyprTest passage: 4 lines", state.linecount == 4 and #state.default_lines == 4, state.linecount)
  vim.cmd "TyprTest sentences"
  vim.wait(150)
  lib.check("back to 1 line", state.linecount == 1 and #state.default_lines == 1)
  local select = vim.ui.select
  vim.ui.select = function(items, _, cb)
    for _, it in ipairs(items) do
      if it.name == "numbers" then
        return cb(it)
      end
    end
  end
  vim.api.nvim_feedkeys("m", "tx", false)
  vim.wait(150)
  vim.ui.select = select
  lib.check(
    "m: picks a type (numbers)",
    state.config.mode == "numbers" and state.default_lines[1]:find "%d" ~= nil,
    state.default_lines[1]
  )
  lib.check("header shows the type", ui_text():find("Numbers", 1, true) ~= nil)

  -- the spanish type is gone
  lib.check("no spanish type", require("typr.plus").test_types.spanish == nil)

  -- grammar: a rule per point, gaps in (nearly) every sentence ------------
  local grammar = require "typr.plus.grammar"
  local all_sentences = require "typr.constants.sentences"
  local no_note, long_note, gapped, too_many = {}, {}, 0, {}
  for _, s in ipairs(all_sentences) do
    local n = grammar.note(s[3])
    if not n then
      no_note[s[3]] = true
    elseif vim.api.nvim_strwidth(n) > 56 then
      long_note[s[3]] = n
    end
    local set = grammar.gaps(s[1], s[3])
    if set then
      gapped = gapped + 1
      local words, prev = 0, nil
      for i = 1, #s[1] do
        if set[i] and not prev then
          words = words + 1
        end
        prev = set[i]
      end
      if words > 3 then
        too_many[#too_many + 1] = s[1]
      end
    end
  end
  lib.check("a rule for every grammar point", vim.tbl_isempty(no_note), vim.inspect(vim.tbl_keys(no_note)))
  lib.check("rules fit the row (56 columns)", vim.tbl_isempty(long_note), vim.inspect(long_note))
  lib.check("gaps in 620+ of the sentences", gapped >= 620, gapped .. " of " .. #all_sentences)
  lib.check("at most 3 gaps a sentence", #too_many == 0, vim.inspect(too_many))
  local g3 = grammar.gaps("If I had known, I would have called you.", "third conditional")
  local shown = {}
  for i = 1, #"If I had known, I would have called you." do
    shown[i] = g3 and g3[i] and "_" or ("If I had known, I would have called you."):sub(i, i)
  end
  lib.check(
    "third conditional: if, had, would hidden",
    table.concat(shown) == "__ I ___ known, I _____ have called you.",
    table.concat(shown)
  )

  -- paragraphs: 4 lines each at this width, plain ASCII, whole sentences
  local para_bad = {}
  for _, p in ipairs(require "typr.constants.paragraphs") do
    local lines, cur = 0, ""
    for w in p[1]:gmatch "%S+" do
      local try = cur == "" and w or (cur .. " " .. w)
      if #try > state.w_with_pad - 2 then
        lines, cur = lines + 1, w
      else
        cur = try
      end
    end
    if lines + 1 ~= 4 or not p[1]:match "^[%w%p ]+$" or not p[1]:match "[%.!?]$" then
      para_bad[#para_bad + 1] = p[1]:sub(1, 30)
    end
  end
  lib.check("paragraphs: 4 lines each, ASCII, end a sentence", #para_bad == 0, vim.inspect(para_bad))

  -- gaps: hidden words, the answer and the rule once it's over ------------
  local spx = require "typr.plus.shared"
  vim.g.typr_level = "all"
  vim.cmd "TyprTest gaps"
  vim.wait(150)
  local gline = state.default_lines[1]
  lib.check("gaps: mode and mask", state.config.mode == "gaps" and spx.mask and spx.mask.style == "gap")
  local words_row_text = ui_text()
  lib.check("gaps: _ where the words are hidden", words_row_text:find("__", 1, true) ~= nil, words_row_text)
  local topic_entry = spx.sentence
  local rule = grammar.note(topic_entry[3])
  lib.check(
    "gaps: level and point shown, the rule not yet",
    words_row_text:find(topic_entry[3], 1, true) ~= nil and words_row_text:find(rule, 1, true) == nil,
    words_row_text
  )
  local n_spoken = #spoken
  vim.api.nvim_feedkeys("i" .. gline, "tx", false)
  vim.wait(300)
  local gdone = ui_text()
  lib.check("gaps: finished", state.finished == true)
  lib.check("gaps: the answer shown", gdone:find(gline:sub(1, 20), 1, true) ~= nil, gdone)
  lib.check("gaps: the rule after", gdone:find(rule:sub(1, 20), 1, true) ~= nil, gdone)
  lib.check("gaps: every gap right", gdone:find("every gap right", 1, true) ~= nil, gdone)
  lib.check("voice: the sentence read after", #spoken == n_spoken + 1 and spoken[#spoken].text == gline)
  -- (a pasted-speed test says "not recorded" there instead)
  local was_outlier = spx.result.outlier
  spx.result.outlier = nil
  local third = table.concat(vim.tbl_map(function(c)
    return c[1]
  end, require("typr.plus.ui").notes()[3] or {}))
  spx.result.outlier = was_outlier
  lib.check("shadowing: say it aloud", third:find("say it aloud", 1, true) ~= nil, third)
  local gt = grammar.data().topics[topic_entry[3]]
  lib.check("grammar record: the point counted", gt and gt.n >= 1 and gt.gaps > 0 and gt.gaps_ok == gt.gaps)

  -- a wrong gap: kept as typed (not refused), back for review, x offered
  vim.api.nvim_feedkeys(vim.keycode "<CR>", "tx", false)
  vim.wait(150)
  local wline = state.default_lines[1]
  local first_gap
  for i = 1, #wline do
    if spx.mask.at[i] then
      first_gap = first_gap or i
    end
  end
  local wrong_ch = wline:sub(first_gap, first_gap) == "q" and "z" or "q"
  local typed_w = wline:sub(1, first_gap - 1) .. wrong_ch .. wline:sub(first_gap + 1)
  vim.api.nvim_feedkeys("i" .. typed_w, "tx", false)
  vim.wait(300)
  local wdone = ui_text()
  lib.check("gaps: a wrong gap letter is taken", state.finished == true, typed_w)
  lib.check("gaps: n/m letters right", wdone:find("letters right", 1, true) ~= nil, wdone)
  lib.check("gaps: back for review", vim.tbl_contains(grammar.due(), wline), vim.inspect(grammar.due()))
  lib.check("footer: x fix", wdone:find(" fix 1", 1, true) ~= nil, wdone)
  local missed = spx.missed_words[1]

  -- x: the missed word 3 times; then back to gaps
  vim.api.nvim_feedkeys("x", "tx", false)
  vim.wait(150)
  lib.check(
    "x: the missed word, 3 times",
    state.config.mode == "replay" and state.default_lines[1] == (missed .. " " .. missed .. " " .. missed),
    vim.inspect { state.config.mode, state.default_lines[1], missed }
  )
  vim.api.nvim_feedkeys("i" .. state.default_lines[1], "tx", false)
  vim.wait(300)
  vim.api.nvim_feedkeys(vim.keycode "<CR>", "tx", false)
  vim.wait(150)
  lib.check("after the replay: gaps again", state.config.mode == "gaps", state.config.mode)

  -- a gap word typed too short / too long: the rest stays aligned
  local function last_gap_end()
    local ge
    for i = 1, #state.default_lines[1] do
      if spx.mask.at[i] and not spx.mask.at[i + 1] then
        ge = ge or i
      end
    end
    return ge
  end
  vim.api.nvim_feedkeys(vim.keycode "<CR>", "tx", false)
  vim.wait(150)
  local aline, ge = state.default_lines[1], last_gap_end()
  -- short: the first gap word without its last letter, then what follows
  local short = aline:sub(1, ge - 1) .. aline:sub(ge + 1)
  vim.api.nvim_feedkeys("i" .. short, "tx", false)
  vim.wait(300)
  lib.check(
    "gaps: a short word fills ~, the rest stays right",
    state.finished and spx.result.gaps[1] == spx.result.gaps[2] - 1,
    vim.inspect { short, state.finished, spx.result and spx.result.gaps }
  )
  vim.api.nvim_feedkeys(vim.keycode "<CR>", "tx", false)
  vim.wait(150)
  aline, ge = state.default_lines[1], last_gap_end()
  local long = aline:sub(1, ge) .. "zz" .. aline:sub(ge + 1)
  vim.api.nvim_feedkeys("i" .. long, "tx", false)
  vim.wait(300)
  lib.check(
    "gaps: extra letters dropped, the word marked wrong",
    state.finished and spx.result.gaps[1] == spx.result.gaps[2] - 1,
    vim.inspect { long, state.finished, spx.result and spx.result.gaps }
  )

  -- review: a due sentence comes back (share 1 for the check; earlier
  -- tests left others due)
  grammar.data().review = { [wline] = grammar.data().review[wline] }
  grammar.review_share, grammar.review_gap = 1, 0
  vim.api.nvim_feedkeys(vim.keycode "<C-r>", "tx", false)
  vim.wait(150)
  lib.check(
    "review: the missed sentence back, marked",
    state.default_lines[1] == wline and spx.review_hit and ui_text():find("review", 1, true) ~= nil,
    vim.inspect { state.default_lines[1], wline }
  )
  vim.api.nvim_feedkeys("i" .. wline, "tx", false)
  vim.wait(300)
  local rv = grammar.data().review[wline]
  lib.check("right this time: box 2, due tomorrow", rv and rv.box == 2 and rv.due > os.date "%Y-%m-%d", vim.inspect(rv))
  grammar.review_share, grammar.review_gap = 0, 5

  -- dictation: spoken, letters hidden, everything you type taken
  vim.cmd "TyprTest dictation"
  vim.wait(150)
  local dline = state.default_lines[1]
  lib.check("dictation: the sentence spoken", spoken[#spoken].text == dline and not spoken[#spoken].slow)
  local dui = ui_text()
  lib.check(
    "dictation: no letters shown",
    dui:find(dline:sub(1, 12), 1, true) == nil and dui:find("···", 1, true) ~= nil,
    dui
  )
  vim.api.nvim_feedkeys("i" .. vim.keycode "<C-s>", "tx", false)
  vim.wait(50)
  lib.check("C-s: again, slower", spoken[#spoken].text == dline and spoken[#spoken].slow == true)
  vim.api.nvim_buf_set_lines(state.buf, row - 1, row, false, { "  " })
  vim.api.nvim_win_set_cursor(state.win, { row, state.xpad })
  vim.api.nvim_feedkeys("i" .. dline, "tx", false)
  vim.wait(300)
  local ddone = ui_text()
  lib.check("dictation: heard every word", ddone:find("heard every word", 1, true) ~= nil, ddone)
  vim.api.nvim_feedkeys("A", "tx", false)
  lib.check("A: slowly", spoken[#spoken].slow == true)
  vim.api.nvim_feedkeys("v", "tx", false)
  lib.check("v: voice off", vim.g.typr_voice == false)
  vim.api.nvim_feedkeys("v", "tx", false)

  -- steadiness: even speeds high, uneven low
  lib.check("steadiness", spx.steadiness { 60, 60, 60, 60 } == 100 and spx.steadiness { 20, 100, 20, 100 } < 50)
  lib.check("steadiness: too few words", spx.steadiness { 50, 60 } == nil)

  -- the weakest point: one never tried first
  local w1 = grammar.weakest()
  lib.check("weakest: a point not tried yet", not grammar.data().topics[w1], w1)

  -- daily plan: the weak point's sentences, a passage resizes, done is kept
  local plus = require "typr.plus"
  -- (the coach would take the step's ⏎: its own checks are elsewhere)
  vim.g.typr_coach_plan = false
  vim.g.typr_daily = { { mode = "phrases", topic = "weak" }, { mode = "passage" } }
  vim.cmd "TyprTest daily"
  vim.wait(150)
  local plan_topic = spx.routine and spx.routine.topic
  lib.check(
    "daily: step 1, the weak point",
    plan_topic and spx.sentence[3] == plan_topic and ui_text():find("daily 1/2", 1, true) ~= nil,
    vim.inspect { plan_topic, spx.sentence, ui_text():match "daily[^\n]*" }
  )
  vim.api.nvim_feedkeys("i" .. state.default_lines[1], "tx", false)
  vim.wait(300)
  vim.api.nvim_feedkeys(vim.keycode "<CR>", "tx", false)
  vim.wait(200)
  lib.check(
    "daily: step 2, a paragraph on 4 lines",
    state.config.mode == "passage" and state.linecount == 4 and #state.default_lines == 4,
    vim.inspect { state.config.mode, state.linecount }
  )
  lib.check("passage: level and kind shown", ui_text():find(spx.sentence[3], 1, true) ~= nil)
  vim.api.nvim_feedkeys("D", "tx", false) -- stop it
  vim.wait(200)
  lib.check(
    "D again: plan stopped, back to 1 line",
    spx.routine == nil and state.linecount == 1 and spx.force_topic == nil,
    vim.inspect { state.linecount, spx.force_topic }
  )
  vim.g.typr_daily = { { mode = "phrases" } }
  vim.g.typr_plan_next = "Vim keys <Leader>zk"
  plus.daily()
  vim.wait(100)
  vim.api.nvim_feedkeys("i" .. state.default_lines[1], "tx", false)
  vim.wait(300)
  lib.check(
    "daily plan done, then write one, then what comes next",
    ui_text():find("plan done", 1, true) ~= nil
      and ui_text():find("now write one", 1, true) ~= nil
      and ui_text():find("then Vim keys", 1, true) ~= nil,
    ui_text()
  )
  vim.g.typr_plan_next = nil
  local plan_topic2 = spx.result.routine_done.topic
  vim.api.nvim_feedkeys("E", "tx", false)
  vim.wait(50)
  local wc = require("typr.plus.compose").current()
  lib.check(
    "E: a write prompt on the plan's grammar point",
    wc and wc.topic == plan_topic2,
    vim.inspect { wc and wc.topic, plan_topic2 }
  )
  require("typr.plus.compose").close()
  vim.api.nvim_set_current_win(state.win)
  local _, plan_today = grammar.plans(7)
  lib.check("plan kept for today", plan_today == true)
  vim.api.nvim_feedkeys(vim.keycode "<CR>", "tx", false)
  vim.wait(150)
  vim.g.typr_daily = nil
  vim.cmd "TyprTest sentences"
  vim.wait(100)
  lib.check("sentences: the rule shown", ui_text():find(grammar.note(spx.sentence[3]):sub(1, 15), 1, true) ~= nil); -- (its own function: the test function would pass Lua's 200-local limit)
  (function()
    -- auto level: up after 15 right at B1, down after 10 mostly wrong -------
    vim.g.typr_level = "auto"
    local gdat = grammar.data()
    gdat.level, gdat.by_level = "B1", {}
    local moved
    for _ = 1, 15 do
      moved = grammar.level_result("B1", true) or moved
    end
    lib.check("auto level: B1 → B2 after 15 right", moved == "up" and gdat.level == "B2" and grammar.level() == "B2")
    moved = nil
    for _ = 1, 10 do
      moved = grammar.level_result("B2", false) or moved
    end
    lib.check("auto level: back to B1 when it goes badly", moved == "down" and gdat.level == "B1")
    lib.check(
      "a fixed level doesn't move",
      (function()
        vim.g.typr_level = "C1"
        local m
        for _ = 1, 20 do
          m = grammar.level_result("C1", true) or m
        end
        return m == nil and grammar.level() == "C1" and grammar.level_label() == "C1 only"
      end)()
    )
    vim.g.typr_level = "all"
    lib.check("all levels", grammar.level() == nil and grammar.level_label() == "all levels")

    -- accuracy first: a sloppy sentence test says so
    local ui_mod2 = require "typr.plus.ui"
    local acc_was, res_was = state.stats.accuracy, spx.result
    state.stats.accuracy, spx.result = 90, {}
    local row3 = table.concat(vim.tbl_map(function(c)
      return c[1]
    end, ui_mod2.notes()[3] or {}))
    state.stats.accuracy, spx.result = acc_was, res_was
    lib.check("under 95%: accuracy first", row3:find("accuracy first", 1, true) ~= nil, row3)

    -- speaking: the words heard are compared with the sentence -------------
    local speak = require "typr.plus.speak"
    local r1, t1, m1 =
      speak.compare("I've never seen such a beautiful sunset.", "I have never seen such a beautiful sunset")
    lib.check("compare: contractions and punctuation don't count", r1 == t1 and #m1 == 0, vim.inspect { r1, t1, m1 })
    local r2, t2, m2 = speak.compare("We thought the world was flat.", "we taught the word was flat")
    lib.check(
      "compare: thought / world missed",
      r2 == 4 and t2 == 6 and m2[1] == "thought" and m2[2] == "world",
      vim.inspect { r2, t2, m2 }
    )
    vim.cmd "TyprTest sentences"
    vim.wait(150)
    local sline = state.default_lines[1]
    vim.api.nvim_feedkeys("i" .. sline, "tx", false)
    vim.wait(300)
    local first_word = sline:match "^(%a+)"
    vim.g.typr_hear = function(expected)
      return (expected:gsub("^%a+", "Mumble"))
    end
    vim.api.nvim_feedkeys("S", "tx", false)
    vim.wait(150)
    local sui = ui_text()
    lib.check(
      "S: said n/m, the word to say again",
      sui:find("said ", 1, true) ~= nil and sui:find(first_word:lower(), 1, true) ~= nil,
      sui
    )
    lib.check("S: what was heard", sui:find("heard: Mumble", 1, true) ~= nil, sui)
    lib.check("S: the word kept to practise", (grammar.data().sounds[first_word:lower()] or 0) >= 1)
    vim.g.typr_hear = function(expected)
      return expected
    end
    vim.api.nvim_feedkeys("S", "tx", false)
    vim.wait(150)
    lib.check("S: all words right", ui_text():find("said all", 1, true) ~= nil, ui_text())
    local allui = ui_text()
    lib.check(
      "S right: no heard line, R / a offered",
      allui:find("R hear yourself", 1, true) ~= nil and allui:find("heard:", 1, true) == nil,
      allui
    )
    lib.check("footer: R you after S", allui:find(" you ", 1, true) ~= nil, allui)
    -- R plays your recording (a stand-in player: nothing is played)
    local played
    vim.g.typr_play = function(path)
      played = path or "stub"
    end
    vim.api.nvim_feedkeys("R", "tx", false)
    lib.check("R: your recording played", played ~= nil)
    -- the option: played after each S by itself
    played = nil
    vim.api.nvim_feedkeys("V", "tx", false)
    vim.api.nvim_feedkeys("S", "tx", false)
    vim.wait(100)
    lib.check("V on: played after S by itself", vim.g.typr_replay_voice == true and played ~= nil)
    vim.api.nvim_feedkeys("V", "tx", false)
    played = nil
    vim.api.nvim_feedkeys("S", "tx", false)
    vim.wait(100)
    lib.check("V off: not played", vim.g.typr_replay_voice == false and played == nil)
    vim.g.typr_play = play_none
    vim.g.typr_hear = hear_right
    -- playback chain: rumble, level, RNNoise (when its model is there),
    -- afftdn, hiss, level; fan tones notched after :TyprNoise; gate on request
    local sp_mod = require "typr.plus.speak"
    local fake_model = lib.TMP .. "/bd.rnnn"
    vim.fn.writefile({ "x" }, fake_model)
    vim.g.typr_rnnoise_model = fake_model
    local chain = sp_mod.playback_filter()
    local function has(str, part)
      return str:find(part, 1, true) ~= nil
    end
    lib.check(
      "podcast chain: rumble, level, RNNoise, EQ, air, de-ess, compress, loudness, limit",
      chain:find "^highpass=f=90,loudnorm=I=%-23" ~= nil
        and has(chain, "aresample=48000,arnndn=m=")
        and has(chain, ":mix=0.90")
        and has(chain, "afftdn=nr=12")
        and has(chain, "equalizer=f=300:t=q:w=0.8:g=-4")
        and has(chain, "equalizer=f=4000:t=q:w=1:g=2")
        and has(chain, "highshelf=f=10000:g=1.5")
        and has(chain, "deesser=")
        and has(chain, "acompressor=threshold=-18dB:ratio=2.5")
        and not has(chain, "agate=")
        and has(chain, "loudnorm=I=-16:TP=-1.5:LRA=11")
        and has(chain, "alimiter=limit=0.84")
        and vim.endswith(chain, "adelay=150:all=1")
        and not has(chain, "lowpass"), -- (the air stays: no 7.5 kHz cut)
      chain
    )
    local two = sp_mod.playback_filter {
      input_i = "-20.1",
      input_tp = "-3.2",
      input_lra = "4.5",
      input_thresh = "-30.4",
      target_offset = "0.2",
    }
    lib.check(
      "recording: the mic's own input of a multi-input device",
      has(sp_mod.level_filter(48000, 0), "[0:a]pan=mono|c0=c0,asplit")
        and not has(sp_mod.level_filter(48000, nil), "pan=")
    )
    vim.g.typr_mic_channel = 2
    lib.check("recording: typr_mic_channel (1-based) says the input", sp_mod.mic_channel() == 1)
    vim.g.typr_mic_channel = nil
    lib.check(
      "recording: 48 kHz kept, the levels from a 16 kHz voice-band branch",
      has(sp_mod.level_filter(48000), "[a]aresample=48000[rec]")
        and has(sp_mod.level_filter(48000), "[b]aresample=16000,highpass=f=200")
    )
    lib.check(
      "podcast chain: second pass, linear loudness",
      has(two, "measured_I=-20.1") and has(two, "linear=true"),
      two
    )
    vim.g.typr_rnnoise_model = lib.TMP .. "/missing.rnnn"
    lib.check("playback: no RNNoise model, the rest still runs", not has(sp_mod.playback_filter(), "arnndn"))
    vim.g.typr_rnnoise_model = fake_model
    vim.g.typr_denoise = 20
    lib.check("playback: denoise strength", has(sp_mod.playback_filter(), "afftdn=nr=20"))
    vim.g.typr_denoise = false
    lib.check(
      "playback: processing off, still leveled",
      vim.startswith(sp_mod.playback_filter(), "loudnorm=I=-16:TP=-1.5:LRA=11")
    )
    vim.g.typr_denoise = nil
    vim.g.typr_air = false
    lib.check("playback: no software air when the Scarlett's Air is on", not has(sp_mod.playback_filter(), "highshelf"))
    vim.g.typr_air = nil
    vim.g.typr_gate = true
    local gated = sp_mod.playback_filter()
    lib.check(
      "playback: the expander when asked, before the compressor",
      has(gated, "agate") and gated:find("agate=", 1, true) < gated:find("acompressor=", 1, true)
    )
    vim.g.typr_gate = nil
    vim.g.typr_rnnoise_mix = 0.8
    lib.check("playback: RNNoise strength", has(sp_mod.playback_filter(), ":mix=0.80"))
    vim.g.typr_rnnoise_mix = nil
    -- the player: mpv kept running when there is one; told to use afplay (or
    -- no mpv), it says so and playback goes the old way
    vim.g.typr_player = "afplay"
    local up
    sp_mod.player_start(function(ok)
      up = ok
    end)
    lib.check("player: afplay when asked (no mpv started)", up == false and sp_mod.mpv.proc == nil)
    vim.g.typr_player = nil
    -- the mic: the interface, not the Bluetooth headset macOS made the default
    local inputs_was, mic_was = sp_mod._inputs, sp_mod._mic
    sp_mod._inputs = {
      { index = 0, name = "E’s Beats Studio Pro", uid = "0C-53-B7-AA-FB-9B:input" },
      { index = 1, name = "Edgar’s iPhone Microphone", uid = "999AC166-17FD-4B1D-AB62-979200000003" },
      { index = 2, name = "Scarlett 4i4 USB", uid = "AppleUSBAudioEngine:Focusrite:Scarlett 4i4 USB:D8RX:1,2" },
      { index = 3, name = "Microsoft Teams Audio", uid = "MSLoopbackDriverDevice_UID" },
    }
    sp_mod._mic = nil
    lib.check(
      "mic: the interface, not the headset / phone / virtual device",
      sp_mod.mic() == "Scarlett 4i4 USB",
      sp_mod.mic()
    )
    sp_mod._inputs = { { index = 0, name = "AirPods Pro", uid = "AA-BB-CC-DD-EE-FF:input" } }
    sp_mod._mic = nil
    lib.check("mic: only a headset → the system default", sp_mod.mic() == "default", sp_mod.mic())
    vim.g.typr_mic = "MacBook Pro Microphone"
    lib.check("mic: typr_mic wins", sp_mod.mic() == "MacBook Pro Microphone")
    vim.g.typr_mic = nil
    sp_mod._inputs, sp_mod._mic = inputs_was, mic_was
    -- fan tones: a 120 Hz hum with a 240 Hz harmonic is found, plain noise is not
    math.randomseed(7)
    local hum, noise = {}, {}
    for i = 1, 32000 do
      local t = i / 16000
      local n = (math.random() - 0.5) * 600
      hum[i] = 2000 * math.sin(2 * math.pi * 120 * t) + 900 * math.sin(2 * math.pi * 240 * t) + n
      noise[i] = n
    end
    local tones = sp_mod.tones(hum)
    lib.check(
      "fan tones: 120 and 240 Hz found",
      vim.tbl_contains(tones, 120) and vim.tbl_contains(tones, 240),
      vim.inspect(tones)
    )
    lib.check("fan tones: none in plain noise", #sp_mod.tones(noise) == 0, vim.inspect(sp_mod.tones(noise)))
    sp_mod.save_tones { 120, 240 }
    lib.check(
      "fan tones: notched out of playback",
      sp_mod.playback_filter():find("bandreject=f=120", 1, true) ~= nil
        and sp_mod.playback_filter():find("bandreject=f=240", 1, true) ~= nil
    )
    sp_mod.save_tones {}
    vim.g.typr_rnnoise_model = nil
    -- the playback copy: a play asked for while it is written waits for it
    -- (never a half-written file), and it appears complete under its name
    local wav = lib.TMP .. "/rec_part.wav"
    if vim.fn.executable "ffmpeg" == 0 then
      lib.skip("playback copy: both waits get the finished file", "no ffmpeg here")
    else
      vim.fn.system {
        "ffmpeg",
        "-hide_banner",
        "-loglevel",
        "error",
        "-f",
        "lavfi",
        "-i",
        "sine=frequency=300:duration=1",
        "-ar",
        "16000",
        "-y",
        wav,
      }
      if vim.v.shell_error == 0 then
        local got = {}
        sp_mod.prepare(wav, function(f)
          got[#got + 1] = { f, vim.uv.fs_stat(f) and vim.uv.fs_stat(f).size or 0 }
        end)
        sp_mod.prepare(wav, function(f)
          got[#got + 1] = { f, vim.uv.fs_stat(f) and vim.uv.fs_stat(f).size or 0 }
        end)
        vim.wait(5000, function()
          return #got == 2
        end, 20)
        -- where the speech starts: a click and 0.8 s of quiet before it are
        -- skipped (they played as "a break"), and no word is cut
        local wav2 = lib.TMP .. "/onset.wav"
        vim.fn.system {
          "ffmpeg",
          "-hide_banner",
          "-loglevel",
          "error",
          "-f",
          "lavfi",
          "-i",
          "anoisesrc=d=3.2:c=pink:a=0.002:r=16000",
          "-f",
          "lavfi",
          "-i",
          "sine=frequency=900:duration=0.12:sample_rate=16000",
          "-f",
          "lavfi",
          "-i",
          "sine=frequency=220:duration=1.5:sample_rate=16000",
          "-filter_complex",
          "[1]volume=0.5,adelay=300:all=1[click];[2]volume=0.4,adelay=1250:all=1[speech];[0][click][speech]amix=inputs=3:normalize=0",
          "-ar",
          "16000",
          "-y",
          wav2,
        }
        -- a 48 kHz, 24-bit file is not read as 16-bit samples (it would be noise)
        local hi = lib.TMP .. "/hi.wav"
        vim.fn.system {
          "ffmpeg",
          "-hide_banner",
          "-loglevel",
          "error",
          "-f",
          "lavfi",
          "-i",
          "sine=duration=0.5:sample_rate=48000",
          "-c:a",
          "pcm_s24le",
          "-y",
          hi,
        }
        lib.check("reader: 24-bit 48 kHz refused", sp_mod.read_pcm16(hi) == nil)
        -- the replay's end is timed from the file's length (mpv says "done"
        -- when it has read the file, not when it has been heard)
        local dur = sp_mod.wav_duration(hi)
        lib.check("wav length from its header", dur and math.abs(dur - 0.5) < 0.01, dur)
        local onset = sp_mod.speech_start(wav2)
        lib.check("copy start: never after the first sound (the click at 0.3 s)", onset >= 0 and onset <= 0.3, onset)
        -- soft words, then louder ones: the soft ones stay (they were cut)
        local wav3 = lib.TMP .. "/soft.wav"
        vim.fn.system {
          "ffmpeg",
          "-hide_banner",
          "-loglevel",
          "error",
          "-f",
          "lavfi",
          "-i",
          "anoisesrc=d=3:c=pink:a=0.003:r=16000",
          "-f",
          "lavfi",
          "-i",
          "sine=frequency=200:duration=1.1:sample_rate=16000",
          "-f",
          "lavfi",
          "-i",
          "sine=frequency=220:duration=1.2:sample_rate=16000",
          "-filter_complex",
          "[1]volume=0.012,adelay=300:all=1[soft];[2]volume=0.3,adelay=1400:all=1[loud];[0][soft][loud]amix=inputs=3:normalize=0",
          "-ar",
          "16000",
          "-y",
          wav3,
        }
        local s3 = sp_mod.speech_start(wav3)
        lib.check("copy start: soft first words kept", s3 <= 0.3, s3)
        lib.check(
          "playback copy: both waits get the finished file",
          #got == 2
            and got[1][1]:find "%.loud%.wav$"
            and got[1][2] > 30000
            and got[2][2] == got[1][2]
            and not vim.uv.fs_stat(got[1][1] .. ".part"),
          vim.inspect(got)
        )
      end
    end

    -- coach: listen › speak › check; right → your recording, then the next
    local said, played2 = {}, 0
    vim.g.typr_say = function(text, slow)
      said[#said + 1] = { text = text, slow = slow }
    end
    vim.g.typr_play = function()
      played2 = played2 + 1
    end
    vim.g.typr_hear = function(expected)
      return expected
    end
    vim.g.typr_coach = true
    vim.cmd "TyprTest sentences"
    vim.wait(150)
    local hdr = ui_text()
    lib.check(
      "layout: title, rule and settings rows",
      hdr:find(" Sentences ", 1, true) ~= nil
        and hdr:find("C Coach", 1, true) ~= nil
        and hdr:find("? keys", 1, true) ~= nil,
      hdr
    )
    local cl = state.default_lines[1]
    vim.api.nvim_feedkeys("i" .. cl, "tx", false)
    vim.wait(2500, function()
      return state.default_lines[1] ~= cl
    end, 50)
    lib.check("coach: the model read it", said[1] and said[1].text == cl and not said[1].slow, vim.inspect(said))
    lib.check("coach: all right → your recording played", played2 == 1)
    lib.check("coach: then the next sentence by itself", state.default_lines[1] ~= cl and not state.finished)
    -- wrong: the model slowly, try again, 3 tries, then kept to practise
    said, played2 = {}, 0
    vim.g.typr_hear = function(expected)
      return (expected:gsub("^%a+", "Mumble"))
    end
    cl = state.default_lines[1]
    local first = cl:match "^(%a+)"
    vim.api.nvim_feedkeys("i" .. cl, "tx", false)
    vim.wait(4000, function()
      return spx.coach and spx.coach.stage == "stop"
    end, 50)
    local cui = ui_text()
    lib.check(
      "coach: 3 tries, then stops",
      spx.coach and spx.coach.stage == "stop" and spx.coach.try == 3,
      vim.inspect(spx.coach)
    )
    lib.check(
      "coach: replays slowly after a miss",
      #said == 3 and said[2].slow == true and said[3].slow == true,
      vim.inspect(said)
    )
    lib.check("coach: no playback when wrong", played2 == 0)
    lib.check(
      "coach: says what to practise",
      cui:find("KEEP PRACTISING", 1, true) ~= nil and cui:find(first:lower(), 1, true) ~= nil,
      cui
    )
    lib.check("coach: stays on the sentence", state.default_lines[1] == cl and state.finished)
    vim.api.nvim_feedkeys("C", "tx", false)
    lib.check("C: coach off, its rows gone", vim.g.typr_coach == false and spx.coach == nil)
    -- focus: the header and footer fade while typing, back after
    local ui4 = require "typr.plus.ui"
    vim.cmd "TyprTest sentences"
    vim.wait(100)
    local function header_hls()
      local hls = {}
      for _, row in ipairs(ui4.header()) do
        for _, ch in ipairs(row) do
          if ch[2] then
            hls[ch[2]] = true
          end
        end
      end
      return hls
    end
    lib.check("not typing: the header in colour", not header_hls().TyprFade)
    spx.clock_t0 = vim.uv.hrtime()
    lib.check("typing: the header faded", header_hls().TyprFade and not header_hls().PmenuSel)
    spx.clock_t0 = nil
    -- recording: a blinking dot and the time so far
    local sp5 = require "typr.plus.speak"
    sp5.rec_started = vim.uv.now() - 3200
    spx.rec_blink = false
    local lab = ui4.rec_label()
    spx.rec_blink = true
    lib.check(
      "REC: dot and time",
      vim.startswith(lab, "● REC 0:03") and vim.startswith(ui4.rec_label(), "○ REC 0:03"),
      lab
    )
    -- the action box while recording; ⏎ stops the recording
    local cl4 = state.default_lines[1]
    vim.api.nvim_feedkeys("i" .. cl4, "tx", false)
    vim.wait(300)
    local stopped = false
    local speak4 = require "typr.plus.speak"
    local rec_was, stop_was = speak4.recording, speak4.stop
    spx.speaking = "recording"
    speak4.live_levels = { -70, -60, -35, -30 }
    speak4.recording = function()
      return true
    end
    speak4.stop = function()
      stopped = true
    end
    local ms_was = speak4.recording_ms
    speak4.recording_ms = function()
      return 300 -- just started
    end
    vim.api.nvim_feedkeys(vim.keycode "<CR>", "tx", false)
    lib.check("⏎ in the first 0.8 s: ignored (a stray key, not done)", not stopped and state.default_lines[1] == cl4)
    speak4.recording_ms = function()
      return 2000
    end
    spx.redraw "stats"
    local rui = ui_text()
    lib.check(
      "recording: SAY IT NOW with REC",
      rui:find("SAY IT NOW", 1, true) ~= nil and rui:find("REC 0:", 1, true) ~= nil,
      rui
    )
    vim.api.nvim_feedkeys(vim.keycode "<CR>", "tx", false)
    lib.check("⏎ while recording: stops it (no next test)", stopped and state.default_lines[1] == cl4)
    speak4.recording, speak4.stop, speak4.recording_ms = rec_was, stop_was, ms_was
    spx.speaking = nil
    spx.redraw "stats"
    vim.g.typr_say = function(text, slow)
      spoken[#spoken + 1] = { text = text, slow = slow }
    end
    vim.g.typr_play, vim.g.typr_hear = play_none, hear_right
    -- done speaking: replayed reading by reading as if live
    local sp3 = require "typr.plus.speak"
    local function stops(levels)
      local so_far = {}
      for i, l in ipairs(levels) do
        so_far[#so_far + 1] = l
        local v = sp3.done_speaking(so_far)
        if v then
          return v, i / 10
        end
      end
      return nil
    end
    local function series(parts)
      local out = {}
      for _, p in ipairs(parts) do
        for i = 1, p[1] do
          out[#out + 1] = p[2](i)
        end
      end
      return out
    end
    -- the voice-band levels of a real recording (a fan in the room; speech
    -- until about 3.7 s, the recording ran to 12 s)
    local real = {
      0,
      0,
      0,
      0,
      0,
      -62,
      -77,
      -85,
      -19,
      -16,
      -22,
      -21,
      -22,
      -28,
      -20,
      -12,
      -17,
      -15,
      -17,
      -29,
      -18,
      -23,
      -34,
      -34,
      -44,
      -21,
      -20,
      -29,
      -31,
      -26,
      -43,
      -19,
      -30,
      -43,
      -21,
      -25,
      -38,
      -65,
      -87,
      -89,
      -87,
      -89,
      -83,
      -88,
      -87,
      -88,
      -82,
      -82,
      -86,
      -86,
      -87,
      -86,
      -86,
      -84,
      -73,
      -84,
      -87,
      -87,
      -87,
      -85,
      -85,
      -88,
      -84,
      -85,
      -87,
      -75,
      -87,
      -77,
      -80,
      -83,
      -86,
      -85,
      -70,
      -86,
      -83,
      -85,
      -81,
      -85,
      -86,
      -87,
      -87,
      -87,
      -86,
      -82,
      -86,
      -85,
      -84,
      -76,
      -87,
      -80,
      -86,
      -84,
      -84,
      -86,
      -85,
      -82,
      -74,
      -83,
      -78,
      -79,
      -81,
      -83,
      -82,
      -86,
      -87,
      -85,
      -85,
      -84,
      -85,
      -87,
      -86,
      -87,
      -86,
      -85,
      -85,
      -85,
      -84,
      -85,
      -83,
      -86,
    }
    local v1, t1 = stops(real)
    lib.check(
      "auto-stop: real recording, soon after the speech",
      v1 == "done" and t1 > 3.7 and t1 < 5,
      vim.inspect { v1, t1 }
    )
    local v2, t2 = stops(series {
      {
        8,
        function(i)
          return -60 + (i % 3) * 2
        end,
      },
      {
        30,
        function(i)
          return -45 - (i % 4) * 3
        end,
      },
      {
        30,
        function(i)
          return -60 + (i % 5) * 1.5
        end,
      },
    })
    lib.check("auto-stop: quiet mic", v2 == "done" and t2 > 3.8 and t2 < 5.5, vim.inspect { v2, t2 })
    local v3, t3 = stops(series {
      {
        5,
        function(i)
          return -40 + (i % 3) * 3
        end,
      },
      {
        25,
        function(i)
          return -28 - (i % 3) * 2
        end,
      },
      {
        30,
        function(i)
          return -40 + (i % 4) * 2
        end,
      },
    })
    lib.check("auto-stop: loud fan", v3 == "done" and t3 > 3 and t3 < 4.6, vim.inspect { v3, t3 })
    local v4, t4 = stops(series { {
      120,
      function(i)
        return -70 + (i % 7) * 2
      end,
    } })
    lib.check("auto-stop: no words, gives up at 4 s", v4 == "silent" and t4 <= 4.1, vim.inspect { v4, t4 })
    local v5, t5 = stops(series {
      {
        3,
        function()
          return -80
        end,
      },
      {
        15,
        function()
          return -20
        end,
      },
      {
        7,
        function()
          return -78
        end,
      },
      {
        15,
        function()
          return -20
        end,
      },
      {
        15,
        function()
          return -80
        end,
      },
    })
    lib.check("auto-stop: a pause mid-sentence is not the end", v5 == "done" and t5 > 4, vim.inspect { v5, t5 })

    -- writing: a prompt, the check, problems underlined, the record ---------
    vim.g.typr_check = function(text)
      local a = text:find("would of", 1, true)
      if not a then
        return {}
      end
      return { { offset = a - 1, length = 8, message = "Use would have.", replacements = { "would have" } } }
    end
    local compose = require "typr.plus.compose"
    local c = compose.open()
    vim.wait(50)
    lib.check("write: two windows, the prompt", c.info_win and vim.api.nvim_win_is_valid(c.info_win) and c.topic ~= nil)
    local info = table.concat(vim.api.nvim_buf_get_lines(c.info_buf, 0, -1, false), "\n")
    lib.check(
      "write: point, subject, rule, example",
      info:find(c.topic, 1, true)
        and info:find("About", 1, true)
        and info:find("Rule", 1, true)
        and info:find(c.example, 1, true) ~= nil,
      info
    )
    -- third conditional on purpose, with a mistake
    c.topic = "third conditional"
    vim.api.nvim_buf_set_lines(c.buf, 0, -1, false, { "If I had left earlier, I would of caught the train." })
    compose.run_check()
    vim.wait(50)
    local diags = vim.diagnostic.get(c.buf)
    info = table.concat(vim.api.nvim_buf_get_lines(c.info_buf, 0, -1, false), "\n")
    lib.check(
      "write: the problem underlined at its words",
      #diags == 1 and diags[1].col == 25 and diags[1].end_col == 33,
      vim.inspect(diags)
    )
    lib.check("write: the fix shown", info:find("would of → would have", 1, true) ~= nil, info)
    lib.check("write: the point's words found", info:find("uses the point", 1, true) ~= nil, info)
    local wtoday = grammar.data().written[os.date "%Y-%m-%d"]
    lib.check(
      "write: counted once, not clean",
      wtoday and wtoday.n == 1 and wtoday.clean == 0 and wtoday.used == 1,
      vim.inspect(wtoday)
    )
    vim.api.nvim_buf_set_lines(c.buf, 0, -1, false, { "If I had left earlier, I would have caught the train." })
    compose.run_check()
    vim.wait(50)
    info = table.concat(vim.api.nvim_buf_get_lines(c.info_buf, 0, -1, false), "\n")
    lib.check(
      "write: fixed, no problems",
      info:find("no grammar or spelling problems", 1, true) ~= nil and #vim.diagnostic.get(c.buf) == 0
    )
    lib.check("write: a re-check isn't counted again", grammar.data().written[os.date "%Y-%m-%d"].n == 1)
    vim.api.nvim_buf_set_lines(c.buf, 0, -1, false, { "I like trains." })
    compose.run_check()
    vim.wait(50)
    info = table.concat(vim.api.nvim_buf_get_lines(c.info_buf, 0, -1, false), "\n")
    lib.check("write: the point missing is said", info:find("is not there yet", 1, true) ~= nil, info)
    -- C-f: Claude's answer under the prompt (stubbed: nothing is sent)
    local asked
    vim.g.typr_ask = function(text, ctx)
      asked = { text, ctx.topic }
      return "Correct: yes.\nMore natural: I like taking the train."
    end
    compose.run_feedback()
    vim.wait(50)
    info = table.concat(vim.api.nvim_buf_get_lines(c.info_buf, 0, -1, false), "\n")
    lib.check(
      "write: C-f shows Claude's answer",
      asked and asked[1] == "I like trains." and info:find("More natural: I like taking the train.", 1, true) ~= nil,
      info
    )
    vim.g.typr_ask = nil
    local saved_key = vim.env.ANTHROPIC_API_KEY
    vim.env.ANTHROPIC_API_KEY = nil
    vim.g.typr_claude_key_cmd = nil
    local no_key
    compose.ask("x", { topic = "t", level = "B1", subject = "s" }, function(a, e)
      no_key = { a, e }
    end)
    lib.check(
      "write: no API key, nothing sent, says why",
      no_key and no_key[1] == nil and no_key[2]:find("ANTHROPIC_API_KEY", 1, true) ~= nil
    )
    vim.env.ANTHROPIC_API_KEY = saved_key
    vim.cmd.stopinsert()
    vim.api.nvim_feedkeys("q", "tx", false)
    vim.wait(50)
    lib.check("write: q closes both", compose.current() == nil and not vim.api.nvim_win_is_valid(c.info_win))
    vim.g.typr_check = nil
    vim.api.nvim_set_current_win(state.win)

    -- the learner mistakes LanguageTool misses: caught, and no false alarms
    local missed_bad = {}
    for _, t in ipairs {
      "I used to saving money.",
      "I wish I would have more time.",
      "She suggested me to take a break.",
      "He made me to wait for an hour.",
      "I have seen him yesterday.",
      "I've finished it last week.",
      "He told that he was tired.",
      "Although it was late, but we kept working.",
      "I am living here since 2015.",
    } do
      if #compose.learner_matches(t) == 0 then
        missed_bad[#missed_bad + 1] = t
      end
    end
    lib.check("learner rules: every mistake caught", #missed_bad == 0, vim.inspect(missed_bad))
    local false_alarms = {}
    for _, list in ipairs { require "typr.constants.sentences", require "typr.constants.paragraphs" } do
      for _, e in ipairs(list) do
        if #compose.learner_matches(e[1]) > 0 then
          false_alarms[#false_alarms + 1] = e[1]
        end
      end
    end
    for _, t in ipairs { "I'm used to working late.", "Prices have gone up since last year.", "I wish you would stop." } do
      if #compose.learner_matches(t) > 0 then
        false_alarms[#false_alarms + 1] = t
      end
    end
    lib.check("learner rules: no alarm on correct sentences", #false_alarms == 0, vim.inspect(false_alarms))

    -- collocations: the partner word hidden, the rest as in gaps
    vim.api.nvim_set_current_win(state.win)
    vim.cmd "TyprTest collocations"
    vim.wait(150)
    local cline = state.default_lines[1]
    lib.check(
      "collocations: a sentence, its word hidden",
      state.config.mode == "collocations"
        and spx.mask
        and spx.mask.style == "gap"
        and ui_text():find("__", 1, true) ~= nil,
      cline
    )
    vim.api.nvim_feedkeys("i" .. cline, "tx", false)
    vim.wait(300)
    lib.check("collocations: every gap right", ui_text():find("every gap right", 1, true) ~= nil, ui_text())
    local colls = require("typr.plus.content").collocations()
    local cbad = {}
    for _, e in ipairs(colls) do
      if #e[1] >= 76 or not grammar.gaps(e[1], e[3]) or not grammar.note(e[3]) then
        cbad[#cbad + 1] = e[1]
      end
    end
    lib.check("collocations: 120, each with its gap and a rule", #colls == 120 and #cbad == 0, vim.inspect(cbad))

    -- Anki cards: due reviews and weak points, the gap on the front
    local anki = require "typr.plus.anki"
    local cards = anki.pick()
    lib.check("anki: cards picked", #cards > 0 and #cards <= anki.max, #cards)
    lib.check(
      "anki: the front hides the grammar words",
      anki.front { "If I had known, I would have called you.", "B2", "third conditional" }
        == "____ I ____ known, I ____ have called you."
    )
    vim.g.typr_anki_dir = lib.TMP .. "/anki"
    local max_was = anki.max
    anki.max = 3 -- (audio takes about a second a card)
    local exported
    local say_ok = vim.fn.executable "say"
    anki.export(function(path, n, audio)
      exported = { path, n, audio }
    end)
    vim.wait(60000, function()
      return exported ~= nil
    end, 100)
    local ok_lines = exported and vim.fn.readfile(exported[1]) or {}
    lib.check(
      "anki: an import file with a header and a card per entry",
      exported and ok_lines[1] == "#separator:tab" and #ok_lines == exported[2] + 5,
      vim.inspect(exported)
    )
    anki.max = max_was
    -- with Anki open (a stand-in for AnkiConnect): only new cards are added,
    -- with their audio
    local calls, connect_was = {}, anki.connect
    anki.connect = function(action, params, cb)
      calls[#calls + 1] = action
      if action == "canAddNotes" then
        local r = {}
        for i = 1, #params.notes do
          r[i] = i ~= 1 -- the first is already in the deck
        end
        return cb(r)
      elseif action == "addNotes" then
        calls.added = #params.notes
        return cb(vim.tbl_map(function()
          return 1
        end, params.notes))
      end
      cb(true)
    end
    local pushed
    anki.push(anki.last_cards, function(added, already)
      pushed = { added, already }
    end)
    anki.connect = connect_was
    lib.check(
      "anki: new cards straight into Anki, the old one skipped",
      pushed and pushed[1] == #anki.last_cards - 1 and pushed[2] == 1 and calls.added == #anki.last_cards - 1,
      vim.inspect { pushed, calls }
    )
    if say_ok == 1 then
      lib.check("anki: audio for every card (macOS)", exported and exported[3] == exported[2], vim.inspect(exported))
    end
  end)()

  do
    -- gaps: another right word counts (might / could / may)
    lib.check("also right: could for might", grammar.also_right("modals of deduction", "might", "could"))
    lib.check("not right: must for might", not grammar.also_right("modals of deduction", "might", "must"))
    lib.check("no alternatives in collocations", not grammar.also_right("make / do", "make", "do"))
    local function gap_test(text, word, typed)
      vim.cmd "TyprTest gaps"
      vim.wait(100)
      state.default_lines = { text }
      local a = text:find(word, 1, true)
      spx.mask = { style = "gap", at = {} }
      for i = a, a + #word - 1 do
        spx.mask.at[i] = true
      end
      spx.sentences = { { entry = { text, "B2", "modals of deduction" }, from = 1, to = #text } }
      require("typr.utils").set_emptylines()
      vim.api.nvim_win_set_cursor(state.win, { state.words_row + 1, state.xpad })
      vim.api.nvim_feedkeys("i" .. text:sub(1, a - 1) .. typed .. text:sub(a + #word), "tx", false)
      vim.wait(300)
      return state.finished and spx.result and spx.result.gaps, ui_text()
    end
    local g1, u1 = gap_test("It might be a problem with the network.", "might", "could")
    lib.check("gaps: could for might, same length: right", g1 and g1[1] == g1[2], vim.inspect(g1))
    lib.check("gaps: says it was also right", u1:find("could ✓ (or might)", 1, true) ~= nil, u1)
    local g2 = gap_test("It might be a problem with the network.", "might", "may")
    lib.check("gaps: may for might, shorter: right", g2 and g2[1] == g2[2], vim.inspect(g2))
    local g3 = gap_test("She may be at home by now.", "may", "could")
    lib.check("gaps: could for may, longer: right", g3 and g3[1] == g3[2], vim.inspect(g3))
    local g4 = gap_test("She may be at home by now.", "may", "must")
    lib.check("gaps: must for may: still wrong", g4 and g4[1] < g4[2], vim.inspect(g4))
  end

  -- typing outside the tests, from the config's tracker file
  vim.g.typr_real_file = lib.TMP .. "/typing_real.json"
  local rf = io.open(vim.g.typr_real_file, "w")
  rf:write(vim.json.encode { days = { [os.date "%Y-%m-%d"] = { chars = 3000, ms = 60000 } } })
  rf:close()
  local rw = require("typr.plus.stats").real_wpm(7)
  lib.check("real typing: 3000 characters in a minute = 600 wpm", rw == 600, tostring(rw))

  -- ? lists every key; any key closes it
  vim.api.nvim_feedkeys("?", "tx", false)
  vim.wait(100)
  local hbuf = vim.api.nvim_get_current_buf()
  local htext = table.concat(vim.api.nvim_buf_get_lines(hbuf, 0, -1, false), "\n")
  lib.check(
    "? shows the keys",
    vim.bo[hbuf].filetype == "typrhelp" and htext:find("stop on error", 1, true) ~= nil,
    htext
  )
  vim.api.nvim_feedkeys("x", "tx", false)
  vim.wait(150)
  lib.check("any key closes the help", vim.bo[vim.api.nvim_get_current_buf()].filetype == "typr")

  -- the progress panel
  vim.cmd "TyprProgress"
  vim.wait(100)
  local pbuf = vim.api.nvim_get_current_buf()
  local ptext = table.concat(vim.api.nvim_buf_get_lines(pbuf, 0, -1, false), "\n")
  lib.check(
    "progress panel: modes, pairs, keyboard",
    vim.bo[pbuf].filetype == "typrprogress"
      and ptext:find("Last 3 weeks", 1, true)
      and ptext:find("→", 1, true)
      and ptext:find("Sentences", 1, true)
      and ptext:find("th ", 1, true)
      and ptext:find("q w e r t", 1, true) ~= nil,
    ptext
  )
  lib.check(
    "progress panel: this week, real typing, grammar, written, spoken",
    ptext:find("This week", 1, true)
      and ptext:find("600 wpm in your own writing", 1, true)
      and ptext:find("points practised", 1, true)
      and ptext:find("Written", 1, true)
      and ptext:find("Spoken", 1, true)
      and ptext:find("Say again", 1, true) ~= nil,
    ptext
  )
  vim.api.nvim_feedkeys("q", "x", false)
  vim.wait(100)
  lib.check("q closes the panel", vim.bo[vim.api.nvim_get_current_buf()].filetype == "typr")

  vim.api.nvim_feedkeys("q", "x", false)
  vim.wait(200)
  lib.check("guicursor restored after close", vim.o.guicursor == guicursor_before, vim.o.guicursor)
  lib.check("q closes the test", not vim.api.nvim_win_is_valid(win))
  lib.check("state reset after close", state.buf == nil)

  ok, err = pcall(vim.cmd, "TyprStats")
  lib.check(":TyprStats runs", ok, err)
  vim.wait(300)
  local sbuf = vim.api.nvim_get_current_buf()
  lib.check("stats buffer", vim.bo[sbuf].filetype == "typrstats", vim.bo[sbuf].filetype)
  local exred = vim.api.nvim_get_hl(0, { name = "ExRed" })
  lib.check("volt colours built from the scheme", exred.fg ~= nil, vim.inspect(exred))
  vim.api.nvim_feedkeys("q", "x", false)
  vim.wait(200)
  lib.check("q closes the stats", vim.bo[vim.api.nvim_get_current_buf()].filetype ~= "typrstats")

  -- a key opens typr straight into a test type
  vim.cmd "TyprTest drill"
  vim.wait(300)
  lib.check(
    ":TyprTest drill opens typr in drill mode",
    state.buf and vim.api.nvim_buf_is_valid(state.buf) and state.config.mode == "drill",
    state.config.mode
  )
  vim.cmd "stopinsert"
  vim.api.nvim_feedkeys("q", "x", false)
  vim.wait(150)

  lib.check("no errors", #errors == 0, table.concat(errors, " | "))
  vim.notify = notify
end)
