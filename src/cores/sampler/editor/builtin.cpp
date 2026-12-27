// builtin.cpp (the core sampler): in the patch editor's engine the soundfont is not in the program, as builtin.S has it in
// the kernel, but a file that the page fetches once a sampler plays (code.js). Here is none: a TG is silent until then
#include <stdint.h>
extern "C"
{
extern const uint8_t BuiltinFont[1] = { 0 };
extern const uint8_t BuiltinFontEnd[1] __attribute__ ((alias ("BuiltinFont")));
}
