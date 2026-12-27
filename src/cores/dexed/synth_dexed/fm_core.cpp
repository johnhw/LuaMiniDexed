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

//using namespace std;

#include "synth.h"
#include "exp2.h"
#include "fm_op_kernel.h"
#include "fm_core.h"
#include <string.h>     // MiniDexed: (memcpy: FmCore::ext_program)

const FmAlgorithm FmCore::algorithms[32] = {
  { { 0xc1, 0x11, 0x11, 0x14, 0x01, 0x14 } }, // 1
  { { 0x01, 0x11, 0x11, 0x14, 0xc1, 0x14 } }, // 2
  { { 0xc1, 0x11, 0x14, 0x01, 0x11, 0x14 } }, // 3
  { { 0xc1, 0x11, 0x94, 0x01, 0x11, 0x14 } }, // 4
  { { 0xc1, 0x14, 0x01, 0x14, 0x01, 0x14 } }, // 5
  { { 0xc1, 0x94, 0x01, 0x14, 0x01, 0x14 } }, // 6
  { { 0xc1, 0x11, 0x05, 0x14, 0x01, 0x14 } }, // 7
  { { 0x01, 0x11, 0xc5, 0x14, 0x01, 0x14 } }, // 8
  { { 0x01, 0x11, 0x05, 0x14, 0xc1, 0x14 } }, // 9
  { { 0x01, 0x05, 0x14, 0xc1, 0x11, 0x14 } }, // 10
  { { 0xc1, 0x05, 0x14, 0x01, 0x11, 0x14 } }, // 11
  { { 0x01, 0x05, 0x05, 0x14, 0xc1, 0x14 } }, // 12
  { { 0xc1, 0x05, 0x05, 0x14, 0x01, 0x14 } }, // 13
  { { 0xc1, 0x05, 0x11, 0x14, 0x01, 0x14 } }, // 14
  { { 0x01, 0x05, 0x11, 0x14, 0xc1, 0x14 } }, // 15
  { { 0xc1, 0x11, 0x02, 0x25, 0x05, 0x14 } }, // 16
  { { 0x01, 0x11, 0x02, 0x25, 0xc5, 0x14 } }, // 17
  { { 0x01, 0x11, 0x11, 0xc5, 0x05, 0x14 } }, // 18
  { { 0xc1, 0x14, 0x14, 0x01, 0x11, 0x14 } }, // 19
  { { 0x01, 0x05, 0x14, 0xc1, 0x14, 0x14 } }, // 20
  { { 0x01, 0x14, 0x14, 0xc1, 0x14, 0x14 } }, // 21
  { { 0xc1, 0x14, 0x14, 0x14, 0x01, 0x14 } }, // 22
  { { 0xc1, 0x14, 0x14, 0x01, 0x14, 0x04 } }, // 23
  { { 0xc1, 0x14, 0x14, 0x14, 0x04, 0x04 } }, // 24
  { { 0xc1, 0x14, 0x14, 0x04, 0x04, 0x04 } }, // 25
  { { 0xc1, 0x05, 0x14, 0x01, 0x14, 0x04 } }, // 26
  { { 0x01, 0x05, 0x14, 0xc1, 0x14, 0x04 } }, // 27
  { { 0x04, 0xc1, 0x11, 0x14, 0x01, 0x14 } }, // 28
  { { 0xc1, 0x14, 0x01, 0x14, 0x04, 0x04 } }, // 29
  { { 0x04, 0xc1, 0x11, 0x14, 0x04, 0x04 } }, // 30
  { { 0xc1, 0x14, 0x04, 0x04, 0x04, 0x04 } }, // 31
  { { 0xc4, 0x04, 0x04, 0x04, 0x04, 0x04 } }, // 32
};

int n_out(const FmAlgorithm &alg) {
  int32_t count = 0;
  for (int i = 0; i < 6; i++) {
    if ((alg.ops[i] & 7) == OUT_BUS_ADD) count++;
  }
  return count;
}

FmCore::ExtAlgorithm FmCore::ext_[FmCore::Algorithms - FmCore::ClassicAlgorithms];
uint32_t FmCore::ext_ver_[FmCore::Algorithms - FmCore::ClassicAlgorithms];
uint8_t FmCore::ext_heard_[FmCore::Algorithms - FmCore::ClassicAlgorithms];
int FmCore::fb_more_offset = 0;
bool FmCore::loop_ahead = true;

bool FmCore::set_extended(int n, const ExtAlgorithm *a)
{
  static const ExtAlgorithm None = {};  // (no steps: not defined)
  if (n < ClassicAlgorithms || n >= Algorithms)
    return false;
  if (a != NULL && (a->steps < 1 || a->steps > 6))
    return false;
  if (a == NULL)
    a = &None;
  int seen = 0, written = 1, heard = 0;  // (written: bit 0, the output, always)
  for (int i = 0; i < a->steps; i++) {
    const ExtStep &st = a->step[i];
    if (st.n < 1 || st.n > 6 || st.loop > 1 || (st.n > 1 && !st.loop))
      return false;
    if (st.loop && (st.level > ExtVoiceLevel || st.trim < -8 || st.trim > 8))
      return false;
    if (st.out == 0 || (st.out & 0x80) || (st.fresh & ~st.out) || (st.fresh & 1))
      return false;
    for (int k = 0; k < st.n; k++) {
      int op = st.ops[k], in = st.in[k];
      if (op > 5 || (seen & (1 << op)) || in > ExtSignals || (in && !(written & (1 << in))))
        return false;
      seen |= 1 << op;
    }
    written |= st.out;
    if (st.out & 1)
      heard |= 1 << st.ops[st.n - 1];
  }
  if (a != &None && (seen != 0x3f || heard == 0))
    return false;
  // the program written between two counts (odd while it is): a reader
  // copies it, and keeps the copy only if the count was even and the same
  // before and after (ext_read). (One core writes: Lua's.)
  int idx = (n - ClassicAlgorithms);
  uint32_t v = __atomic_load_n(&ext_ver_[idx], __ATOMIC_RELAXED);
  __atomic_store_n(&ext_ver_[idx], v + 1, __ATOMIC_RELAXED);
  __atomic_thread_fence(__ATOMIC_RELEASE);
  uint8_t *to = (uint8_t *) &ext_[idx];
  const uint8_t *from = (const uint8_t *) a;
  for (size_t i = 0; i < sizeof *a; i++)
    __atomic_store_n(to + i, from[i], __ATOMIC_RELAXED);
  __atomic_store_n(&ext_ver_[idx], v + 2, __ATOMIC_RELEASE);
  __atomic_store_n(&ext_heard_[idx], (uint8_t) heard, __ATOMIC_RELAXED);
  return true;
}

static const int32_t kExtLevelThresh = 1120;    // (as EngineMsfa's)

bool FmCore::ext_read(int idx, ExtAlgorithm *out, uint32_t *version)
{
  for (int tries = 0; tries < 8; tries++) {
    uint32_t v = __atomic_load_n(&ext_ver_[idx], __ATOMIC_ACQUIRE);
    if (v & 1)
      continue;
    uint8_t *to = (uint8_t *) out;
    const uint8_t *from = (const uint8_t *) &ext_[idx];
    for (size_t i = 0; i < sizeof *out; i++)
      to[i] = __atomic_load_n(from + i, __ATOMIC_RELAXED);
    __atomic_thread_fence(__ATOMIC_ACQUIRE);
    if (__atomic_load_n(&ext_ver_[idx], __ATOMIC_RELAXED) == v) {
      if (version)
        *version = v;
      return true;
    }
  }
  out->steps = 0;
  return false;
}

void FmCore::ext_program(int idx, ExtAlgorithm *out)
{
  // (the copy is whole at its version: still that version, even, it is
  // the program now, or one a redefinition has only begun to replace)
  uint32_t v = __atomic_load_n(&ext_ver_[idx], __ATOMIC_ACQUIRE);
  if (idx != ext_cache_idx_ || v != ext_cache_ver_) {
    ext_cache_idx_ = ext_read(idx, &ext_cache_, &ext_cache_ver_) ? idx : -1;
  }
  memcpy(out, &ext_cache_, sizeof *out);
}

// An operator's gain at the block's start, as render_ext plays it (the
// msfa's scale), from the gain_out the last block left (gain_scale)
int32_t FmCore::ext_gain1(const FmOpParams &p) const
{
  int32_t g = p.gain_out;
  if (gain_scale == 0)
    return g;
  if (g < 0)                            // (render_ext's own: ~gain)
    return ~g;
  // the engine's own: its level back (approximately), as the msfa's gain
  return Exp2::lookup(level_now(p) - (14 * (1 << 24)));
}

int32_t FmCore::level_now(const FmOpParams &p) const
{
  const int32_t g = p.gain_out;
  if (gain_scale == 0)
    return 0;
  if (g < 0)                            // (render_ext's: the engine starts at the level now)
    return p.level_in;
  return gain_scale == 1 ? ((1 << 14) - (g == 0 ? (1 << 14) - 1 : g)) << (28 - 14)
                         : (512 - (g == 0 ? 511 : g)) << 19;
}

// A loop's feedback shift (16: none), from its level and trim
static inline int32_t loop_shift(const FmCore::ExtStep &st, int32_t fb_shift) {
  int32_t shift = st.level == FmCore::ExtVoiceLevel ? fb_shift : (st.level ? 8 - st.level : 16);
  if (shift < 16) {
    shift += st.trim;
    shift = shift < 0 ? 0 : (shift > 16 ? 16 : shift);
  }
  return shift;
}

// A step that could not be played safely (set_extended refuses one: this
// is for whatever a program holds), passed by in loop_jobs and render_ext
static inline bool step_bad(const FmCore::ExtStep &st) {
  bool bad = st.n < 1 || st.n > 6 || st.out == 0 || (st.out & 0x80);
  for (int k = 0; k < st.n && !bad; k++)
    bad = st.ops[k] > 5 || st.in[k] > FmCore::ExtSignals;
  return bad;
}

// Loop j's last two samples (j 0: fb_buf, the DX7's)
static inline int32_t *loop_state(int32_t *fb_buf, int j, int over = 1) {
  if (over > 1)         // (oversampled, they are together: Dx7Note::setOver)
    return fb_buf + 2 * over * j;
  return j == 0 ? fb_buf : fb_buf + FmCore::fb_more_offset + 2 * (j - 1);
}

int FmCore::loop_jobs(FmOpParams *params, int32_t algorithm, int32_t *fb_buf, int32_t fb_shift,
                      int32_t *out, FmOpKernel::LoopJob *jobs, ExtAhead *ahead)
{
  ahead->ext = -1;
  if (!loop_ahead || algorithm < ClassicAlgorithms || algorithm >= Algorithms)
    return 0;
  const ExtAlgorithm *a = &ahead->prog;
  ext_program(algorithm - ClassicAlgorithms, &ahead->prog);
  ahead->ext = a->steps > 0;
  int count = 0, loop = 0;
  int steps = a->steps > 6 ? 6 : a->steps;
  for (int i = 0; i < steps; i++) {
    const ExtStep &st = a->step[i];
    ahead->out[i] = NULL;
    if (!st.loop || step_bad(st))
      continue;
    int32_t *state = loop_state(fb_buf, loop++);
    int32_t shift = loop_shift(st, fb_shift);
    if (st.n == 1 && shift >= 16)        // (render_ext: compute_wave)
      continue;
    FmOpKernel::LoopJob &j = jobs[count];
    bool ok = true, audible = false;
    for (int k = 0; k < st.n && ok; k++) {
      int op = st.ops[k];
      FmOpParams &p = params[op];
      ok = st.in[k] == 0 && FmOpKernel::is_sine_fb(p.wave, p.amount, op_table(op, p.wave), &op_noise[op]);
      int32_t g1 = ext_gain1(p), g2 = Exp2::lookup(p.level_in - (14 * (1 << 24)));
      audible = audible || g1 >= kExtLevelThresh || g2 >= kExtLevelThresh;
      j.phase[k] = p.phase;
      j.freq[k] = p.freq;
      j.gain1[k] = g1;
      j.gain2[k] = g2;
    }
    if (!ok || !audible)
      continue;
    j.n = st.n;
    j.output = out + count * _N_;
    j.fb_buf = state;
    j.fb_shift = shift;
    ahead->out[i] = j.output;
    count++;
  }
  return count;
}

bool FmCore::render_ext(int32_t *output, FmOpParams *params, int32_t algorithm, int32_t *fb_buf, int32_t fb_shift)
{
  int idx = algorithm - ClassicAlgorithms;
  if (idx < 0 || idx >= Algorithms - ClassicAlgorithms)
    return false;
  // the program: loop_jobs' copy, or one of its own (a whole one: ext_program)
  const ExtAhead *ah = ext_ahead != NULL && ext_ahead->ext >= 0 ? ext_ahead : NULL;
  ExtAlgorithm own;
  if (!ah)
    ext_program(idx, &own);
  const ExtAlgorithm &a = ah ? ah->prog : own;
  if (a.steps == 0)
    return false;
  AlignedBuf<int32_t, _N_> sig[ExtSignals], tmp;
  bool has[1 + ExtSignals] = { true };
  int loop = 0;
  int steps = a.steps > 6 ? 6 : a.steps;
  for (int i = 0; i < steps; i++) {
    const ExtStep &st = a.step[i];
    if (step_bad(st))
      continue;
    int32_t *state = NULL, shift = 16;
    if (st.loop) {
      state = loop_state(fb_buf, loop++, over);
      shift = loop_shift(st, fb_shift);
    }
    int32_t g1[6], g2[6];
    bool audible = false;
    for (int k = 0; k < st.n; k++) {
      FmOpParams &p = params[st.ops[k]];
      g1[k] = ext_gain1(p);
      g2[k] = gain2(params, st.ops[k]);
      p.gain_out = gain_scale == 0 ? g2[k] : ~g2[k];
      audible = audible || g1[k] >= kExtLevelThresh || g2[k] >= kExtLevelThresh;
    }
    if (audible) {
      // to one place, added there (or started); to several, by way of tmp
      bool several = (st.out & (st.out - 1)) != 0;
      int to = __builtin_ctz(st.out);
      int32_t *dst = several ? tmp.get() : (to == 0 ? output : sig[to - 1].get());
      bool add = !several && (to == 0 || (has[to] && !(st.fresh & (1 << to))));
      const int32_t *pre = ah ? ah->out[i] : NULL;
      if (pre) {                        // (done ahead: loop_jobs)
        if (add) {
          for (int j = 0; j < _N_; j++) dst[j] += pre[j];
        } else {
          for (int j = 0; j < _N_; j++) dst[j] = pre[j];
        }
      } else if (!st.loop || (st.n == 1 && shift >= 16 && !(st.in[0] && has[st.in[0]]))) {
        int op = st.ops[0];
        FmOpParams &p = params[op];
        int in = st.in[0];
        FmOpKernel::compute_wave(p.wave, p.amount, op_table(op, p.wave), dst,
                                 in && has[in] ? sig[in - 1].get() : NULL, p.phase, p.freq,
                                 g1[0], g2[0], add, &op_noise[op], p.width, over);
      } else if (st.n == 1 && !(st.in[0] && has[st.in[0]])) {
        int op = st.ops[0];
        FmOpParams &p = params[op];
        FmOpKernel::compute_fb_wave(p.wave, p.amount, op_table(op, p.wave), dst, p.phase, p.freq,
                                    g1[0], g2[0], state, shift, add, &op_noise[op], p.width, over);
      } else {
        FmOpKernel::LoopOp lo[6];
        for (int k = 0; k < st.n; k++) {
          int op = st.ops[k], in = st.in[k];
          FmOpParams &p = params[op];
          lo[k].wave = p.wave;
          lo[k].amount = p.amount;
          lo[k].width = p.width;
          lo[k].tables = op_table(op, p.wave);
          lo[k].noise = &op_noise[op];
          lo[k].input = in && has[in] ? sig[in - 1].get() : NULL;
          lo[k].phase = p.phase;
          lo[k].freq = p.freq;
          lo[k].gain1 = g1[k];
          lo[k].gain2 = g2[k];
        }
        FmOpKernel::compute_loop(st.n, lo, dst, add, state, shift, over);
      }
      if (several) {
        for (int t = 0; t <= ExtSignals; t++) {
          if (!(st.out & (1 << t)))
            continue;
          int32_t *d = t == 0 ? output : sig[t - 1].get();
          const int32_t *x = tmp.get();
          if (t == 0 || (has[t] && !(st.fresh & (1 << t)))) {
            for (int j = 0; j < _N_; j++) d[j] += x[j];
          } else {
            for (int j = 0; j < _N_; j++) d[j] = x[j];
          }
          has[t] = true;
        }
      } else {
        has[to] = true;
      }
    } else {
      for (int t = 1; t <= ExtSignals; t++)
        if (st.fresh & (1 << t)) has[t] = false;
    }
    for (int k = 0; k < st.n; k++) {
      FmOpParams &p = params[st.ops[k]];
      p.phase = (int32_t) ((uint32_t) p.phase + ((uint32_t) p.freq << LG_N));  // (it wraps)
    }
  }
  return true;
}

uint8_t FmCore::get_carrier_operators(uint8_t algorithm)
{
  uint8_t op_out = 0;
  if (algorithm >= ClassicAlgorithms) { // MiniDexed: a script's (none defined: as 1)
    op_out = __atomic_load_n(&ext_heard_[(algorithm - ClassicAlgorithms) % (Algorithms - ClassicAlgorithms)], __ATOMIC_RELAXED);
    if (op_out != 0)
      return op_out;
    algorithm = 0;
  }
  FmAlgorithm alg = algorithms[algorithm];

  for (uint8_t i = 0; i < 6; i++)
  {
    // MiniDexed: to neither bus, so heard (OUT_BUS_ADD alone was tested:
    // a modulator adding to a bus has it too)
    if ((alg.ops[i] & (OUT_BUS_ONE | OUT_BUS_TWO)) == 0)
      op_out |= 1 << i;
  }

  return op_out;
}

void FmCore::dump() {
#ifdef VERBOSE
  for (int i = 0; i < 32; i++) {
    cout << (i + 1) << ":";
    const FmAlgorithm &alg = algorithms[i];
    for (int j = 0; j < 6; j++) {
      int32_t flags = alg.ops[j];
      cout << " ";
      if (flags & FB_IN) cout << "[";
      cout << (flags & IN_BUS_ONE ? "1" : flags & IN_BUS_TWO ? "2" : "0") << "->";
      cout << (flags & OUT_BUS_ONE ? "1" : flags & OUT_BUS_TWO ? "2" : "0");
      if (flags & OUT_BUS_ADD) cout << "+";
      //cout << alg.ops[j].in << "->" << alg.ops[j].out;
      if (flags & FB_OUT) cout << "]";
    }
    cout << " " << n_out(alg);
    cout << endl;
  }
#endif
}
