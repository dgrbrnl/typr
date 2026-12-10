#!/usr/bin/env bash
# Run the tests headless: tests/run.sh   (exit code = failed checks)
# Needs volt: cloned into .tests/volt on first run (or set VOLT=<path>).
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
if [ -z "${VOLT:-}" ] && [ ! -d .tests/volt ]; then
  git clone -q --depth 1 https://github.com/nvzone/volt .tests/volt
fi
nvim --headless -u tests/minimal_init.lua -c "luafile tests/typr_spec.lua"
