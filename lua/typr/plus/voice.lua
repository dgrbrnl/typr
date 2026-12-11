-- Text to speech for dictation and shadowing: macOS `say`, Linux
-- `espeak-ng` / `espeak` / `spd-say`, Windows System.Speech (PowerShell).
--   vim.g.typr_voice       on (default) / false: no speaking after a
--                          sentence (dictation always speaks)
--   vim.g.typr_voice_name  a voice (say -v, espeak -v)
--   vim.g.typr_say         function(text, slow): your own speaker (tests)
-- One voice at a time: a new one stops the last.
local M = {}

M.rate = { normal = 175, slow = 115 } -- words per minute (say, espeak)

local proc
local warned = false
local gen = 0 -- a say that was stopped or replaced doesn't call its on_done

function M.stop()
  gen = gen + 1
  if M.playing then
    M.playing = false
    require("typr.plus.speak").stop_playback()
  end
  if proc then
    pcall(proc.kill, proc, 15)
    proc = nil
  end
end

-- The command that speaks text, or nil when there is no speaker. The text
-- goes in an environment variable on Windows (never into the script).
function M.command(text, slow)
  local rate = slow and M.rate.slow or M.rate.normal
  local voice = vim.g.typr_voice_name
  if vim.fn.has "mac" == 1 and vim.fn.executable "say" == 1 then
    local cmd = { "say", "-r", tostring(rate) }
    if voice then
      vim.list_extend(cmd, { "-v", voice })
    end
    cmd[#cmd + 1] = "--"
    cmd[#cmd + 1] = text
    return cmd
  end
  if vim.fn.has "win32" == 1 then
    local script = "Add-Type -AssemblyName System.Speech;"
      .. "$s = New-Object System.Speech.Synthesis.SpeechSynthesizer;"
      .. ("$s.Rate = %d;"):format(slow and -4 or 0)
      .. "$s.Speak($env:TYPR_SAY)"
    return { "powershell", "-NoProfile", "-NonInteractive", "-Command", script }, { TYPR_SAY = text }
  end
  for _, exe in ipairs { "espeak-ng", "espeak" } do
    if vim.fn.executable(exe) == 1 then
      local cmd = { exe, "-s", tostring(rate) }
      if voice then
        vim.list_extend(cmd, { "-v", voice })
      end
      cmd[#cmd + 1] = "--"
      cmd[#cmd + 1] = text
      return cmd
    end
  end
  if vim.fn.executable "spd-say" == 1 then
    return { "spd-say", "-r", slow and "-40" or "0", "--", text }
  end
end

function M.available()
  return type(vim.g.typr_say) == "function" or M.command "x" ~= nil
end

-- Speak text (slow: about two thirds of the speed); on_done() once it has
-- been said (not when stopped). Returns false when nothing can speak (one
-- warning per session).
-- macOS with typr's player (mpv): the voice is rendered to a file (say -o,
-- ~1.1 s) and played through the player, whose output stays open, so
-- Bluetooth headphones never wake up mid-word. prepare() renders it early,
-- when the sentence appears, so it is ready when the coach reads it.
local rendered = {} -- key → { path, ready, waiting = { cb } }

local function via_player()
  return vim.fn.has "mac" == 1
    and vim.fn.executable "say" == 1
    and vim.g.typr_player ~= "afplay"
    and vim.fn.executable "mpv" == 1
end

local function key_of(text, slow)
  return (slow and "s|" or "n|") .. text
end

function M.prepare(text, slow, cb)
  if not via_player() or type(vim.g.typr_say) == "function" then
    return cb and cb(nil)
  end
  local k = key_of(text, slow)
  local r = rendered[k]
  if r and r.ready then
    return cb and cb(r.path)
  end
  if r then
    if cb then
      table.insert(r.waiting, cb)
    end
    return
  end
  r = { path = vim.fn.tempname() .. ".wav", waiting = { cb } }
  rendered[k] = r
  local cmd = { "say", "-r", tostring(slow and M.rate.slow or M.rate.normal) }
  if vim.g.typr_voice_name then
    vim.list_extend(cmd, { "-v", vim.g.typr_voice_name })
  end
  vim.list_extend(cmd, { "--file-format=WAVE", "--data-format=LEI16@22050", "-o", r.path, "--", text })
  local function settle(ok)
    r.ready = ok
    if not ok then
      rendered[k] = nil
    end
    local w = r.waiting
    r.waiting = {}
    for _, f in ipairs(w) do
      if f then
        f(ok and r.path or nil)
      end
    end
  end
  local okp = pcall(vim.system, cmd, {}, function(out)
    vim.schedule(function()
      settle(out.code == 0 and vim.uv.fs_stat(r.path) ~= nil)
    end)
  end)
  if not okp then
    settle(false)
  end
end

function M.say(text, slow, on_done)
  if not text or text == "" then
    return false
  end
  M.stop()
  gen = gen + 1
  local mine = gen
  if type(vim.g.typr_say) == "function" then
    vim.g.typr_say(text, slow)
    if on_done then
      vim.schedule(on_done)
    end
    return true
  end
  if via_player() then
    M.prepare(text, slow, function(path)
      if mine ~= gen then
        return
      end
      if path then
        M.playing = true
        require("typr.plus.speak").play_file(path, function()
          M.playing = false
          if mine == gen and on_done then
            on_done()
          end
        end)
      elseif on_done then
        on_done()
      end
    end)
    return true
  end
  local cmd, env = M.command(text, slow)
  if not cmd then
    if not warned then
      warned = true
      vim.notify("typr: nothing to speak with (say, espeak-ng, spd-say)", vim.log.levels.WARN)
    end
    return false
  end
  local ok, p = pcall(vim.system, cmd, { env = env, text = true }, function()
    if on_done then
      vim.schedule(function()
        if mine == gen then -- (not stopped or replaced meanwhile)
          on_done()
        end
      end)
    end
  end)
  proc = ok and p or nil
  return ok
end

function M.on()
  return vim.g.typr_voice ~= false
end

return M
