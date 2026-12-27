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

// As render decides it: the operator with feedback, played by compute_fb
int EngineMsfa::fb_job(FmOpParams *params, int32_t algorithm, int32_t *fb_buf, int32_t feedback_shift,
                       int32_t *out, FmOpKernel::FbJob *job) {
  if (feedback_shift >= 16)
    return -1;
  const FmAlgorithm &alg = algorithms[algorithm < ClassicAlgorithms ? algorithm : 0];
  for (int op = 0; op < 6; op++) {
    int32_t flags = alg.ops[op];
    if ((flags & 0xc0) != 0xc0 || ((flags >> 4) & 3) != 0)
      continue;
    FmOpParams &param = params[op];
    int32_t gain1 = param.gain_out;
    int32_t gain2 = Exp2::lookup(param.level_in - (14 * (1 << 24)));
    if (!(gain1 >= kLevelThresh || gain2 >= kLevelThresh)
        || !FmOpKernel::is_sine_fb(param.wave, param.amount, op_table(op, param.wave), &op_noise[op]))
      return -1;
    job->output = out;
    job->phase = param.phase;
    job->freq = param.freq;
    job->gain1 = gain1;
    job->gain2 = gain2;
    job->fb_buf = fb_buf;
    job->fb_shift = feedback_shift;
    return op;
  }
  return -1;
}

void EngineMsfa::render(int32_t *output, FmOpParams *params, int32_t algorithm, int32_t *fb_buf, int32_t feedback_shift) {
  if (algorithm >= ClassicAlgorithms) {   // MiniDexed: a script's (FmCore::set_extended)
    if (render_ext(output, params, algorithm, fb_buf, feedback_shift))
      return;
    algorithm = 0;        // (none defined there)
  }
  const FmAlgorithm alg = algorithms[algorithm];
  bool has_contents[3] = { true, false, false };
  for (uint8_t op = 0; op < 6; op++) {
    int32_t flags = alg.ops[op];
    bool add = (flags & OUT_BUS_ADD) != 0;
    FmOpParams &param = params[op];
    int32_t inbus = (flags >> 4) & 3;
    int32_t outbus = flags & 3;
    int32_t *outptr = (outbus == 0) ? output : buf_[outbus - 1].get();
    int32_t gain1 = param.gain_out;
    int32_t gain2 = this->gain2(params, op);
    param.gain_out = gain2;

    if (run != NULL ? run->sounding >> op & 1 : gain1 >= kLevelThresh || gain2 >= kLevelThresh) {
      if (!has_contents[outbus]) {
        add = false;
      }
      if (inbus == 0 || !has_contents[inbus]) {
        // todo: more than one op in a feedback loop
        if (op == fb_op && fb_out != NULL) {
          // MiniDexed: done ahead (fb_job): as compute_fb leaves it
          for (int i = 0; i < _N_; i++)
            outptr[i] = add ? outptr[i] + fb_out[i] : fb_out[i];
        } else if ((flags & 0xc0) == 0xc0 && feedback_shift < 16) {
          // cout << op << " fb " << inbus << outbus << add << endl;
          FmOpKernel::compute_fb_wave(param.wave, param.amount, op_table(op, param.wave), outptr, param.phase, param.freq,
                                      gain1, gain2,
                                      fb_buf, feedback_shift, add, &op_noise[op], param.width, over);
        } else {
          // cout << op << " pure " << inbus << outbus << add << endl;
          FmOpKernel::compute_wave(param.wave, param.amount, op_table(op, param.wave), outptr, NULL, param.phase, param.freq,
                                   gain1, gain2, add, &op_noise[op], param.width, over);
        }
      } else {
        // cout << op << " normal " << inbus << outbus << " " << param.freq << add << endl;
        FmOpKernel::compute_wave(param.wave, param.amount, op_table(op, param.wave), outptr, buf_[inbus - 1].get(),
                                 param.phase, param.freq, gain1, gain2, add, &op_noise[op], param.width, over);
      }
      has_contents[outbus] = true;
    } else if (!add) {
      has_contents[outbus] = false;
    }
    param.phase += param.freq << LG_N;
  }
}
