#
# The core sampler: soundfonts, by TinySoundFont (included by ../../Makefile)
#

$(call upstream,sampler)
OBJS += $(addprefix cores/sampler/,tonegenerator.o font.o builtin.o coreapi.o)

# The soundfont in the kernel
DEFINE += -DBUILTIN_FONT='"cores/sampler/builtin.sf2"'
cores/sampler/builtin.sf2: cores/sampler/builtin.py
	@echo "  MAKE  $@"
	@python3 $< $@
cores/sampler/builtin.o cores/sampler/builtin.d: cores/sampler/builtin.sf2
EXTRACLEAN += cores/sampler/builtin.sf2
