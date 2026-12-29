//
// overdrive.h: the overdrive, one channel of it: each TG's (the DX7's engine
// has it in its render, the other cores from tgnotes.h), and the drive on the whole mix (effect_drive.h). The code is overdrive.cpp.
//
// MiniDexed's, first written for Synth_Dexed's PluginFx (in its style, which it keeps).
// GNU General Public License, version 3 or later, as Synth_Dexed:
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU General Public License for more details.
//
#ifndef _overdrive_h
#define _overdrive_h

#include <stdint.h>

// The overdrive, on one channel. 0 dB: off, the sound untouched.
// A DC filter; the lows eased; the gain, up to 60 dB; x / sqrt(1 + x^2),
// leaning to one side as the level rises (even harmonics); the highs eased;
// and the level made up again. The curve runs at twice the rate, on its mean
// between samples, not on the samples: less of it folds back as aliasing.
// The sound is 15 samples late in it, so it fades in and out.
class COverdrive {
    static const int Block = 64;        // (process takes whole ones: the rest is left as it is)
    static const int Late = 15;         // the samples each half-band filter looks back
    float sampleRate;
    float dB;                           // the drive at the last block's end
    float mix;                          // how much of it is heard: 0 off, 1 all
    float rGain, rOut, rKnee, rLow;     // at dB: the gain, the make-up, the curve's bend
                                        // (0 a line, 1 all) and the share of the lows cut
    float aHigh;                        // the highs' lowpass
    float dcR, aLow, aUp, aDown;        // the DC filter; the lows; the level's rise and fall
    float dcIn, dcOut, low, high, level;    // the state
    float in[Late + Block];             // the driven input, the last block's end first
    float at0[Late + Block], at1[Late + Block];         // the curve's output, both phases
    float u1, s1;                       // its last input, and sqrt(1 + u1^2)
    void set(float dB);
    void clear(void);
    void block(float *work, float to, bool on);

  public:
    COverdrive();
    float Want;                         // dB, 0-60. SHARED: core 0 sets it, or core 1 for a curve, who renders ramps to it; guard: lock m_SpinLock; the TG's, or the effects' (effects.h)
    void init(float sampleRate);
    // whether there is anything to do: when off, one test a chunk
    bool active(void) const { return Want > 0 || mix > 0; }
    void process(float *work, uint16_t sampleSize);
    void stop(void) { mix = 0; }        // at once (process starts it from silence)
};

#endif
