#
# The host kernel: MiniDexed's own C++, LuaJIT with our patch, Circle's FatFs, strings, logger and display
# drivers, and the built-in Lua modules, as one Linux program (README.md here). Run in src/, whose core.mk
# files and folders say what there is to compile:
#
#   make -C src -f ../tests/hostkernel/Makefile -j8 [SAN=1] [SYNTH_CORE=...]     (build.sh: that, one at a time)
#
# SAN=1: with the address and undefined-behaviour sanitizers, beside the plain one (out/san).
# It needs g++, git, python3 and the submodules; no Arm toolchain, no QEMU, no built Circle.
#
HERE := ../tests/hostkernel
OUT  := $(abspath $(HERE)/out)
O    := $(OUT)/$(if $(SAN),san,plain)
LUAJIT_HOST := luajit-host/src/luajit
SYNTH_CORE ?= dexed
CORES := $(filter dexed,$(SYNTH_CORE)) $(filter-out dexed,$(SYNTH_CORE))

# (made in the clone that this one was copied from: its .d files name that one's headers, and a change here built nothing)
ifneq ($(shell cat $(OUT)/where 2>/dev/null),$(OUT))
$(shell rm -rf $(OUT); mkdir -p $(OUT); echo $(OUT) > $(OUT)/where)
endif

all: $(O)/hostkernel

# Circle and LuaJIT as they are committed, with our diffs, in out/: the submodules' own trees are not touched
CIRCLE := $(OUT)/circle
LUAJIT := $(OUT)/luajit
export GIT_CEILING_DIRECTORIES := $(OUT)
$(CIRCLE)/.done: $(wildcard patches/*) ../tools/patches.sh $(HERE)/Makefile
	@echo "  COPY  Circle, patched"
	@rm -rf $(CIRCLE)
	@../tools/patches.sh copy circle $(CIRCLE) include lib addon
	@../tools/patches.sh copy hostap $(CIRCLE)/addon/wlan/hostap wpa_supplicant src
	@sed -i 's/asm volatile ("mrs %0, mpidr_el1".*/nMPIDR = 0;/' $(CIRCLE)/include/circle/multicore.h
	@touch $@
$(LUAJIT)/src/libluajit.a: patches/luajit-baremetal.diff $(HERE)/Makefile
	@echo "  MAKE  LuaJIT, patched"
	@rm -rf $(LUAJIT) && mkdir -p $(LUAJIT)
	@git -C ../LuaJIT archive HEAD src dynasm | tar -x -C $(LUAJIT)
	@cd $(LUAJIT) && git apply $(abspath $<)
	@$(MAKE) -s -C $(LUAJIT)/src libluajit.a CC=gcc BUILDMODE=static E=@: XCFLAGS="-DLUAJIT_USE_SYSMALLOC"

# What a core.mk says: its objects, its folders
upstream = $(if $(filter yes,$(shell sh cores/apply-patches.sh $(1))),,$(error cores/$(1): the diffs do not go on its upstream/))
OBJS :=
INCLUDE := -I core -I audio -I lua_support -I midi -I support -I .
DEFINE :=
include $(patsubst %,cores/%/core.mk,$(CORES))
CoreCpp := $(filter-out %/fm_fast_loops.o,$(OBJS))

# The kernel's own: all but the start and the main loop, and the page tables (host.cpp has what stands for them)
Own := $(filter-out core/kernel.cpp core/main.cpp lua_support/execmem.cpp,\
	$(wildcard core/*.cpp audio/*.cpp lua_support/*.cpp midi/*.cpp net/*.cpp support/*.cpp))
Circle := $(addprefix lib/,string ptrlist ptrarray ptrlistfiq device devicenameservice nulldevice time logger numberpool \
	writebuffer usb/usbgamepad usb/usbgamepadxbox360 sound/soundbasedevice net/ipaddress net/netconfig net/netsocket display classallocator chargenerator font8x16 font6x7 font8x8 font8x10 \
	font8x12 font8x14 font12x22) $(addprefix addon/display/,hd44780device chardevice ssd1306device st7789device st7789display)
Objects := $(Own:%.cpp=$(O)/%.o) $(CoreCpp:%=$(O)/%) $(Circle:%=$(O)/circle/%.o) \
	$(O)/circle/ff.o $(O)/circle/ffunicode.o $(O)/support/inflate.o $(O)/host.o $(O)/panel.o $(O)/usbpad.o $(O)/hostnet.o $(O)/luamodules.o

# The heap's block sizes are the build's (tools/circle-build.sh)
HeapSizes := $(shell sed -n 's/.*\(HEAP_BLOCK_BUCKET_SIZES=[0-9A-Fa-fx,]*\).*/\1/p' ../tools/circle-build.sh | head -1)
# (not a signed overflow, nor a shift of a negative number: the DX7's engine counts its phases by them)
Sanitize := $(if $(SAN),-fsanitize=address -fsanitize=undefined -fsanitize=float-cast-overflow \
	-fno-sanitize=signed-integer-overflow -fno-sanitize=shift-base -fno-omit-frame-pointer)
FLAGS = -O1 -g -w -MMD -MP -D__circle__=1 -DRASPPI=3 -DAARCH=64 -DSTDLIB_SUPPORT=3 -DARM_ALLOW_MULTI_CORE -DLEAVE_QEMU_ON_HALT \
	-DHOST_KERNEL -D$(HeapSizes) $(DEFINE) $(Sanitize) -I $(HERE)/inc -I $(O) -I audio/dsp/compat $(INCLUDE) \
	-I $(CIRCLE)/include -I $(CIRCLE)/addon -I $(LUAJIT)/src
CXX = g++ -std=gnu++17 -fno-access-control -fno-rtti $(FLAGS)

$(Objects): $(CIRCLE)/.done $(LUAJIT)/src/libluajit.a $(O)/cores/cores.h | generated
generated: $(LUAJIT_HOST)
	@$(LUAJIT_HOST) ../tools/generate.lua --kernel ..
$(O)/cores/cores.h: FORCE
	@mkdir -p $(@D); sh cores/cores.sh cores $(CORES) > $@.new; cmp -s $@.new $@ && rm $@.new || mv $@.new $@

Compile = @mkdir -p $(@D); echo "  CPP   $(@:$(O)/%=%)"; $(CXX) -c -o $@ $<
$(O)/circle/%.o: $(CIRCLE)/%.cpp ; $(Compile)
$(O)/host.o: $(HERE)/host.cpp ; $(Compile)
$(O)/segment-wiring.h: $(HERE)/segment-wiring.lua lua/segments/wiring.lua $(LUAJIT_HOST)
	@mkdir -p $(@D); $(LUAJIT_HOST) $< > $@.new && mv $@.new $@
$(O)/panel.o: $(HERE)/panel.cpp $(O)/segment-wiring.h ; $(Compile)
$(O)/usbpad.o: $(HERE)/usbpad.cpp ; $(Compile)
$(O)/hostnet.o: $(HERE)/hostnet.cpp ; $(Compile)
$(O)/%.o: %.cpp ; $(Compile)
$(O)/%.o: %.cc ; $(Compile)
$(O)/%.o: %.S $(filter cores/%,$(EXTRACLEAN))		# (and what a core.mk makes for one)
	@mkdir -p $(@D); gcc $(FLAGS) -c -o $@ $<
$(O)/%.o: %.c						# (support/inflate.c, a core's engine/)
	@mkdir -p $(@D); gcc $(FLAGS) -c -o $@ $<
$(O)/circle/%.o: $(CIRCLE)/addon/fatfs/%.c
	@mkdir -p $(@D); gcc $(FLAGS) -c -o $@ $<
$(foreach f,$(Circle),$(eval $(CIRCLE)/$(f).cpp: $(CIRCLE)/.done))
$(CIRCLE)/addon/fatfs/ff.c $(CIRCLE)/addon/fatfs/ffunicode.c: $(CIRCLE)/.done

# The Lua modules, as LuaJIT.mk makes them for a 64-bit Pi. (Its buildinfo is its own, not src/lua/'s, which a Pi's kernel
# built at the same time reads: each says which synths it has)
BuildInfo := $(O)/lua/buildinfo.lua
$(shell mkdir -p $(O)/lua; python3 ../tools/buildinfo.py $(BuildInfo) $(CORES) $(FEATURES))
Modules := $(BuildInfo) $(sort $(filter-out lua/buildinfo.lua,$(wildcard lua/*.lua lua/*/*.lua))) $(foreach c,$(CORES),$(sort $(wildcard cores/$(c)/lua/*.lua)))
# (cores.h: other cores have other modules, none of them newer)
$(O)/luamodules.S: $(Modules) $(O)/cores/cores.h $(LUAJIT_HOST) lua/embed.py
	@mkdir -p $(@D); python3 lua/embed.py $@ $(O)/luaz --bytecode $(LUAJIT_HOST) X $(Modules) && touch $@   # (one that does not compile fails the build: the old kernel passed the tests)
$(O)/luamodules.o: $(O)/luamodules.S
	@gcc -c -o $@ $<
$(LUAJIT_HOST):
	@$(MAKE) -s -C . $@ >/dev/null 2>&1; test -x $@

# What nothing here stands for: drivers' functions, each made to return 0 (stubs.lua)
Wrap := $(foreach f,fopen fopen64 fclose remove rename,-Wl,--wrap=$(f))
$(O)/hostkernel: $(Objects) $(HERE)/stubs.lua
	@echo "  LINK  $(notdir $(O))/hostkernel"
	@$(LUAJIT_HOST) $(HERE)/stubs.lua $(O)/stubs.S $(LUAJIT)/src/libluajit.a $(Objects)
	@gcc -c -o $(O)/stubs.o $(O)/stubs.S
	@g++ $(Sanitize) -no-pie -Wl,-Ttext-segment=0x20000000 -rdynamic -o $@.new $(Objects) $(O)/stubs.o $(LUAJIT)/src/libluajit.a -ldl -lm -lpthread $(Wrap)
	@mv $@.new $@		# (at once: another row of the tranche may be running the one before)

FORCE:
.PHONY: all FORCE generated
-include $(Objects:.o=.d)
