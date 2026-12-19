//
// consolefont.h
//
// The HDMI console's font (notes/hdmi.md §3.7): 256 glyphs, code page 437,
// one 16-bit word a row (the leftmost pixel the top bit). Made by
// tools/psf2c.py into consolefont.cpp.
//
#ifndef _consolefont_h
#define _consolefont_h

#include <stdint.h>

#define CONSOLE_FONT_WIDTH	10
#define CONSOLE_FONT_HEIGHT	18

struct TConsoleFont
{
	unsigned Width;
	unsigned Height;
	uint16_t Glyphs[256][CONSOLE_FONT_HEIGHT];
};

extern const TConsoleFont ConsoleFont;

#endif
