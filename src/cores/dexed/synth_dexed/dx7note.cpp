/*
   Copyright 2016-2017 Pascal Gauthier.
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

#include <math.h>
#include <stdlib.h>
#include <string.h>
#include "synth.h"
#include "freqlut.h"
#include "exp2.h"
#include "controllers.h"
#include "dx7note.h"
#include "porta.h"
//#include <cmath>

const int FEEDBACK_BITDEPTH = 8;

int32_t midinote_to_logfreq(int midinote) {
  //const int32_t base = 50857777;  // (1 << 24) * (log(440) / log(2) - 69/12)
  const int32_t base = 50857777;  // (1 << 24) * (LOG_FUNC(440) / LOG_FUNC(2) - 69/12)
  const int32_t step = (1 << 24) / 12;
  return base + step * midinote;
}

int32_t logfreq_round2semi(int freq) {
  const int base = 50857777;  // (1 << 24) * (log(440) / log(2) - 69/12)
  const int step = (1 << 24) / 12;
  const int rem = (freq - base) % step;
  return freq - rem;
}

const int32_t coarsemul[] = {
  -16777216, 0, 16777216, 26591258, 33554432, 38955489, 43368474, 47099600,
  50331648, 53182516, 55732705, 58039632, 60145690, 62083076, 63876816,
  65546747, 67108864, 68576247, 69959732, 71268397, 72509921, 73690858,
  74816848, 75892776, 76922906, 77910978, 78860292, 79773775, 80654032,
  81503396, 82323963, 83117622
};

// MiniDexed: an entry of the tuning
// SHARED: core 0 writes in the table, the rendering cores read; guard: atomic
static inline int32_t tuned(const int32_t *tuning, int note) {
  return __atomic_load_n(&tuning[note], __ATOMIC_RELAXED);
}

// MiniDexed: a note's logfreq in the tuning (Controllers::tuning)
static int32_t note_logfreq(int midinote, const Controllers *ctrls) {
  if (ctrls != NULL && ctrls->tuning != NULL) {
    // above 127 (a transpose up): the octaves below's, an octave up each
    int octaves = midinote > 127 ? (midinote - 116) / 12 : 0;
    return tuned(ctrls->tuning, (midinote - 12 * octaves) & 127) + octaves * (1 << 24);
  }
  return midinote_to_logfreq(midinote);
}

// MiniDexed: the logfreq of the tuning's note nearest to freq (glissando)
static int32_t logfreq_round2tuning(int32_t freq, const int32_t *tuning) {
  int lo = 0, hi = 127;
  while (lo < hi) {
    int mid = (lo + hi) / 2;
    if (tuned(tuning, mid) < freq) lo = mid + 1; else hi = mid;
  }
  if (lo > 0 && freq - tuned(tuning, lo - 1) < tuned(tuning, lo) - freq)
    lo--;
  return tuned(tuning, lo);
}

// MiniDexed: a note's logfreq in the tuning and the DX7's detune there (what
// a step of it is, as a part of the logfreq): the same for each operator
struct NoteFreq {
  int32_t logfreq;
  FRAC_NUM detune;
  NoteFreq(int midinote, const Controllers *ctrls) {
    logfreq = note_logfreq(midinote, ctrls);
    // could use more precision, closer enough for now. those numbers comes from my DX7
    //FRAC_NUM detuneRatio = 0.0209 * exp(-0.396 * (((float)logfreq) / (1 << 24))) / 7;
    detune = 0.0209 * EXP_FUNC(-0.396 * (((float)logfreq) / (1 << 24))) / 7;
  }
};
static int32_t osc_freq(const NoteFreq &note, int mode, int coarse, int fine, int detune);

// MiniDexed: the TX81Z's 64 coarse ratios, in its order (ascending): coarse
// c is the multiple tx81z_mul[c] (0: 0.5) times the YM2151's detune 2
// (tx81z_dt2[c]: 0, +600, +781 or +950 cents: 1, about 1.41, 1.57, 1.73),
// 0.50 to 25.95. Fine (0..15) adds sixteenths of the multiple before the
// detune 2 (0..7 for 0.5: up to 0.94), so up to 27.57. In fixed mode the
// multiple and fine give 8..255 Hz (multiple 0: 8 + fine, fine 0..7), and
// the range (0..7) octaves above it, to 32640 Hz. (As ymfm's YM2414 and
// the TX81Z manual's ratio list; see notes/waves.md.)
static const uint8_t tx81z_mul[64] = {
  0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 3, 2, 2, 4, 3, 3, 5, 3, 4, 6, 4, 4, 7, 5, 5, 8, 6, 5, 9, 6, 7, 10,
  6, 7, 11, 8, 12, 7, 8, 9, 13, 8, 14, 9, 10, 15, 11, 9, 10, 12, 11, 10, 13, 12, 11, 14, 13, 12, 15, 14, 13, 15, 14, 15
};
static const uint8_t tx81z_dt2[64] = {
  0, 1, 2, 3, 0, 1, 2, 3, 0, 1, 0, 2, 3, 0, 1, 2, 0, 3, 1, 0, 2, 3, 0, 1, 2, 0, 1, 3, 0, 2, 1, 0,
  3, 2, 0, 1, 0, 3, 2, 1, 0, 3, 0, 2, 1, 0, 1, 3, 2, 1, 2, 3, 1, 2, 3, 1, 2, 3, 1, 2, 3, 2, 3, 3
};
static const int32_t tx81z_dt2_logfreq[4] = { 0, 8388608, 10919171, 13281963 };  // cents << 24 / 1200

static int32_t log2_q24(FRAC_NUM x) {
  return (int32_t)floor(24204406.323123 * LOG_FUNC(x) + 0.5);  // (1 << 24) / log(2)
}

static int tx81z_sixteenths(const uint8_t *ext) {
  int fine = ext[OP_EXT_TX_FINE] & 15;
  int mul = tx81z_mul[ext[OP_EXT_TX_COARSE] & 63];
  return mul == 0 ? 8 + std::min(fine, 7) : (mul << 4) + fine;
}

double tx81z_freq_value(const uint8_t *ext) {
  int sixteenths = tx81z_sixteenths(ext);
  switch (ext[OP_EXT_FREQ_SYSTEM]) {
  case 1: return sixteenths / 16.0 * pow(2.0, tx81z_dt2_logfreq[tx81z_dt2[ext[OP_EXT_TX_COARSE] & 63]] / 16777216.0);
  case 2: return (double)(sixteenths << (ext[OP_EXT_TX_RANGE] & 7));
  default: return 0.0;
  }
}

static int32_t tx81z_freq(const NoteFreq &note, const uint8_t *ext, int detune, int *mode) {
  int coarse = ext[OP_EXT_TX_COARSE] & 63;
  int sixteenths = tx81z_sixteenths(ext);
  if (ext[OP_EXT_FREQ_SYSTEM] == 2) {
    *mode = 1;
    int hz = sixteenths << (ext[OP_EXT_TX_RANGE] & 7);  // (the same 8..255 as sixteenths)
    return osc_freq(note, 1, 0, 0, detune) + log2_q24((FRAC_NUM)hz);
  }
  *mode = 0;
  return osc_freq(note, 0, 1, 0, detune)  // the note, the DX7's detune, ratio 1
         + log2_q24(sixteenths / (FRAC_NUM)16) + tx81z_dt2_logfreq[tx81z_dt2[coarse]];
}

// (for tests/host/tx81z)
int32_t tx81z_freq(int midinote, const uint8_t *ext, int detune, const Controllers *ctrls, int *mode) {
  return tx81z_freq(NoteFreq(midinote, ctrls), ext, detune, mode);
}

inline int32_t Dx7Note::opFreq(const uint8_t patch[156], int op, const NoteFreq &note, int *mode) const {
  int off = op * 21;
  if (op_ext_ != NULL && op_ext_[5 - op][OP_EXT_FREQ_SYSTEM] != 0)
    return tx81z_freq(note, op_ext_[5 - op], patch[off + 20], mode);
  *mode = patch[off + 17];
  return osc_freq(note, *mode, patch[off + 18], patch[off + 19], patch[off + 20]);
}

// MiniDexed: what each fine (0-99) adds to a logfreq, worked out once
static int32_t fine_logfreq(int fine) {
  // (1 << 24) / log(2)
  //logfreq += (int32_t)floor(24204406.323123 * log(1 + 0.01 * fine) + 0.5);
  return (int32_t)floor(24204406.323123 * LOG_FUNC(1 + 0.01 * fine) + 0.5);
}
static struct FineTable {
  int32_t of[100];
  FineTable() {
    for (int fine = 0; fine < 100; fine++)
      of[fine] = fine_logfreq(fine);
  }
} fine_table;

static int32_t osc_freq(const NoteFreq &note, int mode, int coarse, int fine, int detune) {
  // TODO: pitch randomization
  int32_t logfreq;
  if (mode == 0) {
    logfreq = note.logfreq;
    logfreq += note.detune * logfreq * (detune - 7);

    logfreq += coarsemul[coarse & 31];
    if (fine)
      logfreq += fine < 100 ? fine_table.of[fine] : fine_logfreq(fine);

    // // This was measured at 7.213Hz per count at 9600Hz, but the exact
    // // value is somewhat dependent on midinote. Close enough for now.
    // //logfreq += 12606 * (detune -7);
  } else {
    // ((1 << 24) * log(10) / log(2) * .01) << 3
    logfreq = (4458616 * ((coarse & 3) * 100 + fine)) >> 3;
    logfreq += detune > 7 ? 13457 * (detune - 7) : 0;
  }
  return logfreq;
}

const uint8_t velocity_data[64] = {
  0, 70, 86, 97, 106, 114, 121, 126, 132, 138, 142, 148, 152, 156, 160, 163,
  166, 170, 173, 174, 178, 181, 184, 186, 189, 190, 194, 196, 198, 200, 202,
  205, 206, 209, 211, 214, 216, 218, 220, 222, 224, 225, 227, 229, 230, 232,
  233, 235, 237, 238, 240, 241, 242, 243, 244, 246, 246, 248, 249, 250, 251,
  252, 253, 254
};

// See "velocity" section of notes. Returns velocity delta in microsteps.
int ScaleVelocity(int velocity, int sensitivity) {
  int clamped_vel = std::max(0, std::min(127, velocity));
  int vel_value = velocity_data[clamped_vel >> 1] - 239;
  int scaled_vel = ((sensitivity * vel_value + 7) >> 3) << 4;
  return scaled_vel;
}

int ScaleRate(int midinote, int sensitivity) {
  int x = std::min(31, std::max(0, midinote / 3 - 7));
  int qratedelta = (sensitivity * x) >> 3;
#ifdef SUPER_PRECISE
  int rem = x & 7;
  if (sensitivity == 3 && rem == 3) {
    qratedelta -= 1;
  } else if (sensitivity == 7 && rem > 0 && rem < 4) {
    qratedelta += 1;
  }
#endif
  return qratedelta;
}

const uint8_t exp_scale_data[] = {
  0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 11, 14, 16, 19, 23, 27, 33, 39, 47, 56, 66,
  80, 94, 110, 126, 142, 158, 174, 190, 206, 222, 238, 250
};

int ScaleCurve(int group, int depth, int curve) {
  int scale;
  if (curve == 0 || curve == 3) {
    // linear
    scale = (group * depth * 329) >> 12;
  } else {
    // exponential
    int n_scale_data = sizeof(exp_scale_data);
    int raw_exp = exp_scale_data[std::min(group, n_scale_data - 1)];
    scale = (raw_exp * depth * 329) >> 15;
  }
  if (curve < 2) {
    scale = -scale;
  }
  return scale;
}

int ScaleLevel(int midinote, int break_pt, int left_depth, int right_depth,
               int left_curve, int right_curve) {
  int offset = midinote - break_pt - 17;
  if (offset >= 0) {
    return ScaleCurve((offset + 1) / 3, right_depth, right_curve);
  } else {
    return ScaleCurve(-(offset - 1) / 3, left_depth, left_curve);
  }
}

static const uint8_t pitchmodsenstab[] = {
  0, 10, 20, 33, 55, 92, 153, 255
};

// 0, 66, 109, 255
static const uint32_t ampmodsenstab[] = {
  0, 4342338, 7171437, 16777216
};

// MiniDexed: the key curves (dx7_key_curve_set), every TG's
// SHARED: core 0 writes in place, the rendering cores read: a note may have a part of both; guard: atomic
static int8_t key_curves[DX7_KEY_CURVES][128];

void dx7_key_curve_set(int n, const int8_t curve[128]) {
  if (n < 1 || n > DX7_KEY_CURVES)
    return;
  for (int i = 0; i < 128; i++)
    __atomic_store_n(&key_curves[n - 1][i], (int8_t) (curve != NULL ? (curve[i] < -127 ? -127 : curve[i]) : 0), __ATOMIC_RELAXED);
}

// MiniDexed: the random pitch's generator (xorshift32), every note's
// SHARED: every rendering core draws from it (two may draw the same); guard: atomic
static uint32_t random_pitch_state = 2463534242u;

// MiniDexed: the pitch EG's spans (OP_EXT_PEG_RANGE), Q12
static const int32_t peg_range_mul[4] = { 4096, 1024, 512, 256 };

Dx7Note::Dx7Note() {
  pitch_offset_ = 0;
  random_offset_ = 0;
  pitch_sum_ = 0;
  peg_mul_ = 0;
  freq_mod_ = freq_base_ = 0;
  noise_seed_ = (uint64_t) (uintptr_t) this << 8;
  op_ext_ = NULL;
  amount_offset_ = NULL;
  op_gain_ = no_gain_;
  op_table_ = NULL;
  op_seq_ = NULL;
  ext_serial_ = NULL;
  ext_seen_ = 0;
  for (int op = 0; op < 6; op++) {
    params_[op].phase = 0;
    params_[op].freq = 0;       // (an operator switched off sets none)
    params_[op].gain_out = 0;
    params_[op].level_in = 0;   // (asked for before the note's first block: loudness)
    params_[op].wave = 0;
    params_[op].amount = 0;
    tables_[op].a = NULL;
    tables_[op].b = NULL;
    tables_[op].mix = -1;
    tables_[op].runs = 1;
    tables_[op].seq = NULL;
    params_[op].width = 0;
    FmOpKernel::seed_noise(&noise_[op], 0);
    note_amount_[op] = 0;
    eg_shift_[op] = 0;
    eg_top_[op] = 0;
    eg_level_[op] = 0;
  }
  released_ = false;
  plain_ = true;
  amp_any_ = false;
  eg_shift_any_ = false;
  noise_from_ = 0;
  noise_seeded_ = true;
  freq_switch_ = 0xffff;
}

// MiniDexed: each operator's amount for this note: p1, less as the
// velocity is lower, by the amount velocity sensitivity s (0..7):
// p1 * (1 - s/7 * (1 - velocity/127))
void Dx7Note::initAmounts(int velocity) {
  ext_seen_ = 0;  // (the waves' amounts set again: prepare)
  for (int op = 0; op < 6; op++) {
    if (op_ext_ == NULL) {
      note_amount_[op] = 0;
      continue;
    }
    const OpExt &ext = op_ext_[5 - op];
    int p1 = ext[OP_EXT_P1];
    int s = ext[OP_EXT_AMOUNT_VEL];
    int v = velocity < 0 ? 0 : (velocity > 127 ? 127 : velocity);
    note_amount_[op] = (uint8_t) ((p1 * (7 * 127 - s * (127 - v)) + 7 * 127 / 2) / (7 * 127));
  }
}

inline void Dx7Note::initEgShift(int op, int outlevel) {
  int shift = (op_ext_ != NULL && !released_) ? op_ext_[5 - op][OP_EXT_EG_SHIFT] : 0;
  eg_shift_[op] = shift;
  eg_shift_any_ = op == 0 ? shift != 0 : eg_shift_any_ || shift != 0;
  if (!shift)
    return;
  // the envelope's peak (Env::advance at level 99)
  int32_t top = ((Env::scaleoutlevel(99) >> 1) << 6) + outlevel - 4256;
  eg_top_[op] = (top < 16 ? 16 : top) << 16;
  eg_level_[op] = eg_shift_level(0, eg_top_[op], shift);
}

// MiniDexed: an operator's output level for a note: the DX7's scaling, or
// its key curve's (the DX7II's), and the velocity
inline int Dx7Note::outLevel(const uint8_t patch[156], int op, int midinote, int velocity) const {
  const uint8_t *p = patch + op * 21;
  int curve = op_ext_ != NULL ? op_ext_[5 - op][OP_EXT_KEY_CURVE] : 0;
  int scaling = curve >= 1 && curve <= DX7_KEY_CURVES
                ? __atomic_load_n(&key_curves[curve - 1][midinote > 127 ? 127 : midinote], __ATOMIC_RELAXED)    // (a transpose: up to 151)
                : ScaleLevel(midinote, p[8], p[9], p[10], p[11], p[12]);
  int level = std::min(127, (int) Env::scaleoutlevel(p[16]) + scaling) << 5;
  return std::max(0, level + ScaleVelocity(velocity, p[15]));
}

//void Dx7Note::init(const uint8_t patch[156], int midinote, int velocity) {
void Dx7Note::init(const uint8_t patch[156], int midinote, int velocity, int srcnote, int porta, const Controllers *ctrls) {
  note_logfreq_ = note_logfreq(midinote, ctrls);
  released_ = false;
  // (the note's, and the one a glide starts from)
  const bool glide = porta >= 0 && porta < 128 && srcnote != midinote;
  const NoteFreq note(midinote, ctrls);
  const NoteFreq src = glide ? NoteFreq(srcnote, ctrls) : note;
  for (int op = 0; op < 6; op++) {
    int off = op * 21;
    int outlevel = outLevel(patch, op, midinote, velocity);
    int rate_scaling = ScaleRate(midinote, patch[off + 13]);
    env_[op].init(env_cold_[op], patch + off, outlevel, rate_scaling);
    initEgShift(op, outlevel);

    int mode;
    int32_t freq = opFreq(patch, op, note, &mode);
    opMode[op] = mode;
    basepitch_[op] = freq;
    amp_sens_[op] = patch[off + 14] & 3;
    amp_any_ = op == 0 ? amp_sens_[op] != 0 : amp_any_ || amp_sens_[op] != 0;

    // Always set porta_curpitch_ to basepitch_ if no portamento transition
    porta_curpitch_[op] = glide ? opFreq(patch, op, src, &mode) : freq;
  }
  pitchenv_.set(pitchenv_cold_, patch + 126);
  // MiniDexed: the voice's random pitch, the pitch EG's span and velocity
  // (OP1's extension); none: as the DX7
  random_offset_ = 0;
  peg_mul_ = 0;
  if (op_ext_ != NULL) {
    const OpExt &v = op_ext_[0];
    int depth = v[OP_EXT_RANDOM_PITCH] & 7;
    if (depth) {
      uint32_t x = __atomic_load_n(&random_pitch_state, __ATOMIC_RELAXED);  // (two cores' may be the same)
      x ^= x << 13; x ^= x >> 17; x ^= x << 5;
      __atomic_store_n(&random_pitch_state, x, __ATOMIC_RELAXED);
      // up to depth x 1.2 cents either way (1 cent: 2^24 / 1200)
      int32_t most = depth * 16777;
      random_offset_ = (int32_t) (x % (uint32_t) (2 * most + 1)) - most;
    }
    int range = v[OP_EXT_PEG_RANGE];
    bool by_velocity = v[OP_EXT_PEG_VELOCITY] != 0;
    if (range != 0 || by_velocity) {
      int32_t mul = peg_range_mul[range <= 3 ? range : 0];
      if (by_velocity) {
        int vel = velocity < 0 ? 0 : (velocity > 127 ? 127 : velocity);
        mul = mul * vel / 127;
      }
      peg_mul_ = mul != 0 ? mul : 1;   // (0 means not scaled: 1 is all but none)
    }
  }
  pitch_sum_ = pitch_offset_ + random_offset_;
  algorithm_ = patch[134];
  int feedback = patch[135];
  fb_shift_ = feedback != 0 ? FEEDBACK_BITDEPTH - feedback : 16;
  pitchmoddepth_ = (patch[139] * 165) >> 6;
  pitchmodsens_ = pitchmodsenstab[patch[143] & 7];
  ampmoddepth_ = (patch[140] * 165) >> 6;
  porta_rateindex_ = (porta < 128) ? porta : 127;
  porta_gliss_ = ctrls->values_[kControllerPortamentoGlissando];
  freq_switch_ = 0xffff;        // (the frequencies again: prepare)
  initAmounts(velocity);
  // MiniDexed: each note's own noise (seeded if a wave needs it: refreshExt)
  noise_from_ = noise_seed_;
  noise_seed_ += 6;
  noise_seeded_ = false;
  for (int op = 0; op < 6; op++) {
    tables_[op].mix = -1;       // (its morph starts at its amount; update's glides on)
  }
}

void Dx7Note::compute(int32_t *buf, int32_t lfo_val, int32_t lfo_delay, const Controllers *ctrls) {
  refreshExt();
  BlockMod mod(lfo_val, lfo_delay, ctrls);
  prepare(mod, ctrls);
  render(buf, ctrls);
}

// MiniDexed: the operator gains (0.75 dB a step) on the levels prepare set.
// One up leaves an operator at its envelope's floor (Env's 16 << 16) there:
// raised, a finished note would never be silent
const int8_t Dx7Note::no_gain_[8] __attribute__((aligned(8))) = { 0 };

void Dx7Note::applyOpGains(const Controllers *ctrls) {
  for (int op = 0; op < 6; op++) {
    int gain = op_gain_[5 - op];
    if (gain == 0 || !(ctrls->opSwitch & (1 << op))
        || (gain > 0 && params_[op].level_in <= 16 << 16))
      continue;
    int32_t level = params_[op].level_in + gain * (1 << 21);
    params_[op].level_in = level < 0 ? 0 : (level > (1 << 28) ? (1 << 28) : level);
  }
}

// MiniDexed: what a block's modulation is for every note of the TG: the
// LFO's, the pitch bend and tuning, and the least amplitude modulation
BlockMod::BlockMod(int32_t lfo, int32_t delay, const Controllers *ctrls) {
  lfo_val = lfo;
  lfo_delay = delay;

  // ---- PITCH BEND ----
  int pitchbend = ctrls->values_[kControllerPitch];
  int32_t pb = (pitchbend - 0x2000);
  if (pb != 0) {
    if (ctrls->values_[kControllerPitchStep] == 0) {
      pb = ((float) (pb << 11)) * ((float) ctrls->values_[kControllerPitchRange]) / 12.0;
    } else {
      // MiniDexed: steps of the step's semitones, up to the range (the
      // range was ignored: always an octave, in 12 / step pieces, and the
      // top piece only at the wheel's very end). The wheel's travel each
      // way is cut into equal parts, one a step and one for none, so a
      // 7-bit wheel (at most 8064 up) reaches the top step too.
      int step = ctrls->values_[kControllerPitchStep];
      int steps = ctrls->values_[kControllerPitchRange] / step;
      int mag = pb < 0 ? -pb : pb;
      int n = mag * (steps + 1) / (pb < 0 ? 8192 : 8191);
      if (n > steps) n = steps;
      pb = n * step * ((1 << 24) / 12);
      if (pitchbend < 0x2000) pb = -pb;
    }
  }
  pitch_base = pb + ctrls->masterTune;

  // ==== AMP MOD ====
  uint32_t amod_2 = (uint32_t)(((int64_t) ctrls->amp_mod * (int64_t) ((1 << 24) - lfo)) >> 7); // Q?? :|
  // ==== EG AMP MOD ====
  uint32_t amod_3 = (ctrls->eg_mod + 1) << 17;
  amp = std::max((1 << 24) - amod_3, amod_2);
  pitch_sens = amp_depth = -1;  // (none yet)
}

// MiniDexed: the operators' waves and amounts, again only if the TG's
// extensions changed (or this note's amounts: initAmounts)
void Dx7Note::refreshExt() {
  // (read relaxed, a plain load; ordered with Dexed's release, by a fence,
  // only when it has changed and the extensions are read)
  uint32_t ext_serial = ext_serial_ != NULL ? __atomic_load_n(ext_serial_, __ATOMIC_RELAXED) : 0;
  if (op_ext_ == NULL || (ext_serial != 0 && ext_serial == ext_seen_))
    return;
  __atomic_thread_fence(__ATOMIC_ACQUIRE);
  plain_ = true;
  bool noise = false;
  for (int op = 0; op < 6; op++) {      // (OP1 first in op_ext_)
    int amount = note_amount_[op] + amount_offset_[5 - op];
    params_[op].wave = op_ext_[5 - op][OP_EXT_WAVE];
    params_[op].amount = (uint8_t) (amount < 0 ? 0 : (amount > 99 ? 99 : amount));
    params_[op].width = op_ext_[5 - op][OP_EXT_P2];
    plain_ = plain_ && params_[op].wave == 0;
    noise = noise || params_[op].wave == FmOpKernel::WaveNoise;
    // (its table: kept apart, written only for a table wave; the
    // engine reads it only then: op_tables)
    if (params_[op].wave >= FmOpKernel::FirstTableWave) {
      tables_[op].a = FmOpKernel::table(op_table_[5 - op]);
      const FmTableSeq *seq = op_seq_ != NULL ? &op_seq_[5 - op] : NULL;
      const int n = seq != NULL ? seq->n : 0;
      tables_[op].b = n > 1 ? FmOpKernel::table(seq->slots[1]) : NULL;
      tables_[op].seq = n > 2 ? seq : NULL;
      if (n > 1 && tables_[op].mix > (n - 1) << 16)     // (from a longer list, under a held note)
        tables_[op].mix = (n - 1) << 16;
    }
  }
  if (noise && !noise_seeded_) {
    noise_seeded_ = true;
    for (int op = 0; op < 6; op++)
      FmOpKernel::seed_noise(&noise_[op], noise_from_ + op);
  }
  ext_seen_ = ext_serial;
}

// The operators' frequencies, at the note's pitch modulation and the TG's
void Dx7Note::setFreqs(int32_t pitch_mod, int32_t pitch_base, const Controllers *ctrls) {
  freq_mod_ = pitch_mod;
  freq_base_ = pitch_base;
  freq_switch_ = ctrls->opSwitch;
  for (int op = 0; op < 6; op++) {
    if (!(ctrls->opSwitch & (1 << op)))
      continue;
    int32_t basepitch = basepitch_[op];
    if (opMode[op]) {
      params_[op].freq = Freqlut::lookup(basepitch + pitch_base);
    } else {
      // If portamento is enabled but there is no transition, use basepitch_
      if (porta_rateindex_ >= 0) {
        if (porta_curpitch_[op] != basepitch_[op]) {
          basepitch = porta_curpitch_[op];
          if (porta_gliss_) {
            if (ctrls->tuning != NULL) {
              // to the tuning's notes, as this operator plays them
              int32_t offset = basepitch_[op] - note_logfreq_;
              basepitch = logfreq_round2tuning(basepitch - offset, ctrls->tuning) + offset;
            } else {
              basepitch = logfreq_round2semi(basepitch);
            }
          }
        }
        // else: no transition, use basepitch_ as is
      }
      params_[op].freq = Freqlut::lookup(basepitch + pitch_mod);
    }
  }
}

void Dx7Note::prepare(BlockMod &m, const Controllers *ctrls) {
  preparePitch(m, ctrls);
  prepareLevels(m, ctrls);
  preparePorta();
}

inline void Dx7Note::preparePitch(BlockMod &m, const Controllers *ctrls) {
  // ==== PITCH ====
  if (m.pitch_sens != pitchmodsens_ || m.pitch_depth != pitchmoddepth_) {
    m.pitch_sens = pitchmodsens_;
    m.pitch_depth = pitchmoddepth_;
    uint32_t pmd = pitchmoddepth_ * m.lfo_delay;  // Q32
    int32_t senslfo = pitchmodsens_ * (m.lfo_val - (1 << 23));
    int32_t pmod_1 = (((int64_t) pmd) * (int64_t) senslfo) >> 39;
    pmod_1 = abs(pmod_1);
    int32_t pmod_2 = (int32_t)(((int64_t)ctrls->pitch_mod * (int64_t)senslfo) >> 14);
    pmod_2 = abs(pmod_2);
    m.pitch_mod = std::max(pmod_1, pmod_2) * (senslfo < 0 ? -1 : 1);
  }
  int32_t peg = pitchenv_.getsample(pitchenv_cold_);
  if (peg_mul_ != 0)  // MiniDexed: the pitch EG's span and velocity (DX7II)
    peg = (int32_t) (((int64_t) peg * peg_mul_) >> 12);
  int32_t pitch_mod = peg + m.pitch_mod;
  pitch_mod += pitch_sum_;  // MiniDexed: the note's own and its random pitch (0: none)
  pitch_mod += m.pitch_base;
  // MiniDexed: the frequencies again only for another pitch (or operators
  // switched on), or while it may glide
  if (pitch_mod != freq_mod_ || m.pitch_base != freq_base_ || ctrls->opSwitch != freq_switch_
      || porta_rateindex_ >= 0)
    setFreqs(pitch_mod, m.pitch_base, ctrls);
}

// The amplitude modulation: by the note's depth and the controllers', how
// much of a level each sensitivity takes off (Q28; 0: none)
inline const uint32_t *Dx7Note::ampMod(BlockMod &m, const Controllers *ctrls) const {
  if (m.amp_depth != ampmoddepth_) {
    m.amp_depth = ampmoddepth_;
    uint32_t amod_1 = (uint32_t)(((int64_t) ampmoddepth_ * (int64_t) m.lfo_delay) >> 8); // Q24 :D
    amod_1 = (uint32_t)(((int64_t) amod_1 * (int64_t) ((1 << 24) - m.lfo_val)) >> 24);
    uint32_t amd_mod = std::max(amod_1, m.amp);
    m.amp_part[0] = 0;
    for (int i = 1; i < 4; i++) {
      uint32_t sensamp = (uint32_t)(((uint64_t) amd_mod) * ((uint64_t) ampmodsenstab[i]) >> 24);

      // TODO: mehhh.. this needs some real tuning.
      //uint32_t pt = exp(((float)sensamp) / 262144 * 0.07 + 12.2);
      m.amp_part[i] = ctrls->amp_exp(sensamp) << 4;  // MiniDexed: EXP_FUNC(...), remembered
    }
  }
  return m.amp_part;
}

static inline int32_t ampLevel(int32_t level, uint32_t part) {
  return level - (int32_t) (((uint64_t) (uint32_t) level * part) >> 28);
}

void Dx7Note::prepareLevels(BlockMod &m, const Controllers *ctrls) {
  const uint32_t *amp = amp_any_ ? ampMod(m, ctrls) : NULL;

  // ==== THE LEVELS ====
  const unsigned on = ctrls->opSwitch;
  for (int op = 0; op < 6; op++) {
    int32_t level = env_[op].getsample(env_cold_[op]);  // (advance the envelope even if it is not playing)
    if (__builtin_expect(!(on & (1 << op)), 0)) {
      params_[op].level_in = 0;
      continue;
    }
    if (__builtin_expect(eg_shift_[op], 0)) {  // MiniDexed: EG shift
      level = eg_shift_level(level, eg_top_[op], eg_shift_[op]);
      eg_level_[op] = level;
    }
    if (amp_sens_[op] != 0)
      level = ampLevel(level, amp[amp_sens_[op]]);
    params_[op].level_in = level;
  }

  // MiniDexed: Dexed::setOpGain's, one word for all (0 nearly always)
  uint64_t gains;
  memcpy(&gains, op_gain_, sizeof(gains));
  if (gains != 0)
    applyOpGains(ctrls);
}

inline void Dx7Note::preparePorta() {
  // ==== PORTAMENTO ====
  int porta = porta_rateindex_;
  if (porta >= 0) {
    int32_t rate = Porta::rates[porta];
    for (int op = 0; op < 6; op++) {
      int32_t cur = porta_curpitch_[op];
      int32_t dst = basepitch_[op];

      bool going_up = cur < dst;
      int32_t newpitch = cur + (going_up ? +rate : -rate);

      // Clamp to destination if we would overshoot/undershoot
      if ((going_up && newpitch > dst) || (!going_up && newpitch < dst))
        newpitch = dst;

      porta_curpitch_[op] = newpitch;
    }
  }

}

static const int32_t LevelThresh = 1120;        // (EngineMsfa's kLevelThresh)

void Dx7Note::prepareRuns(BlockMod &m, const Controllers *ctrls, NoteRuns &runs) {
  for (int op = 0; op < 6; op++) {
    runs.gain1[op] = ctrls->core->gain_now(params_[op]);
    runs.level1[op] = ctrls->core->level_now(params_[op]);
  }
  prepare(m, ctrls);
  for (int op = 0; op < 6; op++) {
    runs.phase[op] = params_[op].phase;
    runs.freq[op] = params_[op].freq;
    runs.gain2[op] = Exp2::lookup(params_[op].level_in - (14 * (1 << 24)));
    runs.level2[op] = params_[op].level_in;
  }
}

void Dx7Note::renderPart(int32_t *buf, const Controllers *ctrls, const NoteRuns &runs, int part, int lg_over) {
  FmCore &core = *ctrls->core;
  const int lg_run = LG_N + 1, lg_runs = lg_over - 1;   // (LongestRun)
  const int run = part >> 1, in = (part & 1) * _N_;     // (the run, and where in it these start)
  FmCore::Run r;
  r.sounding = 0;
  for (int op = 0; op < 6; op++) {
    FmOpParams &p = params_[op];
    p.freq = NoteRuns::freqAt(runs.freq[op], lg_over);
    p.phase = (int32_t) ((uint32_t) NoteRuns::phaseAt(runs.phase[op], runs.freq[op], run << lg_run, lg_over)
                         + (uint32_t) p.freq * in);
    p.level_in = NoteRuns::between(runs.level1[op], runs.level2[op], part + 1, lg_over);
    const int32_t gain1 = NoteRuns::between(runs.gain1[op], runs.gain2[op], run, lg_runs);
    const int32_t gain2 = NoteRuns::between(runs.gain1[op], runs.gain2[op], run + 1, lg_runs);
    const int32_t dgain = (gain2 - gain1 + _N_) >> lg_run;
    r.gain2[op] = gain1 + dgain * (in + _N_);
    if (gain1 >= LevelThresh || gain2 >= LevelThresh)
      r.sounding |= 1 << op;
    if (core.gain_scale == 0)
      p.gain_out = gain1 + dgain * in;
    if (p.wave >= FmOpKernel::FirstTableWave)
      tables_[op].runs = (1 << lg_over) - part;
  }
  sideData(ctrls);
  core.run = &r;
  core.render(buf, params_, algorithm_, fb_over_, fb_shift_);
  core.run = NULL;
  if (part + 1 == 1 << lg_over)         // (as a block at 1x leaves them)
    for (int op = 0; op < 6; op++) {
      params_[op].phase = (int32_t) ((uint32_t) runs.phase[op] + ((uint32_t) runs.freq[op] << LG_N));
      params_[op].freq = runs.freq[op];
      if (core.gain_scale == 0)
        params_[op].gain_out = runs.gain2[op];
    }
}

#ifdef FM_FAST
// Exp2::lookup (level - 14 << 24), from FastUnit's table
static inline int32_t levelGain(int32_t level) {
  const int32_t x = level - (14 * (1 << 24));
  const int64_t w = FastUnit::table[FastUnit::ExpTable + ((x >> 14) & (EXP2_N_SAMPLES - 1))];
  const int32_t y = (int32_t) (w >> 32) + (int32_t) (((int64_t) (int32_t) w * (x & 0x3fff)) >> 14);
  return y >> (6 - (x >> 24));
}

// An operator's gains, phase and frequency this block into its step, each
// operator moved on to the next block; returns those that sound, a bit each
template <int Levels>
inline unsigned Dx7Note::planOps(BlockMod &m, const Controllers *ctrls, FastUnit::Op *ops) {
  const uint32_t *const amp = Levels == LevelsAmp ? ampMod(m, ctrls) : NULL;
  unsigned sounding = 0;
  for (int op = 0; op < 6; op++) {
    FmOpParams &p = params_[op];
    if (Levels != LevelsSet) {
      int32_t level = env_[op].getsample(env_cold_[op]);
      if (Levels == LevelsAmp)          // (a sensitivity of 0 takes off 0)
        level = ampLevel(level, amp[amp_sens_[op]]);
      p.level_in = level;
    }
    const int32_t gain1 = p.gain_out, gain2 = levelGain(p.level_in);
    const int32_t phase = p.phase;
    p.gain_out = gain2;
    p.phase = (int32_t) ((uint32_t) phase + ((uint32_t) p.freq << LG_N));
    FastUnit::Op &s = ops[op];
    s.gain = gain1;
    s.dgain = (gain2 - gain1 + (_N_ >> 1)) >> LG_N;
    s.phase = phase;
    s.freq = p.freq;
    sounding |= (unsigned) (gain1 >= LevelThresh || gain2 >= LevelThresh) << op;
  }
  return sounding;
}

// (the levels: the envelopes' alone, or with the amplitude modulation, but
// for what is rarely used; the operators into ops)
inline unsigned Dx7Note::planLevels(BlockMod &m, const Controllers *ctrls, FastUnit::Op *ops) {
  uint64_t gains;
  memcpy(&gains, op_gain_, sizeof(gains));
  if (__builtin_expect(eg_shift_any_ || gains != 0 || ctrls->opSwitch != 0x3f, 0)) {
    prepareLevels(m, ctrls);
    return planOps<LevelsSet>(m, ctrls, ops);
  }
  return amp_any_ ? planOps<LevelsAmp>(m, ctrls, ops) : planOps<LevelsEnv>(m, ctrls, ops);
}

// MiniDexed: prepare, and the note's steps this block put into unit: the
// same as prepare and then EngineMsfa::render, in one walk over the operators
void Dx7Note::plan(BlockMod &m, const Controllers *ctrls, FastUnit &unit, FastShapes &shapes, bool mix) {
  preparePitch(m, ctrls);
  FastUnit::Note &note = unit.note[unit.notes++];
  const unsigned sounding = planLevels(m, ctrls, note.op);
  preparePorta();
  const FastShape &shape = shapes.get(0x8000 | algorithm_ | sounding << 5 | (fb_shift_ < 16) << 11 | mix << 12,
                                      unit.spare[&note - unit.note]);
  note.shape = &shape;
  if (shape.fb >= 0)
    note.fbout = unit.chain(note.op[shape.fb], fb_buf_, fb_shift_);
}

void Dx7Note::planRuns(BlockMod &m, const Controllers *ctrls, FastRuns &runs, int lg_over) {
  preparePitch(m, ctrls);
  FastUnit::Op ops[6];
  planLevels(m, ctrls, ops);
  preparePorta();
  for (int op = 0; op < 6; op++) {
    FastRuns::Op &r = runs.op[op];
    const int32_t gain2 = params_[op].gain_out;
    r.phase = ops[op].phase;
    r.freq = NoteRuns::freqAt(ops[op].freq, lg_over);
    r.phase_step = (int64_t) ops[op].freq * FmCore::LongestRun;
    r.phase_on = r.gain_on = 0;
    r.gain = r.gain_now = ops[op].gain;
    r.dgain = gain2 - r.gain;
  }
}

template <int Over>
void Dx7Note::planRun(FastUnitOver<Over> &unit, FastRuns &runs, FastShapes &shapes, bool mix, int lg_over) {
  FastUnitBase::Note &note = unit.note[unit.notes++];
  unsigned sounding = 0;
  for (int op = 0; op < 6; op++) {
    FastRuns::Op &r = runs.op[op];
    FastUnitBase::Op &s = note.op[op];
    const int32_t gain1 = r.gain_now;
    r.gain_on += r.dgain;
    const int32_t gain2 = r.gain + (int32_t) (r.gain_on >> (LG_N + lg_over - unit.LgRun));
    r.gain_now = gain2;
    s.gain = gain1;
    s.dgain = (gain2 - gain1 + (unit.Run >> 1)) >> unit.LgRun;
    s.phase = (int32_t) ((uint32_t) r.phase + (uint32_t) (r.phase_on >> lg_over));
    s.freq = r.freq;
    r.phase_on += r.phase_step;
    sounding |= (unsigned) (gain1 >= LevelThresh || gain2 >= LevelThresh) << op;
  }
  const FastShape &shape = shapes.get(0x8000 | algorithm_ | sounding << 5 | (fb_shift_ < 16) << 11 | mix << 12,
                                      unit.spare[&note - unit.note]);
  note.shape = &shape;
  if (shape.fb >= 0)
    note.fbout = unit.chain(note.op[shape.fb], fb_over_, fb_shift_);
}
template void Dx7Note::planRun(FastUnitOver<2> &, FastRuns &, FastShapes &, bool, int);
template void Dx7Note::planRun(FastUnitOver<4> &, FastRuns &, FastShapes &, bool, int);
template void Dx7Note::planRun(FastUnitOver<8> &, FastRuns &, FastShapes &, bool, int);
template void Dx7Note::planRun(FastUnitOver<16> &, FastRuns &, FastShapes &, bool, int);
template void Dx7Note::planRun(FastUnitOver<32> &, FastRuns &, FastShapes &, bool, int);
#endif

void Dx7Note::keyup() {
  released_ = true;
  for (int op = 0; op < 6; op++) {
    if (eg_shift_[op]) {  // MiniDexed: released from the level EG shift gave
      env_[op].setLevel(eg_level_[op]);
      eg_shift_[op] = 0;
    }
    env_[op].keydown(env_cold_[op], false);
  }
  pitchenv_.keydown(pitchenv_cold_, false);
}

void Dx7Note::update(const uint8_t patch[156], int midinote, int velocity, int porta, const Controllers *ctrls) {
  note_logfreq_ = note_logfreq(midinote, ctrls);
  const NoteFreq note(midinote, ctrls);
  for (int op = 0; op < 6; op++) {
    int off = op * 21;
    int mode;
    int32_t freq = opFreq(patch, op, note, &mode);
    // MiniDexed: a glide goes on, as far from the note as it was
    porta_curpitch_[op] = porta < 0 ? freq : porta_curpitch_[op] + freq - basepitch_[op];
    basepitch_[op] = freq;
    amp_sens_[op] = patch[off + 14] & 3;
    amp_any_ = op == 0 ? amp_sens_[op] != 0 : amp_any_ || amp_sens_[op] != 0;
    opMode[op] = mode;

    int outlevel = outLevel(patch, op, midinote, velocity);
    int rate_scaling = ScaleRate(midinote, patch[off + 13]);
    env_[op].update(env_cold_[op], patch + off, outlevel, rate_scaling);
    initEgShift(op, outlevel);
  }
  algorithm_ = patch[134];
  int feedback = patch[135];
  fb_shift_ = feedback != 0 ? FEEDBACK_BITDEPTH - feedback : 16;
  pitchmoddepth_ = (patch[139] * 165) >> 6;
  pitchmodsens_ = pitchmodsenstab[patch[143] & 7];
  ampmoddepth_ = (patch[140] * 165) >> 6;
  porta_rateindex_ = (porta < 128) ? porta : 127;
  porta_gliss_ = ctrls->values_[kControllerPortamentoGlissando];
  freq_switch_ = 0xffff;        // (the frequencies again: prepare)
  initAmounts(velocity);
}

int32_t Dx7Note::loudness(uint8_t mask) const {
  int32_t most = 0;
  for (int op = 0; op < 6; op++)
    if ((mask & (1 << op)) && params_[op].level_in > most)
      most = params_[op].level_in;
  return most;
}

void Dx7Note::peekVoiceStatus(VoiceStatus &status) {
  for (int i = 0; i < 6; i++) {
    status.amp[i] = Exp2::lookup(params_[i].level_in - (14 * (1 << 24)));
    env_[i].getPosition(&status.ampStep[i]);
  }
  pitchenv_.getPosition(&status.pitchStep);
}

/**
   Used in monophonic mode to transfer voice state from different notes
*/
void Dx7Note::transferState(Dx7Note &src) {
  for (int i = 0; i < 6; i++) {
    env_[i].transfer(env_cold_[i], src.env_[i], src.env_cold_[i]);
    params_[i].gain_out = src.params_[i].gain_out;
    params_[i].phase = src.params_[i].phase;
  }
}

void Dx7Note::transferSignal(Dx7Note &src) {
  for (int i = 0; i < 6; i++) {
    params_[i].gain_out = src.params_[i].gain_out;
    params_[i].phase = src.params_[i].phase;
  }
}

// MiniDexed: from the pitch src has reached, at the rate porta (-1: no glide)
void Dx7Note::transferPortamento(Dx7Note &src, int porta) {
  porta_rateindex_ = porta;
  freq_switch_ = 0xffff;        // (the frequencies again: prepare)
  for (int i = 0; i < 6; i++) {
    porta_curpitch_[i] = porta < 0 ? basepitch_[i] : src.porta_curpitch_[i];
  }
}

void Dx7Note::randomPhase(uint32_t &rand, const Controllers *ctrls) {
  for (int i = 0; i < 6; i++) {
    rand ^= rand << 13;
    rand ^= rand >> 17;
    rand ^= rand << 5;
    if (ctrls->core->op_silent(params_[i]))
      params_[i].phase = (int32_t) (rand & ((1 << 24) - 1));
  }
}

void Dx7Note::oscSync() {
  for (int i = 0; i < 6; i++) {
    params_[i].gain_out = 0;
    params_[i].phase = 0;
  }
  // MiniDexed: and the feedback's last samples (the voice's last note's
  // otherwise), so that a note in sync starts the same each time
  fb_buf_[0] = fb_buf_[1] = 0;
  for (int i = 0; i < 2 * (FmCore::ExtLoops - 1); i++)
    fb_more_[i] = 0;
  if (fb_over_ != NULL)
    memset(fb_over_, 0, OverState(over_) * sizeof(int32_t));
}

const size_t Dx7Note::HotBytes = offsetof(Dx7Note, basepitch_);
const int Dx7Note::FbMoreOffset = FmCore::fb_more_offset =
    (int) ((offsetof(Dx7Note, fb_more_) - offsetof(Dx7Note, fb_buf_)) / sizeof(int32_t));
