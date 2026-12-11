-- Say the sentence (S after a sentence test): your voice is recorded
-- (ffmpeg), written down by whisper.cpp on this machine, and compared word
-- by word with the sentence: the words heard right, and those heard as
-- something else (practise saying those). Nothing leaves the computer.
--   vim.g.typr_mic          the input: an avfoundation name or index on
--                           macOS (default: the system's default input), a
--                           PulseAudio source on Linux
--   vim.g.typr_whisper_model  the model (default
--                           ~/.local/share/whisper/ggml-base.en.bin)
--   vim.g.typr_hear = function(expected) → text: instead of recording (tests)
-- S starts, S again stops (or it stops by itself after the sentence's time).
-- R plays your recording back (the last one is kept until the next, or
-- until Neovim exits); vim.g.typr_replay_voice = true plays it by itself
-- after each S.
local M = {}

local rec -- { proc, path, timer, expected, on_done }
local player -- the playback process
M.last_recording = nil -- the wav of your last S

function M.model()
  return vim.g.typr_whisper_model or vim.fn.expand "~/.local/share/whisper/ggml-base.en.bin"
end

-- What is missing to speak, or nil.
function M.missing()
  if type(vim.g.typr_hear) == "function" then
    return nil
  end
  if vim.fn.executable "ffmpeg" == 0 then
    return "ffmpeg is not installed"
  end
  if vim.fn.executable "whisper-cli" == 0 then
    return "whisper-cli is not installed (brew install whisper-cpp)"
  end
  if not vim.uv.fs_stat(M.model()) then
    return "no whisper model at " .. M.model()
  end
end

function M.recording()
  return rec ~= nil
end

-- Words to compare: lowercase, punctuation out, contractions spelled out.
local expand = {
  ["n't"] = " not",
  ["'re"] = " are",
  ["'ve"] = " have",
  ["'ll"] = " will",
  ["'m"] = " am",
  ["'d"] = " would",
}
function M.words(text)
  text = text:lower():gsub("’", "'"):gsub("can't", "can not"):gsub("won't", "will not")
  for suffix, full in pairs(expand) do
    text = text:gsub("(%a)" .. vim.pesc(suffix) .. "%f[^%a]", "%1" .. full)
  end
  -- it's / that's / what's: is
  text = text:gsub("(%a)'s%f[^%a]", "%1 is")
  local out = {}
  for w in text:gmatch "[%w']+" do
    w = w:gsub("^'+", ""):gsub("'+$", "")
    if w ~= "" then
      out[#out + 1] = w
    end
  end
  return out
end

-- How much of expected was heard: words right (in order, longest common
-- subsequence), all words, and the expected words that were not heard.
function M.compare(expected, heard)
  local a, b = M.words(expected), M.words(heard)
  local n, m = #a, #b
  local L = {}
  for i = 0, n do
    L[i] = {}
    for j = 0, m do
      L[i][j] = 0
    end
  end
  for i = n - 1, 0, -1 do
    for j = m - 1, 0, -1 do
      if a[i + 1] == b[j + 1] then
        L[i][j] = L[i + 1][j + 1] + 1
      else
        L[i][j] = math.max(L[i + 1][j], L[i][j + 1])
      end
    end
  end
  local missed, i, j = {}, 0, 0
  while i < n do
    if j < m and a[i + 1] == b[j + 1] then
      i, j = i + 1, j + 1
    elseif j < m and L[i][j + 1] >= L[i + 1][j] then
      j = j + 1
    else
      missed[#missed + 1] = a[i + 1]
      i = i + 1
    end
  end
  return L[0][0], n, missed
end

local function finish(text, err)
  local r = rec
  rec = nil
  if r.timer then
    r.timer:stop()
    r.timer:close()
  end
  -- keep this recording for R (the one before goes)
  if r.path then
    if M.last_recording and M.last_recording ~= r.path then
      M.forget(M.last_recording)
    end
    M.last_recording = vim.uv.fs_stat(r.path) and r.path or nil
  end
  if not text then
    return r.on_done { err = err or "nothing heard" }
  end
  local right, total, missed = M.compare(r.expected, text)
  r.on_done { heard = vim.trim(text), right = right, total = total, missed = missed }
end

local function transcribe()
  local r = rec
  local ok = pcall(vim.system, { "whisper-cli", "-m", M.model(), "-f", r.path, "-nt", "-np", "-l", "en" }, {
    text = true,
  }, function(out)
    vim.schedule(function()
      if rec ~= r then
        return
      end
      local text = out.code == 0 and vim.trim((out.stdout or ""):gsub("%[[^%]]*%]", ""):gsub("%s+", " ")) or nil
      finish(text ~= "" and text or nil, out.code ~= 0 and "whisper failed" or nil)
    end)
  end)
  if not ok then
    finish(nil, "whisper-cli failed to start")
  end
end

local function record_cmd(path, seconds)
  local mic = vim.g.typr_mic
  if vim.fn.has "mac" == 1 then
    return {
      "ffmpeg",
      "-hide_banner",
      "-loglevel",
      "error",
      "-f",
      "avfoundation",
      "-i",
      ":" .. tostring(mic or "default"),
      "-ac",
      "1",
      "-ar",
      "16000",
      "-t",
      tostring(seconds),
      "-y",
      path,
    }
  end
  return {
    "ffmpeg",
    "-hide_banner",
    "-loglevel",
    "error",
    "-f",
    "pulse",
    "-i",
    tostring(mic or "default"),
    "-ac",
    "1",
    "-ar",
    "16000",
    "-t",
    tostring(seconds),
    "-y",
    path,
  }
end

-- Start recording expected being said; on_done({ heard, right, total,
-- missed } or { err }) once it is written down; on_phase("writing") when
-- the recording is over and whisper is at work.
function M.start(expected, on_done, on_phase)
  if rec then
    return M.stop()
  end
  if type(vim.g.typr_hear) == "function" then
    rec = { expected = expected, on_done = on_done }
    return finish(vim.g.typr_hear(expected))
  end
  local miss = M.missing()
  if miss then
    return on_done { err = miss }
  end
  -- about 2.5 words a second, slow speech included, plus a margin
  local seconds = math.max(4, math.ceil(#M.words(expected) / 2 + 3))
  local path = vim.fn.tempname() .. ".wav"
  rec = { expected = expected, on_done = on_done, path = path }
  local r = rec
  local ok, proc = pcall(vim.system, record_cmd(path, seconds), { stdin = true }, function()
    vim.schedule(function()
      if rec ~= r then
        return
      end
      local st = vim.uv.fs_stat(path)
      if not st or st.size < 2000 then
        return finish(nil, "nothing recorded (microphone allowed for the terminal?)")
      end
      if on_phase then
        on_phase "writing"
      end
      transcribe()
    end)
  end)
  if not ok then
    rec = nil
    return on_done { err = "ffmpeg failed to start" }
  end
  r.proc = proc
end

-- The command that plays a wav, or nil.
function M.play_cmd(path)
  if vim.fn.has "mac" == 1 and vim.fn.executable "afplay" == 1 then
    return { "afplay", path }
  end
  for _, c in ipairs {
    { "paplay", path },
    { "aplay", "-q", path },
    { "ffplay", "-nodisp", "-autoexit", "-loglevel", "quiet", path },
  } do
    if vim.fn.executable(c[1]) == 1 then
      return c
    end
  end
end

-- The copy R plays: cleaned and brought to speaking loudness. A mic with
-- low gain records far below it (-40 dB on a Scarlett at its default),
-- which whisper still understands but a plain playback leaves inaudible.
--   denoise  rumble under 80 Hz cut, then an FFT noise reduction that learns
--            the background (ffmpeg afftdn, strength vim.g.typr_denoise, 12
--            dB; false: off): about 15 dB less hiss between the words
--   level    -16 LUFS (ffmpeg loudnorm)
-- Only for listening: whisper gets the recording as it is (it heard a
-- denoised one worse: "or" for "However").
function M.playback_filter()
  local nr = vim.g.typr_denoise
  local chain = {}
  if nr ~= false then
    chain[#chain + 1] = "highpass=f=80"
    chain[#chain + 1] = ("afftdn=nr=%d:nf=-60:tn=1"):format(tonumber(nr) or 12)
  end
  chain[#chain + 1] = "loudnorm=I=-16:TP=-1.5:LRA=11"
  return table.concat(chain, ",")
end
local function loud_path(path)
  return (path:gsub("%.wav$", "")) .. ".loud.wav"
end

local function play(path)
  if player then
    pcall(player.kill, player, 15)
  end
  local cmd = M.play_cmd(path)
  if not cmd then
    return false
  end
  local ok, p = pcall(vim.system, cmd, {})
  player = ok and p or nil
  return ok
end

-- R: play your last recording, cleaned and at speaking loudness. Returns
-- false when there is none.
function M.play_back()
  local path = M.last_recording
  if type(vim.g.typr_play) == "function" then
    return vim.g.typr_play(path) ~= false
  end
  if not path or not vim.uv.fs_stat(path) then
    return false
  end
  local loud = loud_path(path)
  if vim.uv.fs_stat(loud) or vim.fn.executable "ffmpeg" == 0 then
    return play(vim.uv.fs_stat(loud) and loud or path)
  end
  local ok = pcall(vim.system, {
    "ffmpeg",
    "-hide_banner",
    "-loglevel",
    "error",
    "-i",
    path,
    "-af",
    M.playback_filter(),
    "-ar",
    "16000",
    "-y",
    loud,
  }, {}, function(out)
    vim.schedule(function()
      play(out.code == 0 and vim.uv.fs_stat(loud) and loud or path)
    end)
  end)
  return ok or play(path)
end

-- A recording and its loud copy.
function M.forget(path)
  if path then
    os.remove(path)
    os.remove(loud_path(path))
  end
end

vim.api.nvim_create_autocmd("VimLeavePre", {
  callback = function()
    M.forget(M.last_recording)
  end,
})

-- S again: stop recording now (ffmpeg ends cleanly on q).
function M.stop()
  if rec and rec.proc then
    pcall(rec.proc.write, rec.proc, "q")
  end
end

return M
