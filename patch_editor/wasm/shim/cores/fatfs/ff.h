// The browser build's stand-in for the card's files (FatFs): there is no card, but for the files that the page has given
// (ed_file, engine.cpp), to be read. What else a voice names there is not here (js/prepare.js)
#ifndef _ff_h
#define _ff_h
#include <stdint.h>
#include <string.h>
#include <map>
#include <string>
typedef unsigned UINT;
typedef uint64_t FSIZE_t;
typedef enum { FR_OK, FR_NO_FILE = 4 } FRESULT;
struct TGivenFile { const uint8_t *pBytes; uint32_t nBytes; };
inline std::map<std::string, TGivenFile> &GivenFiles (void)	{ static std::map<std::string, TGivenFile> s_Files; return s_Files; }
struct FIL { TGivenFile File; FSIZE_t nAt; };
#define FA_READ 1
static inline FRESULT f_open (FIL *p, const char *pPath, uint8_t)
{
	const auto i = GivenFiles ().find (pPath);
	if (i == GivenFiles ().end ()) return FR_NO_FILE;
	*p = { i->second, 0 };
	return FR_OK;
}
static inline FRESULT f_read (FIL *p, void *pTo, UINT nBytes, UINT *pRead)
{
	const FSIZE_t nLeft = p->File.nBytes - p->nAt;
	*pRead = nBytes < nLeft ? nBytes : (UINT) nLeft;
	memcpy (pTo, p->File.pBytes + p->nAt, *pRead);
	p->nAt += *pRead;
	return FR_OK;
}
static inline FRESULT f_lseek (FIL *p, FSIZE_t nAt)	{ p->nAt = nAt < p->File.nBytes ? nAt : p->File.nBytes; return FR_OK; }
static inline FRESULT f_close (FIL *)			{ return FR_OK; }
static inline FSIZE_t f_tell (FIL *p)			{ return p->nAt; }
static inline FSIZE_t f_size (FIL *p)			{ return p->File.nBytes; }
#endif
