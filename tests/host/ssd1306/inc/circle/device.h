#pragma once
#include <circle/types.h>
class CDevice { public: virtual ~CDevice () {} virtual int Write (const void *, size_t) { return -1; } };
