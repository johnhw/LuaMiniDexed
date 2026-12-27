// util.h: Circle's, with the C library's string functions in place of its own
#ifndef _circle_util_h
#define _circle_util_h
#include <string.h>
#include <strings.h>
#include <stdlib.h>
#include <circle/types.h>
#include <circle/macros.h>

#define memcpyblk memcpy
#define bswap16 __builtin_bswap16
#define bswap32 __builtin_bswap32
#define le2be16 bswap16
#define le2be32 bswap32
#define be2le16 bswap16
#define be2le32 bswap32
#define parity32 __builtin_parity
extern "C" int char2int (char);
#endif
