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

- **Test types**: sentences (the default: 628 grammar sentences from B1 to
  C1, each tagged with its level and grammar point, shown above the text;
  `g` picks a level), words (10 of the 1,000 most common), drill (words packed with your
  weakest keys and slowest letter pairs), code (lines or blocks from the git
  repo Neovim runs in; `f` language, `>` indentation), symbols, shell (your zsh
  history, secrets filtered), names (identifiers from your code), numbers,
  passage (a 4-line paragraph: an email, opinion or story, B1-C1), writing
  (sentences from your Markdown).
  `:TyprTest {type} [seconds]`, or `m` in the window for a menu.
- **English practice** (`lua/typr/plus/grammar.lua`):
  - the rule of each grammar point is shown with its sentence;
  - **gaps**: the grammar words are hidden (`_`), you type the whole sentence,
    then see the answer and the rule;
  - **dictation**: the sentence is spoken (macOS `say`, `espeak-ng`,
    `spd-say`, Windows System.Speech) and not shown; `C-s` while typing
    hears it again, slower every other time;
  - **shadowing**: after a sentence it is read aloud for you to repeat
    (`v` on / off, `a` hear it, `A` slowly);
  - **review**: a sentence you got wrong comes back in the same session, then
    after 1, 3 and 7 days;
  - `:TyprProgress` lists the grammar points practised, the weakest ones and
    how many sentences are due.
  - **level** (`g`): auto (default) starts at B1 and moves up after 15+
    gap / dictation sentences at 85%+, down under 50%; or B1 / B2 / C1 / all;
  - **say it** (`S` after a sentence): your voice is recorded (ffmpeg),
    written down by whisper.cpp on your machine and compared word by word;
    the words heard as something else are kept to practise; `R` plays your
    recording back, recorded at 48 kHz / 24-bit from the mic's own input of
    an interface (found once per device; `typr_mic_channel`) and the
    interface rather than a Bluetooth headset (`typr_mic`); whisper gets a
    16 kHz copy. Produced like a podcast: rumble cut, fan tones notched
    (`:TyprNoise`), RNNoise (`typr_rnnoise_mix`, 0.9), FFT denoise
    (`typr_denoise`), EQ (-4 dB room boom at 300 Hz, +2 dB presence at 4 kHz,
    +1.5 dB air over 10 kHz; `typr_air = false` when the interface adds air),
    de-esser, 2.5:1 compressor, optional expander (`typr_gate`), two-pass
    loudness to -16 LUFS, limiter at -1.5 dBFS; the quiet before the first
    word cut; played by mpv kept running while typr is open (sound in
    ~0.15 s every time; afplay, the fallback, took 0.7-1.2 s); to compare with the model voice (`a`), `V` plays it after
    every `S` by itself (`typr_replay_voice`)
    (`brew install whisper-cpp`, model `~/.local/share/whisper/ggml-base.en.bin`);
  - **write** (`:TyprTest write`): a grammar point and a subject; you write
    your own sentence and `C-s` checks it with LanguageTool (a local server,
    `brew install languagetool`) plus checks for learner mistakes it misses
    (used to + -ing, wish + would have, present perfect + yesterday …);
    problems are underlined with the fix.
  - **Claude** (`C-f` in the write window, opt-in): how natural your sentence
    sounds and a better wording, from the Claude API — only with
    `ANTHROPIC_API_KEY` (or `typr_claude_key_cmd`), and only when pressed;
  - **collocations** (`:TyprTest collocations`): 120 sentences of word
    partners (make / do, take / have, heavy rain, depend on, meet a deadline)
    with the partner word hidden;
  - **`:TyprAnki`**: the sentences due for review and of your weakest points
    as Anki cards (gap on the front, answer and rule on the back, spoken
    audio on macOS) in `~/Documents/typr-anki`, for practice on the phone;
    with Anki open and the AnkiConnect add-on (2055492159) the new cards go
    straight into the deck.
- **Coach** (`C`; the daily plan's weak-point sentences use it): after each
  sentence the model reads it, you say it (recorded until you go quiet: the
  noise level is learned, nothing to set), whisper checks it; all words
  right: your recording plays back, then the next sentence; not: the words
  to say again, the model slowly, another try (3 at most).
- **Missed words** (`x` after a test): the words you got wrong, 3 times each.
- **Daily plan** (`D`, `:TyprTest daily`, about 5 minutes): a drill, your
  weakest grammar point (sentences, then gaps), dictation, a paragraph, 30 s
  timed. Days done show in `:TyprProgress`.
- **Length**: one text, or 15 / 30 / 60 s timed (`l`).
- **Stop on error** (`e`): a wrong key is refused and counted as a miss.
- **Pace caret** (`t`, `T`): a tinted letter moving at a target WPM from your
  first key; auto pace = the mode's average + 5, raised after 3 accurate tests
  at or above it. On a retried text (`r`) it replays your best run (ghost).
- **Layout**: a title row (type, level, grammar point), the rule in full, a
  quiet settings row; the result keyboard only when keys were missed. While
  you type, the header and footer fade; while the coach works, a large
  action box says what to do now (LISTEN, SAY IT NOW with a live level
  meter, CHECKING, ALL RIGHT, KEEP PRACTISING) and the numbers shrink to one
  line. `⏎` is always the next step: recording → done, the model reading →
  skip, else the next test.
- **Live line**: time, WPM, misses on every key. **Result**: WPM, accuracy,
  speed per word, steadiness (how even it was), a keyboard of the misses,
  slowest pairs.
- **Warm-up** (`W`), **daily goal and streak**, **`:TyprProgress`** (per-mode
  stats and steadiness, 3-week trend, this week against the last, your typing
  speed outside the tests (`typr_real_file`, written by a tracker in your
  config), grammar, written and spoken sentences, weakest keys, slowest
  pairs, all-time misses). Results under 95% accuracy say "accuracy first".
- `?` in the test window lists every key.

Switches are globals: `typr_pace_wpm` ("auto", a number, 0), `typr_stop_on_error`,
`typr_capitals`, `typr_weak_keys`, `typr_level`, `typr_duration`, `typr_daily_goal`,
`typr_pace_min_accuracy`, `typr_code_dirs`, `typr_code_lang`, `typr_code_indent`,
`typr_warmup`, `typr_daily`, `typr_ghost`, `typr_mic`, `typr_whisper_model`,
`typr_languagetool_url` / `_port` / `_lang`, `typr_voice` (false: no reading
aloud after a sentence), `typr_voice_name`, `typr_say` (a function(text, slow)
that speaks instead). Stats per mode and the grammar record:
`stdpath("data")/typr_plus.json`.

Word list: Monkeytype english_1k. Sentences, paragraphs and grammar notes:
written for this fork (`lua/typr/constants/sentences.lua`, `paragraphs.lua`,
`grammar.lua`).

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
