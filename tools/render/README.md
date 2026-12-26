# A performance played on a computer

Makes a WAV file of a performance and a few notes, with MiniDexed's own engine, effects and Lua modules and no Pi: to design a
sound, or to hear what a change does.

```
tools/render/render.sh src/config/performance.lua tools/render/demo-score.lua demo.wav
```

| File | What |
|---|---|
| [`render.sh`](render.sh) | the command: builds the engine once, then renders. Its header has the options |
| [`render.lua`](render.lua) | reads the performance and the score, and plays them. **Its header lists what it does as the Pi and what it leaves out,** and how a score is written |
| [`render.cpp`](render.cpp) | the engine and the effects as a library for it |
| [`demo-score.lua`](demo-score.lua) | a score to start from |
| [`dx7eg-compare.lua`](dx7eg-compare.lua) | how near the example script `dx7eg` comes to the engine's own envelopes |
| [`hostinc/`](hostinc/) | small stand-ins for Circle's headers ([`ipaddress.h`](hostinc/circle/net/ipaddress.h), [`spinlock.h`](hostinc/circle/spinlock.h), [`sysconfig.h`](hostinc/circle/sysconfig.h), [`timer.h`](hostinc/circle/timer.h), [`ff.h`](hostinc/fatfs/ff.h)). The host tests use them too |

It has a small mixer of its own in place of `CSynthEngine`, and plays the DX7's core only. So it is for the ear: that the kernel is right is for the
tests to say.
