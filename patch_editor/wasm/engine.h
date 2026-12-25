// engine.h: what engine.cpp and the synth core's part of the API share
#ifndef _engine_h
#define _engine_h

#include "synthengine.h"

extern CSynthEngine *s_pEngine;
extern unsigned s_nRate;		// (its sample rate: the envelopes' block times)

#endif
