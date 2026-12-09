#
# Makefile
#

CIRCLE_STDLIB_DIR = ../circle-stdlib
SYNTH_DEXED_DIR = ../Synth_Dexed/src
CMSIS_DIR = ../CMSIS_5/CMSIS

OBJS = main.o kernel.o minidexed.o config.o userinterface.o uimenu.o \
       mididevice.o midikeyboard.o serialmididevice.o pckeyboard.o \
       nullsoundbasedevice.o luaengine.o execmem.o luaapi.o synthapi.o luatest.o \
       sysexfileloader.o performanceconfig.o perftimer.o \
       effect_platervbstereo.o uibuttons.o midipin.o \
       arm_float_to_q23.o arm_scale_zip_f32.o \
       net/ftpdaemon.o net/ftpworker.o net/applemidi.o net/udpmidi.o net/mdnspublisher.o udpmididevice.o

EXTRACLEAN = $(OBJS) $(OBJS:.o=.d)

OPTIMIZE = -O3

include ./Synth_Dexed.mk
include ./LuaJIT.mk
include ./Rules.mk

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
