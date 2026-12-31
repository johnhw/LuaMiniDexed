# A synth core, heard on this computer

`tools/hear/hear.sh NAME [OUT.wav]` compiles a core's C++ for this computer and plays each of its factory voices into a WAV, in about a second: for
whoever writes a core ([`src/cores/quickstart.md`](../../src/cores/quickstart.md)). To render whole performances, with any synths: [`tools/render/`](../render/README.md).

| File | What |
|---|---|
| [`hear.sh`](hear.sh) | the compiling, the voices as the kernel would give them, and the usage |
| [`hear.cpp`](hear.cpp) | the phrase, the WAV, and what is said of each voice |

A core that needs more than its own C++ (the SID, the sampler, the pad) plays the phrase of its host test, by the same command.
