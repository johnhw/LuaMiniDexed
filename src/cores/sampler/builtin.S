// The soundfont in the kernel (made by builtin.py), for font.cpp
	.section .rodata
	.balign 16
	.global BuiltinFont
	.global BuiltinFontEnd
BuiltinFont:
	.incbin BUILTIN_FONT
BuiltinFontEnd:
	.byte 0

#if defined (__linux__)
	.section .note.GNU-stack,"",%progbits
#endif
