-- Write your own sentence (:TyprWrite, <Leader>ze): a grammar point and a
-- subject to write about, its rule and an example; you write, C-s checks it
-- with LanguageTool (grammar, spelling, style) and whether the point's key
-- words are in it. Problems are underlined in your text with the fix.
--   LanguageTool: a local server (brew install languagetool), started on
--   first use on vim.g.typr_languagetool_port (8081) and stopped when Neovim
--   exits; vim.g.typr_languagetool_url uses another one instead;
--   vim.g.typr_languagetool_lang (en-US).
--   vim.g.typr_check = function(text) → matches: your own checker (tests).
-- C-f: Claude's feedback on how natural it sounds (opt-in: only with an API
-- key — ANTHROPIC_API_KEY, or vim.g.typr_claude_key_cmd such as
-- { "pass", "show", "anthropic" } — and only when you press it; your
-- sentence is sent to the Claude API). vim.g.typr_claude_model
-- (claude-opus-5-5). vim.g.typr_ask = function(text, ctx) → answer (tests).
-- The first check of each prompt counts in the record (grammar.lua):
-- sentences written, without problems, using the point.
local M = {}

M.subjects = {
  "your job and what you do every day",
  "a decision you made at work",
  "a trip you took or want to take",
  "learning English",
  "a friend or someone in your family",
  "a project you are working on",
  "technology you use every day",
  "your health and habits",
  "money and saving",
  "the city where you live",
  "your plans for next year",
  "a mistake you learned from",
  "a meeting or a call this week",
  "food and cooking",
  "a book, film or series you liked",
  "working from home",
  "a problem at work and how to solve it",
  "an email you need to write",
  "a festival or event you organized",
  "your morning routine",
}

local ns = vim.api.nvim_create_namespace "typr_compose"
local server -- the LanguageTool process started here
local cur -- { topic, level, subject, example, checked, win, buf, info_win, info_buf, result }

local function url()
  return vim.g.typr_languagetool_url or ("http://localhost:" .. (vim.g.typr_languagetool_port or 8081))
end

local function curl(args, stdin, cb)
  local cmd = { "curl", "-s", "--max-time", "20" }
  vim.list_extend(cmd, args)
  local ok = pcall(vim.system, cmd, { stdin = stdin, text = true }, function(out)
    vim.schedule(function()
      cb(out.code == 0 and out.stdout or nil)
    end)
  end)
  if not ok then
    cb(nil)
  end
end

-- The server answers (or is started and waited for, up to 40 s).
function M.ensure_server(cb)
  curl({ url() .. "/v2/languages" }, nil, function(body)
    if body and body ~= "" then
      return cb(true)
    end
    if vim.g.typr_languagetool_url or vim.fn.executable "languagetool-server" == 0 then
      return cb(false, "LanguageTool not running (brew install languagetool)")
    end
    if not server then
      -- its launcher reads JAVA_HOME; a stale one breaks it
      local env
      local jdk = "/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home"
      if vim.uv.fs_stat(jdk) then
        env = { JAVA_HOME = jdk }
      end
      local port = tostring(vim.g.typr_languagetool_port or 8081)
      local ok, p = pcall(vim.system, { "languagetool-server", "--port", port }, { env = env })
      server = ok and p or nil
      if server then
        vim.api.nvim_create_autocmd("VimLeavePre", {
          once = true,
          callback = function()
            pcall(server.kill, server, 15)
          end,
        })
      end
    end
    local tries = 0
    local function poll()
      tries = tries + 1
      curl({ url() .. "/v2/languages" }, nil, function(b)
        if b and b ~= "" then
          cb(true)
        elseif tries < 80 then
          vim.defer_fn(poll, 500)
        else
          cb(false, "LanguageTool did not start")
        end
      end)
    end
    poll()
  end)
end

-- Learner mistakes LanguageTool lets through (checked 2026-12 against
-- LanguageTool 6.8). Each: a Lua pattern whose first capture is the part
-- to underline (with () positions), a message and a fix. Lowercased text.
M.learner_rules = {
  {
    -- I used to saving (but: be / get used to + -ing)
    find = function(t)
      for s, prev, e in t:gmatch "()(%a+) used to %a+ing()%f[%A]" do
        -- (m / re / s: I'm, you're, she's used to …)
        local be_get = { "am", "is", "are", "was", "were", "be", "been", "being", "get", "gets", "got", "getting" }
        if not vim.tbl_contains(be_get, prev) and not vim.tbl_contains({ "m", "re", "s", "not", "never" }, prev) then
          return s + #prev + 1, e
        end
      end
    end,
    message = "used to + base verb for past habits (I used to save); be / get used to + -ing",
  },
  {
    find = function(t)
      local s, e = t:find "wish %a+ would have"
      return s, e and e + 1
    end,
    message = "wish + had done for the past (I wish I had known), wish + past for now (I wish I had more time)",
  },
  {
    find = function(t)
      local s, e = t:find "suggest%a* %a+ to %a+"
      if s and t:sub(s, e):match "suggest%a* (%a+)" ~= "that" then
        return s, e + 1
      end
    end,
    message = "suggest (that) someone do / suggest doing: She suggested (that) I take a break",
  },
  {
    find = function(t)
      for s, e in t:gmatch "()%f[%a]mad?k?e?s? %a+ to %a+()" do
        local verb, obj = t:sub(s, e - 1):match "^(%a+) (%a+)"
        if
          (verb == "made" or verb == "make" or verb == "makes")
          and vim.tbl_contains({ "me", "you", "him", "her", "us", "them", "people", "everyone" }, obj)
        then
          return s, e
        end
      end
    end,
    message = "make / let someone do, without to: He made me wait",
  },
  {
    -- present perfect + a finished time, in one sentence: I have seen him
    -- yesterday (not after a modal: must have left last night is fine)
    find = function(t)
      local participles = " been seen gone done made had found left met taken told got bought sent spent lost won "
        .. "read written given known come become begun broken chosen eaten fallen forgotten heard kept paid "
      -- (and to: is thought to have left last year)
      local modals =
        { "must", "might", "could", "should", "would", "may", "can't", "couldn't", "wouldn't", "shouldn't", "to" }
      local base = 0
      for sentence in (t .. "."):gmatch "[^.!?]*[.!?]" do
        local finished = sentence:find "%f[%a]yesterday%f[%A]"
          or sentence:find "%f[%a]ago%f[%A]"
          or (function()
            for pre, w in sentence:gmatch "(%a*) ?last (%a+)" do
              local when = " week month year night weekend summer winter spring autumn monday tuesday "
                .. "wednesday thursday friday saturday sunday "
              if when:find(" " .. w .. " ", 1, true) and pre ~= "since" and pre ~= "the" and pre ~= "our" then
                return true
              end
            end
          end)()
        if finished then
          local words = {}
          for at, w in sentence:gmatch "()([%a']+)" do
            words[#words + 1] = { at, w }
          end
          for i, w in ipairs(words) do
            local nxt, prev = words[i + 1], words[i - 1]
            local is_aux = w[2] == "have" or w[2] == "has" or w[2]:match "'ve$"
            local pp = nxt and (nxt[2]:match "ed$" or participles:find(" " .. nxt[2] .. " ", 1, true))
            if is_aux and pp and not (prev and vim.tbl_contains(modals, prev[2])) then
              return base + w[1], base + w[1] + #w[2]
            end
          end
        end
        base = base + #sentence
      end
    end,
    message = "a finished time (yesterday, ago, last week …) takes the past simple: I saw him yesterday",
  },
  {
    find = function(t)
      local s, e = t:find "%f[%a]told that"
      return s, e and e + 1
    end,
    message = "tell someone (that) / say (that): He told me that … / He said that …",
  },
  {
    find = function(t)
      local s = t:find "^%s*al?though "
      if s then
        local b, e = t:find(", but ", s, true)
        if b then
          return b + 2, e
        end
      end
    end,
    message = "although … , but: use one of them (Although it was late, we kept working)",
  },
  {
    find = function(t)
      local s = t:find "%f[%a][a']?[mrs]?e? %a+ing [^.]-%f[%a]since%f[%A]"
      if s then
        local aux = t:match "%f[%a](am) %a+ing" or t:match "%f[%a](is) %a+ing" or t:match "%f[%a](are) %a+ing"
        if aux then
          local a = t:find("%f[%a]" .. aux .. " %a+ing")
          return a, a + #aux
        end
      end
    end,
    message = "since / for + now: present perfect (continuous): I have been living here since 2015",
  },
}

-- The learner rules' matches in text, in LanguageTool's shape.
function M.learner_matches(text)
  local lower, out = text:lower(), {}
  for _, r in ipairs(M.learner_rules) do
    local s, e = r.find(lower)
    if s and e and e > s then
      out[#out + 1] = {
        offset = vim.str_utfindex(text, "utf-16", s - 1),
        length = vim.str_utfindex(text:sub(s, e - 1), "utf-16"),
        message = r.message,
        replacements = {},
        own = true,
      }
    end
  end
  return out
end

-- Problems in text: { { offset, length (characters), message, replacements } }.
function M.check(text, cb)
  if type(vim.g.typr_check) == "function" then
    return cb(vim.g.typr_check(text))
  end
  M.ensure_server(function(ok, err)
    if not ok then
      return cb(nil, err)
    end
    curl(
      {
        "--data-urlencode",
        "language=" .. (vim.g.typr_languagetool_lang or "en-US"),
        "--data-urlencode",
        "text@-",
        url() .. "/v2/check",
      },
      text,
      function(body)
        local okj, data = pcall(vim.json.decode, body or "")
        if not okj or type(data) ~= "table" or type(data.matches) ~= "table" then
          return cb(nil, "LanguageTool gave no answer")
        end
        local out = {}
        for _, m in ipairs(data.matches) do
          local reps = {}
          for i = 1, math.min(3, #(m.replacements or {})) do
            reps[i] = m.replacements[i].value
          end
          out[#out + 1] = { offset = m.offset, length = m.length, message = m.message, replacements = reps }
        end
        -- and the learner mistakes it misses (where it found nothing itself)
        for _, own in ipairs(M.learner_matches(text)) do
          local overlaps = false
          for _, m in ipairs(out) do
            if own.offset < m.offset + m.length and m.offset < own.offset + own.length then
              overlaps = true
            end
          end
          if not overlaps then
            out[#out + 1] = own
          end
        end
        table.sort(out, function(a, b)
          return a.offset < b.offset
        end)
        cb(out)
      end
    )
  end)
end

-- The grammar point's key words found in text (lua/typr/plus/grammar.lua).
function M.key_words(text, topic)
  local set = require("typr.plus.grammar").gaps(text, topic)
  if not set then
    return {}
  end
  local found, word, prev = {}, {}, false
  local chars = require("typr.plus.shared").chars(text)
  for i = 1, #chars + 1 do
    if set[i] then
      word[#word + 1] = chars[i]
    elseif prev then
      found[#found + 1] = table.concat(word):lower()
      word = {}
    end
    prev = set[i] or false
  end
  return found
end

-- A character offset of the text (lines joined with \n; LanguageTool counts
-- UTF-16 units) to a buffer row and byte column.
local function pos_of(lines, offset)
  for row, l in ipairs(lines) do
    local units = vim.str_utfindex(l, "utf-16")
    if offset <= units then
      return row - 1, vim.str_byteindex(l, "utf-16", offset, false)
    end
    offset = offset - units - 1
  end
  local last = #lines
  return last - 1, #(lines[last] or "")
end

local function info_lines()
  local g = require "typr.plus.grammar"
  local out = {
    { { "  Write a sentence  ", "Title" }, { cur.level .. " · " .. cur.topic, "DiagnosticInfo" } },
    { { "  About    ", "Comment" }, { cur.subject } },
    { { "  Rule     ", "Comment" }, { g.note(cur.topic) or "" } },
    { { "  Example  ", "Comment" }, { cur.example, "Comment" } },
  }
  local r = cur.result
  if cur.claude then
    out[#out + 1] = { { "" } }
    out[#out + 1] = { { "  Claude", cur.claude_err and "DiagnosticWarn" or "Title" } }
    for l in (cur.claude .. "\n"):gmatch "([^\n]*)\n" do
      if l ~= "" then
        out[#out + 1] = { { "    " .. l, cur.claude_err and "Comment" or nil } }
      end
    end
  end
  if r then
    out[#out + 1] = { { "" } }
    if r.err then
      out[#out + 1] = { { "  " .. r.err, "DiagnosticError" } }
    elseif #r.problems == 0 then
      out[#out + 1] = { { "  ✓ no grammar or spelling problems found", "DiagnosticOk" } }
    else
      out[#out + 1] = {
        { ("  ✗ %d problem%s (underlined):"):format(#r.problems, #r.problems == 1 and "" or "s"), "DiagnosticWarn" },
      }
      for i, p in ipairs(r.problems) do
        if i > 4 then
          break
        end
        local fix = #p.replacements > 0 and (" → " .. table.concat(p.replacements, " / ")) or ""
        out[#out + 1] = { { ("    %s%s: "):format(p.bad, fix), "DiagnosticWarn" }, { p.message, "Comment" } }
      end
    end
    if not r.err then
      if #r.words > 0 then
        out[#out + 1] = { { "  ✓ uses the point: " .. table.concat(r.words, ", "), "DiagnosticOk" } }
      else
        out[#out + 1] = { { "  ✗ the " .. cur.topic .. " is not there yet (see the rule)", "DiagnosticWarn" } }
      end
    end
  end
  return out
end

local function render_info()
  if not (cur and cur.info_buf and vim.api.nvim_buf_is_valid(cur.info_buf)) then
    return
  end
  local lines, hls = {}, {}
  for i, segs in ipairs(info_lines()) do
    local text, col = "", 0
    for _, sg in ipairs(segs) do
      text = text .. sg[1]
      if sg[2] then
        hls[#hls + 1] = { i - 1, col, col + #sg[1], sg[2] }
      end
      col = col + #sg[1]
    end
    lines[i] = text
  end
  vim.bo[cur.info_buf].modifiable = true
  vim.api.nvim_buf_set_lines(cur.info_buf, 0, -1, false, lines)
  vim.bo[cur.info_buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(cur.info_buf, ns, 0, -1)
  for _, h in ipairs(hls) do
    vim.api.nvim_buf_set_extmark(cur.info_buf, ns, h[1], h[2], { end_col = h[3], hl_group = h[4] })
  end
  if cur.info_win and vim.api.nvim_win_is_valid(cur.info_win) then
    -- (long messages wrap: the height counts screen rows)
    local h = vim.api.nvim_win_text_height(cur.info_win, {}).all
    vim.api.nvim_win_set_height(cur.info_win, h)
    -- the writing window follows under it
    if cur.win and vim.api.nvim_win_is_valid(cur.win) then
      local c = vim.api.nvim_win_get_config(cur.info_win)
      vim.api.nvim_win_set_config(cur.win, { relative = "editor", row = c.row + h + 2, col = c.col })
    end
  end
end

-- A new prompt: the daily plan's point, else the weakest point of your
-- level half the time and any point of it otherwise.
function M.new_prompt(topic_wanted)
  local g, S = require "typr.plus.grammar", require "typr.plus.shared"
  local level = g.level()
  local pool = vim.tbl_filter(function(s)
    return not level or s[2] == level
  end, require "typr.constants.sentences")
  local topic = (type(topic_wanted) == "string" and topic_wanted)
    or S.force_topic
    or (math.random() < 0.5 and g.weakest(level))
    or pool[math.random(1, #pool)][3]
  local same = vim.tbl_filter(function(s)
    return s[3] == topic
  end, pool)
  if #same == 0 then
    same = vim.tbl_filter(function(s)
      return s[3] == topic
    end, require "typr.constants.sentences")
  end
  local ex = same[math.random(1, #same)]
  cur.topic, cur.level, cur.example = topic, ex[2], ex[1]
  cur.subject = M.subjects[math.random(1, #M.subjects)]
  cur.checked, cur.result, cur.claude = false, nil, nil
  if cur.buf and vim.api.nvim_buf_is_valid(cur.buf) then
    vim.api.nvim_buf_set_lines(cur.buf, 0, -1, false, { "" })
    vim.diagnostic.reset(ns, cur.buf)
  end
  render_info()
end

-- Claude ------------------------------------------------------------------

M.claude_system = table.concat({
  "You are an English writing coach for an adult learner (B1 to C1) who uses English at work.",
  "The learner wrote one sentence to practise a grammar point.",
  "Reply in at most 4 short lines of plain text, no markdown:",
  "1) Correct? yes / no, and the mistake if any.",
  "2) Natural? How a fluent speaker would say it, as one improved sentence (or 'already natural').",
  "3) One short tip about word choice, collocation or register.",
  "Be direct and kind. Do not repeat the rule unless it was misused.",
}, " ")

local function api_key(cb)
  local key = vim.env.ANTHROPIC_API_KEY
  if key and key ~= "" then
    return cb(key)
  end
  local cmd = vim.g.typr_claude_key_cmd
  if type(cmd) ~= "table" then
    return cb(nil)
  end
  pcall(vim.system, cmd, { text = true }, function(out)
    vim.schedule(function()
      local k = out.code == 0 and vim.trim((out.stdout or ""):match "[^\n]*") or nil
      cb(k ~= "" and k or nil)
    end)
  end)
end

-- Ask Claude about text (ctx: topic, level, subject). cb(answer) or cb(nil, err).
function M.ask(text, ctx, cb)
  if type(vim.g.typr_ask) == "function" then
    return cb(vim.g.typr_ask(text, ctx))
  end
  api_key(function(key)
    if not key then
      return cb(nil, "Claude feedback needs ANTHROPIC_API_KEY (or vim.g.typr_claude_key_cmd)")
    end
    local body = vim.json.encode {
      model = vim.g.typr_claude_model or "claude-opus-5-5",
      max_tokens = 2000,
      output_config = { effort = "low" },
      fallbacks = "default",
      system = M.claude_system,
      messages = {
        {
          role = "user",
          content = ("Grammar point: %s (%s). Topic: %s.\nSentence: %s"):format(
            ctx.topic,
            ctx.level,
            ctx.subject,
            text
          ),
        },
      },
    }
    -- the key goes in a private file, not on the command line
    local hdr = vim.fn.tempname()
    vim.fn.writefile({ "x-api-key: " .. key }, hdr)
    vim.uv.fs_chmod(hdr, 384) -- 0600
    local ok = pcall(vim.system, {
      "curl",
      "-s",
      "--max-time",
      "60",
      "https://api.anthropic.com/v1/messages",
      "-H",
      "content-type: application/json",
      "-H",
      "anthropic-version: 2026-10-21",
      "-H",
      "anthropic-beta: server-side-fallback-2026-07-01",
      "-H",
      "@" .. hdr,
      "-d",
      "@-",
    }, { stdin = body, text = true }, function(out)
      os.remove(hdr)
      vim.schedule(function()
        local okj, r = pcall(vim.json.decode, out.stdout or "")
        if not okj or type(r) ~= "table" then
          return cb(nil, "no answer from the Claude API")
        end
        if r.type == "error" then
          return cb(nil, "Claude API: " .. ((r.error or {}).message or "error"))
        end
        if r.stop_reason == "refusal" then
          return cb(nil, "Claude declined this one")
        end
        local parts = {}
        for _, b in ipairs(r.content or {}) do
          if b.type == "text" then
            parts[#parts + 1] = b.text
          end
        end
        local answer = vim.trim(table.concat(parts, "\n"))
        cb(answer ~= "" and answer or nil, answer == "" and "empty answer" or nil)
      end)
    end)
    if not ok then
      os.remove(hdr)
      cb(nil, "curl failed to start")
    end
  end)
end

-- C-f: Claude's feedback on what is written.
function M.run_feedback()
  if not cur or not vim.api.nvim_buf_is_valid(cur.buf) then
    return
  end
  local text = vim.trim(table.concat(vim.api.nvim_buf_get_lines(cur.buf, 0, -1, false), " "))
  if text == "" then
    return
  end
  cur.claude = "asking Claude…"
  render_info()
  local mine = cur
  M.ask(text, { topic = cur.topic, level = cur.level, subject = cur.subject }, function(answer, err)
    if mine ~= cur then
      return
    end
    cur.claude = answer or err
    cur.claude_err = answer == nil
    render_info()
  end)
end

-- C-s: check what is written.
function M.run_check()
  if not cur or not vim.api.nvim_buf_is_valid(cur.buf) then
    return
  end
  local lines = vim.api.nvim_buf_get_lines(cur.buf, 0, -1, false)
  local text = vim.trim(table.concat(lines, "\n"))
  if text == "" then
    return
  end
  cur.result = { err = "checking with LanguageTool…", problems = {}, words = {} }
  render_info()
  local mine = cur
  M.check(table.concat(lines, "\n"), function(matches, err)
    if mine ~= cur then
      return -- closed or a new prompt meanwhile
    end
    if not matches then
      cur.result = { err = err or "LanguageTool failed", problems = {}, words = {} }
      return render_info()
    end
    local diags, problems = {}, {}
    for _, m in ipairs(matches) do
      local r1, c1 = pos_of(lines, m.offset)
      local r2, c2 = pos_of(lines, m.offset + m.length)
      local bad = (lines[r1 + 1] or ""):sub(c1 + 1, r1 == r2 and c2 or nil)
      problems[#problems + 1] = { bad = bad, message = m.message, replacements = m.replacements or {} }
      local fix = #(m.replacements or {}) > 0 and (" → " .. table.concat(m.replacements, " / ")) or ""
      diags[#diags + 1] = {
        lnum = r1,
        col = c1,
        end_lnum = r2,
        end_col = c2,
        severity = vim.diagnostic.severity.WARN,
        message = m.message .. fix,
        source = "LanguageTool",
      }
    end
    vim.diagnostic.set(
      ns,
      cur.buf,
      diags,
      { virtual_text = false, virtual_lines = false, underline = true, signs = false }
    )
    cur.result = { problems = problems, words = M.key_words(text, cur.topic) }
    if not cur.checked then
      cur.checked = true
      local g = require "typr.plus.grammar"
      g.record_written(cur.topic, { problems = #problems, used = #cur.result.words > 0 })
      require("typr.plus.stats").save()
    end
    render_info()
  end)
end

function M.close()
  if not cur then
    return
  end
  for _, w in ipairs { cur.win, cur.info_win } do
    if w and vim.api.nvim_win_is_valid(w) then
      vim.api.nvim_win_close(w, true)
    end
  end
  cur = nil
end

-- opts.topic: the grammar point of the first prompt (the daily plan's).
function M.open(opts)
  opts = opts or {}
  if cur then
    M.close()
  end
  cur = {}
  local width = math.min(84, vim.o.columns - 4)
  local col = math.floor((vim.o.columns - width) / 2)
  local row = math.max(1, math.floor(vim.o.lines / 2) - 10)
  cur.info_buf = vim.api.nvim_create_buf(false, true)
  vim.bo[cur.info_buf].bufhidden = "wipe"
  cur.info_win = vim.api.nvim_open_win(cur.info_buf, false, {
    relative = "editor",
    row = row,
    col = col,
    width = width,
    height = 4,
    style = "minimal",
    border = "rounded",
    title = " write ",
    title_pos = "center",
    focusable = false,
    zindex = 150,
  })
  vim.wo[cur.info_win].wrap = true
  cur.buf = vim.api.nvim_create_buf(false, true)
  vim.bo[cur.buf].bufhidden = "wipe"
  vim.bo[cur.buf].filetype = "typrwrite"
  cur.win = vim.api.nvim_open_win(cur.buf, true, {
    relative = "editor",
    row = row + 6,
    col = col,
    width = width,
    height = 4,
    style = "minimal",
    border = "rounded",
    title = " your sentence ",
    title_pos = "center",
    footer = " C-s check · C-f Claude · C-n new prompt · q close (normal mode) ",
    footer_pos = "center",
    zindex = 150,
  })
  vim.wo[cur.win].wrap = true
  vim.wo[cur.win].linebreak = true
  vim.wo[cur.win].spell = false -- LanguageTool does the checking
  vim.b[cur.buf].completion = false
  vim.b[cur.buf].copilot_disabled = true
  local buf = cur.buf
  for _, mode in ipairs { "n", "i" } do
    vim.keymap.set(mode, "<C-s>", M.run_check, { buffer = buf, desc = "Check the sentence (LanguageTool)" })
    vim.keymap.set(mode, "<C-n>", function()
      M.new_prompt()
    end, { buffer = buf, desc = "New prompt" })
    vim.keymap.set(mode, "<C-f>", M.run_feedback, { buffer = buf, desc = "Claude: how natural is it?" })
  end
  vim.keymap.set("n", "<CR>", M.run_check, { buffer = buf, desc = "Check the sentence" })
  vim.keymap.set("n", "q", M.close, { buffer = buf, nowait = true, desc = "Close" })
  vim.api.nvim_create_autocmd("BufWipeout", {
    buffer = buf,
    once = true,
    callback = function()
      vim.schedule(M.close)
    end,
  })
  M.new_prompt(opts.topic)
  vim.cmd.startinsert()
  -- start the server now: the first check is then quick
  if type(vim.g.typr_check) ~= "function" then
    M.ensure_server(function() end)
  end
  return cur
end

function M.current()
  return cur
end

return M
