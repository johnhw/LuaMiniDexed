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
# compiled (see patches/apply-synth-dexed.sh):
#   tuning: a tuning table per instance (microtuning, Dexed::setTuning)
#   voices: which voice a new note takes (a silent or the quietest
#           released one), and the oldest-note steal fixed
#   notes:  a gain and a pitch offset per note (setNoteGain, setNotePitch)
#   curves: a response table per controller (setControllerCurve)
#   ops:    an extension of each operator past the DX7 voice: its wave and
#           TX81Z features (setOpExt; notes/waveforms-plan.md)
#   waves:  the TX81Z's waves W2..W8 in the msfa engine
#   tx81z:  the TX81Z's frequency system (ratios, fine, fixed ranges) and
#           EG shift, in every engine (Dx7Note)
#   blends: the blends even, odd and rich (an amount of harmonics 2, 3)
#   tables: the harmonic tables (waves 16 and up; FmOpKernel::build_table)
#   logwaves: W2..W8 in the mki and opl engines, in the log domain (the
#           others play the sine there)
#   noise:  the noise wave (11) in the msfa engine: a band of noise around
#           the operator's frequency (PCG32, each note's own)
SYNTH_DEXED_PATCHES := $(foreach p,tuning voices notes curves ops waves tx81z blends tables logwaves noise,$(abspath patches/synth-dexed-$(p).diff))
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
