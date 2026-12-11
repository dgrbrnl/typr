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
local grammar = require "typr.plus.grammar"
local voice = require "typr.plus.voice"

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
-- D: the daily plan, about 6 minutes; "weak" = the grammar point to work on
-- (never tried, or the lowest score), chosen when the plan starts. After the
-- weak point's sentence it asks you to say it (S); at the end E writes one
-- sentence of your own on the same point.
M.daily_steps = {
  { mode = "drill" },
  { mode = "phrases", topic = "weak" },
  { mode = "gaps", topic = "weak" },
  { mode = "gaps", topic = "weak" },
  { mode = "dictation" },
  { mode = "passage" },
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
  S.force_topic = step.topic == "weak" and S.routine and S.routine.topic or nil
  -- a passage needs its 4 lines, everything else one
  local lines = (content.type_of(step.mode) or {}).lines or 1
  if state.linecount ~= lines then
    if state.buf then
      S.resize = lines -- next_test resizes
    else
      state.linecount = lines
    end
  end
end

-- A warm-up or plan is over (or stopped): the settings from before it.
local function end_routine(state)
  local r = S.routine
  if not r then
    return
  end
  state.config.mode, vim.g.typr_duration = r.saved.mode, r.saved.duration
  if state.linecount ~= r.saved.lines then
    S.resize = r.saved.lines
  end
  S.routine, S.force_topic = nil, nil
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
  S.text_done(state)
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
  S.text_done(state)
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
  if vim.g.typr_level == nil then
    vim.g.typr_level = "auto"
  end
  vim.api.nvim_set_hl(0, "TyprGap", { link = "DiagnosticWarn", default = true })
end

-- start_timer(): the first key of a test (once per test); the pace caret
-- and a timed test start with the clock.
function M.on_clock_start(state)
  S.clock_t0 = vim.uv.hrtime()
  pace.go(state)
  timed_start(state)
  -- typing: the header and footer fade (lua/typr/plus/ui.lua)
  S.redraw "headerbtns"
  S.redraw "mappings"
end

-- reset_vars(): a new test.
function M.on_reset(state)
  pace.stop(state)
  timed_stop()
  state.clock_started = false
  S.miss.total, S.miss.by, S.miss.at = 0, {}, {}
  S.revealed, S.done, S.missed_words, S.say_slow, S.last_wrong = false, {}, {}, nil, nil
  S.overflow, S.accepted = {}, {}
  S.spoken = nil
  if S.speaking then
    require("typr.plus.speak").stop()
  end
  M.coach_cancel()
  voice.stop()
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
    S.text_done(state)
    S.settle_typos(state)
    S.acc_add(state)
  end
  pace.stop(state)
  timed_stop()
  state.finished = true
  return true
end

-- on_finish(), after: the result is 2 rows taller (the keyboard rows).
local spoken = { phrases = true, gaps = true, dictation = true, collocations = true }

-- The text on screen, read aloud (a: hear it, A: slowly).
function M.say(slow)
  local state = require "typr.state"
  if state.default_lines then
    voice.say(table.concat(state.default_lines), slow)
  end
end

function M.after_finish(state)
  -- gaps / dictation: the answer, before typr scores (same right / wrong)
  S.reveal(state)
  -- coach: listen, speak, check, again; else shadowing: hear it, say it
  if spoken[state.config.mode] and not S.duration() then
    if M.coach_on() then
      vim.schedule(M.coach_start)
    elseif voice.on() then
      M.say()
    end
  end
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
  res.steady = S.steadiness(res.speeds)
  -- the grammar record: each sentence typed to the end, and review boxes
  local gaps, gaps_ok, reviews = 0, 0, 0
  local mode = state.config.mode
  for _, d in ipairs(S.done) do
    grammar.record(d.entry, d)
    -- gaps and dictation move the auto level
    if mode == "gaps" or mode == "dictation" or mode == "collocations" then
      res.level_moved = grammar.level_result(d.entry[2], not d.wrong) or res.level_moved
    end
    gaps, gaps_ok = gaps + d.gaps, gaps_ok + d.gaps_ok
    if d.wrong then
      reviews = reviews + 1
    end
  end
  if state.config.mode == "gaps" or state.config.mode == "collocations" then
    res.gaps = { gaps_ok, gaps }
  end
  res.reviews = reviews
  local recorded = stats.record(key, {
    wpm = st.wpm,
    accuracy = st.accuracy,
    secs = state.secs,
    right = S.acc.right,
    wrong = wrong,
    timeline = not S.duration() and S.timeline or nil,
    steady = res.steady,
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
      res.routine_done.kind = r.kind
      res.routine_done.topic = r.topic
      if r.kind == "daily" then
        grammar.plan_done()
      end
    end
  end
  S.result = res
  stats.save()
  S.redraw "headerbtns"
  S.redraw "stats"
  S.redraw "mappings"
end

-- A new text at any time (also mid-test), in insert mode. how.retry: the
-- same text, and a warm-up stays on its step.
function M.next_test(how)
  how = how or {}
  local state, utils, api = require "typr.state", require "typr.utils", require "typr.api"
  -- after the missed-words replay: back to the test type from before
  if S.replay and state.config.mode == "replay" and state.finished and not how.retry and not how.replay then
    state.config.mode, vim.g.typr_duration = S.replay.back, S.replay.duration
    S.replay = nil
  end
  -- a warm-up or plan: the next step after a finished test; after the
  -- last, back to the settings from before
  local r = S.routine
  if r and state.finished and not how.retry and not how.replay then
    if r.i < #r.steps then
      r.i = r.i + 1
      apply_step(state, r.steps[r.i])
    else
      end_routine(state)
    end
  end
  -- a step with another line count (passage): typr resizes and starts it
  if S.resize then
    local lines = S.resize
    S.resize = nil
    if state.finished then
      state.h = state.h - S.extra_h - 2 -- the result rows
      S.extra_h = 0
    end
    state.reset_vars()
    api.set_linecount(lines)
    vim.api.nvim_win_set_cursor(state.win, { state.words_row + 1, state.xpad })
    pace.arm(state)
    vim.cmd.startinsert()
    return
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

-- Start a routine (warm-up, daily plan), or stop the one running.
local function routine(kind, steps)
  local state = require "typr.state"
  if S.routine then
    local was = S.routine.kind
    end_routine(state)
    if was == kind then
      return M.next_test { retry = true } -- (not a step change)
    end
  end
  S.routine = {
    kind = kind,
    steps = steps,
    i = 1,
    results = {},
    saved = { mode = state.config.mode, duration = vim.g.typr_duration, lines = state.linecount },
    topic = kind == "daily" and grammar.weakest(grammar.level()) or nil,
  }
  apply_step(state, steps[1])
  M.next_test { retry = true }
end

function M.warmup()
  routine("warmup", vim.g.typr_warmup or M.warmup_steps)
end

function M.daily()
  routine("daily", vim.g.typr_daily or M.daily_steps)
end

-- S after a sentence: say it; whisper writes down what it heard, and the
-- words heard right show under the result. S again stops the recording.
function M.speak()
  local state, speak = require "typr.state", require "typr.plus.speak"
  if speak.recording() then
    return speak.stop()
  end
  if S.coach then
    -- by hand from here: the coach steps aside
    S.coach_gen = (S.coach_gen or 0) + 1
    S.coach = nil
  end
  if not state.finished or not state.default_lines then
    return vim.notify("typr: finish the sentence first, then S to say it", vim.log.levels.INFO)
  end
  voice.stop() -- (not recording the computer's own voice)
  S.spoken, S.speaking = nil, "recording"
  S.redraw "stats"
  S.redraw "mappings"
  vim.schedule(function()
    M.rec_indicator()
  end)
  speak.start(table.concat(state.default_lines), function(r)
    S.spoken, S.speaking = r, nil
    if r.total then
      grammar.record_spoken(r.right, r.total, r.missed)
      stats.save()
      -- the option: hear yourself right away (R does it any time)
      if vim.g.typr_replay_voice then
        speak.play_back()
      end
    end
    S.redraw "stats"
    S.redraw "mappings"
  end, function(phase)
    S.speaking = phase
    S.redraw "stats"
  end)
end

-- Coach (C) ----------------------------------------------------------------
-- After each sentence, by itself: (1) the model reads it, (2) you say it
-- (recorded until you go quiet), (3) whisper checks it. All words right:
-- your recording plays back, then the next sentence. Not all: the words to
-- say again, the model slowly, and another try (3 at most); then the words
-- are kept to practise and ⏎ moves on.
--   vim.g.typr_coach        on / off (C); the daily plan's sentences use it
--   vim.g.typr_coach_next   false: stay on the sentence after a right one
M.coach_tries = 3

function M.coach_on()
  if vim.g.typr_coach then
    return true
  end
  -- the plan's speaking step (vim.g.typr_coach_plan = false: not there)
  return vim.g.typr_coach_plan ~= false and S.routine ~= nil and S.routine.kind == "daily" and S.force_topic ~= nil
end

local function coach_live(gen)
  local state = require "typr.state"
  return S.coach and S.coach.gen == gen and state.finished
end

local function coach_redraw()
  S.redraw "stats"
  S.redraw "mappings"
end

local coach_listen -- (forward)

-- While recording: the "● REC 0:03" in the action box blinks and counts,
-- twice a second (a light timer; it stops with the recording).
local rec_timer
local function rec_indicator()
  if rec_timer then
    return
  end
  rec_timer = vim.uv.new_timer()
  rec_timer:start(
    500,
    500,
    vim.schedule_wrap(function()
      if not require("typr.plus.speak").recording() then
        if rec_timer then
          rec_timer:stop()
          rec_timer:close()
          rec_timer = nil
        end
        return
      end
      S.rec_blink = not S.rec_blink
      S.redraw "stats"
    end)
  )
end
M.rec_indicator = rec_indicator

local function coach_speak(gen)
  if not coach_live(gen) then
    return
  end
  local state, speak = require "typr.state", require "typr.plus.speak"
  S.coach.stage = "speak"
  S.spoken = nil
  coach_redraw()
  vim.schedule(rec_indicator)
  speak.start(table.concat(state.default_lines), function(r)
    if not coach_live(gen) then
      return
    end
    S.spoken, S.speaking = r, nil
    if not r.total then
      S.coach.stage = "error"
      return coach_redraw()
    end
    grammar.record_spoken(r.right, r.total, r.missed)
    stats.save()
    if r.right == r.total then
      -- right: hear yourself, then the next sentence
      S.coach.stage = "good"
      coach_redraw()
      speak.play_back(function()
        if not coach_live(gen) then
          return
        end
        S.coach.stage = "done"
        coach_redraw()
        if vim.g.typr_coach_next ~= false then
          vim.defer_fn(function()
            if coach_live(gen) then
              M.next_test()
            end
          end, 700)
        end
      end)
    elseif S.coach.try < M.coach_tries then
      -- not yet: the model slowly, then again
      S.coach.try = S.coach.try + 1
      S.coach.stage = "again"
      coach_redraw()
      coach_listen(gen, true)
    else
      S.coach.stage = "stop"
      coach_redraw()
    end
  end, function(phase)
    if coach_live(gen) then
      S.speaking = phase
      S.coach.stage = phase == "writing" and "check" or S.coach.stage
      coach_redraw()
    end
  end)
end

coach_listen = function(gen, slow)
  local state = require "typr.state"
  if not coach_live(gen) then
    return
  end
  if not slow then
    S.coach.stage = "listen"
  end
  coach_redraw()
  -- (a short pause first: the typing has just stopped)
  vim.defer_fn(function()
    if not coach_live(gen) then
      return
    end
    local said = voice.say(table.concat(state.default_lines), slow, function()
      coach_speak(gen)
    end)
    if not said then
      coach_speak(gen) -- nothing can speak: straight to your turn
    end
  end, slow and 400 or 250)
end

function M.coach_start()
  local state = require "typr.state"
  if not state.finished or not state.default_lines then
    return
  end
  S.coach_gen = (S.coach_gen or 0) + 1
  S.coach = { gen = S.coach_gen, stage = "listen", try = 1 }
  coach_listen(S.coach_gen, false)
end

function M.coach_cancel()
  S.coach_gen = (S.coach_gen or 0) + 1
  if S.coach then
    S.coach = nil
    voice.stop()
    local speak = require "typr.plus.speak"
    if speak.recording() then
      speak.stop()
    end
    speak.stop_playback()
  end
end

-- C: coach on / off (on with a finished sentence: starts right away).
function M.toggle_coach()
  local state = require "typr.state"
  vim.g.typr_coach = not vim.g.typr_coach
  if vim.g.typr_coach and state.finished and spoken[state.config.mode] then
    M.coach_start()
  elseif not vim.g.typr_coach then
    M.coach_cancel()
  end
  S.redraw "headerbtns"
  coach_redraw()
end

-- ⏎: the next step, whatever is going on — recording: done (stop now);
-- the model reading for the coach: skip to your turn; else the next test.
function M.enter()
  local speak = require "typr.plus.speak"
  if speak.recording() then
    -- (not in the first 0.8 s: a key meant for something else, not "done")
    if (speak.recording_ms() or 0) < 800 then
      return
    end
    return speak.stop()
  end
  local c = S.coach
  if c and (c.stage == "listen" or c.stage == "again") then
    voice.stop()
    return coach_speak(c.gen)
  end
  if c and (c.stage == "check" or c.stage == "good") then
    return -- (a moment: whisper is writing, or your recording is playing)
  end
  M.next_test()
end

-- opts.topic: write on that grammar point first.
function M.write(opts)
  require("typr.plus.compose").open(opts)
end

-- E after the daily plan: write one sentence on its grammar point.
function M.write_plan()
  local done = S.result and S.result.routine_done
  M.write { topic = done and done.topic or nil }
end

-- x: type the words missed in the test just done, 3 times each.
function M.replay()
  local state = require "typr.state"
  local words = vim.list_slice(S.missed_words, 1, 8)
  if #words == 0 then
    vim.notify("typr: no missed words in this test", vim.log.levels.INFO)
    return
  end
  if state.config.mode ~= "replay" then
    S.replay = { back = state.config.mode, duration = vim.g.typr_duration }
  end
  S.replay.words = words
  state.config.mode = "replay"
  vim.g.typr_duration = 0
  M.next_test { replay = true }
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
  if S.routine and mode ~= "warmup" and mode ~= "daily" and mode ~= "write" then
    S.routine, S.force_topic = nil, nil -- another test type ends a warm-up
  end
  S.replay = nil
  if mode == "write" then
    return M.write()
  end
  if mode == "warmup" or mode == "daily" then
    if not open then
      state.linecount = 1
      require("typr").open()
    end
    if S.routine and S.routine.kind == mode then
      return -- already running
    end
    if mode == "daily" then
      M.daily()
    else
      M.warmup()
    end
    return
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
  { "Test", "⏎  next step: new text · recording: done · listening: skip      q  quit" },
  { "", "C-r  new text    r  retry this text    i  keep typing" },
  { "", "Esc  leave insert mode to use the keys below" },
  { "Type", "p  sentences/gaps/dictation/words/drill/code    m  every type (menu)" },
  { "", "D  daily plan (E after it: write one)    W  warm-up    l  15 / 30 / 60 s" },
  { "Learn", "a  hear it    A  slowly    S  say it (whisper checks)    v  voice on/off" },
  { "", "R  hear your own recording    V  play it after each S on/off" },
  { "Coach", "C  after each sentence: listen, say it, check; again until right" },
  { "", "x  retype the words you missed    C-s  (typing) hear again, slower" },
  { "", "<Leader>ze / :TyprTest write  write your own sentence (LanguageTool)" },
  { "", ":TyprTest collocations  word partners    :TyprAnki  cards for your phone" },
  { "Words", "n  numbers    c  capitals    s  symbols" },
  { "Code", "f  language    >  indentation" },
  { "Help", "e  stop on error    t  pace caret on/off    T  auto / fixed pace" },
  { "", "w  weak-key focus    g  level: all / B1 / B2 / C1  (sentences)" },
  { "Keys", "<Leader>zy zg zh za  sentences / gaps / dictation / paragraph" },
  { "", "<Leader>zw zd zc zm  words / drill / code / menu    <Leader>zD  daily plan" },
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
      -- gaps, dictation: what you type is the answer, never refused (stop
      -- on error or not); a word typed too short or too long stays aligned
      if S.mask then
        local _, _, _, at = S.expected_char(state)
        local instead = at and S.align(state, at, vim.v.char)
        if instead then
          vim.v.char = instead
        end
        return
      end
      -- stop on error: refuse a wrong key, count it, flash the wanted letter
      if not vim.g.typr_stop_on_error then
        return
      end
      local want, row, col, idx = S.expected_char(state)
      if not want or vim.v.char == want then
        return
      end
      vim.v.char = ""
      S.miss.total = S.miss.total + 1
      S.miss.by[want] = (S.miss.by[want] or 0) + 1
      S.miss.at[idx] = true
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
  -- the replay player (mpv, kept running while typr is open) goes with it
  vim.api.nvim_create_autocmd("BufWipeout", {
    buffer = buf,
    once = true,
    callback = function()
      require("typr.plus.speak").player_quit()
    end,
  })

  pace.highlights()
  ui.highlights()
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
    vim.g.typr_level = grammar.next_level_setting()
    if state.config.mode == "phrases" then
      M.next_test()
    else
      S.redraw "topic"
    end
  end, "Sentences: level auto / B1 / B2 / C1 / all")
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
  map("D", M.daily, "Daily plan (again: stop)")
  map("x", M.replay, "Retype the words you missed")
  map("S", M.speak, "Say the sentence (S again: stop)")
  map("R", function()
    voice.stop()
    if not require("typr.plus.speak").play_back() then
      vim.notify("typr: nothing recorded yet: S after a sentence", vim.log.levels.INFO)
    end
  end, "Hear your own recording")
  map("C", M.toggle_coach, "Coach: listen, say it, check, again")
  map("V", function()
    vim.g.typr_replay_voice = not vim.g.typr_replay_voice
    vim.notify("typr: play your recording after S " .. (vim.g.typr_replay_voice and "on" or "off"), vim.log.levels.INFO)
    S.redraw "stats"
  end, "Play your recording after each S: on / off")
  map("E", M.write_plan, "Write a sentence (after the daily plan: on its grammar point)")
  map("a", function()
    M.say()
  end, "Hear the text")
  map("A", function()
    M.say(true)
  end, "Hear the text slowly")
  map("v", function()
    vim.g.typr_voice = not voice.on()
    if not voice.on() then
      voice.stop()
    end
    header()
  end, "Read aloud after each sentence")
  -- while typing: hear it again, every other time slower
  vim.keymap.set("i", "<C-s>", function()
    S.say_slow = not S.say_slow
    M.say(S.say_slow)
  end, { buffer = buf, desc = "Hear the text again (then slower)" })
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
  map("<CR>", M.enter, "Next test (recording: done; the model reading: skip)")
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
