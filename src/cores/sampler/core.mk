#
# The core sampler: soundfonts, by TinySoundFont (included by ../../Makefile)
#

TSF_DIR = cores/sampler/upstream

OBJS += $(addprefix cores/sampler/,tonegenerator.o font.o builtin.o coreapi.o)

# MiniDexed's changes to TinySoundFont (cores/sampler/patches/tsf-*.diff), applied in this order when
# make starts (notes/upstream_patches.md)
TSF_PATCHED := $(shell sh $(abspath cores/apply-patches.sh) -w $(TSF_DIR) \
	$(foreach p,check level samples voices render filter,$(abspath cores/sampler/patches/tsf-$(p).diff)))
ifneq ($(TSF_PATCHED),yes)
$(error TinySoundFont: cores/sampler/patches/tsf-*.diff do not apply (is the submodule there? git submodule update --init src/cores/sampler/upstream))
endif
INCLUDE += -I $(TSF_DIR)
cores/sampler/tonegenerator.o cores/sampler/font.o: $(TSF_DIR)/tsf.h

# The soundfont in the kernel
DEFINE += -DBUILTIN_FONT='"cores/sampler/builtin.sf2"'
cores/sampler/builtin.sf2: cores/sampler/builtin.py
	@echo "  MAKE  $@"
	@python3 $< $@
cores/sampler/builtin.o cores/sampler/builtin.d: cores/sampler/builtin.sf2
EXTRACLEAN += cores/sampler/builtin.sf2
