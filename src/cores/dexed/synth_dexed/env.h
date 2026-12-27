/*
   Copyright 2017 Pascal Gauthier.
   Copyright 2012 Google Inc.

   Licensed under the Apache License, Version 2.0 (the "License");
   you may not use this file except in compliance with the License.
   You may obtain a copy of the License at

        http://www.apache.org/licenses/LICENSE-2.0

   Unless required by applicable law or agreed to in writing, software
   distributed under the License is distributed on an "AS IS" BASIS,
   WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
   See the License for the specific language governing permissions and
   limitations under the License.
*/

#ifndef __ENV_H
#define __ENV_H

#include "synth.h"

// DX7 envelope generation

#define ACCURATE_ENVELOPE

// MiniDexed: an envelope's settings (its rates and levels: read only when
// it moves to a new stage), kept apart from its state, which every block
// reads: a note's envelopes' state then fits in two cache lines
struct EnvCold {
  uint8_t rates_[4];
  uint8_t levels_[4];
  int32_t outlevel_;
  int32_t rate_scaling_;
};

class Env {
  public:
    // (MiniDexed: c: this envelope's settings, the same at every call)
    // The rates and levels arrays are calibrated to match the Dx7 parameters
    // (ie, value 0..99). The outlevel parameter is calibrated in microsteps
    // (ie units of approx .023 dB), with 99 * 32 = nominal full scale. The
    // rate_scaling parameter is in qRate units (ie 0..63).
    void init(EnvCold &c, const uint8_t rates_levels[8], int32_t outlevel, int32_t rate_scaling);

    void update(EnvCold &c, const uint8_t rates_levels[8], int32_t outlevel, int32_t rate_scaling);
    // Result is in Q24/doubling log format. Also, result is subsampled
    // for every N samples.
    // A couple more things need to happen for this to be used as a gain
    // value. First, the # of outputs scaling needs to be applied. Also,
    // modulation.
    // Then, of course, log to linear.
    int32_t getsample(const EnvCold &c);

    void keydown(const EnvCold &c, bool down);
    static int32_t scaleoutlevel(int32_t outlevel);
    void getPosition(char *step);

    static void init_sr(FRAC_NUM sample_rate);
    void transfer(EnvCold &c, const Env &src, const EnvCold &src_c);
    // MiniDexed: the level from here on (as getsample gives it), for EG
    // shift's release (Dx7Note::keyup)
    void setLevel(int32_t level) { level_ = level; }

  private:

    // PG: This code is normalized to 44100, need to put a multiplier
    // if we are not using 44100.
    static uint32_t sr_multiplier;

    // (the state first: read every block; MiniDexed)
    int32_t level_;
    int32_t targetlevel_;
    int32_t inc_;
#ifdef ACCURATE_ENVELOPE
    int32_t staticcount_;
#endif
    int8_t ix_;
    bool rising_;
    bool down_;

    void advance(const EnvCold &c, int newix);
};

// MiniDexed: inline (each operator of each note, each block)
inline int32_t Env::getsample(const EnvCold &c) {
#ifdef ACCURATE_ENVELOPE
  if (staticcount_) {
    staticcount_ -= _N_;
    if (staticcount_ <= 0) {
      staticcount_ = 0;
      advance(c, ix_ + 1);
    }
  }
#endif

  if (ix_ < 3 || ((ix_ < 4) && !down_)) {
    if (staticcount_) {
      ;
    }
    else if (rising_) {
      const int32_t jumptarget = 1716;
      if (level_ < (jumptarget << 16)) {
        level_ = jumptarget << 16;
      }
      level_ += (((17 << 24) - level_) >> 24) * inc_;
      // TODO: should probably be more accurate when inc is large
      if (level_ >= targetlevel_) {
        level_ = targetlevel_;
        advance(c, ix_ + 1);
      }
    }
    else {  // !rising
      level_ -= inc_;
      if (level_ <= targetlevel_) {
        level_ = targetlevel_;
        advance(c, ix_ + 1);
      }
    }
  }
  // TODO: this would be a good place to set level to 0 when under threshold
  return level_;
}

#endif
