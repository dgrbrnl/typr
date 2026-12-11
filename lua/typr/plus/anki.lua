-- :TyprAnki — your practice as Anki cards, for the phone (AnkiDroid,
-- AnkiMobile) or the desktop: the sentences due for review, then those of
-- your weakest grammar points, up to 60.
--   front  the sentence with its grammar words hidden, and its audio
--   back   the whole sentence, the level, the grammar point and its rule
-- Written to vim.g.typr_anki_dir (~/Documents/typr-anki): typr-cards.txt
-- (File → Import in Anki; deck "typr English") and typr-*.mp3 (macOS say +
-- ffmpeg), which go into Anki's collection.media folder (copied there
-- directly when this machine's Anki profile "User 1" exists).
local M = {}

M.max = 60

local function dir()
  return vim.fn.expand(vim.g.typr_anki_dir or "~/Documents/typr-anki")
end

local function esc(s)
  return (s:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub("\t", " "))
end

-- The entries to export: due reviews first, then the weakest points'
-- sentences (collocations included), no repeats.
function M.pick()
  local grammar, content = require "typr.plus.grammar", require "typr.plus.content"
  local all = {}
  for _, s in ipairs(require "typr.constants.sentences") do
    all[#all + 1] = s
  end
  vim.list_extend(all, content.collocations())
  local by_text = {}
  for _, s in ipairs(all) do
    by_text[s[1]] = s
  end
  local out, seen = {}, {}
  local function add(e)
    if e and not seen[e[1]] and #out < M.max and grammar.gaps(e[1], e[3]) then
      seen[e[1]] = true
      out[#out + 1] = e
    end
  end
  for _, text in ipairs(grammar.due()) do
    add(by_text[text])
  end
  local ranked = grammar.ranked()
  local topics = {}
  for i = 1, math.min(5, #ranked) do
    topics[#topics + 1] = ranked[i][1]
  end
  if #topics == 0 then
    topics = { grammar.weakest(grammar.level()) }
  end
  for _, topic in ipairs(topics) do
    local n = 0
    for _, s in ipairs(all) do
      if s[3] == topic and n < 10 then
        local before = #out
        add(s)
        n = n + (#out > before and 1 or 0)
      end
    end
  end
  return out
end

-- The front: the gaps as ____.
function M.front(e)
  local set = require("typr.plus.grammar").gaps(e[1], e[3]) or {}
  local chars, out = require("typr.plus.shared").chars(e[1]), {}
  local i = 1
  while i <= #chars do
    if set[i] then
      while set[i] do
        i = i + 1
      end
      out[#out + 1] = "____"
    else
      out[#out + 1] = chars[i]
      i = i + 1
    end
  end
  return table.concat(out)
end

local function audio_name(text)
  return "typr-" .. vim.fn.sha256(text):sub(1, 12) .. ".mp3"
end

-- Write the cards (and, on macOS, the audio). cb(path, count, audio count).
function M.export(cb)
  local entries = M.pick()
  local d = dir()
  vim.fn.mkdir(d, "p")
  local grammar = require "typr.plus.grammar"
  local can_say = vim.fn.has "mac" == 1 and vim.fn.executable "say" == 1 and vim.fn.executable "ffmpeg" == 1
  local lines = {
    "#separator:tab",
    "#html:true",
    "#notetype:Basic",
    "#deck:typr English",
    "#tags column:3",
  }
  for _, e in ipairs(entries) do
    local sound = can_say and ("[sound:" .. audio_name(e[1]) .. "]") or ""
    local front = esc(M.front(e)) .. "<br><small>" .. esc(e[3]) .. "</small> " .. sound
    local back = "<b>"
      .. esc(e[1])
      .. "</b><br>"
      .. esc(e[2] .. " · " .. e[3])
      .. "<br><i>"
      .. esc(grammar.note(e[3]) or "")
      .. "</i>"
    lines[#lines + 1] = table.concat({ front, back, "typr " .. e[2] .. " " .. e[3]:gsub("[^%w]+", "_") }, "\t")
  end
  local path = d .. "/typr-cards.txt"
  vim.fn.writefile(lines, path)
  if not can_say then
    return cb(path, #entries, 0)
  end
  -- audio, one at a time (say, then ffmpeg to mp3); existing files kept
  local media = vim.fn.expand "~/Library/Application Support/Anki2/User 1/collection.media"
  local has_media = vim.fn.isdirectory(media) == 1
  local made, i = 0, 0
  local function step()
    i = i + 1
    local e = entries[i]
    if not e then
      return cb(path, #entries, made, has_media and media or nil)
    end
    local mp3 = d .. "/" .. audio_name(e[1])
    local function copy()
      if has_media then
        vim.uv.fs_copyfile(mp3, media .. "/" .. audio_name(e[1]))
      end
    end
    if vim.uv.fs_stat(mp3) then
      made = made + 1
      copy()
      return step()
    end
    local aiff = vim.fn.tempname() .. ".aiff"
    vim.system({ "say", "-o", aiff, "--", e[1] }, {}, function(o1)
      if o1.code ~= 0 then
        return vim.schedule(step)
      end
      vim.system(
        { "ffmpeg", "-hide_banner", "-loglevel", "error", "-i", aiff, "-q:a", "5", "-y", mp3 },
        {},
        function(o2)
          os.remove(aiff)
          vim.schedule(function()
            if o2.code == 0 then
              made = made + 1
              copy()
            end
            step()
          end)
        end
      )
    end)
  end
  step()
end

function M.run()
  vim.notify("typr: writing Anki cards…", vim.log.levels.INFO)
  M.export(function(path, n, audio, media)
    local where = media and ("audio copied into Anki (" .. media .. ")")
      or "copy the .mp3 files into Anki's collection.media folder"
    vim.notify(
      ("typr: %d cards in %s (%d with audio). In Anki: File → Import that file; %s."):format(n, path, audio, where),
      vim.log.levels.INFO
    )
  end)
end

return M
