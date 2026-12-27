# Lua in the kernel

What runs Lua, and the functions it calls in C++ (the natives). The Lua itself is in [`lua/`](../lua/README.md).

| File | What |
|---|---|
| [`luaengine`](luaengine.h) | the Lua state: made, closed and made again at a reset; finds modules, on the card first; the memory limit; the watchdog that stops code that runs too long |
| [`execmem`](execmem.h) | memory that may be executed, for the JIT and callbacks: Circle has none |
| [`luaapi.h`](luaapi.h) | **the list of natives,** a row each, and the types shared with Lua |
| [`luaapi.cpp`](luaapi.cpp) | the event queue (what comes in, until Lua's next pass), the console, files, time |
| [`synthapi`](synthapi.cpp) | the synth: TGs, notes, curves, effects |
| [`sysapi`](sysapi.cpp) | GPIO, I2C, SPI, the display, the boot, the log, USB |
| [`netapi`](netapi.cpp), [`screenapi`](screenapi.cpp), [`recordapi`](recordapi.cpp) | the network, the HDMI screen, the recorder |
| [`luatest`](luatest.cpp) | natives for the tests alone |
| [`fileapi`](fileapi.cpp), [`filetask.h`](filetask.h) | files for Lua's jobs, and the boot guard's, by a task beside the main loop: a card pauses for seconds, and notes go on ([`files.lua`](../lua/files.lua)) |

## How a native gets to Lua

One row in `luaapi.h` makes the C++ prototype and the entry in the table from which [`native.lua`](../lua/native.lua) makes a function that
is called through the FFI. So the two sides cannot disagree. A synth core has rows of its own in its `coreapi.h`
([`cores/`](../cores/README.md)).

## Before a change

- **Everything from Lua is checked in the native:** a bad number or a nil must not stop the Pi. The rules, names and what is
  returned are in [`notes/coding.md`](../../notes/coding.md#the-natives-lua_support), The natives.
- **Ask first if it can be Lua's.** A native is small and general; what it is used for is decided in Lua
  ([`notes/design.md`](../../notes/design.md#the-natives), The natives).
- All of it is called on core 0, from the main loop. Only the event queue is filled from interrupts too.
- The changes to LuaJIT that this needs are in [`notes/upstream_patches.md`](../../notes/upstream_patches.md#luajit). What happens when Lua fails: [`notes/design.md`](../../notes/design.md#robustness).
