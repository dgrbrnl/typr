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
