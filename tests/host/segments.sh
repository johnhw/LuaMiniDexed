#!/bin/bash
# HT16K33 displays and the interactive setup, on a fake I2C bus.
HOST=$(cd "$(dirname "$0")" && pwd)
. "$HOST/luajit.sh"
"$LUAJIT" "$HOST/segments.lua" "$(cd "$HOST/../.." && pwd)"
