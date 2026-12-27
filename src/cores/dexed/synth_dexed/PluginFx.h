/**

   Copyright (c) 2013 Pascal Gauthier.

   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 3 of the License, or
   (at your option) any later version.

   This program is distributed in the hope that it will be useful,
   but WITHOUT ANY WARRANTY; without even the implied warranty of
   MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
   GNU General Public License for more details.

   You should have received a copy of the GNU General Public License
   along with this program; if not, write to the Free Software Foundation,
   Inc., 51 Franklin Street, Fifth Floor, Boston, MA 02110-1301  USA

*/

#pragma once

#include "stdint.h"
#include "synth.h"

class PluginFx {
    float s1, s2, s3, s4;
    float sampleRate;
    float sampleRateInv;
    float d, c;
    float R24;
    float rcor24, rcor24Inv;
    float bright;

    // 24 db multimode
    float mm;
    float mmt;
    int32_t mmch;
    inline float NR24(float sample, float g, float lpc);

    // preprocess values taken the UI
    float rCutoff;
    float rReso;
    float rGain;

    // thread values; if these are different from the UI,
    // it needs to be recalculated.
    float pReso;
    float pCutoff;
    float pGain;

    // I am still keeping the 2pole w/multimode filter
    inline float NR(float sample, float g);
    bool bandPassSw;
  public:
    // MiniDexed: the filter's mode: 0 the classic (the OB-Xd's 4-pole,
    // below), else PluginFxNL's (Dexed::fx_nl), which runs after this one.
    // (In bandPassSw's padding: the class's layout, and Dexed's, as it was)
    uint8_t Mode;
  private:
    float rcor, rcorInv;
    int32_t R;

    float dc_id;
    float dc_od;
    float dc_r;

  public:
    PluginFx();

    // this is set directly by the ui / parameter
    float Cutoff;
    float Reso;
    float Gain;

    float aGain;

    // MiniDexed: the classic filter's state cleared (at a change back to
    // it: its state from before the other mode would play a click)
    void clearFilter(void) { s1 = s2 = s3 = s4 = c = d = 0; }
    // MiniDexed: and the DC filter's
    void clearAll(void) { clearFilter(); dc_id = dc_od = 0; }

    void init(FRAC_NUM sampleRate);
    void process(float *work, uint16_t sampleSize);
    float getGain(void);
};

// MiniDexed: the filter's nonlinear modes (PluginFx::Mode 1, an SVF, and 2,
// a single-saturator ladder), after PluginFx::process (its DC filter and
// gain), at its Cutoff and Reso. A class of its own, at the end of Dexed, so
// that nothing of Dexed's moves for it.
class PluginFxNL {
    float sampleRate;
    float sampleRateInv;
    float ns[4];                // the state (SVF: ns[0], ns[1])
    float nG, nK, nD;           // the coefficients at the last block's end
    float tG, tK, tD;           // and those wanted (smoothed over a block)
    float nCutoff, nReso, nDrive;
    uint8_t nMode;              // the mode the state is for
    void targets(const PluginFx &fx);
    void start(const PluginFx &fx);
    void processSVF(float *work, uint16_t sampleSize);
    void processSSL(float *work, uint16_t sampleSize);

  public:
    PluginFxNL();
    // Drive 0-1 (0: linear), Output the SVF's (0 lowpass, 1 bandpass,
    // 2 highpass, 3 notch), Poles the ladder's tap (1-4: -6 to -24 dB an
    // octave)
    float Drive;
    uint8_t Output;
    uint8_t Poles;
    // the mode set (Dexed::setFilterMode, from another core): getSamples
    // takes it into PluginFx::Mode at a block's start, so that a block
    // plays one mode throughout
    uint8_t Want;
    void init(FRAC_NUM sampleRate);
    void reset(void) { nMode = 0xff; }  // at a change of mode: the state cleared
    void process(const PluginFx &fx, float *work, uint16_t sampleSize);
};

// MiniDexed: the way down from an oversampled TG (Dexed::over) to the audio
// rate: halvings, each a half-band elliptic filter as two chains of allpass
// sections (notes/oversampling.md). 0 to 20 kHz (at 48) is as it was, and
// what folds back there is 95 dB down or more.
class PluginFxDown {
    static const int Stages = 5, Most = 7;      // (up to 32 times; a stage's sections)
    struct Stage { float z[Most + 2]; };        // each section's last input, and each chain's last output
    Stage stage[Stages];                        // the last halving first
    template <int N> static void halve(const float (&c)[N], Stage &s, float *work, int n);

  public:
    PluginFxDown() { clear(); }
    void clear(void);
    // n samples into out from n * 2^lg_over in work, which is used up
    void process(float *work, float *out, int n, int lg_over);
};

// MiniDexed: the TG's overdrive, on its notes' sum, before PluginFx::process
// (its gain, the volume, and the filters). 0 dB: off, the sound untouched.
// A DC filter; the lows eased; the gain, up to 60 dB; x / sqrt(1 + x^2),
// leaning to one side as the level rises (even harmonics); the highs eased;
// and the level made up again. The curve runs at twice the rate, on its mean
// between samples, not on the samples: less of it folds back as aliasing.
// The sound is 15 samples late in it, so it fades in and out.
class PluginFxDrive {
    static const int Block = 64;        // (process takes whole ones, as getSamples has)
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
    PluginFxDrive();
    float Want;                         // dB, 0-60 (set from another core)
    void init(FRAC_NUM sampleRate);
    // whether there is anything to do: when off, one test a chunk
    bool active(void) { return Want > 0 || mix > 0; }
    void process(float *work, uint16_t sampleSize);
    void stop(void) { mix = 0; }        // at once (process starts it from silence)
};
