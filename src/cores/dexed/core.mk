#
# The core dexed: the DX7's engine, Synth_Dexed (included by ../../Makefile)
#

$(call upstream,dexed)
SYNTH_DEXED_DIR = cores/dexed/upstream/src

OBJS += cores/dexed/tonegenerator.o cores/dexed/coreapi.o cores/dexed/coretest.o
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
       $(SYNTH_DEXED_DIR)/EngineMsfa.o

# The DX7's algorithms the quick way (fm_fast.h; both files are empty
# in a 32-bit build)
OBJS += cores/dexed/fm_fast.o cores/dexed/fm_fast_loops.o

cores/dexed/fm_fast_loops.S: cores/dexed/fm_fast_loops.py
	@echo "  GEN   $@"
	@python3 $< $@

INCLUDE += -I $(SYNTH_DEXED_DIR)
# (Synth_Dexed's fm_core.h: fm_fast.h, if it is found)
INCLUDE += -I cores/dexed
# (its arm_math.h: audio/dsp's loops by CMSIS-DSP's names)
INCLUDE += -I audio/dsp/compat
