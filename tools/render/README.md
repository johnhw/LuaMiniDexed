# A performance played on a computer

Makes a WAV file of a performance and a few notes, or of a MIDI file, with no Pi: to design a sound, or to hear what a change does.

```
tools/render/render.sh src/config/performance.lua tools/render/demo-score.lua demo.wav volume=100
SYNTH_CORE="dexed pad" tools/render/render.sh mine.lua song.mid out.wav solo=2
```

| File | What |
|---|---|
| [`render.sh`](render.sh) | the command: a card with the performance and the score on it, played by the simulated Pi. Its header has the options |
| [`play.lua`](play.lua) | what plays the score there, and records it. **Its header says how a score is written** |
| [`demo-score.lua`](demo-score.lua) | a score to start from |
| [`dx7eg-compare.sh`](dx7eg-compare.sh), [`dx7eg-compare.lua`](dx7eg-compare.lua) | how near the example script `dx7eg` comes to the engine's own envelopes |
| [`hostinc/`](hostinc/) | for the host tests: small stand-ins for Circle's headers ([`ipaddress.h`](hostinc/circle/net/ipaddress.h), [`spinlock.h`](hostinc/circle/spinlock.h), [`sysconfig.h`](hostinc/circle/sysconfig.h), [`timer.h`](hostinc/circle/timer.h), [`ff.h`](hostinc/fatfs/ff.h)) |

It is the kernel itself that plays ([`tests/hostkernel/`](../../tests/hostkernel/README.md)): every synth core that it is built with, effects, routes, tuning,
scripts and banks, through the MIDI input and into the recorder. What differs from a Pi is its processor: the last bits of a float, and that nothing is ever too much for it.
