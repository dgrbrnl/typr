-- The typr window: typr's header (Symbols / Numbers / Random / Phrases /
-- Lines), seconds counter, result box and key list are replaced.
--   header   title (type, level, grammar point), the rule, the settings keys
--   coach    in the result rows: listen › speak › check, what to do now
--   live     time (or time left), WPM and misses, redrawn on every key
--   result   WPM, accuracy, time, your average and best in this mode; under
--            it a keyboard with this test's misses (yellow 1, red 2+), the
--            letters missed, the slowest pairs, a raised pace / new ghost
--            best, the warm-up summary
--   footer   the keys that apply now, today's tests against the daily goal
--            and the streak
-- The see-through backdrop becomes solid and covers the whole editor.
local S = require "typr.plus.shared"
local M = {}

local function length_label()
  local d = S.duration()
  return d and (d .. "s") or "1 text"
end

local topic_modes = { phrases = true, gaps = true, dictation = true, collocations = true, passage = true }
local spoken_modes = { phrases = true, gaps = true, dictation = true, collocations = true }

-- The top three rows (in the place of typr's boxed button row):
--   title     the test type as a tab, the level and grammar point (or the
--             file, the drill's keys ...), and on the right a review mark,
--             the warm-up / plan step, or a hint
--   rule      the grammar rule in full (in gaps / dictation once it's over:
--             before, it would give the answer away)
--   settings  the keys that change this type, quiet: on in green
local function key_hint(line, k, label, on)
  line[#line + 1] = { k, "ExBlue" }
  line[#line + 1] = { " " .. label .. "   ", on and "ExGreen" or "CommentFg" }
end

local function width(chunks)
  local w = 0
  for _, ch in ipairs(chunks) do
    if ch[1] ~= "_pad_" then
      w = w + vim.api.nvim_strwidth(ch[1])
    end
  end
  return w
end

local function fit(text, room, keep_end)
  if vim.api.nvim_strwidth(text) <= room then
    return text
  end
  if keep_end then
    return "…" .. vim.fn.strcharpart(text, vim.fn.strchars(text) - room + 1)
  end
  return vim.fn.strcharpart(text, 0, room - 1) .. "…"
end

local mode_titles = {
  phrases = "Sentences",
  gaps = "Gaps",
  dictation = "Dictation",
  collocations = "Collocations",
  words = "Words",
  drill = "Drill",
  code = "Code",
  passage = "Paragraph",
  replay = "Missed words",
}

function M.header()
  local state, pace = S.state(), require "typr.plus.pace"
  local c = state.config
  local W = state.w_with_pad
  local names = require("typr.plus.content").names
  local title = mode_titles[c.mode] or names[c.mode] or c.mode

  -- title row
  local line = { { " " .. title .. " ", "PmenuSel" }, { "  " } }
  local s = S.sentence
  local right, right_hl
  if topic_modes[c.mode] and s then
    line[#line + 1] = { s[2], "ExBlue" }
    line[#line + 1] = { " · " .. s[3], "ExLightGrey" }
    local lvl = vim.g.typr_level
    if c.mode ~= "passage" and lvl and lvl ~= "auto" then
      line[#line + 1] = { "  (" .. require("typr.plus.grammar").level_label() .. ")", "CommentFg" }
    end
    if S.review_hit then
      right, right_hl = "↻ review", "ExYellow"
    end
  elseif c.mode == "code" or c.mode == "writing" then
    right = S.code_src
  elseif c.mode == "drill" then
    local keys, slow = require("typr.plus.content").focus(state)
    line[#line + 1] = {
      (#keys + #slow > 0)
          and ("weak: " .. table.concat(vim.list_extend(vim.list_slice(keys, 1, 4), vim.list_slice(slow, 1, 3)), " "))
        or "no weak keys yet",
      "CommentFg",
    }
  end
  if S.routine then
    right = ("%s %d/%d"):format(S.routine.kind == "daily" and "daily" or "warm-up", S.routine.i, #S.routine.steps)
    right_hl = "ExYellow"
  end
  line[#line + 1] = { "_pad_" }
  if right then
    local room = W - width(line) - 1
    if room >= 6 then
      line[#line + 1] = { fit(right, room, not S.routine), right_hl or "CommentFg" }
    end
  end
  local rows = { require("volt.ui").hpad(line, W) }

  -- rule row
  local rule = {}
  local note = s and topic_modes[c.mode] and c.mode ~= "passage" and require("typr.plus.grammar").note(s[3])
  local hidden = (c.mode == "gaps" or c.mode == "dictation" or c.mode == "collocations") and not state.finished
  if note and not hidden then
    rule = { { "  " .. fit(note, W - 3), state.finished and "ExGreen" or "ExLightGrey" } }
  elseif note then
    rule = {
      {
        c.mode == "dictation" and "  listen and type what you hear · C-s hear it again"
          or "  type the whole sentence: the missing words too",
        "CommentFg",
      },
    }
  elseif S.routine and S.force_topic then
    rule = { { "  today's point: " .. S.force_topic, "CommentFg" } }
  end
  rows[2] = rule

  -- settings row
  local set, voice = { { "  " } }, require "typr.plus.voice"
  local paced = pace.on()
  if c.mode == "words" then
    key_hint(set, "n", "Num", c.numbers)
    key_hint(set, "c", "Caps", vim.g.typr_capitals)
    key_hint(set, "s", "Sym", c.symbols)
  elseif c.mode == "code" then
    key_hint(set, "f", vim.g.typr_code_lang or "all", true)
    key_hint(set, ">", "Indent", vim.g.typr_code_indent)
  end
  key_hint(set, "t", pace.label(), paced)
  if not (c.mode == "gaps" or c.mode == "dictation" or c.mode == "collocations") then
    key_hint(set, "e", "Stop", vim.g.typr_stop_on_error)
  end
  if c.mode == "phrases" then
    key_hint(set, "w", "Weak keys", vim.g.typr_weak_keys)
  end
  if spoken_modes[c.mode] then
    key_hint(set, "C", "Coach", vim.g.typr_coach)
    key_hint(set, "v", "Voice", voice.on())
  end
  if not S.routine then
    key_hint(set, "l", length_label(), true)
  end
  set[#set + 1] = { "_pad_" }
  set[#set + 1] = { "? keys", "CommentFg" }
  rows[3] = require("volt.ui").hpad(set, W)
  return M.typing() and M.fade(rows) or rows
end

-- (the row under the settings: left empty, the text comes next)
function M.topic()
  return { {} }
end

local function centered(state, chunks)
  local w = 0
  for _, ch in ipairs(chunks) do
    w = w + vim.api.nvim_strwidth(ch[1])
  end
  table.insert(chunks, 1, { string.rep(" ", math.max(0, math.floor((state.w_with_pad - w) / 2))) })
  return chunks
end

-- Letters missed this test (typed wrong, or refused), most first.
function M.missed()
  local count = {}
  for c, n in pairs(S.acc.wrong) do
    count[c] = (count[c] or 0) + n
  end
  for c, n in pairs(S.miss.by) do
    count[c] = (count[c] or 0) + n
  end
  local list = {}
  for c, n in pairs(count) do
    list[#list + 1] = { c, n }
  end
  table.sort(list, function(a, b)
    return a[2] > b[2] or (a[2] == b[2] and a[1] < b[1])
  end)
  return list
end

-- This mode's average and best (typr_plus stats), typr's overall ones while
-- the mode has no tests yet.
function M.avg_best(data)
  local m = require("typr.plus.stats").load().modes[S.mode_key()]
  if m and m.tests > 0 then
    return ("avg %d · best %d"):format(math.floor(m.sum_wpm / m.tests + 0.5), m.best)
  end
  return ("avg %d · best %d"):format((data.wpm or {}).avg or 0, (data.wpm or {}).max or 0)
end

-- At most 10 blocks: a long text's word speeds averaged in groups.
function M.speed_line()
  local sp = S.result and S.result.speeds
  if not sp or #sp < 2 then
    return ""
  end
  local n = 10
  if #sp > n then
    local out = {}
    for i = 1, n do
      local a, b = math.floor((i - 1) * #sp / n) + 1, math.floor(i * #sp / n)
      local sum = 0
      for k = a, b do
        sum = sum + sp[k]
      end
      out[i] = sum / (b - a + 1)
    end
    sp = out
  end
  return "  " .. S.sparkline(sp)
end

-- What goes beside the keyboard, one list of chunks per row.
-- Coach's three rows: the steps (the one now lit), what to do, and a hint.
local coach_steps = { "listen", "speak", "check" }
local coach_order = { listen = 1, again = 1, speak = 2, check = 3, good = 4, done = 4, stop = 4, error = 4 }

function M.coach_rows(room)
  local c, sp = S.coach, S.spoken
  local now = coach_order[c.stage] or 1
  local row1 = {}
  for i, st in ipairs(coach_steps) do
    local hl = i < now and "ExGreen" or i == now and "ExBlue" or "CommentFg"
    row1[#row1 + 1] = { (i < now and "✓ " or (i .. " ")) .. st, hl }
    row1[#row1 + 1] = { i < #coach_steps and "  ›  " or "", "CommentFg" }
  end
  row1[#row1 + 1] = { ("      try %d/%d"):format(c.try, require("typr.plus").coach_tries), "CommentFg" }
  local row2, row3 = {}, {}
  local missed = (sp and sp.missed) or {}
  if c.stage == "listen" then
    row2 = { { "♪ listen to the model…", "ExBlue" } }
  elseif c.stage == "again" then
    row2 = { { "♪ once more, slowly: listen to ", "ExYellow" } }
    for i = 1, math.min(#missed, 4) do
      row2[#row2 + 1] = { missed[i] .. " ", "ExRed" }
    end
  elseif c.stage == "speak" then
    row2 = { { "● your turn: say the sentence", "ExRed" }, { "  (it stops when you go quiet)", "CommentFg" } }
  elseif c.stage == "check" then
    row2 = { { "checking what you said…", "CommentFg" } }
  elseif c.stage == "good" or c.stage == "done" then
    row2 = {
      { ("✓ all %d words right"):format(sp and sp.total or 0), "ExGreen" },
      { c.stage == "good" and "  ♪ that's you" or "  next sentence…", "CommentFg" },
    }
  elseif c.stage == "stop" then
    row2 = { { "kept to practise: ", "ExYellow" } }
    for i = 1, math.min(#missed, 5) do
      row2[#row2 + 1] = { missed[i] .. " ", "ExRed" }
    end
    row3 = {
      { "⏎", "ExBlue" },
      { " next · ", "CommentFg" },
      { "S", "ExBlue" },
      { " try again · ", "CommentFg" },
      { "A", "ExBlue" },
      { " hear it slowly", "CommentFg" },
    }
  elseif c.stage == "error" then
    row2 = { { (sp and sp.err) or "nothing heard", "ExYellow" } }
    row3 = { { "S", "ExBlue" }, { " try by hand · ", "CommentFg" }, { "C", "ExBlue" }, { " coach off", "CommentFg" } }
  end
  if #row3 == 0 and sp and sp.heard and sp.right and sp.right < sp.total then
    row3 = { { "heard: ", "CommentFg" }, { vim.fn.strcharpart(sp.heard, 0, room - 8), "ExBlue" } }
  end
  return { row1, row2, row3 }
end

function M.notes(room)
  room = room or (S.state().w_with_pad - 34)
  if S.coach then
    return M.coach_rows(room)
  end
  local res, out = S.result or {}, {}
  local missed = M.missed()
  if #missed == 0 then
    out[1] = { { "no misses", "ExGreen" } }
  else
    out[1] = { { "missed", "CommentFg" } }
    for i = 1, math.min(#missed, 7) do
      out[1][#out[1] + 1] = { " " .. (missed[i][1] == " " and "␣" or missed[i][1]), "ExRed" }
      out[1][#out[1] + 1] = { "×" .. missed[i][2], "CommentFg" }
    end
  end
  local mode = S.state().config.mode
  -- S: saying the sentence takes rows 2 and 3
  if S.speaking or S.spoken then
    local sp = S.spoken
    if S.speaking == "recording" then
      out[2] = { { "● recording · say the sentence", "ExRed" }, { " · S to stop", "CommentFg" } }
    elseif S.speaking then
      out[2] = { { "writing down what you said…", "CommentFg" } }
    elseif sp.err then
      out[2] = { { sp.err, "ExYellow" } }
    else
      out[2] = sp.right == sp.total and { { ("said all %d words ✓"):format(sp.total), "ExGreen" } }
        or { { ("said %d/%d"):format(sp.right, sp.total), "ExYellow" }, { " · again: ", "CommentFg" } }
      for i = 1, math.min(#sp.missed, 4) do
        out[2][#out[2] + 1] = { sp.missed[i] .. " ", "ExRed" }
      end
      if sp.right < sp.total then
        -- what whisper wrote down, to see where it went another way
        local heard = sp.heard
        if vim.api.nvim_strwidth(heard) > room - 8 then
          heard = vim.fn.strcharpart(heard, 0, room - 9) .. "…"
        end
        out[3] = { { "heard: ", "CommentFg" }, { heard, "ExBlue" } }
      else
        out[3] = {
          { "R", "ExBlue" },
          { " hear yourself · ", "CommentFg" },
          { "a", "ExBlue" },
          { " the model", "CommentFg" },
          { vim.g.typr_replay_voice and "  (auto: V)" or "", "CommentFg" },
        }
      end
    end
    return out
  end
  if res.gaps and res.gaps[2] > 0 then
    local ok_, all = res.gaps[1], res.gaps[2]
    out[2] = ok_ == all and { { "every gap right ✓", "ExGreen" } }
      or { { "gaps ", "CommentFg" }, { ("%d/%d"):format(ok_, all), "ExYellow" }, { " letters right", "CommentFg" } }
    -- another right word for a gap: say it was right, and what the sentence had
    for i, a in ipairs(S.accepted) do
      if i <= 2 then
        out[2][#out[2] + 1] = { ("  %s ✓ (or %s)"):format(a[2], a[1]), "ExGreen" }
      end
    end
  elseif mode == "dictation" then
    out[2] = #S.missed_words == 0 and { { "heard every word ✓", "ExGreen" } } or { { "misheard ", "CommentFg" } }
    for i = 1, math.min(#S.missed_words, 4) do
      out[2][#out[2] + 1] = { S.missed_words[i] .. " ", "ExRed" }
    end
  elseif res.slow and #res.slow > 0 then
    out[2] = { { "slow  ", "CommentFg" } }
    for _, p in ipairs(res.slow) do
      out[2][#out[2] + 1] = { p[1], "ExYellow" }
      out[2][#out[2] + 1] = { (" %dms  "):format(p[2]), "CommentFg" }
    end
  end
  local third = {}
  if res.routine_done then
    local r = res.routine_done
    if r.kind == "daily" then
      -- the last skill of the day: writing
      third = {
        { ("plan done · %d wpm · %d%%"):format(r.wpm, r.acc), "ExGreen" },
        { "  now write one: ", "CommentFg" },
        { "E", "ExBlue" },
      }
    else
      third = { { ("warm-up done · %d tests · %d wpm · %d%%"):format(r.n, r.wpm, r.acc), "ExGreen" } }
    end
  elseif res.ghost_beaten then
    third = { { "new best on this text", "ExGreen" } }
  elseif res.raised then
    third = { { "pace ↑ " .. res.raised, "ExYellow" } }
  elseif res.outlier then
    third = { { "not recorded (over 300 wpm)", "CommentFg" } }
  elseif res.level_moved then
    local lvl = require("typr.plus.grammar").data().level
    third = res.level_moved == "up" and { { "level up: " .. lvl .. " ↑", "ExGreen" } }
      or { { "back to " .. lvl .. " for now", "ExYellow" } }
  elseif (res.reviews or 0) > 0 then
    third = { { "↻ back for review soon", "ExYellow" } }
  elseif
    S.state().stats.accuracy
    and S.state().stats.accuracy < 95
    and not ({ gaps = 1, dictation = 1, collocations = 1 })[mode]
  then
    -- speed only grows on accurate typing
    third = { { "accuracy first: ", "ExYellow" }, { "slow down until 95%+", "CommentFg" } }
  elseif S.routine and S.routine.kind == "daily" and S.force_topic and mode == "phrases" then
    -- in the plan: speaking is a step, not a hint
    third = { { "plan: say it now with ", "ExBlue" }, { "S", "ExBlue" }, { ", then ⏎", "CommentFg" } }
  elseif topic_modes[mode] and mode ~= "passage" then
    third = { { "now say it aloud: ", "ExBlue" }, { "S", "ExBlue" }, { " checks you · a hear", "CommentFg" } }
  end
  out[3] = third
  return out
end

-- Focus ----------------------------------------------------------------------

-- Fade: while you type, everything but the text and the live line steps
-- back (the header and the footer in a colour between the comments and the
-- background); it comes back when the text is done.
function M.highlights()
  local fg, bg = S.hl("Comment", "fg"), S.hl("Normal", "bg")
  vim.api.nvim_set_hl(0, "TyprFade", { fg = S.mix(fg, bg, 0.45) })
  local accent = S.hl("Function", "fg") or S.hl("Title", "fg")
  vim.api.nvim_set_hl(0, "TyprAction", { fg = S.hl("Normal", "fg"), bg = S.mix(accent, bg, 0.22), bold = true })
  vim.api.nvim_set_hl(0, "TyprActionRec", {
    fg = S.hl("Normal", "fg"),
    bg = S.mix(S.hl("DiagnosticError", "fg") or accent, bg, 0.25),
    bold = true,
  })
  vim.api.nvim_set_hl(0, "TyprActionOk", {
    fg = S.hl("Normal", "fg"),
    bg = S.mix(S.hl("DiagnosticOk", "fg") or accent, bg, 0.22),
    bold = true,
  })
end

function M.typing()
  local state = S.state()
  return S.clock_t0 ~= nil and not state.finished
end

-- The same rows in the fade colour.
local function fade(rows)
  local out = {}
  for i, row in ipairs(rows) do
    out[i] = {}
    for j, ch in ipairs(row) do
      out[i][j] = ch[1] == "_pad_" and ch or { ch[1], "TyprFade" }
    end
  end
  return out
end
M.fade = fade

-- Equalizer: the last levels while recording, as bars scaled between the
-- room and your loudest so far (the voice band, every 0.1 s).
local bars = { "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█" }
function M.meter(levels, n)
  n = n or 24
  levels = levels or {}
  if #levels == 0 then
    return string.rep("▁", n)
  end
  local lo, hi = math.huge, -math.huge
  for _, l in ipairs(levels) do
    lo, hi = math.min(lo, l), math.max(hi, l)
  end
  hi = math.max(hi, lo + 20)
  local out = {}
  for i = #levels - n + 1, #levels do
    local l = levels[i]
    if not l then
      out[#out + 1] = "▁"
    else
      local k = math.floor((l - lo) / (hi - lo) * 7 + 1.5)
      out[#out + 1] = bars[math.max(1, math.min(8, k))]
    end
  end
  return table.concat(out)
end

-- The action box: what to do now, large, in the place of the result box
-- while the coach (or S) is at work. { text chunks }, box highlight.
function M.action()
  local c, sp = S.coach, S.spoken
  local speak = require "typr.plus.speak"
  local stage = c and c.stage or (S.speaking == "recording" and "speak") or (S.speaking and "check") or nil
  local missed = (sp and sp.missed) or {}
  local function words(list, k)
    return table.concat(vim.list_slice(list, 1, k), " · ")
  end
  if stage == "listen" then
    return { { "  ♪  LISTEN" }, { "   the model reads the sentence" }, { "_pad_" }, { "⏎ skip  " } }, "TyprAction"
  elseif stage == "again" then
    return {
      { "  ♪  LISTEN AGAIN, SLOWLY" },
      { #missed > 0 and ("   " .. words(missed, 3)) or "" },
      { "_pad_" },
      { "⏎ skip  " },
    },
      "TyprAction"
  elseif stage == "speak" then
    return {
      { "  ●  SAY IT NOW   " },
      { M.meter(speak.live_levels, 22) },
      { "_pad_" },
      { "⏎ done  " },
    },
      "TyprActionRec"
  elseif stage == "check" then
    return { { "  …  CHECKING WHAT YOU SAID" }, { "_pad_" } }, "TyprAction"
  elseif stage == "good" then
    return { { ("  ✓  ALL %d WORDS RIGHT"):format(sp and sp.total or 0) }, { "   ♪ that's you" }, { "_pad_" } },
      "TyprActionOk"
  elseif stage == "done" then
    return { { "  ✓  ALL RIGHT" }, { "   next sentence…" }, { "_pad_" } }, "TyprActionOk"
  elseif stage == "stop" then
    return {
      { "  ↻  KEEP PRACTISING" },
      { #missed > 0 and ("   " .. words(missed, 4)) or "" },
      { "_pad_" },
      { "⏎ next  S again  " },
    },
      "TyprAction"
  elseif stage == "error" then
    return { { "  !  " .. ((sp and sp.err) or "nothing heard") }, { "_pad_" }, { "S try again  " } }, "TyprAction"
  end
end

-- The result while the coach works: the action box on top, then the steps,
-- the detail (what was heard), and the test's numbers in one quiet line.
function M.focus_rows()
  local state = S.state()
  local st, data = state.stats, state.data or {}
  local inner = state.w - (state.xpad * 2) - 4
  local voltui = require "volt.ui"
  local chunks, hl = M.action()
  for _, ch in ipairs(chunks) do
    if ch[1] ~= "_pad_" then
      ch[2] = hl
    end
  end
  table.insert(chunks, 1, { "", hl })
  local padded = voltui.hpad(chunks, inner + 4)
  for _, ch in ipairs(padded) do
    ch[2] = hl -- (the padding in the box colour too)
  end
  local band = { { string.rep(" ", inner + 4), hl } }
  local lines = { band, padded, band }
  local rows = S.coach and M.coach_rows(state.w_with_pad - 8) or M.notes(state.w_with_pad - 8)
  -- (row 2 of the coach rows says the same as the box: keep the steps and the detail)
  lines[4] = vim.list_extend({ { "  " } }, rows[1] or {})
  lines[5] = vim.list_extend({ { "  " } }, rows[3] or {})
  lines[6] = {
    { "  " },
    { ("%d wpm · %d%% · %ss"):format(st.wpm or 0, st.accuracy or 0, state.secs or 0), "CommentFg" },
    { (S.result and S.result.steady) and (" · steady " .. S.result.steady .. "%") or "", "CommentFg" },
    { "   " .. M.avg_best(data), "CommentFg" },
  }
  return lines
end

function M.stats()
  local state = S.state()
  local st = state.stats
  -- the coach (or S) at work: the action in front, the numbers small
  if state.finished and (S.coach or S.speaking) then
    return M.focus_rows()
  end
  if not state.finished then
    if not S.clock_t0 then
      return { {}, {} }
    end
    local elapsed, d = S.elapsed(), S.duration()
    local time = d and (math.max(0, math.ceil(d - elapsed)) .. "s left") or (math.floor(elapsed) .. "s")
    local wpm = math.floor(S.correct_so_far(state) / 5 / (math.max(elapsed, 1) / 60))
    local misses = S.miss.total + #S.corrected(state)
    for _, n in pairs(S.acc.wrong) do
      misses = misses + n
    end
    misses = misses + S.wrong_now(state)
    return {
      centered(state, {
        { time, "CommentFg" },
        { "    " },
        { tostring(wpm), "ExGreen" },
        { " wpm", "CommentFg" },
        { "    " },
        { tostring(misses), misses > 0 and "ExRed" or "CommentFg" },
        { misses == 1 and " miss" or " misses", "CommentFg" },
      }),
    }
  end

  local voltui = require "volt.ui"
  local data = state.data or {}
  local inner = state.w - (state.xpad * 2) - 4
  local box = {
    { " WPM ", "PmenuSel" },
    { " " .. st.wpm .. " ", "Visual" },
    { "  Accuracy " },
    { st.accuracy .. "%", st.accuracy >= 95 and "ExGreen" or "ExYellow" },
    { "   " .. state.secs .. "s" },
    -- speed word by word: where it dipped; how even it was
    { M.speed_line(), "ExBlue" },
    { (S.result and S.result.steady) and (" steady " .. S.result.steady .. "%") or "", "CommentFg" },
    { "_pad_" },
    { M.avg_best(data), "CommentFg" },
  }
  local lines = { voltui.hpad(box, inner) }
  voltui.border(lines)

  -- three rows: a keyboard with this test's misses, and notes beside it
  local per_key = {}
  for _, m in ipairs(M.missed()) do
    local k = m[1]:lower()
    per_key[k] = (per_key[k] or 0) + m[2]
  end
  -- no misses, no keyboard: the notes get the whole width
  if next(per_key) == nil then
    local notes = M.notes(state.w_with_pad - 8)
    for r = 1, 3 do -- (always three rows: a row left out keeps its old text)
      local row = { { "  " } }
      vim.list_extend(row, notes[r] or {})
      lines[#lines + 1] = row
    end
    return lines
  end
  local notes = M.notes()
  for r, keys in ipairs { "qwertyuiop", "asdfghjkl", "zxcvbnm" } do
    local row = { { string.rep(" ", 1 + r) } }
    for i = 1, #keys do
      local k = keys:sub(i, i)
      local n = per_key[k] or 0
      row[#row + 1] = { k, n >= 2 and "ExRed" or n == 1 and "ExYellow" or "CommentFg" }
      row[#row + 1] = { " " }
    end
    row[#row + 1] = { string.rep(" ", 3 + 2 * (#"qwertyuiop" - #keys) - (r - 1)) }
    vim.list_extend(row, notes[r] or {})
    lines[#lines + 1] = row
  end
  return lines
end

local function key(line, k, what)
  line[#line + 1] = { " " .. k .. " ", "Visual" }
  line[#line + 1] = { " " .. what .. "   ", "CommentFg" }
end

function M.mappings()
  local state, progress = S.state(), require "typr.plus.progress"
  local line = {}
  if state.finished then
    key(line, "⏎", "next")
  else
    key(line, "Esc ?", "keys")
    key(line, "⏎", "new")
  end
  key(line, "r", "retry")
  if state.finished and #S.missed_words > 0 then
    key(line, "x", "fix " .. math.min(#S.missed_words, 8))
  end
  if S.coach then
    key(line, "C", "coach off")
  elseif state.finished and topic_modes[state.config.mode] then
    if S.spoken and S.spoken.total then
      key(line, "R", "you") -- hear your recording
    else
      key(line, "S", "say")
    end
  end
  key(line, "q", "quit")
  line[#line + 1] = { "_pad_" }
  local today, streak = progress.daily()
  local goal = progress.goal()
  -- past the goal the count alone reads better than 104/5
  local right = {
    {
      today >= goal and ("today %d"):format(today) or ("today %d/%d"):format(today, goal),
      today >= goal and "ExGreen" or "CommentFg",
    },
  }
  if today >= goal then
    right[#right + 1] = { " ✓", "ExGreen" }
  end
  if streak > 0 then
    right[#right + 1] = { (" · %d-day streak"):format(streak), "CommentFg" }
  end
  -- the streak goes first when the keys need the room
  local function chunks_width(chunks)
    local w = 0
    for _, ch in ipairs(chunks) do
      if ch[1] ~= "_pad_" then
        w = w + vim.api.nvim_strwidth(ch[1])
      end
    end
    return w
  end
  if chunks_width(line) + chunks_width(right) > state.w_with_pad and #right > 1 then
    right[#right] = nil
  end
  vim.list_extend(line, right)
  local rows = { require("volt.ui").hpad(line, state.w_with_pad) }
  return M.typing() and M.fade(rows) or rows
end

-- typr's backdrop is 80% see-through and leaves the last two rows; make it
-- solid, a little darker than the editor, down to the command line.
function M.solid_backdrop(state)
  local bg = S.hl("Normal", "bg")
  if bg then
    vim.api.nvim_set_hl(0, "TyprBackdrop", { bg = S.mix(bg, 0, 0.7) })
  end
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    local c = vim.api.nvim_win_get_config(w)
    if w ~= state.win and c.relative ~= "" and not c.focusable and c.width == vim.o.columns then
      vim.wo[w].winblend = 0
      vim.wo[w].winhighlight = "Normal:TyprBackdrop"
      vim.api.nvim_win_set_config(
        w,
        { relative = "editor", row = 0, col = 0, width = vim.o.columns, height = vim.o.lines - vim.o.cmdheight }
      )
    end
  end
end

return M
