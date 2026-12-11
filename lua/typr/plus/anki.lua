-- :TyprAnki — your practice as Anki cards, for the phone (AnkiDroid,
-- AnkiMobile) or the desktop: the sentences due for review, then those of
-- your weakest grammar points, up to 60.
--   front  the sentence with its grammar words hidden, and its audio
--   back   the whole sentence, the level, the grammar point and its rule
-- Written to vim.g.typr_anki_dir (~/Documents/typr-anki): typr-cards.txt
-- (File → Import in Anki; deck "typr English") and typr-*.mp3 (macOS say +
-- ffmpeg), which go into Anki's collection.media folder (copied there
-- directly when this machine's Anki profile "User 1" exists).
-- With Anki open and the AnkiConnect add-on (2055492159), the new cards go
-- straight into the deck instead (cards already there are skipped);
-- vim.g.typr_ankiconnect_url (http://127.0.0.1:8765). run_sync() does it
-- headless (the Sunday reminder).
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

-- AnkiConnect ------------------------------------------------------------

local function connect_url()
  return vim.g.typr_ankiconnect_url or "http://127.0.0.1:8765"
end

-- One AnkiConnect call: cb(result) or cb(nil, err).
function M.connect(action, params, cb)
  local body = vim.json.encode { action = action, version = 6, params = params or vim.empty_dict() }
  local ok = pcall(vim.system, { "curl", "-s", "-m", "20", connect_url(), "-X", "POST", "-d", "@-" }, {
    stdin = body,
    text = true,
  }, function(out)
    vim.schedule(function()
      local okj, r = pcall(vim.json.decode, out.stdout or "")
      if out.code ~= 0 or not okj or type(r) ~= "table" then
        return cb(nil, "Anki is not open (or AnkiConnect is missing)")
      end
      if r.error ~= nil and r.error ~= vim.NIL then
        return cb(nil, tostring(r.error))
      end
      cb(r.result)
    end)
  end)
  if not ok then
    cb(nil, "curl failed to start")
  end
end

-- Add the cards to the deck: the audio first, then the notes Anki doesn't
-- have yet (same front = the same card). cb(added, already) or cb(nil, err).
function M.push(cards, cb)
  local deck = "typr English"
  M.connect("createDeck", { deck = deck }, function(_, err)
    if err then
      return cb(nil, err)
    end
    local notes = {}
    for _, c in ipairs(cards) do
      notes[#notes + 1] = {
        deckName = deck,
        modelName = "Basic",
        fields = { Front = c.front, Back = c.back },
        tags = vim.split(c.tags, " ", { trimempty = true }),
        options = { allowDuplicate = false, duplicateScope = "deck" },
      }
    end
    M.connect("canAddNotes", { notes = notes }, function(can, err2)
      if not can then
        return cb(nil, err2)
      end
      local new, media = {}, {}
      for i, yes in ipairs(can) do
        if yes then
          new[#new + 1] = notes[i]
          if cards[i].audio then
            media[#media + 1] = cards[i].audio
          end
        end
      end
      if #new == 0 then
        return cb(0, #cards)
      end
      local function store(i)
        if i > #media then
          return M.connect("addNotes", { notes = new }, function(ids, err3)
            if not ids then
              return cb(nil, err3)
            end
            local n = 0
            for _, id in ipairs(ids) do
              n = n + ((id ~= vim.NIL and id) and 1 or 0)
            end
            cb(n, #cards - #new)
          end)
        end
        M.connect("storeMediaFile", { filename = vim.fs.basename(media[i]), path = media[i] }, function()
          store(i + 1)
        end)
      end
      store(1)
    end)
  end)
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
  M.last_cards = {}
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
    local tags = "typr " .. e[2] .. " " .. e[3]:gsub("[^%w]+", "_")
    lines[#lines + 1] = table.concat({ front, back, tags }, "\t")
    M.last_cards[#M.last_cards + 1] = {
      front = front,
      back = back,
      tags = tags,
      audio = can_say and (d .. "/" .. audio_name(e[1])) or nil,
    }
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

-- :TyprAnki — straight into Anki when it is open, else the import file.
function M.run()
  vim.notify("typr: writing Anki cards…", vim.log.levels.INFO)
  M.export(function(path, n, audio, media)
    M.push(M.last_cards, function(added, already)
      if added then
        return vim.notify(
          ('typr: %d new cards added to Anki\'s "typr English" deck (%d already there).'):format(added, already),
          vim.log.levels.INFO
        )
      end
      M.notify_file(path, n, audio, media)
    end)
  end)
end

-- Headless (the Sunday reminder): export and add to Anki, then print one
-- line: "added N", "file N" (Anki closed) or "error ...".
function M.run_sync()
  local line
  M.export(function(path, n)
    M.push(M.last_cards, function(added, err_or_already)
      line = added and ("added " .. added) or ("file " .. n .. " " .. path .. " (" .. tostring(err_or_already) .. ")")
    end)
  end)
  vim.wait(300000, function()
    return line ~= nil
  end, 200)
  io.stdout:write((line or "error: timed out") .. "\n")
end

function M.notify_file(path, n, audio, media)
  local where = media and ("audio copied into Anki (" .. media .. ")")
    or "copy the .mp3 files into Anki's collection.media folder"
  vim.notify(
    ("typr: %d cards in %s (%d with audio). Anki is closed: File → Import that file; %s."):format(
      n,
      path,
      audio,
      where
    ),
    vim.log.levels.INFO
  )
end

return M
