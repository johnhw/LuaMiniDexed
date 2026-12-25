#
# The core sid: the C64's sound chip, by reSID (included by ../../Makefile)
#

RESID_DIR = ../reSID/src

OBJS += $(CORE_DIR)/tonegenerator.o

# MiniDexed's changes to reSID (patches/resid-*.diff), applied in this order when make
# starts (notes/upstream_patches.md)
RESID_PATCHED := $(shell sh $(abspath patches/apply-patches.sh) $(RESID_DIR)/.. \
	$(foreach p,tables render notes,$(abspath patches/resid-$(p).diff)))
ifneq ($(RESID_PATCHED),yes)
$(error reSID: patches/resid-*.diff do not apply (is the submodule there? git submodule update --init reSID))
endif

OBJS += $(addprefix $(RESID_DIR)/,sid.o voice.o wave.o envelope.o filter.o extfilt.o pot.o \
	$(foreach w,_ST P_T PS_ PST,wave6581_$(w).o wave8580_$(w).o))
INCLUDE += -I $(RESID_DIR)

$(RESID_DIR)/%.o: $(RESID_DIR)/%.cc $(wildcard $(RESID_DIR)/*.h)
	@echo "  CPP   $@"
	@$(CPP) $(CPPFLAGS) -Wno-parentheses -c -o $@ $<
