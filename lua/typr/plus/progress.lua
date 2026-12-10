-- Auto pace (the caret's speed follows you, per mode) and the daily goal /
-- streak.
--
-- Auto pace: per mode key (lua/typr/plus/stats.lua) the target starts at
-- that mode's average + 5 WPM, rounded up to a multiple of 5 (typr's overall
-- average + 5 with no history in the mode, 40 with none at all). Beat it 3
-- tests in a row at 95%+ accuracy (vim.g.typr_pace_min_accuracy) and it goes
-- up 5; a test under it, or a fast but sloppy one, resets the run.
-- Daily: tests today from typr's activity log (typrstats), against
-- vim.g.typr_daily_goal (5), and the streak of days in a row with a test.
local stats = require "typr.plus.stats"
local M = {}

M.beats_to_raise = 3
M.step = 5

local function round_up(w)
  return math.ceil((w + M.step) / M.step) * M.step
end

function M.target(key)
  local m = stats.mode(key)
  if not m.target then
    local avg = stats.avg(key) or ((require("typr.state").data or {}).wpm or {}).avg or 0
    m.target, m.beats = avg > 0 and round_up(avg) or 40, 0
    stats.save()
  end
  return m.target
end

function M.min_accuracy()
  return tonumber(vim.g.typr_pace_min_accuracy) or 95
end

-- After a test in auto mode: returns the new target when it went up.
function M.record(key, wpm, accuracy)
  local m = stats.mode(key)
  local target = M.target(key)
  local raised
  if wpm >= target and (accuracy or 100) >= M.min_accuracy() then
    m.beats = (m.beats or 0) + 1
    if m.beats >= M.beats_to_raise then
      m.target, m.beats = target + M.step, 0
      raised = m.target
    end
  else
    m.beats = 0
  end
  stats.save()
  return raised
end

function M.goal()
  return tonumber(vim.g.typr_daily_goal) or 5
end

-- Tests today and the number of days in a row (up to today, or yesterday
-- when there is no test yet today) with at least one test.
function M.daily()
  local activity = (require("typr.state").data or {}).activity or {}
  local function count(t)
    return activity[os.date("%d%m%Y", t)] or 0
  end
  local now = os.time()
  local today = count(now)
  local day = today > 0 and now or now - 86400
  local streak = 0
  while count(day) > 0 do
    streak = streak + 1
    day = day - 86400
  end
  return today, streak
end

return M
