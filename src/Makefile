#
# Makefile
#

CIRCLE_STDLIB_DIR = ../circle-stdlib

# Make begins again when a file that it reads was made anew (the .d files: once or twice). One that is made anew each time it
# is read had it begin again for ever, which looks like a slow build
ifneq ($(word 6,$(shell seq 1 $(or $(MAKE_RESTARTS),0))),)
$(error make has begun again $(MAKE_RESTARTS) times: a file that it reads is never up to date (make -d says which it remakes))
endif

# The synth cores the TGs may play (cores/README.md), by their folders' names in cores/:
# make SYNTH_CORE=square, say, or SYNTH_CORE="dexed pad", or in the environment. The first is
# what a TG plays that names none: the DX7's, if it is there, wherever it is named. cores/cores.h
# says them to the C++, and is written only when they are others, so that only what asks for them
# is compiled again.
SYNTH_CORE ?= dexed
CORES := $(filter dexed,$(SYNTH_CORE)) $(filter-out dexed,$(SYNTH_CORE))
ifneq ($(filter-out $(notdir $(patsubst %/core.mk,%,$(wildcard cores/*/core.mk))),$(CORES)),)
$(error SYNTH_CORE=$(SYNTH_CORE): no such core in cores/)
endif
$(shell sh cores/cores.sh cores $(CORES) > cores/cores.h.new; \
	cmp -s cores/cores.h.new cores/cores.h && rm cores/cores.h.new || mv cores/cores.h.new cores/cores.h)

# The optional parts: a folder with a feature.mk, in a kernel only when its name in capitals is 1 (make BLE=1, or in the
# environment). How one is made: notes/optional-parts.md
FEATURES := $(strip $(foreach f,$(patsubst %/feature.mk,%,$(wildcard */feature.mk)),\
	$(if $(filter 1,$($(shell echo $(f) | tr a-z A-Z))),$(f))))
# (for a feature.mk that is not for every Pi)
MODEL = $(shell sed -n 's/^RASPPI = //p' $(CIRCLE_STDLIB_DIR)/libs/circle/Config.mk)

# The sources by folder: core/ (start-up, the synth, the UI devices),
# audio/ (the audio path), lua_support/ (the Lua engine and its natives;
# the Lua modules are in lua/), midi/ (the MIDI devices), net/ (the network
# protocols) and support/ (helpers)
OBJS = core/main.o core/kernel.o core/minidexed.o core/synthengine.o core/effects.o core/config.o \
       core/secondoutput.o core/userinterface.o core/encoder.o core/screenconsole.o core/consolefont.o \
       $(patsubst %.cpp,%.o,$(shell sh audio/sources.sh engine)) audio/nullsoundbasedevice.o audio/usbsound.o audio/usbaudioformat.o \
       $(patsubst %.cpp,%.o,$(wildcard audio/effect_*.cpp)) audio/venue_eq.o audio/click.o \
       lua_support/luaengine.o lua_support/execmem.o lua_support/luaapi.o lua_support/synthapi.o \
       lua_support/sysapi.o lua_support/netapi.o lua_support/screenapi.o lua_support/recordapi.o \
       lua_support/fileapi.o lua_support/luatest.o \
       midi/mididevice.o midi/midikeyboard.o midi/serialmididevice.o midi/midiparser.o \
       midi/pckeyboard.o midi/gamepad.o midi/udpmididevice.o \
       net/network.o net/ftpdaemon.o net/ftpworker.o net/applemidi.o net/udpmidi.o net/websocket.o net/webmidi.o support/sha1.o \
       net/rtpjournal.o net/telnet.o \
       support/bootmark.o support/bootguard.o support/bootmode.o support/keptram.o support/diskio.o support/ramcard.o support/blackbox.o support/gpio.o support/arena.o support/bulkfile.o support/growfile.o support/filework.o \
       audio/recorder.o audio/eventlog.o audio/wavsave.o core/recording.o core/takewriter.o core/takenote.o core/savewriter.o

INCLUDE += -I core -I audio -I lua_support -I midi -I support -I .

# (every core's, not this kernel's alone: they are compiled for one Pi)
EXTRACLEAN = $(OBJS) $(OBJS:.o=.d) $(shell find cores -name '*.[od]')

OPTIMIZE = -O3

# make NOLOG=1: a build without log output, for speed. The C++ log lines
# (support/nolog.h) and Lua's (print, md_log) are compiled out, and the
# logger writes nothing from the start (Circle's own lines neither); the
# debug.log setting cannot turn them on. Panics still halt.
ifeq ($(NOLOG),1)
DEFINE += -DMINIDEXED_NOLOG
EXTRAINCLUDE += -include support/nolog.h
endif

# make DSP_BACKEND=portable: the loops over samples in plain C++ on any Pi (audio/dsp/dsp.h), to
# compare or to find a fault; else those by hand where there are some (a 64-bit Pi)
# (.build-options holds the last build's, its NOLOG and its optional parts: every object depends on it, below)
ifeq ($(DSP_BACKEND),portable)
DEFINE += -DDSP_PORTABLE
endif
BUILD_OPTIONS := $(strip $(or $(DSP_BACKEND),by-hand) $(if $(filter 1,$(NOLOG)),nolog,log) $(FEATURES))
ifneq ($(shell cat .build-options 2>/dev/null),$(BUILD_OPTIONS))
$(shell echo $(BUILD_OPTIONS) > .build-options)
endif

# For a core.mk: $(call upstream,NAME) puts our diffs on its submodule, cores/NAME/upstream, before anything is compiled
upstream = $(if $(filter yes,$(shell sh cores/apply-patches.sh $(1))),,\
	$(error cores/$(1): the diffs do not go on its upstream/ (is the submodule there? tools/submod.sh)))

include $(patsubst %,cores/%/core.mk,$(CORES))

include $(FEATURES:%=%/feature.mk)
ifneq ($(FEATURES),)
DEFINE += -DFEATURES
$(shell sh optionalapi.sh $(FEATURES) > optionalapi.h.new; cmp -s optionalapi.h.new optionalapi.h && rm optionalapi.h.new || mv optionalapi.h.new optionalapi.h)
endif

include ./LuaJIT.mk
include ./Rules.mk

# (as Circle's for .cpp)
%.o: %.cc
	@echo "  CPP   $@"
	@$(CPP) $(CPPFLAGS) -c -o $@ $<
%.d: %.cc
	@$(CPP) $(CPPFLAGS) -M -MG -MT $*.o -MT $@ -MF $@ $<

# (the include paths and the defines are here and in the cores' core.mk: what is found by __has_include, and with it
# how a class is laid out, may change with them, which no .d file says)
$(OBJS) $(OBJS:.o=.d): .build-options Makefile $(patsubst %,cores/%/core.mk,$(CORES)) $(FEATURES:%=%/feature.mk)

# (what is made from another file first: LuaJIT.mk)
$(OBJS:.o=.d): | generated

# (a header that has gone, which an older .d file names: no error, but what used
# it is made again)
%.h: ;
# (the .d file is made first, and names it no more)
$(OBJS): %.o: %.d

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

# How each file is compiled, for tools/lint.sh: a line each, its object, a tab, the command (a file may have flags of its
# own: "x.o x.d x.command: INCLUDE := ...")
.PHONY: compile-commands
compile-commands: $(OBJS:.o=.command)
	@:
%.command:
	@:$(info $*.o	$(CPP) $(CPPFLAGS))
