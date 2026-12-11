-- Text for the extra test types (lua/typr/plus/content.lua lists them all).
-- Each function returns one line that fits the window (or nil), except
-- passage(), which fills n lines.
local M = {}

local function fits(state, l)
  return #l > 0 and vim.api.nvim_strwidth(l) < state.w_with_pad
end

-- Draw items until a line of `count` of them fits.
local function line_of(state, count, draw)
  for _ = 1, 50 do
    local items = {}
    for _ = 1, count do
      items[#items + 1] = draw()
    end
    local l = table.concat(items, " ")
    if fits(state, l) then
      return l
    end
    count = math.max(2, count - 1)
  end
end

local function pick(list)
  return list[math.random(1, #list)]
end

-- symbols ------------------------------------------------------------------

M.symbol_tokens = {
  "() => {}",
  "!==",
  "===",
  "a && b",
  "x || y",
  "::",
  "->",
  "<T>",
  "@Override",
  "[]",
  "{}",
  "${x}",
  "a?.b",
  "a ?? b",
  "i += 2",
  "n -= 1",
  "a <= b",
  "a >= b",
  "x != y",
  "/* */",
  "// todo",
  "#{id}",
  "a[i]",
  "f(x)",
  "x != null",
  "i++",
  "--n",
  "*ptr",
  "&ref",
  "%s",
  "\\n",
  "fn()",
  "[1, 2]",
  "{ a: 1 }",
  "<div>",
  "</p>",
  "@Bean",
  "List<String>",
  "Map<K, V>",
  "a ? b : c",
  "x -> x * 2",
  "$HOME",
  "~/.config",
  "| grep",
  "2>&1",
  "'s'",
  '"s"',
  "`cmd`",
  "a ^ b",
  "a | b",
  "50%",
  "#!/bin/sh",
  "@param",
  "x = y;",
  "if (a) {",
  "} else {",
  "};",
  "a.b.c",
  "c:\\tmp",
  "~/u/*.lua",
  "<= 0",
  "!ok",
  "(a, b)",
  "[[x]]",
  "{{ v }}",
}

function M.symbols(state)
  return line_of(state, 9, function()
    return pick(M.symbol_tokens)
  end)
end

-- shell --------------------------------------------------------------------

-- Anything that may hold a secret or a person: never shown.
local secret_words = {
  "token",
  "passw",
  "secret",
  "apikey",
  "api_key",
  "authoriz",
  "bearer",
  "private",
  "credential",
  "ghp_",
  "gho_",
  "xox",
  "sk-",
  "akia",
  "cookie",
  "session",
  "otp",
  "--pass",
}

function M.is_secret(l)
  local lower = l:lower()
  for _, w in ipairs(secret_words) do
    if lower:find(w, 1, true) then
      return true
    end
  end
  if l:find "%s%-p%S" or l:find "^export %w+=" or l:find "=%S%S%S%S%S%S%S%S%S%S%S%S%S%S%S%S" then
    return true
  end
  if l:find "[%w._%%+-]+@[%w.-]+%.%a%a" then
    return true
  end -- e-mail
  for tok in l:gmatch "%S+" do
    -- long letter + digit runs: keys, hashes, tokens
    if #tok >= 24 and tok:find "%d" and tok:find "%a" and not tok:find "/" then
      return true
    end
  end
  return false
end

local shell_cache
function M.shell_lines()
  if shell_cache then
    return shell_cache
  end
  local file = vim.env.HISTFILE or vim.fn.expand "~/.zsh_history"
  local out, seen = {}, {}
  if vim.uv.fs_stat(file) then
    local ok, lines = pcall(vim.fn.readfile, file, "", -20000)
    for _, l in ipairs(ok and lines or {}) do
      l = l:gsub("^: %d+:%d+;", ""):gsub("%s+$", "")
      if
        #l >= 12
        and not l:find "\\$"
        and l:match "^[%g ]+$"
        and l:find "^%a"
        and not seen[l]
        and not M.is_secret(l)
      then
        seen[l] = true
        out[#out + 1] = l
      end
    end
  end
  shell_cache = out
  return out
end

function M.shell(state)
  local lines = vim.tbl_filter(function(l)
    return fits(state, l)
  end, M.shell_lines())
  return #lines > 0 and pick(lines) or nil
end

-- names (identifiers from your code) ---------------------------------------

local names_cache
function M.names_list()
  if names_cache and #names_cache > 0 then
    return names_cache
  end
  local files, out, seen = require("typr.plus.content").files(), {}, {}
  for _ = 1, math.min(#files, 60) do
    local f = files[math.random(1, #files)]
    local st = vim.uv.fs_stat(f)
    if st and st.size < 300000 then
      for _, l in ipairs(vim.fn.readfile(f)) do
        for tok in l:gmatch "[%a_][%w_]+" do
          if
            #tok >= 8
            and #tok <= 32
            and not seen[tok]
            and (tok:find "%l%u" or tok:find "^%u[%u%d]*_[%u%d_]+$" or tok:find "%l_%l")
          then
            seen[tok] = true
            out[#out + 1] = tok
          end
        end
      end
    end
  end
  names_cache = out
  return out
end

function M.names(state)
  local list = M.names_list()
  if #list == 0 then
    return nil
  end
  return line_of(state, 6, function()
    return pick(list)
  end)
end

-- numbers ------------------------------------------------------------------

local r = math.random
M.number_kinds = {
  function()
    return ("%04d-%02d-%02d"):format(r(2019, 2030), r(1, 12), r(1, 28))
  end,
  function()
    return ("%02d:%02d"):format(r(0, 23), r(0, 59))
  end,
  function()
    return ("$%d.%02d"):format(r(1, 999), r(0, 99))
  end,
  function()
    return ("%d.%d.%d"):format(r(0, 12), r(0, 30), r(0, 9))
  end,
  function()
    return ("%03d-555-%04d"):format(r(200, 989), r(0, 9999))
  end,
  function()
    return ("%d.%d%%"):format(r(0, 99), r(0, 9))
  end,
  function()
    return ("%d,%03d"):format(r(1, 99), r(0, 999))
  end,
  function()
    return (":%d"):format(pick { 80, 443, 3000, 5432, 6379, 8080, 8443, 9090, 27017 })
  end,
  function()
    return ("10.%d.%d.%d"):format(r(0, 255), r(0, 255), r(1, 254))
  end,
  function()
    return ("#%d"):format(r(1, 9999))
  end,
  function()
    return ("x%d"):format(r(2, 64))
  end,
  function()
    return ("%d/%d"):format(r(1, 12), r(1, 31))
  end,
}

function M.numbers(state)
  return line_of(state, 8, function()
    return pick(M.number_kinds)()
  end)
end

-- passage fallback (no paragraph fits n lines): whole sentences, wrapped -----

function M.passage(state, n)
  local sentences, words = require "typr.constants.sentences", {}
  while #words < n * 16 do
    for w in pick(sentences)[1]:gmatch "%S+" do
      words[#words + 1] = w
    end
  end
  local lines, cur, i = {}, {}, 1
  local width = state.w_with_pad - 2
  while #lines < n and i <= #words do
    local try = #cur == 0 and words[i] or (table.concat(cur, " ") .. " " .. words[i])
    if vim.api.nvim_strwidth(try) > width then
      lines[#lines + 1] = table.concat(cur, " ")
      cur = {}
    else
      cur[#cur + 1] = words[i]
      i = i + 1
    end
  end
  if #lines < n and #cur > 0 then
    lines[#lines + 1] = table.concat(cur, " ")
  end
  for k = 1, #lines - 1 do
    lines[k] = lines[k] .. " "
  end
  return lines
end

-- writing: sentences from your own Markdown --------------------------------

-- Markdown to plain sentences: code, headings, tables, lists and quotes out;
-- links and emphasis to their text.
function M.prose_sentences(lines)
  local out, fence, para = {}, false, {}
  local function flush()
    local text = table.concat(para, " ")
    para = {}
    text = text:gsub("%[([^%]]+)%]%b()", "%1"):gsub("`[^`]*`", ""):gsub("%*%*", ""):gsub("__", "")
    text = text:gsub("%s+", " ")
    for s in text:gmatch "[^%.!?]+[%.!?]" do
      s = vim.trim(s)
      if #s >= 30 and s:match "^%u" and s:match "^[%g ]+$" and not s:find "[<>|{}%[%]]" then
        out[#out + 1] = s
      end
    end
  end
  for _, l in ipairs(lines) do
    if l:match "^%s*```" then
      fence = not fence
      flush()
    elseif fence or l:match "^%s*$" or l:match "^%s*[#|>%-%*]" or l:match "^%s*%d+%." then
      flush()
    else
      para[#para + 1] = vim.trim(l)
    end
  end
  flush()
  return out
end

function M.writing(state)
  local files = require("typr.plus.content").files { "md" }
  for _ = 1, 30 do
    if #files == 0 then
      return nil
    end
    local f = pick(files)
    local st = vim.uv.fs_stat(f)
    if st and st.size < 500000 then
      local cands = vim.tbl_filter(function(s)
        return fits(state, s)
      end, M.prose_sentences(vim.fn.readfile(f)))
      if #cands > 0 then
        return pick(cands), vim.fn.fnamemodify(f, ":t")
      end
    end
  end
end

return M
