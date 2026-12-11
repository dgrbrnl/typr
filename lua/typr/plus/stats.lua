-- typr_plus's own record, next to typr's typrstats: stdpath("data")/typr_plus.json
-- (vim.g.typr_plus_file to move it).
--   modes    per mode key ("phrases", "code", "words@30s" ...): tests, sums,
--            best, the last 20 results, and the auto pace target / run
--   runs     the best run per text (non-timed): WPM and when each letter was
--            typed (ms), replayed by the ghost caret; the 300 newest texts
--   pairs    letter-pair timing: total ms and count per pair ("th")
--   keys     all-time right / wrong per expected letter
--   days     WPM total and test count per day (all modes), for the trend
--   grammar  per grammar point and review boxes (lua/typr/plus/grammar.lua)
-- Results over 300 WPM are not recorded (pasted text, test runs).
local M = {}

M.max_wpm = 300
M.recent = 20
M.max_runs = 300

local function path()
  return vim.g.typr_plus_file or (vim.fn.stdpath "data" .. "/typr_plus.json")
end

local cache = { path = nil, data = nil }

function M.load()
  if cache.data and cache.path == path() then
    return cache.data
  end
  local data = {}
  local f = io.open(path(), "r")
  if f then
    local ok, decoded = pcall(vim.json.decode, f:read "*a")
    f:close()
    if ok and type(decoded) == "table" then
      data = decoded
    end
  end
  data.modes = data.modes or vim.empty_dict()
  data.runs = data.runs or vim.empty_dict()
  data.run_order = data.run_order or {}
  data.pairs = data.pairs or vim.empty_dict()
  data.keys = data.keys or vim.empty_dict()
  data.days = data.days or vim.empty_dict()
  cache.path, cache.data = path(), data
  return data
end

function M.save()
  local data = M.load()
  local f = io.open(path(), "w")
  if not f then
    return
  end
  f:write(vim.json.encode(data))
  f:close()
end

function M.mode(key)
  local modes = M.load().modes
  modes[key] = modes[key] or { tests = 0, sum_wpm = 0, sum_acc = 0, best = 0, recent = {} }
  return modes[key]
end

function M.avg(key)
  local m = M.load().modes[key]
  return m and m.tests > 0 and math.floor(m.sum_wpm / m.tests + 0.5) or nil
end

-- One finished test. acc: shared.acc; misses: shared.miss.by; timeline:
-- ms per letter index of the text (non-timed) or nil.
function M.record(key, r)
  -- (a test scored in no time: WPM is NaN or infinite, and JSON can't hold it)
  if r.wpm ~= r.wpm or r.wpm > M.max_wpm then
    return false
  end
  local data, m = M.load(), M.mode(key)
  m.tests = m.tests + 1
  m.sum_wpm, m.sum_acc = m.sum_wpm + r.wpm, m.sum_acc + r.accuracy
  m.best = math.max(m.best, r.wpm)
  local today = os.date "%Y-%m-%d"
  table.insert(m.recent, { wpm = r.wpm, acc = r.accuracy, secs = r.secs, date = today, steady = r.steady })
  local d = data.days[today] or { wpm = 0, n = 0 }
  d.wpm, d.n = d.wpm + r.wpm, d.n + 1
  d.acc = (d.acc or 0) + (r.accuracy or 0)
  data.days[today] = d
  while #m.recent > M.recent do
    table.remove(m.recent, 1)
  end

  for c, n in pairs(r.right or {}) do
    local k = data.keys[c] or { right = 0, wrong = 0 }
    k.right = k.right + n
    data.keys[c] = k
  end
  for c, n in pairs(r.wrong or {}) do
    local k = data.keys[c] or { right = 0, wrong = 0 }
    k.wrong = k.wrong + n
    data.keys[c] = k
  end

  local t, text = r.timeline, r.text
  if t and text then
    -- letter pairs: the time from one letter to the next, both letters
    for i = 2, #text do
      local a, b = text:sub(i - 1, i - 1), text:sub(i, i)
      if t[i] and t[i - 1] and a:match "%a" and b:match "%a" then
        local dt = t[i] - t[i - 1]
        if dt > 0 and dt < 2000 then
          local key2 = (a .. b):lower()
          local p = data.pairs[key2] or { ms = 0, n = 0 }
          p.ms, p.n = p.ms + dt, p.n + 1
          data.pairs[key2] = p
        end
      end
    end
    -- the best complete run of this text, for the ghost
    local complete = #t == #text
    for i = 1, #text do
      if not t[i] then
        complete = false
      end
    end
    local rk = key .. "|" .. text
    local best = data.runs[rk]
    if complete and not r.no_run and (not best or r.wpm > best.wpm) then
      data.runs[rk] = { wpm = r.wpm, times = t }
      table.insert(data.run_order, rk)
      while #data.run_order > M.max_runs do
        data.runs[table.remove(data.run_order, 1)] = nil
      end
    end
  end
  M.save()
  return true
end

function M.run(key, text)
  return M.load().runs[key .. "|" .. text]
end

-- Average WPM per day for the last n days, oldest first (nil: no test).
function M.daily_wpm(n)
  local days, out = M.load().days, {}
  for i = n - 1, 0, -1 do
    local d = days[os.date("%Y-%m-%d", os.time() - i * 86400)]
    out[#out + 1] = d and d.n > 0 and math.floor(d.wpm / d.n + 0.5) or false
  end
  return out
end

-- This week (the last 7 days) and the 7 before: { tests, wpm, acc, days }
-- (wpm / acc averages, nil without tests).
function M.week(from)
  local days, out = M.load().days, { tests = 0, wpm_sum = 0, acc_sum = 0, acc_n = 0, days = 0 }
  for i = from, from + 6 do
    local d = days[os.date("%Y-%m-%d", os.time() - i * 86400)]
    if d and d.n > 0 then
      out.tests, out.wpm_sum, out.days = out.tests + d.n, out.wpm_sum + d.wpm, out.days + 1
      if d.acc then
        out.acc_sum, out.acc_n = out.acc_sum + d.acc, out.acc_n + d.n
      end
    end
  end
  out.wpm = out.tests > 0 and math.floor(out.wpm_sum / out.tests + 0.5) or nil
  out.acc = out.acc_n > 0 and math.floor(out.acc_sum / out.acc_n + 0.5) or nil
  return out
end

-- Typing outside the tests (your Markdown, commit messages ...), written by
-- the config's typing tracker: { days = { [date] = { chars, ms } } } in
-- vim.g.typr_real_file or stdpath("data")/typing_real.json. WPM over the
-- last n days, and the characters it is based on; nil under 500.
function M.real_wpm(n)
  local file = vim.g.typr_real_file or (vim.fn.stdpath "data" .. "/typing_real.json")
  local f = io.open(file, "r")
  if not f then
    return nil
  end
  local ok, data = pcall(vim.json.decode, f:read "*a")
  f:close()
  if not ok or type(data) ~= "table" or type(data.days) ~= "table" then
    return nil
  end
  local chars, ms = 0, 0
  for i = 0, (n or 7) - 1 do
    local d = data.days[os.date("%Y-%m-%d", os.time() - i * 86400)]
    if d then
      chars, ms = chars + (d.chars or 0), ms + (d.ms or 0)
    end
  end
  if chars < 500 or ms <= 0 then
    return nil, chars
  end
  return math.floor(chars / 5 / (ms / 60000) + 0.5), chars
end

-- The weakest keys: accuracy below 97% over at least 10 attempts, worst
-- first (spaces aside).
function M.weak_keys(n)
  local keys, out = M.load().keys, {}
  for c, k in pairs(keys) do
    local total = k.right + k.wrong
    if c ~= " " and total >= 10 and k.right / total < 0.97 then
      out[#out + 1] = c
    end
  end
  table.sort(out, function(a, b)
    local ka, kb = keys[a], keys[b]
    return ka.right / (ka.right + ka.wrong) < kb.right / (kb.right + kb.wrong)
  end)
  return vim.list_slice(out, 1, n or 6)
end

function M.key_accuracy(c)
  local k = M.load().keys[c]
  if not k or k.right + k.wrong == 0 then
    return nil
  end
  return math.floor(k.right / (k.right + k.wrong) * 100)
end

-- The slowest letter pairs: at least 5 samples, 20% over the average pair.
function M.slow_pairs(n)
  local pairs_, list, sum, cnt = M.load().pairs, {}, 0, 0
  for p, v in pairs(pairs_) do
    if v.n >= 5 then
      list[#list + 1] = { p, v.ms / v.n }
      sum, cnt = sum + v.ms / v.n, cnt + 1
    end
  end
  if cnt == 0 then
    return {}
  end
  local mean = sum / cnt
  table.sort(list, function(a, b)
    return a[2] > b[2]
  end)
  local out = {}
  for _, v in ipairs(list) do
    if v[2] > mean * 1.2 and #out < (n or 6) then
      out[#out + 1] = v
    end
  end
  return out
end

return M
