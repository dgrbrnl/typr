vim.api.nvim_create_user_command("Typr", function()
  require("typr").open()
end, {})

vim.api.nvim_create_user_command("TyprStats", function()
  require("typr.stats").open()
end, {})

-- :TyprTest {sentences|gaps|dictation|words|drill|code|symbols|shell|names|numbers|passage|writing|warmup|daily} [seconds]
vim.api.nvim_create_user_command("TyprTest", function(o)
  require("typr.plus").start(o.fargs[1], tonumber(o.fargs[2]))
end, {
  nargs = "*",
  complete = function(_, line)
    if #vim.split(line, "%s+") > 2 then
      return { "15", "30", "60" }
    end
    return vim.tbl_keys(require("typr.plus").test_types)
  end,
})

-- per-mode stats, trend, pace targets, streak, weak keys, slow pairs
vim.api.nvim_create_user_command("TyprProgress", function()
  require("typr.plus.panel").open()
end, {})

-- the practice as Anki cards: due reviews and weak points, with audio
vim.api.nvim_create_user_command("TyprAnki", function()
  require("typr.plus.anki").run()
end, {})

-- 3 s of the room in silence: the fan's tones, cut from your recordings' playback
vim.api.nvim_create_user_command("TyprNoise", function()
  require("typr.plus.speak").calibrate()
end, {})

-- what happened when a recording failed to start (typr-record.log)
vim.api.nvim_create_user_command("TyprRecordLog", function()
  vim.cmd.split(vim.fn.stdpath "log" .. "/typr-record.log")
end, {})
