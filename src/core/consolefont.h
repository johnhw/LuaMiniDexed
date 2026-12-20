// consolefont.h: the HDMI console's font (notes/hdmi.md §3.7): 256 glyphs,
// code page 437, 10x18 pixels, one 16-bit word a row (the leftmost pixel
// the top bit). Made by tools/psf2c.py with consolefont.cpp; do not edit.
// The glyphs' origin and licence: consolefont.cpp's header.

#ifndef _consolefont_h
#define _consolefont_h

#include <stdint.h>

constexpr unsigned ConsoleFontWidth = 10;
constexpr unsigned ConsoleFontHeight = 18;

extern const uint16_t ConsoleFont[256][ConsoleFontHeight];

#endif
