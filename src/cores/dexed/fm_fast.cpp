// MiniDexed: see fm_fast.h
#include "synth.h"
#include "sin.h"
#include "exp2.h"
#include "fm_fast.h"

#ifdef FM_FAST
#include <stddef.h>
#include <string.h>

// Two tables, one after the other: 16 KB, a way of the Pi 4's level 1 data
// cache, so that neither puts the other out of it. First the sine for the
// feedback chains, a word for each of its 1024 steps: value << 32, plus
// (signed) the difference to the next << 10 (see below). Then Exp2's, a word
// a step: value << 32, plus the difference.
int64_t FastUnitBase::table[SIN_N_SAMPLES + EXP2_N_SAMPLES] __attribute__ ((aligned(64)));

// (from Sin::init and Exp2::init: each table once its own is there)
void FastUnitBase::init() {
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

template <int Over>
constexpr bool asWritten() {
  typedef typename FastUnitOver<Over>::Chains Chains;
  return offsetof(Chains, x) == 16 && offsetof(Chains, dx) == 48
         && offsetof(Chains, shift) == 80 && offsetof(Chains, out) == 128;
}
static_assert(asWritten<1>() && asWritten<2>() && asWritten<4>() && asWritten<8>() && asWritten<16>() && asWritten<32>()
              && offsetof(FastUnit::Note, op) == 16 && sizeof(FastUnit::Note) == 112
              && offsetof(FastShape, step) == 0, "as fm_fast_loops.py has them");

// A gain that runs below 0 by its step's rounding: compute_fb plays it, and
// the chain is a silent one
template <int Over>
int32_t *FastUnitOver<Over>::chainRare(const Op &s, int32_t *fb_buf, int32_t fb_shift, int k) {
  int32_t *r = rare[k];
  for (int i = 0; i < Run; i += _N_)
    FmOpKernel::compute_fb(r + i, (int32_t) ((uint32_t) s.phase + (uint32_t) s.freq * i), s.freq, s.gain + s.dgain * i,
                           s.gain + s.dgain * (i + _N_), fb_buf, fb_shift, false, Over);
  chains.x[k] = chains.dx[k] = 0;
  chains.shift[k] = 1;
  chains.state[k] = r + Run;
  memset(chains.out[k] + First - Last, 0, Last * sizeof(int32_t));
  return r;
}

template <int Over>
void FastUnitOver<Over>::start() {
  chains.at = chains.count > 0 ? 0 : Run;
  if (chains.count > 0)
    for (int k = chains.count; k < Notes; k++) {        // (silent ones: always four)
      chains.x[k] = chains.dx[k] = 0;
      chains.shift[k] = 1;
      memset(chains.out[k] + First - Last, 0, Last * sizeof(int32_t));
    }
}

template <int Over>
void FastUnitOver<Over>::finish() {
  static FastChains *const Chains = Over == 1 ? fm_fast_chains1 : Over == 2 ? fm_fast_chains2 : Over == 4 ? fm_fast_chains4
                                    : Over == 8 ? fm_fast_chains8 : Over == 16 ? fm_fast_chains16 : fm_fast_chains32;
  if (chains.at < Run)
    Chains(&chains, table);
  for (int k = 0; k < chains.count; k++)
    for (int i = 0; i < Last; i++)
      chains.state[k][i] = chains.out[k][First + Run - Last + i];
}

// Samples n * _N_ and on of operator op of note k, a block for a wave's kernel
template <int Over>
inline FmOpKernel::LoopOp WavedUnitOver<Over>::part(int k, int op, int n, const int32_t *in) const {
  const FastUnitBase::Op &s = this->note[k].op[op];
  const FmOpParams &p = waved[k].params[op];
  FmOpTables *const tables = p.wave >= FmOpKernel::FirstTableWave ? waved[k].tables + op : NULL;
  if (tables != NULL && Over > 1)
    tables->runs = Over - (run * (Run / _N_) + n);
  const int32_t gain = s.gain + s.dgain * (n * _N_);
  return { p.wave, p.amount, p.width, tables, waved[k].noise + op, in,
           (int32_t) ((uint32_t) s.phase + (uint32_t) s.freq * (n * _N_)), s.freq, gain, gain + s.dgain * _N_ };
}

template <int Over>
void WavedUnitOver<Over>::playLoops() {
  for (int n = 0; n < Run / _N_ && loops > 0; n++) {
    FmOpKernel::Loop play[Notes];
    for (int i = 0; i < loops; i++) {
      play[i].n = 1;
      play[i].op[0] = part(loop[i].note, loop[i].op, n, NULL);
      play[i].output = loop_out[i] + n * _N_;
      play[i].add = false;
      play[i].fb_buf = loop[i].fb_buf;
      play[i].fb_shift = loop[i].fb_shift;
    }
    FmOpKernel::compute_loops(play, loops, Over);
  }
}

template <int Over>
void WavedUnitOver<Over>::playWaved(int k, int32_t *mix, Base *next, int32_t *bus) {
  FastUnitBase::Note &own = this->note[k];
  const FastShape *const shape = own.shape;
  auto at = [&] (int i) { return i == FastShape::FbOut ? own.fbout : bus + i * Run; };
  for (const FastShape::Step *s = shape->step; ; s++) {
    if (s->kind < FastShape::End) {             // (the loops, up to the next wave)
      own.shape = (const FastShape *) s;
      this->play(k, k + 1, mix, next, bus);
      while (s->kind < FastShape::End)
        s++;
    }
    if (s->kind == FastShape::End)
      break;
    const bool add = (s->kind & FastShape::Add) != 0;
    for (int n = 0; n < Run / _N_; n++) {
      const FmOpKernel::LoopOp o = part(k, s->at / sizeof(FastUnitBase::Op), n, s->kind & FastShape::In ? at(s->in) + n * _N_ : NULL);
      FmOpKernel::compute_wave(o.wave, o.amount, o.tables, at(s->out) + n * _N_, o.input, o.phase, o.freq,
                               o.gain1, o.gain2, add, o.noise, o.width, Over);
    }
  }
  own.shape = shape;
}

template struct FastUnitOver<1>;
template struct WavedUnitOver<1>;
template struct FastUnitOver<2>;
template struct WavedUnitOver<2>;
template struct FastUnitOver<4>;
template struct WavedUnitOver<4>;
template struct FastUnitOver<8>;
template struct WavedUnitOver<8>;
template struct FastUnitOver<16>;
template struct WavedUnitOver<16>;
template struct FastUnitOver<32>;
template struct WavedUnitOver<32>;

// As EngineMsfa::render walks the algorithm
void FastShape::make(uint32_t k) {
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
      s->kind = (in != None ? In : 0) | (to != None ? Add : 0) | (k >> (16 + op) & 1 ? Wave : 0);
      s->in = in != None ? in : 0;
      s->out = held[outbus];
      if (outbus == 0)
        last = s;
    }
    s++;
  }
  heard = held[0] != None ? held[0] : Silent;
  if (mix && heard != Silent) {
    if (last != NULL && last == s - 1 && last->kind < Wave) {   // (nothing after it adds to the output)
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
const uint32_t FastUnitBase::consts[8][4] __attribute__ ((aligned(16))) = {
#define ALL(x) { x, x, x, x }
  ALL(0x800000), ALL(0x7fffff), ALL(0x40000000), ALL(0x40400000),  // half a cycle, below it, 2.0, 3.0
  ALL(0x3e811a23), ALL(0xbf9dde37), ALL(0x3f800000), ALL(0xbc9a1459)
#undef ALL
};
#endif
