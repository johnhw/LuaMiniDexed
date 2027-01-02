# Memory: two parts, and what happens when one is full

> **Read it** before you take more than some hundred KB in C++, write a core with samples, or touch the arena, Lua's limit or what happens when memory runs out.
> **State:** built, and tried on a Pi 4.
> **In short:** what is too large to fit is refused, and nothing else is the worse for it. Large blocks (recordings, samples, the card in RAM) come from `CArena::Large ()`, on core 0 alone, never from the heap, which would lose those over 16 MB.
> Ask, look at the answer, say it if there is none. A `new` whose size a file or a user can choose must not be written: when it fails, the Pi restarts.

## The split

Circle's heap (`lib/heapallocator.cpp`) hands out memory from its start upwards. A block given back
waits in a list for its own size, and one over the largest size (16 MB, [`tools/circle-build.sh`](../tools/circle-build.sh)) is lost.
So large blocks do not belong in it. As the kernel starts, once the synth is made, `CKernel::SplitMemory` takes
all but 256 MB of it in one block, and never gives it back. Nothing in Circle had to change.

| Part | Who | How much |
|---|---|---|
| the heap | Lua, the synth, the network, USB, the screen: all that is not said below | 256 MB free after the start; more if `lua.memory_limit` asks for it; two thirds, on a Pi with little |
| large blocks, `CArena::Large ()` ([`support/arena.h`](../src/support/arena.h)) | recordings; a synth core's samples and waves; the card in RAM ([`support/ramcard.cpp`](../src/support/ramcard.cpp)) | the rest: 654 MB on a Pi with 1 GB. On one with more, what is above 1 GB, if that is more |

Neither can take from the other, in whatever order things happen. It is what makes the rule true.

## The arena

About 80 lines, for few and large blocks:

- **A list of blocks, in order, apart from the memory itself.** A program that writes past its block
  spoils another block at worst, never the list.
- **Taken:** the smallest free block that will do. **Given back:** joined to the free ones beside it, so it is whole
  again when all are back. Blocks start at a page (4 KB). At most 512 blocks, free ones too.
- **Core 0 only,** never from an interrupt, so it has no lock.
- **It can only refuse.** Before every change the list is looked through (`IsSound`): if it is not whole,
  nothing is given or taken back from then on, and what there is stays.

[`tests/host/arena`](../tests/host/arena/): a million blocks taken and given back, against a map of the memory; a list with a bit changed, 20,000 times;
with the address sanitiser. On a Pi 4: 475 MB written and read back, at 2.8 GB/s.

**Whoever uses it** asks for one block, looks at the answer, and says it if there is none. It gives the block back only when
the audio cores have let go of it (`CRecorder::Stop` waits for that).

## When Lua's part runs out

Lua stops 64 MB before the heap's end (`CLuaEngine::SetMemoryLimit`): a script that wants more gets "not enough memory".
Then:

1. What is garbage by now is freed (`CollectAll`), which LuaJIT does not try by itself. Near the limit it is freed before
   anything is refused; near what Lua had when the heap refused it, too (`s_nCeiling`): what a script left would fill the heap, and a save be refused.
   What is freed serves its own sizes alone, so a save may still find no block of the size it wants. While a job's step runs
   (`md_lua_job`, from `jobs.lua`) Lua may therefore leave 16 MB to C++, not 32.
2. If that made room, the main loop goes on, as after a stop by the watchdog, without the script that was running.
3. If three passes in a row end so, Lua stops: a full reset, which on a Pi is a restart.

## When C++ has none

`new` cannot fail quietly: the host has no exceptions. The kernel stops, silences the sound first, and the chip's watchdog starts the
Pi again after 2 s ([`support/bootguard.h`](../src/support/bootguard.h)). Nothing of ours should reach it: Lua keeps 64 MB away, large blocks are elsewhere, and what
is left (sockets, files) is small. A `new` whose size a file or a user can choose must not be written: that is what the arena is for.

[`tests/run-memory.sh`](../tests/run-memory.sh) holds all of this: a recording longer than the memory, 200 times over; a script that takes everything, beside a
recording, with all of the heap, 96 MB and 64 MB of it left; 20 MB; none.

## For a synth core with samples

As [`src/cores/sampler/font.cpp`](../src/cores/sampler/font.cpp) does it:

- **Nothing of a font is in the heap,** the small tables neither: a damaged file may ask for any size. Its samples are one block, its larger tables one each, and
  the small ones are handed out of blocks of 256 KB, given back together. (The plan was one block for all; the size is not known before the tables are read.)
- **The file is not trusted.** [`engines.md`](engines.md) says what a damaged soundfont did, and what stops it.
- **Loading is in steps** ([`lua/prepare.lua`](../src/lua/prepare.lua)), in the main loop, the old sound playing until the new one is ready. If there is
  not room for both, the new one is refused: choose a built-in voice first, and the old one's memory is there.
- **One that no TG has** is kept for a minute, for who comes back to it, or until another font needs the memory. A recording that starts in that minute may be shorter for it.
- **What does not load is said** in Problems, and its name is kept in the performance.
- Read from the card at about 5 MB a second (measured, a Pi 4): 6 s for a 30 MB font.
