# What a new synth core begins as

[`tools/new-core.sh`](../new-core.sh) copies these into `src/cores/NAME/`, with the names in place of `@NAME@` and `@LABEL@`, and writes a README of its own there.
They are for whoever makes a core: keep them short, and as the other cores are. The host test `quickstart` makes one and changes it as
[`quickstart.md`](../../src/cores/quickstart.md) says, so a change here is one there.

| File | What |
|---|---|
| [`core.lua`](core.lua) | the description, `lua/NAME.lua` there |
| [`core.mk`](core.mk) | what to compile |
| [`tonegenerator.h`](tonegenerator.h), [`tonegenerator.cpp`](tonegenerator.cpp) | the sound: a pulse wave with one envelope a note |
