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
#include "EngineMsfa.h"

static const int32_t kLevelThresh = 1120;

// Whether a note's operator is heard this block (oversampled: this run)
static inline bool sounds(const FmCore::Note &note, int op) {
  return note.run != NULL ? note.run->sounding >> op & 1
         : note.params[op].gain_out >= kLevelThresh || note.gain2(op) >= kLevelThresh;
}

// MiniDexed: the notes' feedback operators first, together (compute_loops), then
// each note's others
void EngineMsfa::render_dx7(const Note *notes, int n, int algorithm) {
  const FmAlgorithm &alg = algorithms[algorithm];
  // (the operator with feedback, one in every algorithm: no other goes into it)
  int fb_op = 0;
  while ((alg.ops[fb_op] & (FB_IN | FB_OUT)) != (FB_IN | FB_OUT))
    if (++fb_op == 6)
      break;
  AlignedBuf<int32_t, _N_ * Together> fb_out;
  bool fb_done[Together];
  FmOpKernel::Loop loops[Together];
  int nloops = 0;
  for (int k = 0; k < n; k++) {
    const Note &note = notes[k];
    fb_done[k] = false;
    if (fb_op == 6 || note.fb_shift >= 16 || !sounds(note, fb_op))
      continue;
    const FmOpParams &p = note.params[fb_op];
    FmOpKernel::Loop &l = loops[nloops++];
    l.n = 1;
    l.op[0] = { p.wave, p.amount, p.width, note.table(fb_op), &note.noise[fb_op], NULL,
                p.phase, p.freq, p.gain_out, note.gain2(fb_op) };
    l.output = fb_out.get() + k * _N_;
    l.add = false;
    l.fb_buf = note.fb_buf;
    l.fb_shift = note.fb_shift;
    fb_done[k] = true;
  }
  if (nloops > 0)
    FmOpKernel::compute_loops(loops, nloops, over);

  for (int k = 0; k < n; k++) {
    const Note &note = notes[k];
    bool has_contents[3] = { true, false, false };
    for (int op = 0; op < 6; op++) {
      int32_t flags = alg.ops[op];
      bool add = (flags & OUT_BUS_ADD) != 0;
      FmOpParams &param = note.params[op];
      int32_t inbus = (flags >> 4) & 3;
      int32_t outbus = flags & 3;
      int32_t *outptr = (outbus == 0) ? note.output : buf_[outbus - 1].get();
      const bool sounding = sounds(note, op);
      int32_t gain1 = param.gain_out;
      int32_t gain2 = note.gain2(op);
      param.gain_out = gain2;

      if (sounding) {
        if (!has_contents[outbus])
          add = false;
        if (op == fb_op && fb_done[k]) {
          const int32_t *done = fb_out.get() + k * _N_;
          for (int i = 0; i < _N_; i++)
            outptr[i] = add ? outptr[i] + done[i] : done[i];
        } else
          FmOpKernel::compute_wave(param.wave, param.amount, note.table(op), outptr,
                                   inbus != 0 && has_contents[inbus] ? buf_[inbus - 1].get() : NULL,
                                   param.phase, param.freq, gain1, gain2, add, &note.noise[op], param.width, over);
        has_contents[outbus] = true;
      } else if (!add) {
        has_contents[outbus] = false;
      }
      param.phase += param.freq << LG_N;
    }
  }
}
