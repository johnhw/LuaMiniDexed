# HDMI as a second sound output

Asked 2026-12-19: in HDMI mode, the sound also goes out of HDMI, beside the DAC (or the
headphone jack), with HDMI resampled and the DAC untouched. Setting: `sound.also_hdmi`
(nil: on when the screen is on and the device is `pwm` or `i2s`).

## How

- The synth runs to the first device's clock, as before: its queue paces the chunks, and
  its samples, path and code are unchanged.
- After the device's write, `CMiniDexed::WriteHDMI` (core 1) passes the same stereo chunk
  through `CDriftResampler` (`src/core/driftresampler.h`) into a `CHDMISoundBaseDevice` of
  its own, with these settings:
  - chunks of 384 samples (192 frames: one IEC958 block, 4 ms);
  - a target fill and a queue sized from the length of the writes
    (`CDriftResampler::TargetFrames` and `QueueFrames`): the target is a DMA chunk plus
    a write (at least a DMA chunk's worth), the queue twice the target and a write
    together. At the default 128-frame writes: a target of 384 frames, a queue of 1024.
    HDMI is not started if its queue would be over a second (Circle asserts it: the
    boot halted at 8000 Hz with large chunks), and the device plays alone;
  - the queue primed at the first write, with silence up to the target (`Refill`; not
    counted as running dry);
  - the channels swapped, since the driver swaps them back.
- The resampler is a 4-point Catmull-Rom cubic, whose step is 1 + a correction. The
  correction comes from a PI loop on the frames still to play, averaged over about a
  second. The loop's smoothing and integral gain are scaled by each write's length, so
  it behaves the same in time whatever the chunk size.
- **The smooth fill.** The loop does not use the queue alone. The queue drops by 192
  frames each time the DMA takes a chunk, and is read just before each 128-frame write.
  When the two clocks differ, the moment of the read drifts against the chunks taken. That beat is too
  slow for any short average to remove: 192 / (48000 × 64e-6) = 62 s for PWM. On the Pi
  the correction wobbled ±50 ppm.
- So `CHDMIOutput`, a subclass of Circle's driver, overrides `GetChunk` to note when the
  DMA takes each chunk (`GetFrames` reads that and the queue together). The loop sees
  the frames waiting, plus what is left of the chunk playing: queue + 192 − (time since
  it was taken × the rate) (`CDriftResampler::SmoothFill`, which the host test uses
  too). This moves smoothly, and needs no change to Circle.
- The loop is critically damped at 0.05 rad/s, so it settles in about a minute. The
  derivation is in the header. At 128-frame writes its target is 384 frames, so HDMI is
  about 8 ms behind the device.
- If the queue runs dry (the main loop stalled), it is refilled to the target with
  silence, the dry spell counted (`DrySpells`), and the learnt rate kept: the loop's
  integral is set to the correction as it was, so a dry spell does not wind it further
  the wrong way.
- `md_audio_hdmi` (an `md_hdmi_info`) reports these numbers: whether HDMI runs, the
  queue size, the fill, the average fill, the correction (ppm), the times it ran dry,
  and the refused writes. The console's `stats` shows them as its "hdmi sound" line.

## Checked

- **Host: `tests/host/sound/drift-test.sh`.** It runs simulated clocks: the DAC's
  128-frame chunks written up to 1.5 ms late (and chunks of 64 to 2048 frames, at 0,
  +64 and -150 ppm), and the DMA taking 192 frames at 0, ±1, ±20, ±64 and ±150 ppm. Over 300 s, once settled, at every rate:
  - the queue never runs dry or overflows;
  - the correction averages the rate within 1 ppm, wobbling about ±10 ppm (0.02 cent);
  - the fill stays between 250 and 540 frames;
  - a 1 kHz sine fits to about 81 dB. The fit assumes a fixed pitch, so this is a
    lower bound.

  A 50 ms stall gives one dry spell, and it recovers. The dry spells are counted from
  settling (the start may have a few).

  With the smooth fill, these results are for writes up to 1.5 ms or 0.1 ms late:
  - the correction wobbles ±5 ppm at most;
  - the sine fits at 86–112 dB.

  A main device far slower than HDMI (PWM at 176400 Hz on a Pi 4: HDMI +540 ppm), or
  far faster, is run at ±400, ±540 and ±768 ppm: after a dry spell the loop must not
  wind further the wrong way (`Refill` sets the integral to the correction as it was).
  Without that, 5 of these cases fail.
- **Pi 4 (i2s DAC and HDMI, hdmi_force_hotplug, no monitor):**
  - **Both run.** Circle's drivers use their own DMA channels and interrupts.
  - **Settled.** The average fill holds at 384, and the correction is 0 to −4 ppm: the
    I2S fractional divider and HDMI's clock agree within a few ppm. Over 5 minutes there
    it never ran dry and refused no writes.
  - **PWM and HDMI.** With the smooth fill, the correction settles at +64 ppm within
    about 2 minutes and stays there, as PWM's divider predicts (125 MHz / 2604 =
    48003 Hz). The average fill is 384; it never ran dry and refused no writes. With the
    queue alone, it averaged about 69 ppm but wobbled 17–123 ppm.
  - **The defaults.** The card's own settings (i2s, screen on) give the DAC plus HDMI.
    With the card's normal `config.txt` (no forced hotplug, no monitor), HDMI sound does
    not start, and the DAC runs alone (`md_audio_hdmi` reports 0).
  - **Cost.** `tests/hw/load.sh` (16 TGs, 32 notes) ran both ways:

    | Run | Mix part of a chunk | Worst chunk |
    |---|---|---|
    | HDMI on | 102-113 us | 717 us |
    | HDMI off | 91-94 us | 687 us |

    The difference is about 15 us of every 2667 us chunk (0.5% of core 1). The load
    test passes both ways. These figures are from before the smooth fill, which adds a
    few operations a chunk.
- **Not yet checked:** the sound itself on a monitor or TV (no cable yet).
