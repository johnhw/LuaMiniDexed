// The few calls of FatFs that the core sampler makes, on a file in memory (ff_file)
#pragma once
#include <stdint.h>
#include <string.h>
typedef unsigned UINT;
typedef enum { FR_OK = 0, FR_DISK_ERR = 1, FR_NO_FILE = 4 } FRESULT;
typedef struct { const uint8_t *p; uint32_t nSize, nPos; } FIL;
#define FA_READ 1
extern const uint8_t *ff_file;
extern uint32_t ff_size, ff_fail_at;		// (a read past ff_fail_at fails: the card)
extern int ff_open_files;
inline FRESULT f_open (FIL *f, const char *, int)
{
	if (ff_file == 0) return FR_NO_FILE;
	f->p = ff_file, f->nSize = ff_size, f->nPos = 0, ff_open_files++;
	return FR_OK;
}
inline FRESULT f_close (FIL *f)			{ ff_open_files--; return FR_OK; }
inline uint32_t f_size (const FIL *f)		{ return f->nSize; }
inline FRESULT f_lseek (FIL *f, uint32_t n)	{ f->nPos = n > f->nSize ? f->nSize : n; return FR_OK; }
inline uint32_t f_tell (const FIL *f)		{ return f->nPos; }
inline FRESULT f_read (FIL *f, void *p, UINT n, UINT *pn)
{
	if (n > f->nSize - f->nPos) n = f->nSize - f->nPos;
	if (f->nPos + n > ff_fail_at) return FR_DISK_ERR;
	memcpy (p, f->p + f->nPos, n);
	f->nPos += n;
	*pn = n;
	return FR_OK;
}
