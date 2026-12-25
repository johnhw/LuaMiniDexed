#
# The core sampler: soundfonts, by TinySoundFont (included by ../../Makefile)
#

TSF_DIR = ../TinySoundFont

OBJS += $(addprefix $(CORE_DIR)/,tonegenerator.o font.o builtin.o coreapi.o)

# MiniDexed's changes to TinySoundFont (patches/tsf-*.diff), applied in this order when
# make starts (notes/upstream_patches.md)
TSF_PATCHED := $(shell sh $(abspath patches/apply-patches.sh) -w $(TSF_DIR) \
	$(foreach p,check level samples voices render,$(abspath patches/tsf-$(p).diff)))
ifneq ($(TSF_PATCHED),yes)
$(error TinySoundFont: patches/tsf-*.diff do not apply (is the submodule there? git submodule update --init TinySoundFont))
endif
INCLUDE += -I $(TSF_DIR)
$(CORE_DIR)/tonegenerator.o $(CORE_DIR)/font.o: $(TSF_DIR)/tsf.h

# The soundfont in the kernel
DEFINE += -DBUILTIN_FONT='"$(CORE_DIR)/builtin.sf2"'
$(CORE_DIR)/builtin.sf2: $(CORE_DIR)/builtin.py
	@echo "  MAKE  $@"
	@python3 $< $@
$(CORE_DIR)/builtin.o $(CORE_DIR)/builtin.d: $(CORE_DIR)/builtin.sf2
EXTRACLEAN += $(CORE_DIR)/builtin.sf2
