// MiniDexed: see fm_fast.h
#include "synth.h"
#include "sin.h"
#include "exp2.h"
#include "fm_fast.h"

#ifdef FM_FAST
#include <stddef.h>

// Two tables, one after the other: 16 KB, a way of the Pi 4's level 1 data
// cache, so that neither puts the other out of it. First the sine for the
// feedback chains, a word for each of its 1024 steps: value << 32, plus
// (signed) the difference to the next << 10 (see below). Then Exp2's, a word
// a step: value << 32, plus the difference.
int64_t FastUnit::table[SIN_N_SAMPLES + EXP2_N_SAMPLES] __attribute__ ((aligned(64)));

// (from Sin::init and Exp2::init: each table once its own is there)
void FastUnit::init() {
  for (int i = 0; i < SIN_N_SAMPLES; i++)
    table[i] = (int64_t) sintab[2 * i + 1] * ((int64_t) 1 << 32) + (int64_t) sintab[2 * i] * (1 << 10);
  for (int i = 0; i < EXP2_N_SAMPLES; i++)
    table[SIN_N_SAMPLES + i] = (int64_t) (((uint64_t) (uint32_t) exp2tab[2 * i + 1] << 32) | (uint32_t) exp2tab[2 * i]);
}

// A feedback chain is compute_fb's, its phase and gain one 64-bit number, x:
// the phase less one in the top 24 bits, eight ones, and the gain (never
// negative here) in the low 32. One add moves both on, and the ones make the
// interpolation exact: with p the phase less one, i its table step and l the
// 14 bits below, the low part taken is (l << 8) + 255, one less than
// (l + 1) << 8, and the table's word adds the missing difference itself:
//   word + low * diff = (value << 32) + (l + 1) * (diff << 18)
// (the phase less one, l + 1 further on: the phase itself, across a step's
// end too, as the differences are exact). fm_fast_loops.py has the code, for
// four chains side by side.

static_assert(offsetof(FastUnit::Chains, x) == 16 && offsetof(FastUnit::Chains, dx) == 48
              && offsetof(FastUnit::Chains, shift) == 80 && offsetof(FastUnit::Chains, out) == 128
              && offsetof(FastUnit::Note, op) == 16 && sizeof(FastUnit::Note) == 112
              && offsetof(FastShape, step) == 0, "as fm_fast_loops.py has them");

// A gain that runs below 0 by its step's rounding: compute_fb plays it, and
// the chain is a silent one
int32_t *FastUnit::chainRare(const Op &s, int32_t *fb_buf, int32_t fb_shift, int k) {
  int32_t *r = rare[k];
  FmOpKernel::compute_fb(r, s.phase, s.freq, s.gain, s.gain + s.dgain * _N_, fb_buf, fb_shift, false);
  chains.x[k] = chains.dx[k] = 0;
  chains.shift[k] = 1;
  chains.state[k] = r + _N_;
  chains.out[k][First - 2] = chains.out[k][First - 1] = 0;
  return r;
}

void FastUnit::start() {
  chains.at = chains.count > 0 ? 0 : _N_;
  if (chains.count > 0)
    for (int k = chains.count; k < Notes; k++) {        // (silent ones: always four)
      chains.x[k] = chains.dx[k] = 0;
      chains.shift[k] = 1;
      chains.out[k][First - 2] = chains.out[k][First - 1] = 0;
    }
}

void FastUnit::finish() {
  if (chains.at < _N_)
    fm_fast_chains(&chains, table);
  for (int k = 0; k < chains.count; k++) {
    chains.state[k][0] = chains.out[k][First + _N_ - 2];
    chains.state[k][1] = chains.out[k][First + _N_ - 1];
  }
}

// As EngineMsfa::render walks the algorithm
void FastShape::make(uint16_t k) {
  enum { None = 0xff };
  const FmAlgorithm &alg = FmCore::classic(k & 31);
  const int sounding = (k >> 5) & 63;
  const bool feedback = k & (1 << 11), mix = k & (1 << 12);
  uint8_t held[3] = { None, None, None };       // where what each bus holds is
  Step *s = step, *last = NULL;                 // (last: the last step to the output)
  key = k;
  fb = -1;
  for (int op = 0; op < 6; op++) {
    const int flags = alg.ops[op], outbus = flags & 3, inbus = (flags >> 4) & 3;
    const bool add = (flags & OUT_BUS_ADD) != 0;
    if (!(sounding & (1 << op))) {
      if (!add)
        held[outbus] = None;
      continue;
    }
    const uint8_t in = inbus ? held[inbus] : None;
    const uint8_t to = add ? held[outbus] : None;
    s->at = op * sizeof(FastUnit::Op);
    if (in == None && (flags & 0xc0) == 0xc0 && feedback) {
      fb = op;
      if (to == None) {
        held[outbus] = FbOut;                   // (its output is the bus)
        continue;
      }
      s->kind = Copy;
      s->in = FbOut;
      s->out = to;
    } else {
      if (to == None)
        held[outbus] = outbus;
      s->kind = (in != None ? In : 0) | (to != None ? Add : 0);
      s->in = in != None ? in : 0;
      s->out = held[outbus];
      if (outbus == 0)
        last = s;
    }
    s++;
  }
  heard = held[0] != None ? held[0] : Silent;
  if (mix && heard != Silent) {
    if (last != NULL && last == s - 1) {        // (nothing after it adds to the output)
      last->kind |= Sum;
    } else {
      s->at = 0;
      s->kind = Mix;
      s->in = heard;
      s->out = 0;
      s++;
    }
    heard = Silent;
  }
  s->at = s->in = s->out = 0;
  s->kind = End;
}

// The sine: neon_fm_block's, the same operations on the same values, so the
// same samples. The phase's low 23 bits (half a cycle) go straight into a
// float's fraction with the exponent of 2..4, so 3 less is the distance from
// the half cycle's peak, exactly. The polynomial's products and sums are
// each rounded, as there (fmul and fadd: fmla would not give the same).
const uint32_t FastUnit::consts[8][4] __attribute__ ((aligned(16))) = {
#define ALL(x) { x, x, x, x }
  ALL(0x800000), ALL(0x7fffff), ALL(0x40000000), ALL(0x40400000),  // half a cycle, below it, 2.0, 3.0
  ALL(0x3e811a23), ALL(0xbf9dde37), ALL(0x3f800000), ALL(0xbc9a1459)
#undef ALL
};
#endif
