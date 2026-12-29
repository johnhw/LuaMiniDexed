/*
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

#include "synth.h"
#include "pitchenv.h"

int32_t PitchEnv::unit_;

void PitchEnv::init(FRAC_NUM sample_rate) {
  unit_ = _N_ * (1 << 24) / (21.3 * sample_rate) + 0.5;
}

void PitchEnv::set(PitchEnvCold &c, const uint8_t rl[8]) {
  for (int i = 0; i < 4; i++) {
    c.rates_[i] = rl[i];
    c.levels_[i] = rl[4 + i];
  }
  level_ = pitchenv_tab[rl[7]] << 19;
  down_ = true;
  advance(c, 0);
}

// (PitchEnv::getsample: pitchenv.h, inline: MiniDexed)

void PitchEnv::keydown(const PitchEnvCold &c, bool d) {
  if (down_ != d) {
    down_ = d;
    advance(c, d ? 0 : 3);
  }
}

void PitchEnv::advance(const PitchEnvCold &c, int newix) {
  ix_ = newix;
  if (ix_ < 4) {
    int32_t newlevel = c.levels_[ix_];
    targetlevel_ = pitchenv_tab[newlevel] << 19;
    rising_ = (targetlevel_ > level_);
    inc_ = pitchenv_rate[c.rates_[ix_]] * unit_;
  }
}

void PitchEnv::getPosition(char *step) {
  *step = ix_;
}
