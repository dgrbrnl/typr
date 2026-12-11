-- Grammar practice on top of the sentences (lua/typr/constants/sentences.lua):
--   notes     the rule of each grammar point (lua/typr/constants/grammar.lua)
--   gaps      which words of a sentence the gaps mode blanks out
--   record    per grammar point: texts typed, texts without a mistake, gap
--             letters right; per sentence: a review box (spaced repetition)
--   review    sentences you got wrong come back: the same session (after 5
--             others), then 1, 3, 7 days later while you get them right
--   weakest   the grammar point to practise next (never tried first)
--   level     vim.g.typr_level "auto" (default): starts at B1, up a level
--             after 15+ gaps / dictation sentences at 85%+ right, down
--             after 10+ under 50%; "B1" / "B2" / "C1" fixed, "all" any
--   written   sentences you wrote (lua/typr/plus/compose.lua) and spoken
--             (lua/typr/plus/speak.lua): counts, and the words you said
--             that were heard as something else
-- Saved in typr_plus.json (lua/typr/plus/stats.lua) under "grammar".
local M = {}

M.review_share = 0.4 -- chance a due sentence is picked when there is one
M.review_gap = 5 -- a sentence back for review waits at least 5 other texts
M.intervals = { 1, 3, 7 } -- days before boxes 2, 3, 4; right in box 4: done
M.max_gaps = 3
M.levels = { "B1", "B2", "C1" }
M.promote = { min = 15, share = 0.85 } -- last results at a level to go up
M.demote = { min = 10, share = 0.5 } -- and to go down
M.window = 20

local function data()
  return require "typr.constants.grammar"
end

function M.note(topic)
  local d = data()[topic]
  return d and d.note
end

-- Pattern gaps ("*ing") skip these: not the grammar point.
local not_pattern = {}
local not_pattern_words = table.concat({
  "never ever other another after over under water number however together whether every here there",
  "where were matter order answer offer paper power rather either neither remember member letter",
  "manager computer corner summer winter dinner border career per her later earlier user customer",
  "teacher father mother brother sister daughter partner player weather minister anything",
  "everything nothing something thing things morning evening during bring spring king ring sing",
  "string ceiling interest best rest test least most honest forest request suggest latest need",
  "speed feed seed indeed red bed shed nature future sure picture culture measure pressure city",
  "ability nation station",
}, " ")
for w in not_pattern_words:gmatch "%S+" do
  not_pattern[w] = true
end

-- The words of a text: { from, to (character indices), word (lowercase,
-- without the punctuation around it) }.
local function words_of(chars)
  local out, i = {}, 1
  while i <= #chars do
    while i <= #chars and chars[i] == " " do
      i = i + 1
    end
    local s = i
    while i <= #chars and chars[i] ~= " " do
      i = i + 1
    end
    local e = i - 1
    -- trim punctuation (keep the apostrophe inside "won't")
    while s <= e and not chars[s]:match "[%w]" do
      s = s + 1
    end
    while e >= s and not chars[e]:match "[%w]" do
      e = e - 1
    end
    if s <= e then
      out[#out + 1] = { s, e, table.concat(chars, "", s, e):lower():gsub("’", "'") }
    end
  end
  return out
end

local cache = {}
M.fixed = {} -- topic|text → the gap set given with the text (collocations)

-- The character indices of text the gaps mode hides (a set), or nil when
-- none of the grammar point's words is in it: the first 3, of them at most
-- one found by a pattern ("*ing").
function M.gaps(text, topic)
  local key = topic .. "|" .. text
  if M.fixed[key] then
    return M.fixed[key]
  end
  if cache[key] ~= nil then
    return cache[key] or nil
  end
  local d = data()[topic]
  local exact, patterns = {}, {}
  for w in (d and d.gaps or ""):gmatch "%S+" do
    if w:sub(1, 1) == "*" then
      patterns[#patterns + 1] = w:sub(2)
    else
      exact[w] = true
    end
  end
  local chars = require("typr.plus.shared").chars(text)
  local words = words_of(chars)
  -- in sentence order: exact words, and at most one pattern word
  local picked, by_pattern = {}, 0
  for _, w in ipairs(words) do
    if #picked < M.max_gaps then
      if exact[w[3]] then
        picked[#picked + 1] = w
      elseif by_pattern == 0 and #w[3] > 4 and not not_pattern[w[3]] then
        for _, p in ipairs(patterns) do
          if w[3]:sub(-#p) == p then
            picked[#picked + 1], by_pattern = w, 1
            break
          end
        end
      end
    end
  end
  local set
  if #picked > 0 then
    set = {}
    for _, w in ipairs(picked) do
      for i = w[1], w[2] do
        set[i] = true
      end
    end
  end
  cache[key] = set or false
  return set
end

-- Is typed also right where the gap holds expected (the grammar point's
-- alternatives: might / could / may)?
function M.also_right(topic, expected, typed)
  local d = data()[topic]
  expected, typed = expected:lower(), typed:lower()
  if not d or not d.alternatives or expected == typed then
    return false
  end
  for group in d.alternatives:gmatch "[^|]+" do
    local set = {}
    for w in group:gmatch "%S+" do
      set[w] = true
    end
    if set[expected] and set[typed] then
      return true
    end
  end
  return false
end

-- The record ---------------------------------------------------------------

local function today()
  return os.date "%Y-%m-%d"
end

local function g()
  local d = require("typr.plus.stats").load()
  d.grammar = d.grammar or {}
  d.grammar.topics = d.grammar.topics or vim.empty_dict()
  d.grammar.review = d.grammar.review or vim.empty_dict()
  d.grammar.plans = d.grammar.plans or vim.empty_dict()
  d.grammar.level = d.grammar.level or "B1"
  d.grammar.by_level = d.grammar.by_level or vim.empty_dict()
  d.grammar.written = d.grammar.written or vim.empty_dict()
  d.grammar.spoken = d.grammar.spoken or vim.empty_dict()
  d.grammar.sounds = d.grammar.sounds or vim.empty_dict()
  return d.grammar
end
M.data = g

-- One sentence typed to the end. r: { wrong = true when it goes back for
-- review, gaps = letters hidden, gaps_ok = of them typed right }.
function M.record(entry, r)
  local text, topic = entry[1], entry[3]
  local gd = g()
  local t = gd.topics[topic] or { n = 0, ok = 0, gaps = 0, gaps_ok = 0 }
  t.n = t.n + 1
  t.ok = t.ok + (r.wrong and 0 or 1)
  t.gaps = t.gaps + (r.gaps or 0)
  t.gaps_ok = t.gaps_ok + (r.gaps_ok or 0)
  t.last = today()
  gd.topics[topic] = t
  local rv = gd.review[text]
  if r.wrong then
    gd.review[text] = { box = 1, due = today(), topic = topic, level = entry[2] }
  elseif rv then
    rv.box = rv.box + 1
    if rv.box > #M.intervals + 1 then
      gd.review[text] = nil
    else
      rv.due = os.date("%Y-%m-%d", os.time() + M.intervals[rv.box - 1] * 86400)
    end
  end
end

-- The level the sentences are drawn from: B1 / B2 / C1, or nil (all).
function M.level()
  local l = vim.g.typr_level
  if l == nil or l == "auto" then
    return g().level
  end
  if l == "all" then
    return nil
  end
  return l
end

-- How the level setting reads: "auto B2", "B1 only", "all levels".
function M.level_label()
  local l = vim.g.typr_level
  if l == nil or l == "auto" then
    return "auto " .. g().level
  end
  return l == "all" and "all levels" or (l .. " only")
end

-- g: auto → B1 → B2 → C1 → all → auto.
function M.next_level_setting()
  local order = { "auto", "B1", "B2", "C1", "all" }
  local cur = vim.g.typr_level or "auto"
  for i, l in ipairs(order) do
    if l == cur then
      return order[i % #order + 1]
    end
  end
  return "auto"
end

-- A gaps / dictation sentence at a level, right or not. In auto mode the
-- level moves: returns "up" / "down" when it did.
function M.level_result(level, ok)
  local gd = g()
  local list = gd.by_level[level] or {}
  list[#list + 1] = ok and 1 or 0
  while #list > M.window do
    table.remove(list, 1)
  end
  gd.by_level[level] = list
  local l = vim.g.typr_level
  if not (l == nil or l == "auto") or level ~= gd.level then
    return nil
  end
  local sum = 0
  for _, v in ipairs(list) do
    sum = sum + v
  end
  local share = sum / #list
  local i = vim.tbl_contains(M.levels, gd.level) and ({ B1 = 1, B2 = 2, C1 = 3 })[gd.level] or 1
  if #list >= M.promote.min and share >= M.promote.share and i < #M.levels then
    gd.level = M.levels[i + 1]
    gd.by_level[gd.level] = {}
    return "up"
  end
  if #list >= M.demote.min and share < M.demote.share and i > 1 then
    gd.level = M.levels[i - 1]
    gd.by_level[level] = {}
    return "down"
  end
end

-- A sentence you wrote (compose): its grammar point, whether it used the
-- point's words, how many problems LanguageTool found.
function M.record_written(topic, r)
  local w = g().written
  local day = today()
  local d = w[day] or { n = 0, clean = 0, used = 0 }
  d.n = d.n + 1
  d.clean = d.clean + ((r.problems or 0) == 0 and 1 or 0)
  d.used = d.used + (r.used and 1 or 0)
  w[day] = d
  local t = g().topics[topic] or { n = 0, ok = 0, gaps = 0, gaps_ok = 0 }
  t.written = (t.written or 0) + 1
  t.written_ok = (t.written_ok or 0) + (((r.problems or 0) == 0 and r.used) and 1 or 0)
  g().topics[topic] = t
end

-- A sentence you said (speak): words heard right of all, and the words
-- heard as something else (to practise saying).
function M.record_spoken(right, total, missed)
  local sp = g().spoken
  local day = today()
  local d = sp[day] or { n = 0, words = 0, right = 0 }
  d.n, d.words, d.right = d.n + 1, d.words + total, d.right + right
  sp[day] = d
  local sounds = g().sounds
  for _, w in ipairs(missed or {}) do
    sounds[w] = (sounds[w] or 0) + 1
  end
end

-- The words most often heard wrong, most first.
function M.hard_words(n)
  local list = {}
  for w, c in pairs(g().sounds) do
    list[#list + 1] = { w, c }
  end
  table.sort(list, function(a, b)
    return a[2] > b[2] or (a[2] == b[2] and a[1] < b[1])
  end)
  return vim.list_slice(list, 1, n or 5)
end

-- Sums over the days of a per-day table from `from` days ago, n days.
function M.sum_days(tbl, from, n, keys)
  local out = {}
  for _, k in ipairs(keys) do
    out[k] = 0
  end
  for i = from, from + n - 1 do
    local d = tbl[os.date("%Y-%m-%d", os.time() - i * 86400)]
    if d then
      for _, k in ipairs(keys) do
        out[k] = out[k] + (d[k] or 0)
      end
    end
  end
  return out
end

-- How well a grammar point goes, 0 to 1: the gap letters typed right, or
-- (no gaps test yet) the texts without a mistake.
function M.score(t)
  if t.gaps > 0 then
    return t.gaps_ok / t.gaps
  end
  return t.n > 0 and t.ok / t.n or 1
end

-- Sentences due for review now (a list of texts).
function M.due()
  local out, now = {}, today()
  for text, rv in pairs(g().review) do
    if rv.due <= now then
      out[#out + 1] = text
    end
  end
  table.sort(out)
  return out
end

-- The grammar point to practise: one never tried (of the level filter), else
-- the lowest score; ties go to the one practised longest ago.
function M.weakest(level)
  local topics = {}
  for _, s in ipairs(require "typr.constants.sentences") do
    if not level or s[2] == level then
      topics[s[3]] = true
    end
  end
  local stats_t = g().topics
  local never, tried = {}, {}
  for topic in pairs(topics) do
    local t = stats_t[topic]
    if not t or t.n == 0 then
      never[#never + 1] = topic
    else
      tried[#tried + 1] = topic
    end
  end
  if #never > 0 then
    table.sort(never)
    return never[math.random(1, #never)]
  end
  table.sort(tried, function(a, b)
    local sa, sb = M.score(stats_t[a]), M.score(stats_t[b])
    if sa ~= sb then
      return sa < sb
    end
    return (stats_t[a].last or "") < (stats_t[b].last or "")
  end)
  return tried[1]
end

-- The grammar points practised, weakest first: { topic, t } (TyprProgress).
function M.ranked()
  local out = {}
  for topic, t in pairs(g().topics) do
    if t.n > 0 then
      out[#out + 1] = { topic, t }
    end
  end
  table.sort(out, function(a, b)
    local sa, sb = M.score(a[2]), M.score(b[2])
    if sa ~= sb then
      return sa < sb
    end
    return a[1] < b[1]
  end)
  return out
end

function M.plan_done()
  g().plans[today()] = true
end

-- Days the daily plan was finished, of the last n.
function M.plans(n)
  local p, count = g().plans, 0
  for i = 0, n - 1 do
    if p[os.date("%Y-%m-%d", os.time() - i * 86400)] then
      count = count + 1
    end
  end
  return count, p[today()] == true
end

return M
