// The browser build's stand-in for core/minidexed.h: what a synth core's natives (coreapi.cpp) use of it
#ifndef _minidexed_h
#define _minidexed_h
#include "synthengine.h"
extern CSynthEngine *s_pEngine;		// (engine.cpp's)
class CMiniDexed
{
public:
	CSynthEngine *GetEngine (void)	{ return s_pEngine; }
};
#endif
