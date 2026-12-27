# Helpers

Small parts that need little of the rest. Several are tested on the host as they are.

| File | What |
|---|---|
| [`arena`](arena.h) | the memory for large blocks, such as a recording or a soundfont ([`notes/memory.md`](../../notes/memory.md)) |
| [`bootguard`](bootguard.h) | counts boots that failed and makes the next one safer; restarts the Pi after a halt |
| [`bootmode`](bootmode.h) | whether the card may be written (`boot.mode`), and the request that survives a reset |
| [`diskio`](diskio.h) | FatFs's way to the card and the USB drives: a cache of sectors, a card that was in a PC meanwhile, the lock |
| [`ramcard`](ramcard.h) | the card's sectors in RAM (`boot.sdram`), and the sync that writes back what has changed |
| [`keptram`](keptram.h) | the page of RAM that a reset leaves (the request, the boot record, the black box), and how the last boot ended |
| [`blackbox`](blackbox.h) | the last things that went wrong and the end of the log, kept through a reset for the boot after a crash |
| [`bootmark`](bootmark.h) | the time of each step of the boot |
| [`runwriter`](runwriter.h), [`bulkfile`](bulkfile.h) | a large file written fast, straight to the card ([`notes/recording.md`](../../notes/recording.md)) |
| [`growfile`](growfile.h) | a file that grows as it is written, straight to the card, and is whole if the power goes |
| [`filework`](filework.h) | one piece of work with a whole file, a step at a time: Lua's jobs' ([`lua_support/fileapi.cpp`](../lua_support/fileapi.cpp)) |
| [`gpio`](gpio.h) | pins for Lua, the MIDI LED and the fault LED |
| [`trace.h`](trace.h) | the trace lines that the tests compare |
| [`inflate`](inflate.c) | unpacks the built-in Lua modules |
| [`sha1`](sha1.h) | whether a module on the card was edited, one of lua-1.6 or before ([`open.md`](../../notes/open.md): when it may go) |
| [`common.h`](common.h) | small functions for numbers |
| [`nolog.h`](nolog.h) | takes the log out of a build (`make NOLOG=1`) |

**`bootguard` and `bootmode` are the way back** for somebody whose Pi does not start. They run before anything else does, and a
fault in them can lock a user out. Their headers have the rules, [`notes/design.md`](../../notes/design.md#robustness) (Robustness) the reasons. Test a change with
the host test `bootguard` and the QEMU suites `bootguard` and `readonly`.
