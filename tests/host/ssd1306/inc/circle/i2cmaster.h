#pragma once
#include <circle/types.h>
class CI2CMaster { public: virtual int Write (u8 addr, const void *p, unsigned n) = 0; };
