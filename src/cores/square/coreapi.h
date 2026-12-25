//
// coreapi.h (the core square)
//
// Its natives, for Lua (lua_support/luaapi.h: X (return type, name, (parameters)),
// and its rules): coreapi.cpp. TGs count from 1.
//
#ifndef _coreapi_h
#define _coreapi_h

#define CORE_FUNCTIONS(X)							\
	/* A TG's voice: field nField (CToneGenerator::TVoiceField) set, held to its */ \
	/* range, and read */					\
	X (void, md_tg_pulse_set, (unsigned nTG, unsigned nField, int nValue))	\
	X (int, md_tg_pulse_get, (unsigned nTG, unsigned nField))

#define CORE_TEST_FUNCTIONS(X)

#endif
