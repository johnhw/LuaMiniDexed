//
// common.h
//
// Small numeric helpers for the audio code (the plate reverb's mapfloat
// and constrain, from upstream MiniDexed), the clamp and the trace's
// fixed-point values.
//

#ifndef _common_h
#define _common_h


inline float mapfloat(float val, float in_min, float in_max, float out_min, float out_max)
{
  return (val - in_min) * (out_max - out_min) / (in_max - in_min) + out_min;
}

// fValue held to fMin..fMax; NaN (a cubic curve between huge values may
// give it) becomes fMin
template <typename T>
inline T Clamp (T fValue, T fMin, T fMax)
{
	return !(fValue >= fMin) ? fMin : (fValue > fMax ? fMax : fValue);
}

// A value in millionths, rounded (the trace and dump lines)
inline int Micro (float fValue)
{
	return (int) (fValue * 1000000.0f + (fValue < 0 ? -0.5f : 0.5f));
}

#define constrain(amt, low, high) ({ \
  __typeof__(amt) _amt = (amt); \
  __typeof__(low) _low = (low); \
  __typeof__(high) _high = (high); \
  (_amt < _low) ? _low : ((_amt > _high) ? _high : _amt); \
})

#endif
