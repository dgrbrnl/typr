-- The typr window: typr's header (Symbols / Numbers / Random / Phrases /
-- Lines), seconds counter, result box and key list are replaced.
--   header   the settings of the mode on screen with their keys (green = on)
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

local function chip(line, key, label, on)
  line[#line + 1] = { " " .. key .. " ", "Visual" }
  line[#line + 1] = { " " .. label .. " ", on and "ExGreen" or "CommentFg" }
end

local function length_label()
  local d = S.duration()
  return d and (d .. "s") or "1 text"
end

-- (hidden during a warm-up, which sets the length itself: room for its counter)
local function length_chip(line)
  if not S.routine then
    chip(line, "l", length_label(), true)
  end
end

local topic_modes = { phrases = true, gaps = true, dictation = true, collocations = true, passage = true }

-- The row between the header and the text: the level and grammar point of
-- the sentence (a paragraph: its kind), "review" when it came back, the
-- level filter (g); the grammar rule in sentences mode, and in gaps /
-- dictation once the test is over (before, it would give the answer away).
function M.topic()
  local state = S.state()
  local s = S.sentence
  if not topic_modes[state.config.mode] or not s then
    return { {} }
  end
  local line = { { "  " }, { s[2], "ExBlue" }, { " · " .. s[3], "CommentFg" } }
  if S.review_hit then
    line[#line + 1] = { "  ↻ review", "ExYellow" }
  end
  -- a fixed level says so (auto would only repeat the level at the start)
  local lvl = vim.g.typr_level
  if state.config.mode ~= "passage" and lvl and lvl ~= "auto" then
    line[#line + 1] = { "  (" .. require("typr.plus.grammar").level_label() .. ")", "CommentFg" }
  end
  local note = state.config.mode ~= "passage" and require("typr.plus.grammar").note(s[3])
  if note and (state.config.mode == "phrases" or state.finished) then
    local used = 0
    for _, ch in ipairs(line) do
      used = used + vim.api.nvim_strwidth(ch[1])
    end
    local room = state.w_with_pad - used - 3
    if room >= 12 then
      if vim.api.nvim_strwidth(note) > room then
        note = vim.fn.strcharpart(note, 0, room - 1) .. "…"
      end
      line[#line + 1] = { "   " .. note, state.finished and "ExGreen" or "ExLightGrey" }
    end
  end
  return { line }
end

function M.header()
  local state, pace = S.state(), require "typr.plus.pace"
  local c, line = state.config, {}
  local inner = state.w - (state.xpad * 2) - 4
  local paced = pace.on()
  local right
  local voice = require "typr.plus.voice"
  if c.mode == "phrases" then
    chip(line, "p", "Sentences", true)
    chip(line, "t", pace.label(), paced)
    chip(line, "e", "Stop", vim.g.typr_stop_on_error)
    chip(line, "w", "Weak keys", vim.g.typr_weak_keys)
    chip(line, "v", "Voice", voice.on())
    length_chip(line)
  elseif c.mode == "gaps" or c.mode == "dictation" or c.mode == "collocations" then
    local names = { gaps = "Gaps", dictation = "Dictation", collocations = "Collocations" }
    chip(line, c.mode == "collocations" and "m" or "p", names[c.mode], true)
    chip(line, "t", pace.label(), paced)
    chip(line, "v", "Voice", voice.on())
    length_chip(line)
    -- (no stop on error here: what you type is the answer)
    right = c.mode == "dictation" and "C-s hear again" or "type the whole sentence"
  elseif c.mode == "code" then
    chip(line, "p", "Code", true)
    chip(line, "f", vim.g.typr_code_lang or "all", true)
    chip(line, ">", "Indent", vim.g.typr_code_indent)
    chip(line, "t", pace.label(), paced)
    chip(line, "e", "Stop", vim.g.typr_stop_on_error)
    length_chip(line)
    right = S.code_src
  elseif c.mode == "drill" then
    chip(line, "p", "Drill", true)
    chip(line, "t", pace.label(), paced)
    chip(line, "e", "Stop", vim.g.typr_stop_on_error)
    length_chip(line)
    local keys, slow = require("typr.plus.content").focus(state)
    right = (#keys + #slow > 0)
        and table.concat(vim.list_extend(vim.list_slice(keys, 1, 4), vim.list_slice(slow, 1, 3)), " ")
      or "no weak keys yet"
  elseif c.mode ~= "words" then
    -- the other types (symbols, shell, names, numbers, passage, writing)
    chip(line, "m", require("typr.plus.content").names[c.mode] or c.mode, true)
    chip(line, "t", pace.label(), paced)
    chip(line, "e", "Stop", vim.g.typr_stop_on_error)
    length_chip(line)
    if c.mode == "writing" then
      right = S.code_src
    end
  else
    chip(line, "p", "Words", true)
    chip(line, "n", "Num", c.numbers)
    chip(line, "c", "Caps", vim.g.typr_capitals)
    chip(line, "s", "Sym", c.symbols)
    chip(line, "t", pace.label(), paced)
    chip(line, "e", "Stop", vim.g.typr_stop_on_error)
    length_chip(line)
  end
  if S.routine then
    right = ("%s %d/%d"):format(S.routine.kind == "daily" and "daily" or "warm-up", S.routine.i, #S.routine.steps)
    if S.force_topic then
      right = right .. " · " .. S.force_topic
    end
  end
  line[#line + 1] = { "_pad_" }
  if right then
    local used = 0
    for _, ch in ipairs(line) do
      if ch[1] ~= "_pad_" then
        used = used + vim.api.nvim_strwidth(ch[1])
      end
    end
    local room = inner - used - 1
    if room >= 6 then
      if vim.api.nvim_strwidth(right) > room then
        -- a file path keeps its end; a routine its step count
        right = S.routine and (vim.fn.strcharpart(right, 0, room - 1) .. "…") or ("…" .. right:sub(-(room - 1)))
      end
      line[#line + 1] = { right, S.routine and "ExYellow" or "CommentFg" }
    end
  end
  local lines = { require("volt.ui").hpad(line, inner) }
  require("volt.ui").border(lines)
  return lines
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
function M.notes()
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
        local room = S.state().w_with_pad - 34 -- (beside the keyboard rows)
        local heard = sp.heard
        if vim.api.nvim_strwidth(heard) > room then
          heard = vim.fn.strcharpart(heard, 0, room - 1) .. "…"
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

function M.stats()
  local state = S.state()
  local st = state.stats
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
  if state.finished and topic_modes[state.config.mode] then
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
  local function width(chunks)
    local w = 0
    for _, ch in ipairs(chunks) do
      if ch[1] ~= "_pad_" then
        w = w + vim.api.nvim_strwidth(ch[1])
      end
    end
    return w
  end
  if width(line) + width(right) > state.w_with_pad and #right > 1 then
    right[#right] = nil
  end
  vim.list_extend(line, right)
  return { require("volt.ui").hpad(line, state.w_with_pad) }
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
