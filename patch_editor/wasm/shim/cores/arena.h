// The browser build's stand-in for the memory for large blocks (support/arena.h): each is the heap's, which grows
#ifndef _arena_h
#define _arena_h
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <iterator>
#include <map>
class CArena
{
public:
	static CArena &Large (void)		{ static CArena s_Large; return s_Large; }
	void *Allocate (size_t nBytes)
	{
		void *p = malloc (nBytes);
		if (p != 0) m_Blocks[(const uint8_t *) p] = nBytes;
		return p;
	}
	// False if it is not the start of a block
	bool Free (void *p)
	{
		if (m_Blocks.erase ((const uint8_t *) p) == 0) return false;
		free (p);
		return true;
	}
	bool Has (const void *p) const
	{
		const auto i = m_Blocks.upper_bound ((const uint8_t *) p);
		return i != m_Blocks.begin () && (const uint8_t *) p < std::prev (i)->first + std::prev (i)->second;
	}
	size_t GetFree (void) const		{ return 0; }
private:
	std::map<const uint8_t *, size_t> m_Blocks;
};
#endif
