#
# Makefile
#

CIRCLE_STDLIB_DIR = ../circle-stdlib
CMSIS_DIR = ../CMSIS_5/CMSIS

# The synth core the TGs are (cores/README.md), by its folder's name in cores/:
# make SYNTH_CORE=square, say, or in the environment. .synth-core holds the name of
# the one built last; every object depends on it (below), as any may use its headers.
SYNTH_CORE ?= dexed
CORE_DIR = cores/$(SYNTH_CORE)
ifeq ($(wildcard $(CORE_DIR)/core.mk),)
$(error SYNTH_CORE=$(SYNTH_CORE): no such core in cores/)
endif
CORE_BUILT := $(shell cat .synth-core 2>/dev/null)
ifneq ($(CORE_BUILT),$(SYNTH_CORE))
$(shell echo $(SYNTH_CORE) > .synth-core)
endif

# The sources by folder: core/ (start-up, the synth, the UI devices),
# audio/ (the audio path), lua_support/ (the Lua engine and its natives;
# the Lua modules are in lua/), midi/ (the MIDI devices), net/ (the network
# protocols) and support/ (helpers)
OBJS = core/main.o core/kernel.o core/minidexed.o core/synthengine.o core/effects.o core/config.o \
       core/userinterface.o core/encoder.o core/screenconsole.o core/consolefont.o \
       audio/curves.o audio/nullsoundbasedevice.o audio/effect_platervbstereo.o audio/effect_dattorro.o \
       audio/effect_delay.o audio/effect_chorus.o audio/effect_eq.o audio/effect_stereo.o \
       audio/effect_compressor.o audio/arm_float_to_q23.o audio/arm_scale_zip_f32.o \
       lua_support/luaengine.o lua_support/execmem.o lua_support/luaapi.o lua_support/synthapi.o \
       lua_support/sysapi.o lua_support/netapi.o lua_support/screenapi.o lua_support/recordapi.o \
       lua_support/luatest.o \
       midi/mididevice.o midi/midikeyboard.o midi/serialmididevice.o midi/midiparser.o \
       midi/pckeyboard.o midi/gamepad.o midi/udpmididevice.o \
       net/network.o net/ftpdaemon.o net/ftpworker.o net/applemidi.o net/udpmidi.o \
       net/rtpjournal.o net/telnet.o \
       support/sha1.o support/bootmark.o support/bootguard.o support/bootmode.o support/gpio.o support/arena.o support/bulkfile.o \
       audio/recorder.o audio/eventlog.o audio/wavsave.o core/recording.o

INCLUDE += -I $(CORE_DIR) -I core -I audio -I lua_support -I midi -I support -I .

EXTRACLEAN = $(OBJS) $(OBJS:.o=.d)

OPTIMIZE = -O3

# make NOLOG=1: a build without log output, for speed. The C++ log lines
# (support/nolog.h) and Lua's (print, md_log) are compiled out, and the
# logger writes nothing from the start (Circle's own lines neither); the
# debug.log setting cannot turn them on. Panics still halt.
ifeq ($(NOLOG),1)
DEFINE += -DMINIDEXED_NOLOG
EXTRAINCLUDE += -include support/nolog.h
endif

include ./CMSIS.mk
include $(CORE_DIR)/core.mk
include ./LuaJIT.mk
include ./Rules.mk

$(OBJS) $(OBJS:.o=.d): .synth-core

# (a header that has gone, which an older .d file names: no error, but what used
# it is made again)
%.h: ;

# The kernel image and its static data (.bss) must fit in KERNEL_MAX_SIZE:
# the stacks follow them, and a kernel that is too big hangs at boot without
# a message. Circle does not check this, so it is checked here.
KERNEL_MAX = $(or $(patsubst -DKERNEL_MAX_SIZE=%,%,$(filter -DKERNEL_MAX_SIZE=%,$(DEFINE))),0x200000)

.DEFAULT_GOAL := kernelcheck

kernelcheck: $(TARGET).img
	@start=$$($(PREFIX)nm $(TARGET).elf | awk '$$3 == "_start" { print $$1 }'); \
	end=$$($(PREFIX)nm $(TARGET).elf | awk '$$3 == "_end" { print $$1 }'); \
	used=$$((0x$$end - 0x$$start)); max=$$(($(KERNEL_MAX))); \
	echo "  SIZE  $(TARGET) with static data: $$used of $$max bytes, $$((max - used)) left"; \
	if [ $$used -gt $$max ]; then \
		echo "error: the kernel and its static data exceed KERNEL_MAX_SIZE" >&2; exit 1; \
	fi

.PHONY: kernelcheck
