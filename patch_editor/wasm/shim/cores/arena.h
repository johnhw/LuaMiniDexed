// The browser build's stand-in for the memory for large blocks (support/arena.h): here the heap has all of it, and
// grows
#ifndef _arena_h
#define _arena_h
#include <stddef.h>
#include <stdlib.h>
class CArena
{
public:
	static CArena &Large (void)		{ static CArena s_Large; return s_Large; }
	void *Allocate (size_t nBytes)		{ return malloc (nBytes); }
	bool Free (void *p)			{ free (p); return true; }
	size_t GetFree (void) const		{ return 0; }
};
#endif
