-- :TyprProgress / <Leader>zp — typr_plus's own record in one float:
-- per mode tests, average, best, the last 10 results and the auto pace
-- target; today against the goal and the streak; the weakest keys and
-- slowest letter pairs; all-time misses on a keyboard. (typr's own history
-- stays in :TyprStats.)
local S = require "typr.plus.shared"
local M = {}

local sparkline = S.sparkline

local function mode_name(key)
  local mode, dur = key:match "^([%w_]+)@?(%d*)s?$"
  local names = require("typr.plus.content").names
  return (names[mode] or mode or key) .. (dur ~= "" and dur and (" " .. dur .. "s") or "")
end

-- Lines plus highlight ranges, built a segment at a time.
local function builder()
  local b = { lines = {}, hls = {} }
  function b.line(segs)
    local text, col = "", 0
    for _, seg in ipairs(segs or {}) do
      text = text .. seg[1]
      if seg[2] then
        b.hls[#b.hls + 1] = { #b.lines, col, col + #seg[1], seg[2] }
      end
      col = col + #seg[1]
    end
    b.lines[#b.lines + 1] = text
  end
  return b
end

function M.render()
  local stats, progress = require "typr.plus.stats", require "typr.plus.progress"
  local data = stats.load()
  local b = builder()
  b.line { { "  Typing progress", "Title" } }
  b.line()
  b.line { { "  Mode            Tests   Avg  Best   Last 10      Pace  Steady", "Comment" } }
  local keys = vim.tbl_keys(data.modes)
  table.sort(keys, function(x, y)
    return data.modes[x].tests > data.modes[y].tests
  end)
  local any = false
  for _, key in ipairs(keys) do
    local m = data.modes[key]
    if m.tests > 0 then
      any = true
      local recent = vim.tbl_map(function(r)
        return r.wpm
      end, vim.list_slice(m.recent, math.max(1, #m.recent - 9)))
      -- steadiness: the average of the recent tests that have one
      local st_sum, st_n = 0, 0
      for _, r in ipairs(m.recent) do
        if r.steady then
          st_sum, st_n = st_sum + r.steady, st_n + 1
        end
      end
      b.line {
        { ("  %-15s %5d %5d %5d   "):format(mode_name(key), m.tests, math.floor(m.sum_wpm / m.tests + 0.5), m.best) },
        { ("%-10s"):format(sparkline(recent)), "DiagnosticInfo" },
        { m.target and ("   %4d↑"):format(m.target) or "         ", "DiagnosticWarn" },
        { st_n > 0 and ("   %3d%%"):format(math.floor(st_sum / st_n + 0.5)) or "", "Comment" },
      }
    end
  end
  if not any then
    b.line { { "  no tests yet: <Leader>zy", "Comment" } }
  end
  b.line()

  -- the trend: average WPM per day, last 3 weeks (· = no test that day)
  local days = stats.daily_wpm(21)
  local first, last
  for _, v in ipairs(days) do
    if v then
      first = first or v
      last = v
    end
  end
  if first then
    b.line {
      { "  Last 3 weeks   ", "Comment" },
      { sparkline(days), "DiagnosticInfo" },
      { ("   %d → %d wpm"):format(first, last), last >= first and "DiagnosticOk" or "DiagnosticWarn" },
    }
  else
    b.line { { "  Last 3 weeks   no tests yet", "Comment" } }
  end

  local today, streak = progress.daily()
  local goal = progress.goal()
  b.line {
    { "  Today " },
    { ("%d/%d"):format(today, goal), today >= goal and "DiagnosticOk" or "Normal" },
    { today >= goal and " ✓" or "", "DiagnosticOk" },
    { streak > 0 and (" · %d-day streak"):format(streak) or "", "Comment" },
  }
  b.line()

  -- this week against the one before; typing outside the tests
  local wk, prev = stats.week(0), stats.week(7)
  if wk.tests > 0 then
    local segs = {
      { "  This week      ", "Comment" },
      { ("%d days · %d tests · %d wpm"):format(wk.days, wk.tests, wk.wpm) },
    }
    if prev.wpm then
      local diff = wk.wpm - prev.wpm
      segs[#segs + 1] = {
        (" (%s%d)"):format(diff >= 0 and "+" or "", diff),
        diff >= 0 and "DiagnosticOk" or "DiagnosticWarn",
      }
    end
    if wk.acc then
      segs[#segs + 1] = { (" · %d%% accuracy"):format(wk.acc), wk.acc >= 95 and "DiagnosticOk" or "DiagnosticWarn" }
    end
    b.line(segs)
  end
  local real, real_chars = stats.real_wpm(7)
  local recent_tests = wk.wpm or prev.wpm
  b.line {
    { "  Real typing    ", "Comment" },
    real and { ("%d wpm in your own writing"):format(real) }
      or { ("not enough yet (%d of 500 characters)"):format(real_chars or 0), "Comment" },
    { (real and recent_tests) and (" · tests %d"):format(recent_tests) or "", "Comment" },
  }
  b.line()

  -- grammar: points practised, sentences due for review, the weakest points,
  -- the daily plan
  local grammar = require "typr.plus.grammar"
  local all_topics = {}
  for _, s in ipairs(require "typr.constants.sentences") do
    all_topics[s[3]] = true
  end
  local ranked = grammar.ranked()
  local due = #grammar.due()
  b.line {
    { "  Grammar        ", "Comment" },
    { ("%d of %d points practised · %s"):format(#ranked, vim.tbl_count(all_topics), grammar.level_label()) },
    { due > 0 and (" · %d due for review"):format(due) or "", "DiagnosticWarn" },
  }
  if #ranked > 0 then
    local segs = { { "  To work on     ", "Comment" } }
    for i = 1, math.min(3, #ranked) do
      local topic, t = ranked[i][1], ranked[i][2]
      local pct = math.floor(grammar.score(t) * 100 + 0.5)
      segs[#segs + 1] = { topic, pct < 80 and "DiagnosticError" or pct < 95 and "DiagnosticWarn" or "DiagnosticOk" }
      segs[#segs + 1] = { (" %d%%   "):format(pct), "Comment" }
    end
    b.line(segs)
  end
  -- written (compose) and spoken (speak) this week; words to practise saying
  local gd = grammar.data()
  local wr = grammar.sum_days(gd.written, 0, 7, { "n", "clean", "used" })
  local sp = grammar.sum_days(gd.spoken, 0, 7, { "n", "words", "right" })
  b.line {
    { "  Written        ", "Comment" },
    { ("%d sentences this week"):format(wr.n) },
    { wr.n > 0 and (" · %d without mistakes"):format(wr.clean) or " (<Leader>ze)", "Comment" },
  }
  b.line {
    { "  Spoken         ", "Comment" },
    { ("%d sentences this week"):format(sp.n) },
    {
      sp.words > 0 and (" · %d%% of the words heard right"):format(math.floor(sp.right / sp.words * 100 + 0.5))
        or " (S after a sentence)",
      "Comment",
    },
  }
  local hard = grammar.hard_words(5)
  if #hard > 0 then
    local segs = { { "  Say again      ", "Comment" } }
    for _, h in ipairs(hard) do
      segs[#segs + 1] = { h[1], "DiagnosticWarn" }
      segs[#segs + 1] = { (" ×%d   "):format(h[2]), "Comment" }
    end
    b.line(segs)
  end
  local plans, today_plan = grammar.plans(7)
  b.line {
    { "  Daily plan     ", "Comment" },
    { today_plan and "done today ✓" or "not yet today (D)", today_plan and "DiagnosticOk" or "Normal" },
    { (" · %d of the last 7 days"):format(plans), "Comment" },
  }
  b.line()

  local weak = stats.weak_keys(6)
  local segs = { { "  Weakest keys   ", "Comment" } }
  if #weak == 0 then
    segs[#segs + 1] = { "none below 97% yet", "Comment" }
  end
  for _, k in ipairs(weak) do
    segs[#segs + 1] = { k, "DiagnosticError" }
    segs[#segs + 1] = { (" %d%%   "):format(stats.key_accuracy(k) or 0), "Comment" }
  end
  b.line(segs)
  local slow = stats.slow_pairs(6)
  segs = { { "  Slowest pairs  ", "Comment" } }
  if #slow == 0 then
    segs[#segs + 1] = { "not enough samples yet", "Comment" }
  end
  for _, p in ipairs(slow) do
    segs[#segs + 1] = { p[1], "DiagnosticWarn" }
    segs[#segs + 1] = { (" %dms   "):format(math.floor(p[2] + 0.5)), "Comment" }
  end
  b.line(segs)
  b.line()

  b.line { { "  Misses, all time (yellow 2%+, red 5%+)", "Comment" } }
  for r, row in ipairs { "qwertyuiop", "asdfghjkl", "zxcvbnm" } do
    segs = { { string.rep(" ", 3 + r) } }
    for i = 1, #row do
      local k = row:sub(i, i)
      local right, wrong = 0, 0
      for _, c in ipairs { k, k:upper() } do
        local e = data.keys[c]
        if e then
          right, wrong = right + e.right, wrong + e.wrong
        end
      end
      local rate = right + wrong > 0 and wrong / (right + wrong) or 0
      segs[#segs + 1] = { k, rate >= 0.05 and "DiagnosticError" or rate >= 0.02 and "DiagnosticWarn" or "Comment" }
      segs[#segs + 1] = { " " }
    end
    b.line(segs)
  end
  b.line()
  b.line { { "  q close   <Leader>zD daily plan   <Leader>zy test   :TyprStats typr's own history", "Comment" } }
  return b
end

function M.open()
  local b = M.render()
  local width = 0
  for _, l in ipairs(b.lines) do
    width = math.max(width, vim.api.nvim_strwidth(l))
  end
  width = width + 2
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, b.lines)
  local ns = vim.api.nvim_create_namespace "typr_plus_panel"
  for _, h in ipairs(b.hls) do
    vim.api.nvim_buf_set_extmark(buf, ns, h[1], h[2], { end_col = h[3], hl_group = h[4] })
  end
  vim.bo[buf].modifiable = false
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].filetype = "typrprogress"
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    width = width,
    height = #b.lines,
    row = math.floor((vim.o.lines - #b.lines) / 2) - 1,
    col = math.floor((vim.o.columns - width) / 2),
    style = "minimal",
    border = "rounded",
    title = " typr ",
    title_pos = "center",
    zindex = 150, -- over the test window when that is open
  })
  for _, k in ipairs { "q", "<Esc>" } do
    vim.keymap.set("n", k, function()
      vim.api.nvim_win_close(win, true)
    end, { buffer = buf, nowait = true })
  end
  S.panel = { buf = buf, win = win }
  return buf, win
end

return M
