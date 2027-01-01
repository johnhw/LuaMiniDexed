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

#ifndef __CONTROLLERS_H
#define __CONTROLLERS_H

#include <algorithm>
#include <stdint.h>
#include "synth.h"
#include <stdio.h>
#include <string.h>
#include <math.h>
#include "fm_core.h"

// State of MIDI controllers
const uint8_t kControllerPitch = 0;
const uint8_t kControllerPitchRange = 1;
const uint8_t kControllerPitchStep = 2;
const uint8_t kControllerPortamentoGlissando = 3;

class FmMod {
  public:
    uint8_t range;
    bool pitch;
    bool amp;
    bool eg;
    uint8_t ctrl_mode;
    // MiniDexed: the controller's response, 128 entries (0..127), applied to
    // its value before the range and mode; NULL: as it comes
    // SHARED: core 0 sets the pointer, and writes in the table; guard: lock m_SpinLock + atomic; the lock is CToneGenerator's
    const uint8_t *curve;

    FmMod()
    {
      range = 0;
      ctrl_mode = 0;
      curve = NULL;
      pitch = false;
      amp = false;
      eg = false;
    }

    void setRange(uint8_t r)
    {
      range = r < 0 || r > 99 ? 0 : r;
    }

    uint8_t getRange(void)
    {
      return (range);
    }

    void setTarget(uint8_t assign)
    {
      assign = assign < 0 || assign > 7 ? 0 : assign;
      pitch = assign & 1; // PITCH
      amp = assign & 2; // AMP
      eg = assign & 4; // EG
    }

    uint8_t getTarget(void)
    {
      return (pitch | amp << 1 | eg << 2);
    }

    void setMode(uint8_t m)
    {
      ctrl_mode = m > MIDI_CONTROLLER_MODE_MAX ? 0 : m;
    }
};

class Controllers {
    void applyMod(int cc, FmMod &mod)
    {
      uint8_t total = 0;
      float range = mod.range / 100.0;

      if (mod.curve)
        cc = __atomic_load_n(&mod.curve[cc & 127], __ATOMIC_RELAXED);  // MiniDexed: the response table (its owner may write it meanwhile)

      switch (mod.ctrl_mode)
      {
        case 0:
          total = uint8_t(float(cc) * range); // LINEAR mode
          break;
        case 1:
          total = uint8_t(127.0 * range - (float(cc) * range)); // REVERSE mode
          break;
        case 2:
          total = uint8_t(range * float(cc) + (1.0 - range) * 127.0); // DIRECT BC mode by Thierry (opus.quatre)
          break;
      }

      if (mod.amp)
        amp_mod = std::max(amp_mod, total);

      if (mod.pitch)
        pitch_mod = std::max(pitch_mod, total);

      if (mod.eg)
        eg_mod = std::max(eg_mod, total);
    }

  public:
    int32_t values_[4];

    uint8_t amp_mod;
    uint8_t pitch_mod;
    uint8_t eg_mod;

    uint8_t aftertouch_cc;
    uint8_t breath_cc;
    uint8_t foot_cc;
    uint8_t modwheel_cc;
    bool portamento_enable_cc;
    int32_t portamento_cc;
    // MiniDexed: portamento's mode (false: fingered, in mono only from a
    // key still held; true: full time) and its switch (CC 65): it glides
    // when the time is above 0 and the switch is on
    bool portamento_full_time;
    bool portamento_switch;
    bool portamento_gliss_cc;
    int32_t masterTune;
    // MiniDexed: the logfreq of each MIDI note (128, ascending), or NULL:
    // equal temperament (midinote_to_logfreq)
    // SHARED: core 0 sets the pointer, and writes in the table; guard: lock m_SpinLock + atomic; the lock is CToneGenerator's
    const int32_t *tuning;

    uint8_t opSwitch;
    // MiniDexed: what a note's frequencies were set for (Dx7Note::freq_switch_): the operators on, and above them a
    // count of the changes to op_pitch. One word, so that a note asks no more than it did
    // SHARED: a curve (core 1) and core 0 set it, the rendering core reads; guard: lock m_SpinLock; the lock is CToneGenerator's
    uint16_t freqs_for;

    void setOps(uint8_t ops) {
      opSwitch = ops;
      freqs_for = (freqs_for & 0xff00) | ops;
    }
    // op 0 is OP6, as a note has them
    void setOpPitch(int op, int32_t pitch) {
      if (op_pitch[op] == pitch)
        return;
      op_pitch[op] = pitch;
      freqs_for += 0x100;
    }

    FmMod wheel;
    FmMod foot;
    FmMod breath;
    FmMod at;

    Controllers() 
      : core{nullptr}
    {
      amp_mod = 0;
      pitch_mod = 0;
      eg_mod = 0;
      freqs_for = 0;
      for (int op = 0; op < 6; op++) op_pitch[op] = 0;
    }

    void refresh() {
      amp_mod = pitch_mod = eg_mod = 0;

      applyMod(modwheel_cc, wheel);
      applyMod(breath_cc, breath);
      applyMod(foot_cc, foot);
      applyMod(aftertouch_cc, at);

      if ( ! ((wheel.eg || foot.eg) || (breath.eg || at.eg)) )
        eg_mod = 127;
    }

    class FmCore* core;

    // MiniDexed: the amplitude modulation's exponential (Dx7Note::prepare)
    // for sensamp, remembered: every note of a block, and each operator at
    // the same sensitivity, take the same few (a slot for each by a hash:
    // two blocks' values, a chunk's, fit together)
    uint32_t amp_exp(uint32_t sensamp) const {
      unsigned h = (sensamp * 2654435761u) >> (32 - AmpSlotsLog2);
      if (amp_key_[h] == sensamp)
        return amp_val_[h];
      uint32_t pt = EXP_FUNC(((float)sensamp) / 262144 * 0.07 + 12.2);
      amp_key_[h] = sensamp;
      amp_val_[h] = pt;
      return pt;
    }

    // MiniDexed: each operator's pitch moved from the voice's, in every note (octaves << 24; op 0 is OP6)
    int32_t op_pitch[6];

  private:
    // (no sensamp is ~0: it is at most 1 << 24)
    static const int AmpSlotsLog2 = 4;
    mutable uint32_t amp_key_[1 << AmpSlotsLog2] = { ~0u, ~0u, ~0u, ~0u, ~0u, ~0u, ~0u, ~0u,
                                                     ~0u, ~0u, ~0u, ~0u, ~0u, ~0u, ~0u, ~0u };
    mutable uint32_t amp_val_[1 << AmpSlotsLog2] = { 0 };
};

#endif
