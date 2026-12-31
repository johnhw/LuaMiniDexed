// MiniDexed: the DX7's algorithms on the msfa engine with every operator on
// the sine, the quick way (NEON, 64-bit): the same samples as
// EngineMsfa::render's, bit for bit.
//
// Up to four notes' block is a unit. Dx7Note::plan puts each note's numbers in
// (each operator's gains, phase and frequency) and the shape it plays them in:
// which operators sound, from where to where. The feedback operators are the
// unit's chains: each sample waits on the last, so they are scalar code, and
// wait more than they work. The sines are the vector units' work, which
// leaves the scalar ones idle. So play, a unit's sines, moves the next unit's
// chains on as it goes. (Dexed::playQuick; what was measured, on a Pi 4:
// notes/performance.md.)
//
// A note with waves (notes/waves.md) plays the same way but for the operators that
// have one: their steps end the loops' run, the wave's kernel (FmOpKernel) plays
// the step, and the loops go on after it (playWaved). A feedback operator with a
// wave is no chain of the loops': its unit's play together, before (playLoops).
//
// Synth_Dexed's sources use it where the build has it (fm_core.h): the
// kernels, not the host tests or the patch editor.
#ifndef FM_FAST_H
#define FM_FAST_H

#include <type_traits>
#include "fm_core.h"

#if defined(__ARM_NEON) && defined(__aarch64__)
#define FM_FAST 1

// (fm_fast_loops.py, which knows where each member of FastShape, FastUnitBase::Note
// and FastUnitOver::Chains is; fm_fast_play1, 2, 4 ... 32: for each Over)
extern "C" {
typedef void FastPlay(const void *from, const void *to, int32_t *mix, void *chains,
                      const void *consts, const int64_t *table, int32_t *bus);
typedef void FastChains(void *chains, const int64_t *table);
extern FastPlay fm_fast_play1, fm_fast_play2, fm_fast_play4, fm_fast_play8, fm_fast_play16, fm_fast_play32;
extern FastChains fm_fast_chains1, fm_fast_chains2, fm_fast_chains4, fm_fast_chains8, fm_fast_chains16,
                  fm_fast_chains32;
}

// How a note's operators play: which steps, from where to where. The same
// for every note on an algorithm with the same operators sounding, so made
// once and kept (a few a TG: FastShapes).
struct FastShape {
  // A step: an operator's sine (op, and Kind's bits), or Copy, Mix or End
  // (the last). From and to the buses: 0 the output's, 1, 2, and FbOut, the
  // feedback operator's own output
  struct Step { uint8_t at, kind, in, out; };   // (at: Op, the operator's place in a Note)
  enum Kind { In = 1, Add = 2, Ramp = 4, Sum = 8, Copy = 16, Mix = 17, End = 18,
              Wave = 24 };      // (with In and Add; to the loops, an End)
  enum { FbOut = 3, Silent = 7 };
  Step step[8];
  // (in one word: a Dexed has eight of these in its middle, and what comes after them is
  // to stay where it is: notes/performance.md, Traps)
  uint32_t key : 22;            // the algorithm (bits 0-4), the operators sounding
                                // (5-10), feedback (11), adding to the mix (12), 1 (15),
                                // the operators with a wave (16-21)
  uint32_t heard : 3;           // the bus with the output (Silent: none, or in the mix)
  int32_t fb : 4;               // the operator with feedback (-1: none)
  void make(uint32_t key);
};
static_assert(sizeof(FastShape) == 36, "FastShape: Dexed's members move");
struct FastShapes {
  FastShape shape[8];
  uint32_t used[8];             // the unit each was last used in
  uint32_t unit;                // the units so far
  FastShapes() : unit(2) { for (int i = 0; i < 8; i++) shape[i].key = 0, used[i] = 0; }
  // The shape for key; made in spare if its place's is in use, in this unit
  // or the one before (which is yet to play)
  const FastShape &get(uint32_t key, FastShape &spare) {
    const int i = ((key >> 5) ^ (key >> 8)) & 7;
    FastShape *s = &shape[i];
    if (__builtin_expect(s->key != key, 0)) {
      if (unit - used[i] < 2)
        s = &spare;
      s->make(key);
      if (s == &spare)
        return spare;
    }
    used[i] = unit;
    return *s;
  }
};

// (what is the same for every Over)
struct FastUnitBase {
  enum { Notes = 4 };
  // A note's block: its shape, and what each operator that sounds plays
  struct Op { int32_t gain, dgain, phase, freq; };
  struct Note {
    const FastShape *shape;
    int32_t *fbout;             // the feedback operator's output
    Op op[6];
  };
  int notes;
  Note note[Notes];
  FastShape spare[Notes];       // (shapes there was no place for: FastShapes)
  static void init();
  static int64_t table[];       // the chains' sine, then Exp2's (levelGain)
  enum { ExpTable = 1024 };
  static const uint32_t consts[8][4];   // the sine's constants
};

// A unit, oversampled Over times (notes/oversampling.md): then a run of the
// block's _N_ * Over samples, FmCore::LongestRun of them
template <int Over>
struct FastUnitOver : FastUnitBase {
  enum { Run = Over == 1 ? (int) _N_ : (int) FmCore::LongestRun, LgRun = Over == 1 ? LG_N : LG_N + 1,
         Runs = _N_ * Over / Run };
  // The feedback operators, their samples up to at done. Each one's are at
  // out[k] + First, its last of the block before in front of them: those it
  // hears, two, or oversampled 2 * Over (FmLastOver: in that order).
  enum { Last = 2 * Over, First = Last > 4 ? Last : 4, Stride = First + Run + 4 };
  struct __attribute__ ((aligned(16))) Chains {
    int32_t at, count;
    uint64_t x[Notes] __attribute__ ((aligned(16))), dx[Notes];
    int32_t shift[Notes];
    int32_t *state[Notes];
    int32_t out[Notes][Stride] __attribute__ ((aligned(16)));
  } chains;
  int32_t rare[Notes][Run + Last];      // (chains compute_fb plays: chain)

  void clear() { notes = 0; chains.count = 0; }
  // Operator s as a feedback chain: returns its output
  inline int32_t *chain(const Op &s, int32_t *fb_buf, int32_t fb_shift);
  void start();                 // the chains, once every note is planned
  void finish();                // the samples of them not done yet, and their state
  // Notes from to to, added to mix (or, by their shapes, each to its output);
  // next: the unit whose chains to move on; bus: 3 buffers of Run
  void play(int from, int to, int32_t *mix, FastUnitOver *next, int32_t *bus) const {
    static FastPlay *const Play = Over == 1 ? fm_fast_play1 : Over == 2 ? fm_fast_play2 : Over == 4 ? fm_fast_play4
                                  : Over == 8 ? fm_fast_play8 : Over == 16 ? fm_fast_play16 : fm_fast_play32;
    Play(note + from, note + to, mix, next != NULL ? &next->chains : NULL, consts, table, bus);
  }
  // Note k's output (NULL: silent, or in the mix)
  const int32_t *heard(int k, const int32_t *bus) const {
    const uint8_t at = note[k].shape->heard;
    return at == FastShape::Silent ? NULL : at == FastShape::FbOut ? note[k].fbout : bus + at * Run;
  }
private:
  int32_t *chainRare(const Op &s, int32_t *fb_buf, int32_t fb_shift, int k);
};

typedef FastUnitOver<1> FastUnit;

// A unit of which some notes have waves. (A type of its own: the sine's notes carry
// nothing of it)
template <int Over>
struct WavedUnitOver : FastUnitOver<Over> {
  typedef FastUnitOver<Over> Base;
  enum { Notes = Base::Notes, Run = Base::Run };
  // What each note's kernels need, and the feedback operators with a wave
  struct Waved { const FmOpParams *params; FmOpTables *tables; FmNoise *noise; } waved[Notes];
  struct WavedLoop { int note, op; int32_t *fb_buf; int32_t fb_shift; } loop[Notes];
  int32_t loop_out[Notes][Run];
  int loops;
  int run = 0;                  // (which of the block's Runs)

  void clear() { Base::clear(); loops = 0; }
  // Note k's operator op as one of those: returns its output
  int32_t *addLoop(int k, int op, int32_t *fb_buf, int32_t fb_shift) {
    loop[loops] = { k, op, fb_buf, fb_shift };
    return loop_out[loops++];
  }
  void playLoops();             // those, once every note is planned
  // Note k alone, with waves or without (as play)
  void playWaved(int k, int32_t *mix, Base *next, int32_t *bus);
private:
  FmOpKernel::LoopOp part(int k, int op, int n, const int32_t *in) const;
};
template <int Over, bool Waves>
using FastUnitFor = typename std::conditional<Waves, WavedUnitOver<Over>, FastUnitOver<Over>>::type;

template <int Over>
inline int32_t *FastUnitOver<Over>::chain(const Op &s, int32_t *fb_buf, int32_t fb_shift) {
  const int k = chains.count++;
  if (__builtin_expect(((s.gain + s.dgain) | (s.gain + s.dgain * Run)) < 0, 0))
    return chainRare(s, fb_buf, fb_shift, k);
  chains.x[k] = ((uint64_t) (uint32_t) s.phase << 40) - ((uint64_t) 1 << 32) + (uint32_t) (s.gain + s.dgain);
  chains.dx[k] = ((uint64_t) (uint32_t) s.freq << 40) + (uint64_t) (int64_t) s.dgain;
  chains.shift[k] = fb_shift + 1;
  chains.state[k] = fb_buf;
  int32_t *o = chains.out[k] + First;
  for (int i = 0; i < Last; i++)
    o[i - Last] = fb_buf[i];
  return o;
}

#endif
#endif
