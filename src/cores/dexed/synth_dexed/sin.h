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

class Sin {
  public:
    Sin();

    static void init();
    static bool initDone;
    static int32_t lookup(int32_t phase);
    static int32_t compute(int32_t phase);

    // A more accurate sine, both input and output Q30
    static int32_t compute10(int32_t phase);
};

#define SIN_LG_N_SAMPLES 10
#define SIN_N_SAMPLES (1 << SIN_LG_N_SAMPLES)

#define SIN_INLINE

// Use twice as much RAM for the LUT but avoid a little computation
#define SIN_DELTA
extern int32_t sintab[SIN_N_SAMPLES << 1];

// MiniDexed: a * b, 64 bits. GCC may make it a multiplication of 64 bits by 64,
// which takes a Pi 4 nearly twice as long, and holds up the next
static inline int64_t mul_wide(int32_t a, int32_t b) {
#ifdef __aarch64__
  int64_t r;
  __asm__ ("smull %x0, %w1, %w2" : "=r" (r) : "r" (a), "r" (b));
  return r;
#else
  return (int64_t) a * b;
#endif
}

// MiniDexed: a cycle of 1024 points, each a delta and its value (sintab, or
// FmOpKernel::build_table's), at a phase (1 << 24 a cycle). The two are read as one
// word, the value its upper half (all we build for has the lower half first)
static inline int32_t table_lookup(const int32_t *tab, int32_t phase) {
  const int32_t SHIFT = 24 - SIN_LG_N_SAMPLES;
  typedef int64_t __attribute__ ((may_alias, aligned(4))) Pair;
  const int64_t both = ((const Pair *) tab)[((uint32_t) phase >> SHIFT) & (SIN_N_SAMPLES - 1)];
  return (int32_t) ((both >> 32) + (mul_wide((int32_t) both, phase & ((1 << SHIFT) - 1)) >> SHIFT));
}

inline
int32_t Sin::lookup(int32_t phase) {
  return table_lookup(sintab, phase);
}
