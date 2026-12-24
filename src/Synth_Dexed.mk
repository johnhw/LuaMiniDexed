#
# Synth_Dexed.mk
#

CMSIS_CORE_INCLUDE_DIR = $(CMSIS_DIR)/Core/Include
CMSIS_DSP_INCLUDE_DIR = $(CMSIS_DIR)/DSP/Include
CMSIS_DSP_PRIVATE_INCLUDE_DIR = $(CMSIS_DIR)/DSP/PrivateInclude
CMSIS_DSP_COMPUTELIB_INCLUDE_DIR = $(CMSIS_DIR)/DSP/ComputeLibrary/Include
CMSIS_DSP_SOURCE_DIR = $(CMSIS_DIR)/DSP/Source
CMSIS_DSP_COMPUTELIB_SRC_DIR = $(CMSIS_DIR)/DSP/ComputeLibrary/Source

# MiniDexed's changes to Synth_Dexed (patches/synth-dexed-*.diff), applied in
# this order when make starts, before anything that includes dexed.h is
# compiled (see patches/apply-synth-dexed.sh). What each is for:
# notes/upstream_patches.md
SYNTH_DEXED_PATCHES := $(foreach p,tuning voices notes curves waves keys phase compressor controls fixes perf speed dx7ii gain filters morph extalg serial quick overdrive oversample guards pedals,$(abspath patches/synth-dexed-$(p).diff))
SYNTH_DEXED_PATCHED := $(shell sh $(abspath patches/apply-synth-dexed.sh) \
	$(SYNTH_DEXED_DIR)/.. $(SYNTH_DEXED_PATCHES))
ifneq ($(SYNTH_DEXED_PATCHED),yes)
$(error Synth_Dexed: patches/synth-dexed-*.diff do not apply)
endif

OBJS += \
       $(SYNTH_DEXED_DIR)/PluginFx.o \
       $(SYNTH_DEXED_DIR)/dexed.o \
       $(SYNTH_DEXED_DIR)/dx7note.o \
       $(SYNTH_DEXED_DIR)/env.o \
       $(SYNTH_DEXED_DIR)/exp2.o \
       $(SYNTH_DEXED_DIR)/fm_core.o \
       $(SYNTH_DEXED_DIR)/fm_op_kernel.o \
       $(SYNTH_DEXED_DIR)/freqlut.o \
       $(SYNTH_DEXED_DIR)/lfo.o \
       $(SYNTH_DEXED_DIR)/pitchenv.o \
       $(SYNTH_DEXED_DIR)/porta.o \
       $(SYNTH_DEXED_DIR)/sin.o \
       $(SYNTH_DEXED_DIR)/EngineMkI.o\
       $(SYNTH_DEXED_DIR)/EngineOpl.o\
       $(SYNTH_DEXED_DIR)/EngineMsfa.o\
       $(CMSIS_DSP_SOURCE_DIR)/SupportFunctions/SupportFunctions.o \
       $(CMSIS_DSP_SOURCE_DIR)/BasicMathFunctions/BasicMathFunctions.o \
       $(CMSIS_DSP_SOURCE_DIR)/FastMathFunctions/FastMathFunctions.o \
       $(CMSIS_DSP_SOURCE_DIR)/FilteringFunctions/FilteringFunctions.o \
       $(CMSIS_DSP_SOURCE_DIR)/CommonTables/CommonTables.o \
       $(CMSIS_DSP_COMPUTELIB_SRC_DIR)/arm_cl_tables.o

# The DX7's algorithms the quick way (audio/fm_fast.h; both files are empty
# in a 32-bit build)
OBJS += audio/fm_fast.o audio/fm_fast_loops.o

audio/fm_fast_loops.S: audio/fm_fast_loops.py
	@echo "  GEN   $@"
	@python3 $< $@

INCLUDE += -I $(SYNTH_DEXED_DIR)
INCLUDE += -I $(CMSIS_CORE_INCLUDE_DIR)
INCLUDE += -I $(CMSIS_DSP_INCLUDE_DIR)
INCLUDE += -I $(CMSIS_DSP_PRIVATE_INCLUDE_DIR)
INCLUDE += -I $(CMSIS_DSP_COMPUTELIB_INCLUDE_DIR)

ifeq ($(RPI), $(filter $(RPI), 3 4 5))
DEFINE += -DARM_MATH_NEON
DEFINE += -DARM_MATH_NEON_EXPERIMENTAL
DEFINE += -DHAVE_NEON
endif
