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
  local ok = pcall(vim.system, { "whisper-cli", "-m", M.model(), "-f", r.path16 or r.path, "-nt", "-np", "-l", "en" }, {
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
-- rate: the recording's (48000, or 16000 for :TyprNoise).
function M.level_filter(rate, channel)
  -- (the mic's own input, not a fold of all of them)
  local pick = channel and ("pan=mono|c0=c%d,"):format(channel) or ""
  return ("[0:a]%sasplit[a][b];[a]aresample=%d[rec];[b]aresample=16000,highpass=f=200,lowpass=f=3800,"):format(
    pick,
    rate
  ) .. "asetnsamples=1600,astats=metadata=1:reset=1," .. "ametadata=print:key=lavfi.astats.Overall.RMS_level:file=/dev/stderr,anullsink"
end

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

-- The microphone (macOS): vim.g.typr_mic (a name or an index), else the
-- best input found: an audio interface or USB mic first; never a Bluetooth
-- headset (macOS makes it the default input when it connects, and recording
-- from it switches it to call quality and back: no voice in the recording,
-- breaks in the playback), a phone (Continuity) or a virtual device. The
-- system default only when nothing else is there.
local good = {
  "scarlett",
  "focusrite",
  "usb",
  "interface",
  "rode",
  "shure",
  "audio%-technica",
  "motu",
  "presonus",
  "behringer",
  "apogee",
  "steinberg",
  "universal audio",
  "audient",
  "ssl",
  "yeti",
  "elgato",
  "zoom",
}
local bad = {
  "iphone",
  "ipad",
  "teams",
  "loopback",
  "blackhole",
  "soundflower",
  "zoomaudio",
  "airpods",
  "beats",
  "bluetooth",
  "headset",
  "hands%-free",
  "bose",
  "sony",
  "jabra",
  "virtual",
  "aggregate",
}

function M.inputs()
  if M._inputs then
    return M._inputs
  end
  local out = vim.fn.systemlist { "ffmpeg", "-hide_banner", "-f", "avfoundation", "-list_devices", "true", "-i", "" }
  local list, audio = {}, false
  for _, l in ipairs(out) do
    if l:find("audio devices", 1, true) then
      audio = true
    elseif audio then
      local idx, name, rest = l:match "%] %[(%d+)%] (.-)%s%s+%[uid:(.-)%]"
      if not idx then
        idx, name = l:match "%] %[(%d+)%] (.+)$"
        rest = ""
      end
      if idx then
        list[#list + 1] = { index = tonumber(idx), name = vim.trim(name), uid = rest or "" }
      end
    end
  end
  M._inputs = list
  return list
end

function M.mic()
  if vim.g.typr_mic ~= nil then
    return tostring(vim.g.typr_mic)
  end
  if M._mic then
    return M._mic
  end
  local best, best_score = nil, -math.huge
  for _, d in ipairs(M.inputs()) do
    local name, score = d.name:lower(), 0
    for _, g in ipairs(good) do
      if name:find(g) then
        score = score + 10
      end
    end
    for _, b in ipairs(bad) do
      if name:find(b) then
        score = score - 20
      end
    end
    -- a Bluetooth device's uid is its hardware address: 0C-53-B7-AA-FB-9B:input
    if d.uid:match "^%x%x%-%x%x%-%x%x%-%x%x%-%x%x%-%x%x" then
      score = score - 20
    end
    if score > best_score then
      best, best_score = d, score
    end
  end
  M._mic = (best and best_score >= 0) and best.name or "default"
  return M._mic
end

-- Which input of the device has the mic: an interface shows all its inputs
-- (the Scarlett 4i4: 6, as "5.1"; Edgar's NT1 on input 1, the rest empty or
-- the loopback), and folding them to mono put the voice ~15 dB down among
-- them. Found once per device (0.5 s listened to, the input with the most
-- signal; the first when all are quiet) and kept in typr_plus.json;
-- vim.g.typr_mic_channel (1-based) to say it. nil: a mono device.
function M.mic_channel()
  if vim.g.typr_mic_channel then
    return tonumber(vim.g.typr_mic_channel) - 1, 99
  end
  if vim.fn.has "mac" == 0 then
    return nil
  end
  local stats = require "typr.plus.stats"
  local d = stats.load()
  d.speak = d.speak or {}
  d.speak.channels = d.speak.channels or vim.empty_dict()
  local mic = M.mic()
  local known = d.speak.channels[mic]
  if known then
    return known.count > 1 and known.index or nil, known.count
  end
  local out = vim.fn.system {
    "ffmpeg",
    "-hide_banner",
    "-nostats",
    "-f",
    "avfoundation",
    "-i",
    ":" .. mic,
    "-t",
    "0.5",
    "-af",
    "astats=metadata=0:measure_overall=none",
    "-f",
    "null",
    "-",
  }
  local best, best_rms, count = 0, -math.huge, 0
  local ch
  for line in out:gmatch "[^\n]+" do
    local c = line:match "Channel: (%d+)"
    if c then
      ch = tonumber(c)
      count = math.max(count, ch)
    end
    local rms = line:match "RMS level dB: ([%-%d%.inf]+)"
    if ch and rms then
      local v = tonumber(rms) or -math.huge
      if v > best_rms then
        best, best_rms = ch - 1, v
      end
      ch = nil
    end
  end
  if count == 0 then
    return nil -- (could not tell: the device as it is)
  end
  d.speak.channels[mic] = { index = best, count = count }
  stats.save()
  return count > 1 and best or nil, count
end

-- rate 48000 (default): 24-bit, the full quality a condenser gives; 16000:
-- 16-bit (:TyprNoise reads the samples itself).
local function record_cmd(path, seconds, rate)
  rate = rate or 48000
  local input = vim.fn.has "mac" == 1 and { "-f", "avfoundation", "-i", ":" .. M.mic() }
    or { "-f", "pulse", "-i", tostring(vim.g.typr_mic or "default") }
  local cmd = { "ffmpeg", "-hide_banner", "-loglevel", "error" }
  vim.list_extend(cmd, input)
  local channel = vim.fn.has "mac" == 1 and M.mic_channel() or nil
  vim.list_extend(cmd, {
    "-filter_complex",
    M.level_filter(rate, channel),
    "-map",
    "[rec]",
    "-ac",
    "1",
    "-ar",
    tostring(rate),
    "-c:a",
    rate >= 48000 and "pcm_s24le" or "pcm_s16le",
    "-t",
    tostring(seconds),
    "-y",
    path,
  })
  return cmd
end

-- Start recording expected being said; on_done({ heard, right, total,
-- missed } or { err }) once it is written down; on_phase("writing") when
-- the recording is over and whisper is at work.
-- A recording attempt that failed at once (the device not ready, a key
-- that stopped it): written to stdpath("log")/typr-record.log.
local function log_attempt(what, lines)
  local f = io.open(vim.fn.stdpath "log" .. "/typr-record.log", "a")
  if f then
    f:write(os.date "%Y-%m-%d %H:%M:%S", "  ", what, "\n")
    for _, l in ipairs(lines or {}) do
      f:write("    ", l, "\n")
    end
    f:close()
  end
end

-- How long the recording going on has run (ms), or nil.
function M.recording_ms()
  return rec and rec.started and (vim.uv.now() - rec.started) or nil
end

function M.start(expected, on_done, on_phase, attempt)
  attempt = attempt or 1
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
  rec = { expected = expected, on_done = on_done, path = path, started = vim.uv.now() }
  local r = rec
  local errlines = {}
  -- stop by itself once you are done speaking (S still stops it any time)
  M.player_start() -- (warm, for the replay)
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
      elseif not line:match "^frame:" and not line:match "^pts" and line ~= "" and #errlines < 10 then
        errlines[#errlines + 1] = line -- (ffmpeg's own messages)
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
        -- failed at once (the device not ready yet, a stray key): once more
        log_attempt(("attempt %d: %d bytes, mic %s"):format(attempt, st and st.size or 0, M.mic()), errlines)
        if attempt < 2 then
          rec = nil
          os.remove(path)
          return vim.defer_fn(function()
            M.start(expected, on_done, on_phase, attempt + 1)
          end, 400)
        end
        -- the first message is the specific one ("Audio device not found")
        local why = errlines[1] and (": " .. vim.trim(errlines[1]:gsub("^%[[^%]]*%]%s*", "")):sub(1, 50)) or ""
        return finish(nil, "nothing recorded" .. why .. " (log: :TyprRecordLog)")
      end
      if r.silent then
        local mic = vim.fn.has "mac" == 1 and (" (mic: " .. M.mic() .. ")") or ""
        return finish(nil, "didn't hear you" .. mic .. ": louder or closer")
      end
      if on_phase then
        on_phase "writing"
      end
      -- whisper's 16 kHz copy, then whisper and the playback copy together
      M.to16k(path, function(p16)
        if rec ~= r then
          return
        end
        r.path16 = p16
        M.prepare(path)
        transcribe()
      end)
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

-- The podcast chain (playback only, at 48 kHz): everything up to the
-- loudness step, which prepare() measures first (two-pass loudnorm). Tuned
-- on Edgar's NT1 in a room with a fan (voice ~13 dB over the room): words
-- 33 dB over the gaps (the first chain: 22). RNNoise at full strength or an
-- expander gained little more and clipped soft syllables (a voice that close
-- to the room leaves the denoiser little to tell apart).
--   highpass 90 Hz      rumble (desk, traffic, the fan's hum)
--   bandreject ...      the fan's own tones (:TyprNoise)
--   loudnorm -23        an even level for RNNoise (trained on normal speech)
--   arnndn              RNNoise: fan and room ambience (vim.g.typr_rnnoise_mix,
--                       0.9: a tenth of the original kept, softer on syllables)
--   afftdn              what is left (vim.g.typr_denoise, 12 dB)
--   agate 2:1           only with vim.g.typr_gate = true: the room down 15 dB
--                       between words, before the compressor raises it
--   equalizer -4 300    room boom and mud
--   equalizer +2 4k     presence: clarity, the "radio voice"
--   highshelf +1.5 10k  air (vim.g.typr_air = false when the Scarlett's Air
--                       button already adds it)
--   deesser             the NT1 is bright: softer s / sh
--   acompressor 2.5:1   even words, the steady podcast sound
-- vim.g.typr_denoise = false: none of it, only leveling.
function M.podcast_chain()
  local nr = vim.g.typr_denoise
  local chain = {}
  if nr == false then
    return chain
  end
  chain[#chain + 1] = "highpass=f=90"
  for _, f in ipairs(M.notches()) do
    chain[#chain + 1] = ("bandreject=f=%d:t=h:w=%d"):format(f, math.max(6, math.floor(f / 25)))
  end
  chain[#chain + 1] = "loudnorm=I=-23:TP=-2:LRA=15"
  chain[#chain + 1] = "aresample=48000"
  local model = M.rnnoise_model()
  if model then
    chain[#chain + 1] = ("arnndn=m=%s:mix=%.2f"):format(filter_path(model), tonumber(vim.g.typr_rnnoise_mix) or 0.9)
  end
  chain[#chain + 1] = ("afftdn=nr=%d:nf=-50:tn=1"):format(tonumber(nr) or 12)
  -- the room down between words before anything raises it again
  if vim.g.typr_gate then
    chain[#chain + 1] = "agate=threshold=0.015:ratio=2:range=0.15:attack=8:release=200:knee=6"
  end
  chain[#chain + 1] = "equalizer=f=300:t=q:w=0.8:g=-4"
  chain[#chain + 1] = "equalizer=f=4000:t=q:w=1:g=2"
  if vim.g.typr_air ~= false then
    chain[#chain + 1] = "highshelf=f=10000:g=1.5"
  end
  chain[#chain + 1] = "deesser=i=0.4:m=0.5:f=0.5"
  chain[#chain + 1] = "acompressor=threshold=-18dB:ratio=2.5:attack=15:release=120:makeup=1"
  return chain
end

M.loudness = "I=-16:TP=-1.5:LRA=11" -- the podcast target (Apple, Spotify)

-- The whole playback filter. measured: the first pass's loudnorm numbers
-- (two-pass: linear, cleaner); without, one pass.
function M.playback_filter(measured)
  local chain = M.podcast_chain()
  if measured then
    chain[#chain + 1] = ("loudnorm=%s:measured_I=%s:measured_TP=%s:measured_LRA=%s:measured_thresh=%s:offset=%s:linear=true"):format(
      M.loudness,
      measured.input_i,
      measured.input_tp,
      measured.input_lra,
      measured.input_thresh,
      measured.target_offset
    )
  else
    chain[#chain + 1] = "loudnorm=" .. M.loudness
  end
  chain[#chain + 1] = "alimiter=limit=0.84:level=false" -- -1.5 dBFS, never clipped
  -- 0.15 s of silence first: the audio device switching from the mic to
  -- the speakers can glitch for a moment (the Scarlett is both), on silence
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
  -- only 16-bit, 16 kHz, mono (whisper's copy, :TyprNoise): anything else
  -- would read as noise
  local fmt = data:find("fmt ", 12, true)
  if not fmt then
    return nil
  end
  local function u16(at)
    local a, b = data:byte(at, at + 1)
    return a + b * 256
  end
  local function u32(at)
    return u16(at) + u16(at + 2) * 65536
  end
  if u16(fmt + 10) ~= 1 or u32(fmt + 12) ~= 16000 or u16(fmt + 22) ~= 16 then
    return nil
  end
  local pos = data:find("data", fmt, true)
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

-- The player: mpv kept running while typr is open, always playing: a
-- stream of silence, your recording slotted in and silence after it, all
-- in one fixed format (48 kHz stereo float), so the audio output is opened
-- once and never again. Bluetooth headphones (Edgar's Beats) sleep when
-- nothing plays and lose about a second waking up: with afplay (a new
-- output per replay, 0.7-1.2 s) and with an idle mpv that was the break a
-- second in. Now the replay starts in a few ms. The model's voice plays
-- through it too (voice.lua).
-- Without mpv (vim.g.typr_player = "afplay" too) afplay / paplay / aplay
-- / ffplay as before.
local mpv = { sock = nil, proc = nil, pipe = nil, connecting = nil, queue = {}, pending = nil, timer = nil }
M.mpv = mpv
M.silence = "av://lavfi:anullsrc=r=48000:cl=stereo" -- what it plays between replays

-- A wav file's length in seconds (from its header), or nil.
function M.wav_duration(path)
  local f = io.open(path, "rb")
  if not f then
    return nil
  end
  local head = f:read(4096) or ""
  local size = f:seek "end"
  f:close()
  local fmt = head:find("fmt ", 12, true)
  local data = head:find("data", 12, true)
  if not fmt or not data then
    return nil
  end
  local function u32(at)
    local a, b, c, d = head:byte(at, at + 3)
    return a + b * 256 + c * 65536 + d * 16777216
  end
  local byte_rate = u32(fmt + 16)
  if byte_rate == 0 then
    return nil
  end
  local bytes = math.min(u32(data + 4), size - (data + 7))
  return bytes / byte_rate
end

local function mpv_send(cmd)
  if mpv.pipe and not mpv.pipe:is_closing() then
    mpv.pipe:write(vim.json.encode { command = cmd } .. "\n")
    return true
  end
  return false
end

local function mpv_events(data)
  mpv.buf = (mpv.buf or "") .. data
  for line in mpv.buf:gmatch "([^\n]*)\n" do
    local ok, ev = pcall(vim.json.decode, line)
    if ok and type(ev) == "table" and (ev.event == "playback-restart" or ev.event == "file-loaded") and mpv.pending then
      -- sound has started: done when the file's length has played
      local p = mpv.pending
      mpv.pending = nil
      if mpv.timer then
        mpv.timer:stop()
      end
      mpv.timer = mpv.timer or vim.uv.new_timer()
      mpv.timer:start(math.floor((p.secs or 3) * 1000) + 120, 0, function()
        vim.schedule(function()
          if p.gen == M.play_gen() then
            p.on_done()
          end
        end)
      end)
    end
  end
  mpv.buf = mpv.buf:match "[^\n]*$"
end

-- Start mpv (once) and connect; cb(true) when it takes commands.
function M.player_start(cb)
  cb = cb or function() end
  if mpv.pipe and not mpv.pipe:is_closing() then
    return cb(true)
  end
  if mpv.connecting then
    return table.insert(mpv.queue, cb)
  end
  if vim.g.typr_player == "afplay" or vim.fn.executable "mpv" == 0 then
    return cb(false)
  end
  mpv.connecting = true
  mpv.queue = { cb }
  mpv.sock = vim.fn.tempname() .. ".mpv"
  local ok, p = pcall(vim.system, {
    "mpv",
    "--idle=yes",
    "--no-video",
    "--no-terminal",
    "--no-config",
    "--gapless-audio=yes",
    "--audio-samplerate=48000",
    "--audio-channels=stereo",
    "--audio-format=float",
    "--cache=no",
    "--input-ipc-server=" .. mpv.sock,
    "--volume=" .. tostring(vim.g.typr_player_volume or 100),
    vim.g.typr_player_log and ("--log-file=" .. vim.g.typr_player_log) or "--no-msg-color",
    M.silence,
  }, {}, function()
    vim.schedule(function()
      mpv.proc, mpv.pipe = nil, nil
    end)
  end)
  mpv.proc = ok and p or nil
  local tries = 0
  local function settle(okc)
    mpv.connecting = nil
    local q = mpv.queue
    mpv.queue = {}
    for _, f in ipairs(q) do
      f(okc)
    end
  end
  local function try()
    tries = tries + 1
    if not mpv.proc then
      return settle(false)
    end
    if not vim.uv.fs_stat(mpv.sock) then
      return tries < 40 and vim.defer_fn(try, 50) or settle(false)
    end
    local pipe = vim.uv.new_pipe(false)
    pipe:connect(mpv.sock, function(err)
      vim.schedule(function()
        if err then
          pipe:close()
          return tries < 40 and vim.defer_fn(try, 50) or settle(false)
        end
        mpv.pipe = pipe
        pipe:read_start(function(_, data)
          if data then
            mpv_events(data)
          end
        end)
        settle(true)
      end)
    end)
  end
  try()
end

function M.player_quit()
  if mpv.pipe then
    mpv_send { "quit" }
    pcall(mpv.pipe.close, mpv.pipe)
    mpv.pipe = nil
  end
  if mpv.proc then
    pcall(mpv.proc.kill, mpv.proc, 15)
    mpv.proc = nil
  end
  if mpv.sock then
    os.remove(mpv.sock)
  end
end

vim.api.nvim_create_autocmd("VimLeavePre", {
  callback = function()
    M.player_quit()
  end,
})

local play_gen = 0
function M.play_gen()
  return play_gen
end

local function play_with(cmd_path, on_done, mine)
  local cmd = M.play_cmd(cmd_path)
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

local play -- (forward)

-- Play any wav through the player (the model's voice too). gen: stop()
-- or another play cancels its on_done.
function M.play_file(path, on_done)
  return play(path, on_done)
end

play = function(path, on_done)
  if player then
    pcall(player.kill, player, 15)
    player = nil
  end
  play_gen = play_gen + 1
  local mine = play_gen
  M.player_start(function(ready)
    if mine ~= play_gen then
      return
    end
    if ready and mpv_send { "loadfile", path, "replace" } then
      mpv_send { "loadfile", M.silence, "append" } -- (and back to silence after it)
      mpv.pending = { gen = mine, secs = M.wav_duration(path), on_done = on_done or function() end }
      return
    end
    play_with(path, on_done, mine) -- (no mpv: afplay)
  end)
  return true
end

-- Stop a playback (coach cancelled, a new test).
function M.stop_playback()
  play_gen = play_gen + 1
  mpv.pending = nil
  mpv_send { "loadfile", M.silence, "replace" } -- (silence: the output stays open)
  if player then
    pcall(player.kill, player, 15)
    player = nil
  end
end

-- Where the playback copy starts (seconds): just before the first sound
-- over the room — a soft word, a breath, anything 6 dB over the quietest
-- tenth for 30 ms — less 0.15 s. Only the silence before it goes. (A finder
-- of "real speech" cut soft first words: "Do we need to" said quietly over
-- a fan played as "bring anything to the party".) 0 when unsure.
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
    return v > 1 -- (not the mic's digital silence at the start)
  end, db)
  if #sounding < 20 then
    return 0
  end
  table.sort(sounding)
  local room = sounding[math.max(1, math.floor(#sounding * 0.1))]
  for i = 1, #db - 3 do
    if db[i] > room + 6 and db[i + 1] > room + 6 and db[i + 2] > room + 6 then
      return math.max(0, (i - 1) * win / sr - 0.15)
    end
  end
  return 0
end

-- Whisper's copy of a recording: 16 kHz, 16-bit (the recording itself is
-- 48 kHz, 24-bit). cb(path of the copy, or the recording when it failed).
function M.path16(path)
  return (path:gsub("%.wav$", "")) .. ".16k.wav"
end

function M.to16k(path, cb)
  local out16 = M.path16(path)
  local ok = pcall(vim.system, {
    "ffmpeg",
    "-hide_banner",
    "-loglevel",
    "error",
    "-i",
    path,
    "-ac",
    "1",
    "-ar",
    "16000",
    "-c:a",
    "pcm_s16le",
    "-y",
    out16,
  }, {}, function(out)
    vim.schedule(function()
      cb(out.code == 0 and vim.uv.fs_stat(out16) and out16 or path)
    end)
  end)
  if not ok then
    cb(path)
  end
end

-- The loudness of what the chain makes, measured (loudnorm's first pass):
-- cb(numbers) or cb(nil).
local function measure(path, start, cb)
  local ok = pcall(vim.system, {
    "ffmpeg",
    "-hide_banner",
    "-nostats",
    "-i",
    path,
    "-af",
    table.concat(
      vim.list_extend(
        { ("atrim=start=%.2f,asetpts=PTS-STARTPTS"):format(start) },
        vim.list_extend(M.podcast_chain(), { "loudnorm=" .. M.loudness .. ":print_format=json" })
      ),
      ","
    ),
    "-f",
    "null",
    "-",
  }, { text = true }, function(out)
    local json = (out.stderr or ""):match "(%b{})%s*$"
    local okj, m = pcall(vim.json.decode, json or "")
    vim.schedule(function()
      cb(okj and type(m) == "table" and m.input_i and m or nil)
    end)
  end)
  if not ok then
    cb(nil)
  end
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
  -- where the speech starts, from whisper's 16 kHz copy (or a 16 kHz recording)
  local p16 = M.path16(path)
  local start = M.speech_start(vim.uv.fs_stat(p16) and p16 or path)
  measure(path, start, function(measured)
    local started = pcall(vim.system, {
      "ffmpeg",
      "-hide_banner",
      "-loglevel",
      "error",
      "-i",
      path,
      "-af",
      ("atrim=start=%.2f,asetpts=PTS-STARTPTS,"):format(start) .. M.playback_filter(measured),
      "-ar",
      "48000",
      "-c:a",
      "pcm_s24le",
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
  end)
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
    os.remove(M.path16(path))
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
  local ok = pcall(vim.system, record_cmd(path, 3, 16000), {}, function()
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
