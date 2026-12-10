# Typr

A Neovim plugin for practice typing with a very beautiful dashboard.

![typr](https://github.com/user-attachments/assets/4426d1c4-c4d3-4da7-987a-3b4c4395a4b5)
![typrstats](https://github.com/user-attachments/assets/b1653de3-05f3-4b90-b35e-9341eed8bf3e)
![typrstats vertical](https://github.com/user-attachments/assets/1ca824a0-5227-48c4-991c-f793cf62074a)

# Install

- Users which used typr before, delete your previous typrstats file.

```lua
{
    "nvzone/typr",
    dependencies = "nvzone/volt",
    opts = {},
    cmd = { "Typr", "TyprStats" },
}
```

- Note: Activity UI is still WIP so dont expect it to work.

# Config

https://github.com/nvzone/typr/blob/main/lua/typr/state.lua#L18

## Disable completion

The typr buffer has the filetype set to `typr`. Refer to your completion plugins documentation on
how to disable it for that filetype which you can read using the buffer-scoped option
`vim.bo.filetype`.

# Extensions (this fork, branch `plus`)

Everything below lives in `lua/typr/plus/`; typr's own modules call into it.

- **Test types**: sentences (the default: 418 grammar sentences from B1 to
  C1, each tagged with its level and grammar point, shown above the text;
  `g` picks a level), words (10 of the 1,000 most common), drill (words packed with your
  weakest keys and slowest letter pairs), code (lines or blocks from the git
  repo Neovim runs in; `f` language, `>` indentation), symbols, shell (your zsh
  history, secrets filtered), names (identifiers from your code), numbers,
  passage (4 lines), writing (sentences from your Markdown).
  `:TyprTest {type} [seconds]`, or `m` in the window for a menu.
- **Length**: one text, or 15 / 30 / 60 s timed (`l`).
- **Stop on error** (`e`): a wrong key is refused and counted as a miss.
- **Pace caret** (`t`, `T`): a tinted letter moving at a target WPM from your
  first key; auto pace = the mode's average + 5, raised after 3 accurate tests
  at or above it. On a retried text (`r`) it replays your best run (ghost).
- **Live line**: time, WPM, misses on every key. **Result**: WPM, accuracy,
  speed per word, a keyboard of the misses, slowest pairs.
- **Warm-up** (`W`), **daily goal and streak**, **`:TyprProgress`** (per-mode
  stats, 3-week trend, weakest keys, slowest pairs, all-time misses).
- `?` in the test window lists every key.

Switches are globals: `typr_pace_wpm` ("auto", a number, 0), `typr_stop_on_error`,
`typr_capitals`, `typr_weak_keys`, `typr_level`, `typr_duration`, `typr_daily_goal`,
`typr_pace_min_accuracy`, `typr_code_dirs`, `typr_code_lang`, `typr_code_indent`,
`typr_warmup`, `typr_ghost`. Stats per mode: `stdpath("data")/typr_plus.json`.

Word list: Monkeytype english_1k. Sentences: written for this fork, grouped
by grammar point (`lua/typr/constants/sentences.lua`).

Tests: `tests/run.sh` (headless; clones volt into `.tests/` on first run),
also run by GitHub Actions on every push.

# Mappings

Whatever buttons you see, the mapping starts from their first letter i.e

In Typr window

- s = toggle symbols
- n = toggle numbers
- r = toggle random
- 3 = set 3 lines , and so on!

In Typrstats vertical window

- D = dashboard
- H = history
- K = Keystrokes
