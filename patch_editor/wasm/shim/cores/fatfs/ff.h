// The browser build's stand-in for the card's files (FatFs): there is no card, so no file opens. What a voice
// names there is not here (js/prepare.js)
#ifndef _ff_h
#define _ff_h
#include <stdint.h>
typedef unsigned UINT;
typedef uint64_t FSIZE_t;
typedef enum { FR_OK, FR_NO_FILE = 4 } FRESULT;
struct FIL {};
#define FA_READ 1
static inline FRESULT f_open (FIL *, const char *, uint8_t)		{ return FR_NO_FILE; }
static inline FRESULT f_read (FIL *, void *, UINT, UINT *pRead)		{ *pRead = 0; return FR_NO_FILE; }
static inline FRESULT f_lseek (FIL *, FSIZE_t)				{ return FR_NO_FILE; }
static inline FRESULT f_close (FIL *)					{ return FR_OK; }
static inline FSIZE_t f_tell (FIL *)					{ return 0; }
static inline FSIZE_t f_size (FIL *)					{ return 0; }
#endif
