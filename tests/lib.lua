-- Test helpers: lib.run(function() ... end) with lib.check(label, ok, detail)
-- inside. Prints PASS / FAIL lines and quits Neovim with the number of
-- failures as the exit code (tests/run.sh, CI).
local M = {}

local fails, total = 0, 0

local function text(v)
  return (tostring(v):gsub("%z", "\\0"))
end

function M.check(label, ok, detail)
  total = total + 1
  if not ok then
    fails = fails + 1
  end
  io.stdout:write(
    (ok and "PASS " or "FAIL ")
      .. text(label)
      .. ((not ok and detail ~= nil) and (" -- " .. text(detail)) or "")
      .. "\n"
  )
  return ok
end

function M.skip(label, why)
  io.stdout:write("SKIP " .. text(label) .. (why and (" -- " .. text(why)) or "") .. "\n")
end

-- a scratch directory for stats files (never the real ones)
M.TMP = vim.fn.resolve(vim.fn.tempname())
vim.fn.mkdir(M.TMP, "p")

function M.run(fn)
  vim.wait(300)
  local ok, err = xpcall(fn, debug.traceback)
  if not ok then
    M.check("test script", false, err)
  end
  io.stdout:write(("%d checks, %d failed\n"):format(total, fails))
  vim.cmd("cquit " .. math.min(fails, 255))
end

return M
