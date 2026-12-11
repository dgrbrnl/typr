-- What there is to type: p cycles sentences → gaps → dictation → words →
-- drill → code.
--   sentences  a grammar sentence, B1 to C1 (lua/typr/constants/sentences.lua),
--              weighted toward your weakest keys and slowest letter pairs (w),
--              no repeat in the last 50; a sentence due for review now and
--              then (lua/typr/plus/grammar.lua)
--   gaps       the same, with the grammar words hidden (S.mask)
--   dictation  the same, spoken and hidden
--   words      10 of the 1,000 most common words (lua/typr/constants/words.lua) on one
--              line, with numbers (n), capitals (c), symbols (s)
--   drill      10 common words packed with your weakest keys and slowest pairs
--   code       one line from your own code: the git repo Neovim was started
--              in plus this config (vim.g.typr_code_dirs overrides); comments,
--              log / print lines and mostly-string lines skipped. f picks the
--              language (all, or one file type found), > keeps indentation;
--              with 3 / 6 / 9 lines (1 goes back) a block of consecutive
--              lines from one file, indentation kept relative to the block
--   passage    a paragraph (lua/typr/constants/paragraphs.lua) that fills the lines
--   replay     the words missed in the last test, 3 times each (x)
-- r types the text on screen again (retry).
local S = require "typr.plus.shared"
local M = {}

M.capitals_share = 0.25 -- words mode: share of words with a capital first letter
M.words_per_test = 10

M.modes = { "phrases", "gaps", "dictation", "words", "drill", "code" } -- what p cycles through

-- Every test type: <Leader>zm / m picks one, :TyprTest {name} starts it.
M.catalog = {
  { name = "sentences", mode = "phrases", desc = "a grammar sentence, B1 to C1 (g: level)" },
  { name = "gaps", mode = "gaps", desc = "fill in the gap: the grammar words are hidden" },
  { name = "dictation", mode = "dictation", desc = "listen and type: the sentence is spoken, not shown" },
  { name = "collocations", mode = "collocations", desc = "word partners: make a decision, heavy rain (word hidden)" },
  { name = "words", mode = "words", desc = "10 of the 1,000 most common words" },
  { name = "drill", mode = "drill", desc = "words packed with your weak keys and slow pairs" },
  { name = "code", mode = "code", desc = "a line from your own code" },
  { name = "symbols", mode = "symbols", desc = "operators and brackets: => !== :: <T> ${x}" },
  { name = "shell", mode = "shell", desc = "commands from your zsh history (secrets skipped)" },
  { name = "names", mode = "names", desc = "identifiers from your code: camelCase, SNAKE_CASE" },
  { name = "numbers", mode = "numbers", desc = "dates, prices, versions, phones, ports" },
  { name = "passage", mode = "passage", desc = "a paragraph: an email, opinion or story (B1-C1)", lines = 4 },
  { name = "writing", mode = "writing", desc = "sentences from your own Markdown notes" },
  { name = "warmup", mode = "warmup", desc = "3 sentences, a code line, 30 s of sentences" },
  { name = "daily", mode = "daily", desc = "today's plan: drill, weakest grammar, dictation, paragraph" },
  { name = "write", mode = "write", desc = "write your own sentence, checked by LanguageTool" },
}
M.names = {}
for _, t in ipairs(M.catalog) do
  M.names[t.mode] = t.name:sub(1, 1):upper() .. t.name:sub(2)
end
M.names.phrases = "Sentences"
M.names.replay = "Missed words"

function M.type_of(mode)
  for _, t in ipairs(M.catalog) do
    if t.mode == mode then
      return t
    end
  end
end

function M.next_mode(mode)
  for i, m in ipairs(M.modes) do
    if m == mode then
      return M.modes[i % #M.modes + 1]
    end
  end
  return M.modes[1]
end

-- sentences --------------------------------------------------------------

local recent, recent_set = {}, {}

-- What to practise: the weakest keys (typr_plus's own counts, typr's
-- per-key accuracy until there are enough) and the slowest letter pairs.
function M.focus(state)
  local stats = require "typr.plus.stats"
  local keys = stats.weak_keys(6)
  if #keys == 0 then
    local acc = state.data and state.data.char_accuracy or {}
    for k, v in pairs(acc) do
      if k ~= " " and v < 97 then
        keys[#keys + 1] = k
      end
    end
    table.sort(keys, function(a, b)
      return acc[a] < acc[b]
    end)
    keys = vim.list_slice(keys, 1, 6)
  end
  local slow = vim.tbl_map(function(p)
    return p[1]
  end, stats.slow_pairs(6))
  return keys, slow
end

-- How much of the focus a text holds: weak keys once, slow pairs twice.
function M.score(text, keys, slow)
  local score, lower = 0, text:lower()
  for _, k in ipairs(keys) do
    score = score + select(2, text:gsub(vim.pesc(k), ""))
  end
  for _, p in ipairs(slow) do
    score = score + 2 * select(2, lower:gsub(vim.pesc(p), ""))
  end
  return score
end

-- 8 random candidates, one drawn with weight 1 + 2 x score: leans on the
-- focus and still varies.
-- The sentences the level allows (vim.g.typr_level: "auto" moves with
-- your results, B1 / B2 / C1 fixed, "all"; lua/typr/plus/grammar.lua).
-- Entries are { text, level, topic }.
local function allowed(sentences)
  local level = require("typr.plus.grammar").level()
  if not level then
    return sentences
  end
  local out = vim.tbl_filter(function(s)
    return s[2] == level
  end, sentences)
  return #out > 0 and out or sentences
end

-- Returns an entry { text, level, topic } of the pool.
local function pick_sentence(state, sentences)
  local keys, slow = {}, {}
  if vim.g.typr_weak_keys then
    keys, slow = M.focus(state)
  end
  local focused = #keys + #slow > 0
  local cands, weights, total = {}, {}, 0
  for _ = 1, (focused and 8 or 1) do
    -- not one of the last 50 shown (a few tries: a level's pool is small)
    local idx
    for _ = 1, 20 do
      idx = math.random(1, #sentences)
      if not recent_set[sentences[idx][1]] then
        break
      end
    end
    local score = focused and M.score(sentences[idx][1], keys, slow) or 0
    cands[#cands + 1], weights[#weights + 1] = idx, 1 + 2 * score
    total = total + weights[#weights]
  end
  local r = math.random() * total
  for i, w in ipairs(weights) do
    r = r - w
    if r <= 0 then
      return sentences[cands[i]]
    end
  end
  return sentences[cands[#cands]]
end

-- The sentences a mode draws from: the level filter, the daily plan's
-- grammar point, and for gaps only sentences with a gap.
local function pool_for(mode, sentences)
  local grammar = require "typr.plus.grammar"
  local pool = allowed(sentences)
  if S.force_topic then
    local t = vim.tbl_filter(function(s)
      return s[3] == S.force_topic
    end, pool)
    pool = #t > 0 and t or pool
  end
  if mode == "gaps" or mode == "collocations" then
    local t = vim.tbl_filter(function(s)
      return grammar.gaps(s[1], s[3]) ~= nil
    end, pool)
    pool = #t > 0 and t or pool
  end
  return pool
end

local picks, picked_at = 0, {}

-- A due review sentence (now and then) or a new one.
local function choose(state, pool)
  local grammar = require "typr.plus.grammar"
  picks = picks + 1
  local in_pool = {}
  for _, s in ipairs(pool) do
    in_pool[s[1]] = s
  end
  local due = vim.tbl_filter(function(t)
    return in_pool[t] ~= nil and (not picked_at[t] or picks - picked_at[t] > grammar.review_gap)
  end, grammar.due())
  local e
  if #due > 0 and math.random() < grammar.review_share then
    e = in_pool[due[math.random(1, #due)]]
    S.review_hit = true
  else
    e = pick_sentence(state, pool)
  end
  picked_at[e[1]] = picks
  recent[#recent + 1] = e[1]
  recent_set[e[1]] = true
  if #recent > 50 then
    recent_set[table.remove(recent, 1)] = nil
  end
  return e
end

-- The collocations (lua/typr/constants/collocations.lua) as { text, level,
-- group }, their [bracketed] words registered as the gaps.
local colloc
function M.collocations()
  if colloc then
    return colloc
  end
  local grammar = require "typr.plus.grammar"
  colloc = {}
  for _, c in ipairs(require "typr.constants.collocations") do
    local text = c[1]:gsub("[%[%]]", "")
    local set, i = {}, 0
    local inside = false
    for ch in c[1]:gmatch "." do
      if ch == "[" then
        inside = true
      elseif ch == "]" then
        inside = false
      else
        i = i + 1
        if inside then
          set[i] = true
        end
      end
    end
    grammar.fixed[c[3] .. "|" .. text] = set
    colloc[#colloc + 1] = { text, c[2], c[3] }
  end
  return colloc
end

-- Lines of sentences for phrases / gaps / dictation / collocations, with what the grammar
-- record and the masks need (S.sentences, S.mask).
function M.sentence_lines(state, mode)
  local grammar = require "typr.plus.grammar"
  local pool = pool_for(mode, mode == "collocations" and M.collocations() or require "typr.constants.sentences")
  local mask
  if mode == "gaps" or mode == "collocations" then
    mask = { style = "gap", at = {} }
  elseif mode == "dictation" then
    mask = { style = "dictation", at = {} }
  end
  S.sentence, S.sentences, S.review_hit = nil, {}, false
  local lines, off = {}, 0
  for i = 1, state.linecount do
    local e = choose(state, pool)
    local n = #S.chars(e[1])
    S.sentences[#S.sentences + 1] = { entry = e, from = off + 1, to = off + n }
    if mask and mask.style == "gap" then
      for k in pairs(grammar.gaps(e[1], e[3]) or {}) do
        mask.at[off + k] = true
      end
    end
    off = off + n + 1
    S.sentence = S.sentence or e -- the first one's level and topic
    lines[i] = e[1] .. (i < state.linecount and " " or "")
  end
  S.mask = mask
  return lines
end

-- passage: a paragraph (lua/typr/constants/paragraphs.lua) of the level
-- filter that wraps to exactly n lines; nil when none does.
local recent_para = {}
function M.paragraph_lines(state, n)
  local all = require "typr.constants.paragraphs"
  local pool = allowed(all)
  local width = state.w_with_pad - 2
  local function wrap(text)
    local lines, cur = {}, ""
    for w in text:gmatch "%S+" do
      local try = cur == "" and w or (cur .. " " .. w)
      if vim.api.nvim_strwidth(try) > width then
        lines[#lines + 1] = cur
        cur = w
      else
        cur = try
      end
    end
    lines[#lines + 1] = cur
    return lines
  end
  local fits = {}
  for _, p in ipairs(pool) do
    if #wrap(p[1]) == n then
      fits[#fits + 1] = p
    end
  end
  if #fits == 0 then
    return nil
  end
  local p
  for _ = 1, 20 do
    p = fits[math.random(1, #fits)]
    if not recent_para[p[1]] then
      break
    end
  end
  recent_para[p[1]] = true
  if vim.tbl_count(recent_para) >= #fits then
    recent_para = { [p[1]] = true }
  end
  local lines = wrap(p[1])
  for k = 1, #lines - 1 do
    lines[k] = lines[k] .. " "
  end
  S.sentence = p
  return lines
end

-- replay: the words missed in the last test, 3 times each, over the lines.
function M.replay_lines(state, words)
  local tokens = {}
  for _, w in ipairs(words) do
    for _ = 1, 3 do
      tokens[#tokens + 1] = w
    end
  end
  if #tokens == 0 then
    return nil
  end
  local width, lines, cur, k = state.w_with_pad - 2, {}, "", 1
  local guard = 0
  while #lines < state.linecount and guard < 500 do
    guard = guard + 1
    local w = tokens[(k - 1) % #tokens + 1]
    local try = cur == "" and w or (cur .. " " .. w)
    if vim.api.nvim_strwidth(try) > width and cur ~= "" then
      lines[#lines + 1] = cur
      cur = ""
    else
      cur = try
      k = k + 1
      -- one line: stop after every word's 3 times
      if k > #tokens and #lines == state.linecount - 1 then
        lines[#lines + 1] = cur
      end
    end
  end
  for i = 1, #lines - 1 do
    lines[i] = lines[i] .. " "
  end
  return lines
end

-- code -------------------------------------------------------------------

local exts = {}
for _, e in ipairs { "java", "ts", "tsx", "js", "jsx", "lua", "py", "go", "kt", "rs", "swift", "sh", "c", "cpp", "rb" } do
  exts[e] = true
end
local skip = { "vendor/", "node_modules/", "%.min%.", "constants/", "dist/", "build/", "generated" }
local files_cache = {}

local function roots()
  if type(vim.g.typr_code_dirs) == "table" then
    return vim.g.typr_code_dirs
  end
  -- (not ipairs over { S.code_root, ... }: a nil root would end the list)
  local out, seen = {}, {}
  for _, r in pairs { S.code_root or false, vim.fn.stdpath "config" } do
    if r and not seen[r] then
      seen[r] = true
      out[#out + 1] = r
    end
  end
  return out
end

-- Files tracked by git under the roots: code files, or the given types
-- (only = { "md" } for writing). Cached per root and type set.
local function code_files(only)
  local want = exts
  if only then
    want = {}
    for _, e in ipairs(only) do
      want[e] = true
    end
  end
  local tag = only and table.concat(only, ",") or "code"
  local all = {}
  for _, root in ipairs(roots()) do
    root = vim.fn.expand(root)
    local key = root .. "|" .. tag
    if not files_cache[key] then
      local list = {}
      local out = vim.fn.systemlist { "git", "-C", root, "ls-files" }
      if vim.v.shell_error == 0 then
        for _, f in ipairs(out) do
          local ok = want[f:match "%.([%w]+)$" or ""]
          for _, pat in ipairs(skip) do
            if ok and f:find(pat) then
              ok = false
            end
          end
          if ok then
            list[#list + 1] = root .. "/" .. f
          end
        end
      end
      files_cache[key] = list
    end
    vim.list_extend(all, files_cache[key])
  end
  return all
end

-- Code files (with the f language filter), or files of the given types.
function M.files(only)
  local files = code_files(only)
  if not only and vim.g.typr_code_lang then
    files = vim.tbl_filter(function(f)
      return (f:match "%.([%w]+)$" or "") == vim.g.typr_code_lang
    end, files)
  end
  return files
end

local comment = { "^//", "^%-%-", "^#", "^%*", "^/%*", "^<!%-%-" }
-- log / print lines: more message than code
local noisy = { "log%.", "logger", "console%.", "print%(", "printf", "System%.out", "System%.err", "vim%.notify" }

local function ext_of(f)
  return f:match "%.([%w]+)$" or ""
end

-- The file types found, most files first: what f cycles through.
function M.code_langs()
  local count = {}
  for _, f in ipairs(code_files()) do
    local e = ext_of(f)
    count[e] = (count[e] or 0) + 1
  end
  local langs = vim.tbl_keys(count)
  table.sort(langs, function(a, b)
    return count[a] > count[b]
  end)
  return langs
end

-- More than half the line inside quotes: a message, not code.
local function mostly_string(l)
  local inside = 0
  for _, q in ipairs { '"(.-)"', "'(.-)'", "`(.-)`" } do
    for str in l:gmatch(q) do
      inside = inside + #str
    end
  end
  return inside > #l / 2
end

-- A random line of code (spaces collapsed, printable ASCII, not a comment,
-- log line or mostly a string, 20 characters up to the window width), and
-- where it is from. vim.g.typr_code_lang: one file type; vim.g.typr_code_indent:
-- keep the line's indentation (tabs as 4 spaces, at most 12).
function M.code_line(state)
  local files = code_files()
  local lang = vim.g.typr_code_lang
  if lang then
    files = vim.tbl_filter(function(f)
      return ext_of(f) == lang
    end, files)
  end
  if #files == 0 then
    return nil
  end
  for _ = 1, 40 do
    local file = files[math.random(1, #files)]
    local st = vim.uv.fs_stat(file)
    if st and st.size < 300000 then
      local cands = {}
      for lnum, raw in ipairs(vim.fn.readfile(file)) do
        raw = raw:gsub("\t", "    ")
        local indent = vim.g.typr_code_indent and raw:match("^ *"):sub(1, 12) or ""
        local l = raw:gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s%s+", " ")
        local ok = #l >= 20 and #indent + #l < state.w_with_pad and l:match "^[%g ]+$" and l:match "%a"
        for _, pat in ipairs(comment) do
          if ok and l:match(pat) then
            ok = false
          end
        end
        for _, pat in ipairs(noisy) do
          if ok and l:find(pat) then
            ok = false
          end
        end
        if ok and mostly_string(l) then
          ok = false
        end
        if ok then
          cands[#cands + 1] = { indent .. l, lnum }
        end
      end
      if #cands > 0 then
        local c = cands[math.random(1, #cands)]
        return c[1], vim.fn.fnamemodify(file, ":t") .. ":" .. c[2]
      end
    end
  end
end

-- n consecutive lines of one file: none blank, a comment or a log line, all
-- printable and fitting, indentation kept relative to the block (at most 12).
function M.code_block(state, n)
  local files = code_files()
  local lang = vim.g.typr_code_lang
  if lang then
    files = vim.tbl_filter(function(f)
      return ext_of(f) == lang
    end, files)
  end
  if #files == 0 then
    return nil
  end
  local function usable(raw)
    local l = raw:gsub("^%s+", "")
    if #l == 0 or not l:match "^[%g ]+$" then
      return false
    end
    for _, pat in ipairs(comment) do
      if l:match(pat) then
        return false
      end
    end
    for _, pat in ipairs(noisy) do
      if l:find(pat) then
        return false
      end
    end
    return true
  end
  for _ = 1, 60 do
    local file = files[math.random(1, #files)]
    local st = vim.uv.fs_stat(file)
    if st and st.size < 300000 then
      local raw = vim.tbl_map(function(l)
        return (l:gsub("\t", "    "):gsub("%s+$", ""))
      end, vim.fn.readfile(file))
      local starts = {}
      for i = 1, #raw - n + 1 do
        local ok = true
        for j = i, i + n - 1 do
          if not usable(raw[j]) then
            ok = false
            break
          end
        end
        if ok then
          starts[#starts + 1] = i
        end
      end
      for _ = 1, math.min(#starts, 10) do
        local i = starts[math.random(1, #starts)]
        local min = math.huge
        for j = i, i + n - 1 do
          min = math.min(min, #raw[j]:match "^ *")
        end
        local block, fits, total = {}, true, 0
        for j = i, i + n - 1 do
          local indent = raw[j]:match("^ *"):sub(min + 1):sub(1, 12)
          local l = indent .. raw[j]:gsub("^%s+", ""):gsub("%s%s+", " ")
          if #l >= state.w_with_pad - 1 then
            fits = false
          end
          total = total + #l
          block[#block + 1] = l
        end
        if fits and total >= 20 * n / 2 then
          return block, vim.fn.fnamemodify(file, ":t") .. ":" .. i
        end
      end
    end
  end
end

-- install ----------------------------------------------------------------

-- The mode functions typr calls (utils.mode_funcs reads them from here):
-- each returns the lines of a new test; r (retry) gives the same lines.
local built
function M.mode_func(name)
  if not built then
    built = M.build(require "typr.utils", require "typr.state")
  end
  return built[name]
end

function M.build(utils, state)
  local modes = {
    words = function()
      return utils.words_to_lines()
    end,
    phrases = function()
      return M.sentence_lines(state, "phrases")
    end,
    gaps = function()
      return M.sentence_lines(state, "gaps")
    end,
    dictation = function()
      return M.sentence_lines(state, "dictation")
    end,
    collocations = function()
      return M.sentence_lines(state, "collocations")
    end,
    replay = function()
      return M.replay_lines(state, S.replay and S.replay.words or {}) or M.sentence_lines(state, "phrases")
    end,
  }
  -- drill: 10 common words packed with the focus (weak keys, slow pairs),
  -- drawn from the 80 that hold the most of it; plain words without a focus
  local all_words = require "typr.constants.words"
  modes.drill = function()
    local focus_keys, slow = M.focus(state)
    -- the words are lowercase letters: drill the letters among the weak keys
    -- (a weak ? or T has no word to practise it)
    local keys, seen = {}, {}
    for _, k in ipairs(focus_keys) do
      local l = k:lower()
      if l:match "^%a$" and not seen[l] then
        seen[l] = true
        keys[#keys + 1] = l
      end
    end
    if #keys + #slow == 0 then
      return utils.words_to_lines()
    end
    local scored = {}
    for _, w in ipairs(all_words) do
      local sc = M.score(w, keys, slow)
      if sc > 0 then
        scored[#scored + 1] = { w, sc }
      end
    end
    table.sort(scored, function(a, b)
      return a[2] > b[2]
    end)
    local pool = vim.list_slice(scored, 1, 80)
    if #pool == 0 then
      return utils.words_to_lines()
    end
    local lines = {}
    for i = 1, state.linecount do
      local line
      for _ = 1, 50 do
        local words = {}
        for _ = 1, M.words_per_test do
          words[#words + 1] = pool[math.random(1, #pool)][1]
        end
        line = table.concat(words, " ")
        if #line < state.w_with_pad then
          break
        end
      end
      lines[i] = line .. (i < state.linecount and " " or "")
    end
    return lines
  end

  modes.code = function()
    if state.linecount > 1 then
      local block, src = M.code_block(state, state.linecount)
      if block then
        S.code_src = src
        for i = 1, #block - 1 do
          block[i] = block[i] .. " "
        end
        return block
      end
    end
    local lines = {}
    for i = 1, state.linecount do
      local line, src = M.code_line(state)
      if not line then
        return modes.phrases()
      end -- no code found: sentences
      S.code_src = src
      lines[i] = line .. (i < state.linecount and " " or "")
    end
    return lines
  end

  -- the extra types (lua/typr/plus/sources.lua): one line each, repeated
  -- over the line count; nothing found (no history, no Markdown): sentences
  local sources = require "typr.plus.sources"
  local function per_line(gen)
    return function()
      local lines = {}
      for i = 1, state.linecount do
        local l, src = gen(state)
        if not l then
          return modes.phrases()
        end
        S.code_src = src
        lines[i] = l .. (i < state.linecount and " " or "")
      end
      return lines
    end
  end
  modes.symbols = per_line(sources.symbols)
  modes.shell = per_line(sources.shell)
  modes.names = per_line(sources.names)
  modes.numbers = per_line(sources.numbers)
  modes.writing = per_line(sources.writing)
  modes.passage = function()
    S.sentence = nil
    return M.paragraph_lines(state, state.linecount) or sources.passage(state, state.linecount)
  end

  -- r (retry) shows the same text (and keeps its gaps); dictation speaks
  -- the text, also on a retry and on a timed test's next sentence
  local out = {}
  for name, f in pairs(modes) do
    out[name] = function()
      local lines
      if S.retry then
        lines = S.retry
        S.retry = nil
      else
        S.mask, S.sentences, S.sentence = nil, nil, nil
        lines = f()
      end
      if name == "dictation" then
        local text = table.concat(lines)
        vim.schedule(function()
          require("typr.plus.voice").say(text)
        end)
      elseif name == "phrases" or name == "gaps" or name == "collocations" then
        -- the coach reads it after the typing: rendered now, ready by then
        -- (and the slow one, for a second try)
        local text = table.concat(lines)
        vim.schedule(function()
          if require("typr.plus").coach_on() then
            local voice = require "typr.plus.voice"
            voice.prepare(text, false)
            voice.prepare(text, true)
          end
        end)
      end
      return lines
    end
  end
  return out
end

return M
