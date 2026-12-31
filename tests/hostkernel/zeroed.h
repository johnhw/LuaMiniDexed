// zeroed.h: for support/filework.cpp in the plain host kernel alone (Makefile): the room for its result begins as zeros.
//
// A folder's entry (md_fileinfo) ends with 6 bytes that no field has and nobody reads. Lua takes the entry as a string,
// and LuaJIT hashes all of it: valgrind then named every string that was compared with it, in every test
// (31 December 2026). The build with the sanitizers has the room as it comes.
#include <stdlib.h>
#include <string.h>

static inline void *RoomZeroed (void *p, size_t nOld, size_t nNew)
{
	char *pNew = (char *) realloc (p, nNew);
	if (pNew != 0 && nNew > nOld) memset (pNew + nOld, 0, nNew - nOld);
	return pNew;
}
#define realloc(p, n) RoomZeroed (p, m_nRoom, n)
