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
int FmCore::together = FmCore::Together;

void FmCore::render(const Note *notes, int n)
{
  while (n > 0) {
    const int algorithm = notes->algorithm;
    int same = 1;
    while (same < n && same < together && notes[same].algorithm == algorithm)
      same++;
    if (algorithm < ClassicAlgorithms || !render_ext(notes, same))
      render_dx7(notes, same, algorithm < ClassicAlgorithms ? algorithm : 0);
    notes += same;
    n -= same;
  }
}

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
// is for whatever a program holds), passed by in render_ext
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

bool FmCore::render_ext(const Note *notes, int count)
{
  int idx = notes->algorithm - ClassicAlgorithms;
  if (idx < 0 || idx >= Algorithms - ClassicAlgorithms)
    return false;
  ExtAlgorithm a;                       // (a whole one, the same for these notes: ext_program)
  ext_program(idx, &a);
  if (a.steps == 0)
    return false;
  // What each note holds between the steps: its signals, and which are there (bit
  // 0, the output, always)
  struct Held {
    AlignedBuf<int32_t, _N_> sig[ExtSignals], tmp;
    unsigned has;
    int32_t *at(int to, const Note &note) { return to == 0 ? note.output : sig[to - 1].get(); }
  } held[Together];
  for (int k = 0; k < count; k++)
    held[k].has = 1;
  int loop = 0;
  int steps = a.steps > 6 ? 6 : a.steps;
  for (int i = 0; i < steps; i++) {
    const ExtStep &st = a.step[i];
    if (step_bad(st))
      continue;
    const int state = st.loop ? loop++ : 0;
    // to one place, added there (or started); to several, by way of tmp
    const bool several = (st.out & (st.out - 1)) != 0;
    const int to = __builtin_ctz(st.out);
    FmOpKernel::Loop loops[Together];   // (the notes' loops, played together)
    int nloops = 0;
    unsigned sounds = 0;                // (a bit a note)
    for (int k = 0; k < count; k++) {
      const Note &note = notes[k];
      Held &h = held[k];
      FmOpKernel::Loop &l = loops[nloops];
      bool audible = false;
      for (int o = 0; o < st.n; o++) {
        const int op = st.ops[o], in = st.in[o];
        FmOpParams &p = note.params[op];
        const int32_t g1 = ext_gain1(p), g2 = note.gain2(op);
        p.gain_out = gain_scale == 0 ? g2 : ~g2;
        audible = audible || g1 >= kExtLevelThresh || g2 >= kExtLevelThresh;
        l.op[o] = { p.wave, p.amount, p.width, note.table(op), &note.noise[op],
                    in && (h.has >> in & 1) ? h.sig[in - 1].get() : NULL, p.phase, p.freq, g1, g2 };
        p.phase = (int32_t) ((uint32_t) p.phase + ((uint32_t) p.freq << LG_N));  // (it wraps)
      }
      if (!audible) {
        h.has &= ~(unsigned) st.fresh;
        continue;
      }
      sounds |= 1 << k;
      l.n = st.n;
      l.output = several ? h.tmp.get() : h.at(to, note);
      l.add = !several && (h.has & ~st.fresh & st.out);
      l.fb_shift = st.loop ? loop_shift(st, note.fb_shift) : 16;
      if (st.n == 1 && l.fb_shift >= 16 && (!st.loop || l.op[0].input == NULL)) {
        const FmOpKernel::LoopOp &p = l.op[0];
        FmOpKernel::compute_wave(p.wave, p.amount, p.tables, l.output, p.input, p.phase, p.freq,
                                 p.gain1, p.gain2, l.add, p.noise, p.width, over);
      } else {
        l.fb_buf = loop_state(note.fb_buf, state, over);
        nloops++;
      }
    }
    if (nloops > 0)
      FmOpKernel::compute_loops(loops, nloops, over);
    for (int k = 0; k < count; k++) {
      if (!(sounds >> k & 1))
        continue;
      Held &h = held[k];
      for (int t = 0; several && t <= ExtSignals; t++) {
        if (!(st.out & (1 << t)))
          continue;
        int32_t *d = h.at(t, notes[k]);
        const int32_t *x = h.tmp.get();
        if (h.has & ~st.fresh & (1 << t)) {
          for (int j = 0; j < _N_; j++) d[j] += x[j];
        } else {
          for (int j = 0; j < _N_; j++) d[j] = x[j];
        }
      }
      h.has |= st.out;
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
