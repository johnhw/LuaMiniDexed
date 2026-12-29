/*
   Copyright 2013 Google Inc.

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

#ifndef __PITCHENV_H
#define __PITCHENV_H

// Computation of the DX7 pitch envelope

#include "../../../audio/dx7tables.h"	// MiniDexed: pitchenv_rate, pitchenv_tab

// MiniDexed: the pitch envelope's rates and levels, apart from its state
// (read only at a new stage)
struct PitchEnvCold {
  uint8_t rates_[4];
  uint8_t levels_[4];
};

class PitchEnv {
  public:
    // (MiniDexed: c: its rates and levels, the same at every call)
    static void init(FRAC_NUM sample_rate);

    // The rates and levels arrays are calibrated to match the Dx7 parameters
    // (ie, value 0..99).
    void set(PitchEnvCold &c, const uint8_t rates_levels[8]);

    // Result is in Q24/octave
    int32_t getsample(const PitchEnvCold &c);
    void keydown(const PitchEnvCold &c, bool down);
    void getPosition(char *step);
  private:
    static int32_t unit_;
    int32_t level_;
    int32_t targetlevel_;
    int32_t inc_;
    int8_t ix_;
    bool rising_;
    bool down_;

    void advance(const PitchEnvCold &c, int newix);
};

// MiniDexed: inline (each operator of each note, each block)
inline int32_t PitchEnv::getsample(const PitchEnvCold &c) {
  if (ix_ < 3 || ((ix_ < 4) && !down_)) {
    if (rising_) {
      level_ += inc_;
      if (level_ >= targetlevel_) {
        level_ = targetlevel_;
        advance(c, ix_ + 1);
      }
    } else {  // !rising
      level_ -= inc_;
      if (level_ <= targetlevel_) {
        level_ = targetlevel_;
        advance(c, ix_ + 1);
      }
    }
  }
  return level_;
}

#endif
