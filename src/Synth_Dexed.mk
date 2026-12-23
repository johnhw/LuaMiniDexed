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
#   waves:  an extension of each operator past the DX7 voice (setOpExt;
#           notes/waves.md): its wave (the TX81Z's W1-W8 in every
#           engine; on msfa the blends, the harmonic tables and the noise),
#           the TX81Z's frequency system and EG shift
#   keys:   a note found by the key it went down as, so a change of the
#           voice's transpose while it is down does not leave it stuck
#   phase:  the phase a note's oscillators start at (setPhaseMode): random,
#           or zero in every TG alike (a unison in phase)
#   compressor: the compressor's DC blocker for any sample rate (its table
#           had 96 kHz's mistyped: unstable)
#   controls: the pitch bend's steps up to its range, in the step's
#           semitones; portamento's mode (fingered or full time, which
#           turned it off and on) and its switch (CC 65)
#   fixes:  mono with more keys down than voices (the new key took none,
#           or a voice that never played); a transpose past note 0 or 127;
#           monoMode set before setMonoMode reads it; operator frequencies
#           whose shift was out of range; the LFO's state set at the start
#           (left as memory had it: the sound differed from boot to boot)
#   perf:   the notes' feedback operators four at once (each is a chain of
#           dependent steps), and the notes summed as integers: the same
#           output, about a fifth faster
#   speed:  the same output again, faster: the amplitude modulation's expf
#           remembered (the same few values in every note of a block), the
#           sine kernel a block at a time in four chains, without the
#           input or bus it does not have, the envelopes' and the
#           frequency table's lookups inline, and a note's state that is
#           read every block kept together (its envelopes' rates and
#           levels, its noise and its wave tables apart): with many TGs it
#           comes from memory; and the compressor's expf and frexpf inline,
#           four at a time where it can (newlib's operations: the same
#           results), and its block arrays out of each other's cache sets;
#           and four TGs' compressors at once (Compressor::doCompression4,
#           left to it by getSamples: its filters a lane each), the exp
#           that is 1 (below 2^-26) not computed;
#           and each note's two blocks of a chunk one after the other (its
#           state read from memory once a chunk, not once a block), the
#           notes of a TG together on whole cache lines, and the notes a
#           group on fetched ahead into the L2 cache; and the operators'
#           waves and amounts set again only after a change to them (a
#           count of the changes), and the remembered expf values a slot
#           each by a hash (a chunk's few all fit)
#   filters: the TG filter's nonlinear modes (PluginFx::Mode: an SVF and a
#           single-saturator ladder), each in a loop of its own: the
#           classic filter's as it was (tests/host/filters)
#   morph:  morph waves (notes/waves.md §2.6): a table wave with a second
#           table (Dexed::setOpTable2) plays the two mixed by its amount,
#           the mix moving in a line across each block (FmOpTables)
#   extalg: extended algorithms (FmCore::set_extended, render_ext): a
#           program of steps with up to six sums, an operator heard and
#           modulating, any order, and a feedback loop through several
#           operators a sample at a time (FmOpKernel::compute_loop); a
#           mark in the table's OP6 flags picks it, so the DX7's and the
#           others' algorithms pay nothing (tests/host/extalg)
#   serial: the operators' extensions' change count (Dexed::opExtChanged)
#           bumped after the change is written, release, and read acquire
#           (Dx7Note::prepare): a note that saw the count before the change
#           kept the old settings until the next change
SYNTH_DEXED_PATCHES := $(foreach p,tuning voices notes curves waves keys phase compressor controls fixes perf speed dx7ii gain algorithms filters morph extalg serial,$(abspath patches/synth-dexed-$(p).diff))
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
