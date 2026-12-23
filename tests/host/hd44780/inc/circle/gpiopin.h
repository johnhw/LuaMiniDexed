#pragma once
#include <circle/types.h>
enum { GPIOModeOutput };
class CGPIOPin { public: CGPIOPin () {} CGPIOPin (unsigned, int) {} void Write (unsigned) {} };
