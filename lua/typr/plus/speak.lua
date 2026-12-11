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
M.live_levels = {} -- the voice-band levels of the recording going on (the meter)
M.rec_started = nil -- vim.uv.now() when the recording going on started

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

-- The level of the voice band (200 Hz-3.8 kHz: under a fan's rumble and
-- over its hiss) every 0.1 s, on stderr while recording
-- (lavfi.astats.Overall.RMS_level=-45.3): how the recording knows you have
-- finished. The recording itself is written untouched (whisper hears it as is).
M.level_filter = "[0:a]aresample=16000,asplit[rec][lv];[lv]highpass=f=200,lowpass=f=3800,"
  .. "asetnsamples=1600,astats=metadata=1:reset=1,"
  .. "ametadata=print:key=lavfi.astats.Overall.RMS_level:file=/dev/stderr,anullsink"

-- Done speaking? levels: dB every 0.1 s so far (the voice band). Relative
-- to this recording, so any mic gain and fan work: the room is a low
-- percentile of the levels, words 0.5 s (smoothed) 6 dB over it, your
-- voice a high percentile; quiet = back in the lowest 40% of that range (at
-- least 5 dB over the room). Returns
--   "done"    words heard, then 1.1 s quiet
--   "silent"  no word in the first 4 s (stop: nothing to wait for)
--   false     keep recording
-- (On Edgar's recording the fan flickers 13 dB around its level: a fixed
-- "within 6 dB of the quietest moment" never ended.)
local function percentile(sorted, p)
  return sorted[math.max(1, math.min(#sorted, math.floor(#sorted * p + 0.5)))]
end

function M.done_speaking(levels)
  if #levels < 8 then
    return false
  end
  local sorted = vim.deepcopy(levels)
  table.sort(sorted)
  local room = percentile(sorted, 0.1)
  -- smoothed over 0.3 s: a voice's wobble stays up, a fan's one-off spike
  -- flattens
  local smooth = {}
  for i = 1, #levels do
    local a, n = 0, 0
    for k = math.max(1, i - 2), i do
      a, n = a + levels[k], n + 1
    end
    smooth[i] = a / n
  end
  -- words: 0.5 s in a row 6 dB over the room
  local run, spoke = 0, false
  for _, l in ipairs(smooth) do
    run = l > room + 6 and run + 1 or 0
    spoke = spoke or run >= 5
  end
  if not spoke then
    return #levels >= 40 and "silent" or false
  end
  if #levels < 15 then
    return false
  end
  local voice = percentile(sorted, 0.9)
  local quiet = room + math.max(5, (voice - room) * 0.4)
  for i = #levels - 10, #levels do
    if smooth[i] > quiet then
      return false
    end
  end
  return "done"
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
      "-filter_complex",
      M.level_filter,
      "-map",
      "[rec]",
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
    "-filter_complex",
    M.level_filter,
    "-map",
    "[rec]",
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
  -- the limit, if it never hears you stop: slow speech plus a margin
  local seconds = math.max(5, math.ceil(#M.words(expected) / 2.2 + 3))
  local path = vim.fn.tempname() .. ".wav"
  rec = { expected = expected, on_done = on_done, path = path }
  local r = rec
  -- stop by itself once you are done speaking (S still stops it any time)
  local levels, pending = {}, ""
  M.live_levels = levels
  M.rec_started = vim.uv.now()
  local function on_stderr(_, data)
    if not data then
      return
    end
    pending = pending .. data
    for line in pending:gmatch "([^\n]*)\n" do
      local v = tonumber(line:match "RMS_level=([%-%d%.]+)")
      if v then
        levels[#levels + 1] = math.max(v, -100)
      end
    end
    pending = pending:match "[^\n]*$"
    local verdict = not r.auto_stopped and M.done_speaking(levels)
    if verdict then
      r.auto_stopped = true
      r.silent = verdict == "silent"
      vim.schedule(M.stop)
    end
  end
  local ok, proc = pcall(vim.system, record_cmd(path, seconds), { stdin = true, stderr = on_stderr }, function()
    vim.schedule(function()
      if rec ~= r then
        return
      end
      local st = vim.uv.fs_stat(path)
      if not st or st.size < 2000 then
        return finish(nil, "nothing recorded (microphone allowed for the terminal?)")
      end
      if r.silent then
        return finish(nil, "didn't hear you: speak a little louder or closer")
      end
      if on_phase then
        on_phase "writing"
      end
      M.prepare(path) -- (the playback copy, while whisper works)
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

-- The copy R plays: cleaned and brought to speaking loudness (playback only:
-- whisper gets the recording as it is; it heard a denoised one worse). On
-- Edgar's recording (fan, mic at low gain) the voice went from 15 dB over the
-- background (raw) to 18 (afftdn alone) to 32 dB with this chain:
--   highpass 80 Hz       rumble
--   bandreject ...       the fan's own tones, found by :TyprNoise (none until
--                        you run it once in silence)
--   loudnorm -23         even level going in (RNNoise is trained on normal
--                        speech levels; a -40 dB recording stays noisy)
--   aresample 48000      RNNoise works at 48 kHz
--   arnndn               RNNoise: a small neural net that keeps the voice and
--                        drops steady noise (fans, hum); model
--                        vim.g.typr_rnnoise_model or
--                        ~/.local/share/whisper/rnnoise/bd.rnnn (skipped if absent)
--   afftdn               FFT noise reduction for what is left (strength
--                        vim.g.typr_denoise, 12 dB; false: no denoising at all)
--   lowpass 7500 Hz      hiss above speech
--   agate                only with vim.g.typr_gate = true: mutes the gaps
--                        (gentle; it can clip soft f / th / h)
--   loudnorm -16         speaking loudness out
--   silenceremove        the quiet before your first word (it played as a
--                        delay: 0.8 s on Edgar's recordings)
-- The copy is made as soon as the recording ends (while whisper works), so
-- R and the coach play it at once.
function M.rnnoise_model()
  local m = vim.g.typr_rnnoise_model or vim.fn.expand "~/.local/share/whisper/rnnoise/bd.rnnn"
  return vim.uv.fs_stat(m) and m or nil
end

function M.notches()
  local d = require("typr.plus.stats").load()
  return (d.speak and d.speak.notches) or {}
end

-- A path inside an ffmpeg filter argument: : , ' \ [ ] ; escaped.
local function filter_path(p)
  return (p:gsub("([\\:',%[%];])", "\\%1"))
end

function M.playback_filter()
  local nr = vim.g.typr_denoise
  local chain = {}
  if nr ~= false then
    chain[#chain + 1] = "highpass=f=80"
    for _, f in ipairs(M.notches()) do
      chain[#chain + 1] = ("bandreject=f=%d:t=h:w=%d"):format(f, math.max(6, math.floor(f / 25)))
    end
    chain[#chain + 1] = "loudnorm=I=-23:TP=-2:LRA=15"
    local model = M.rnnoise_model()
    if model then
      chain[#chain + 1] = "aresample=48000"
      -- (a quarter of the original kept: full strength can make a voice
      -- sound warbly)
      chain[#chain + 1] = "arnndn=m=" .. filter_path(model) .. ":mix=0.75"
    end
    chain[#chain + 1] = ("afftdn=nr=%d:nf=-60:tn=1"):format(tonumber(nr) or 12)
    chain[#chain + 1] = "lowpass=f=7500"
    if vim.g.typr_gate then
      chain[#chain + 1] = "agate=threshold=0.015:ratio=2:attack=5:release=200"
    end
  end
  chain[#chain + 1] = "loudnorm=I=-16:TP=-1.5:LRA=11"
  -- (the quiet before your first word is cut by prepare(): atrim at
  -- speech_start(); a "first sound" trim stopped at a breath or the key's
  -- click and left a second of nothing before the sentence)
  -- 0.15 s of silence first: the audio device switching from the mic to the
  -- speakers can glitch for a moment (the Scarlett is both), on silence
  chain[#chain + 1] = "adelay=150:all=1"
  return table.concat(chain, ",")
end

-- :TyprNoise: a few seconds of the room in silence (fan on, say nothing).
-- Its tones (a fan's hum and whine: peaks 12 dB over the rest between 40 and
-- 2,000 Hz) are kept and notched out of every playback. Run it again to
-- redo it; with nothing found, the notches are cleared.
function M.read_pcm16(path)
  local f = io.open(path, "rb")
  if not f then
    return nil
  end
  local data = f:read "*a"
  f:close()
  local pos = data:find("data", 13, true)
  if not pos then
    return nil
  end
  local samples, i = {}, pos + 8
  local byte = string.byte
  while i + 1 <= #data do
    local lo, hi = byte(data, i, i + 1)
    local v = hi * 256 + lo
    samples[#samples + 1] = v >= 32768 and v - 65536 or v
    i = i + 2
  end
  return samples
end

-- The tones in samples (sr Hz, 16000): frequencies, at most 6, low to high.
function M.tones(samples, sr)
  sr = sr or 16000
  local n = math.min(#samples, sr * 2)
  local function power(f)
    local k = 2 * math.cos(2 * math.pi * f / sr)
    local s1, s2 = 0, 0
    for i = 1, n do
      s1, s2 = samples[i] + k * s1 - s2, s1
    end
    return s1 * s1 + s2 * s2 - k * s1 * s2 + 1e-9
  end
  local fs, db = {}, {}
  for f = 40, 2000, 5 do
    fs[#fs + 1] = f
    db[#db + 1] = 10 * math.log10(power(f))
  end
  local sorted = vim.deepcopy(db)
  table.sort(sorted)
  local med = sorted[math.floor(#sorted / 2)]
  local peaks = {}
  for i = 2, #db - 1 do
    if db[i] - med > 12 and db[i] >= db[i - 1] and db[i] >= db[i + 1] then
      peaks[#peaks + 1] = { fs[i], db[i] - med }
    end
  end
  table.sort(peaks, function(a, b)
    return a[2] > b[2]
  end)
  local out = {}
  for _, p in ipairs(peaks) do
    local near = false
    for _, f in ipairs(out) do
      near = near or math.abs(f - p[1]) < 20
    end
    if not near and #out < 6 then
      out[#out + 1] = p[1]
    end
  end
  table.sort(out)
  return out
end

function M.save_tones(tones)
  local stats = require "typr.plus.stats"
  local d = stats.load()
  d.speak = d.speak or {}
  d.speak.notches = tones
  d.speak.calibrated = os.date "%Y-%m-%d"
  stats.save()
  if M.last_recording then
    os.remove((M.last_recording:gsub("%.wav$", "")) .. ".loud.wav") -- (made again with the notches)
  end
  vim.notify(
    #tones > 0 and ("typr: fan tones at %s Hz, now cut from playback"):format(table.concat(tones, ", "))
      or "typr: no fan tones, just broad noise (RNNoise handles that)",
    vim.log.levels.INFO
  )
end

local function loud_path(path)
  return (path:gsub("%.wav$", "")) .. ".loud.wav"
end

local play_gen = 0
local function play(path, on_done)
  if player then
    pcall(player.kill, player, 15)
  end
  play_gen = play_gen + 1
  local mine = play_gen
  local cmd = M.play_cmd(path)
  if not cmd then
    return false
  end
  local ok, p = pcall(vim.system, cmd, {}, function()
    if on_done then
      vim.schedule(function()
        if mine == play_gen then
          on_done()
        end
      end)
    end
  end)
  player = ok and p or nil
  return ok
end

-- Stop a playback (coach cancelled, a new test).
function M.stop_playback()
  play_gen = play_gen + 1
  if player then
    pcall(player.kill, player, 15)
    player = nil
  end
end

-- Where your speech starts in a recording (seconds): the first 0.4 s in
-- which 28 of 40 slices of 10 ms are 15 dB over the room (the quietest
-- tenth, the mic's digital silence at the start left out) and within 25 dB
-- of your loudest; then back to where it rose (0.15 s at most) and 0.12 s
-- more. A breath, a lip sound or the click of a key is shorter and skipped
-- (one 0.2 s breath, then 0.8 s of quiet, is what played as "a break"). 0
-- when unsure.
function M.speech_start(path)
  local x = M.read_pcm16(path)
  if not x or #x < 3200 then
    return 0
  end
  local sr, win = 16000, 160
  local db = {}
  for i = 1, #x - win, win do
    local e = 0
    for k = i, i + win - 1 do
      e = e + x[k] * x[k]
    end
    db[#db + 1] = 10 * math.log10(e / win + 1)
  end
  local sounding = vim.tbl_filter(function(v)
    return v > 1 -- (not digital silence)
  end, db)
  if #sounding < 40 then
    return 0
  end
  table.sort(sounding)
  local room, loud = sounding[math.max(1, math.floor(#sounding * 0.1))], sounding[#sounding]
  local th = math.max(room + 15, loud - 25)
  for i = 1, #db - 40 do
    local n = 0
    for k = i, i + 39 do
      if db[k] > th then
        n = n + 1
      end
    end
    if n >= 28 then
      local j, back = i, 0
      while j > 1 and back < 15 and db[j - 1] > room + 10 do
        j, back = j - 1, back + 1
      end
      return math.max(0, (j - 1) * win / sr - 0.12)
    end
  end
  return 0
end

-- Make the playback copy of path now (once); waiting(cb) callbacks run
-- when it is ready (or failed).
local preparing = {} -- loud path → { callbacks }
function M.prepare(path, cb)
  local loud = loud_path(path)
  -- (in progress first: a copy being written is never played half-done)
  if preparing[loud] then
    if cb then
      table.insert(preparing[loud], cb)
    end
    return
  end
  if vim.uv.fs_stat(loud) then
    if cb then
      cb(loud)
    end
    return
  end
  preparing[loud] = { cb }
  local function done(ok)
    local cbs = preparing[loud] or {}
    preparing[loud] = nil
    for _, f in ipairs(cbs) do
      f(ok and loud or path)
    end
  end
  if vim.fn.executable "ffmpeg" == 0 then
    return done(false)
  end
  local part = loud .. ".part"
  local started = pcall(vim.system, {
    "ffmpeg",
    "-hide_banner",
    "-loglevel",
    "error",
    "-i",
    path,
    "-af",
    ("atrim=start=%.2f,asetpts=PTS-STARTPTS,"):format(M.speech_start(path)) .. M.playback_filter(),
    "-ar",
    "16000",
    "-f",
    "wav",
    "-y",
    part,
  }, {}, function(out)
    vim.schedule(function()
      -- complete: under its real name only now
      local ok = out.code == 0 and vim.uv.fs_rename(part, loud)
      if not ok then
        os.remove(part)
      end
      done(ok and vim.uv.fs_stat(loud) ~= nil)
    end)
  end)
  if not started then
    done(false)
  end
end

-- R: play your last recording, cleaned and at speaking loudness; on_done()
-- when it has played. Returns false when there is none.
function M.play_back(on_done)
  local path = M.last_recording
  if type(vim.g.typr_play) == "function" then
    local r = vim.g.typr_play(path) ~= false
    if on_done then
      vim.schedule(on_done)
    end
    return r
  end
  if not path or not vim.uv.fs_stat(path) then
    return false
  end
  M.prepare(path, function(file)
    play(file, on_done)
  end)
  return true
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

-- :TyprNoise
function M.calibrate()
  local miss = M.missing()
  if miss then
    return vim.notify("typr: " .. miss, vim.log.levels.WARN)
  end
  local path = vim.fn.tempname() .. ".wav"
  vim.notify("typr: listening to the room for 3 s: stay quiet, fan on ...", vim.log.levels.INFO)
  local ok = pcall(vim.system, record_cmd(path, 3), {}, function()
    vim.schedule(function()
      local samples = M.read_pcm16(path)
      os.remove(path)
      if not samples or #samples < 16000 then
        return vim.notify("typr: nothing recorded (microphone allowed for the terminal?)", vim.log.levels.WARN)
      end
      M.save_tones(M.tones(samples))
    end)
  end)
  if not ok then
    vim.notify("typr: ffmpeg failed to start", vim.log.levels.WARN)
  end
end

return M
