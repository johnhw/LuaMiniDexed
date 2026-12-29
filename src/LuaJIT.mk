#
# LuaJIT.mk
#
# Cross-builds LuaJIT (../LuaJIT submodule) as a static library for Circle
# (bare metal) and links it into MiniDexed. Include before Rules.mk, so the
# library is a prerequisite of the kernel image.
#
# LuaJIT is built with its own Makefile. Its host tools (minilua, buildvm) run
# on the build machine and must have the same pointer size as the target:
# 32-bit targets (RPI 1, 2) need a multilib host compiler ("gcc -m32",
# Ubuntu package gcc-multilib).
#

LUAJIT_DIR ?= ../LuaJIT
LUAJIT_SRC  = $(LUAJIT_DIR)/src
LUAJIT_LIB  = $(LUAJIT_SRC)/libluajit.a

# Host compiler for LuaJIT's build tools (expanded when used: AARCH is only
# known after Rules.mk has read circle-stdlib's Config.mk)
LUAJIT_HOST_CC = $(if $(filter 64,$(strip $(AARCH))),gcc,gcc -m32)

# Bare-metal configuration:
#   USE_SYSMALLOC     no mmap(): allocate through malloc()/realloc()
#   NO_UNWIND         no DWARF unwinder: Lua errors use LuaJIT's internal unwinding
#   SECURITY_PRNG=0   no OS entropy source
#   MCODE_EXTERNAL    executable memory for JIT machine code and FFI callbacks
#                     comes from MiniDexed (execmem.cpp, see
#                     patches/luajit-baremetal.diff), as RWX memory, hence
#   SECURITY_MCODE=0  no protection changes on machine code
# 32-bit (RPI 1, 2): interpreter only (DISABLE_JIT) for now, as execmem.cpp
# supports AArch64 page tables only, and __clear_cache() does nothing on
# bare-metal arm-none-eabi.
LUAJIT_XCFLAGS ?= -DLUAJIT_USE_SYSMALLOC -DLUAJIT_NO_UNWIND \
		  -DLUAJIT_SECURITY_PRNG=0 \
		  -DLUAJIT_MCODE_EXTERNAL -DLUAJIT_SECURITY_MCODE=0 \
		  $(if $(filter 64,$(strip $(AARCH))),,-DLUAJIT_DISABLE_JIT)

LUAJIT_PATCH = $(abspath patches/luajit-baremetal.diff)

# Compile against circle-stdlib's newlib headers, as the rest of MiniDexed does
LUAJIT_TARGET_CFLAGS = $(ARCHCPU) -fsigned-char -g \
		       -I $(abspath $(NEWLIBDIR))/include

# (The patch is LuaJIT's only change: a tree with another, an older patch's,
# is put back as LuaJIT has it before the patch is applied.)
$(LUAJIT_LIB): $(LUAJIT_PATCH)
	@cd $(LUAJIT_DIR) && (git apply -R --check $(LUAJIT_PATCH) 2>/dev/null \
		|| (echo "  PATCH LuaJIT" \
		    && (git diff --quiet || (echo "  (an older patch's changes taken back first)" \
					     && git checkout -- .)) \
		    && git apply $(LUAJIT_PATCH)))
	@echo "  MAKE  LuaJIT ($(PREFIX), host: $(LUAJIT_HOST_CC))"
	@$(MAKE) -s -C $(LUAJIT_SRC) libluajit.a \
		CC=gcc HOST_CC="$(LUAJIT_HOST_CC)" CROSS=$(PREFIX) \
		TARGET_SYS=Other BUILDMODE=static \
		TARGET_CFLAGS="$(LUAJIT_TARGET_CFLAGS)" \
		XCFLAGS="$(LUAJIT_XCFLAGS)"

LIBS += $(LUAJIT_LIB)
INCLUDE += -I $(LUAJIT_SRC)

# LuaJIT generates headers (luajit.h, ...) while building the library.
# Circle creates the dependency files (*.d) with -MG before compiling, so
# the .d file must wait for the library too, or luajit.h is not found.
lua_support/luaengine.d lua_support/luaengine.o core/config.d core/config.o \
lua_support/luaapi.d lua_support/luaapi.o: $(LUAJIT_LIB)

# "make clean" must also clean LuaJIT: the library is architecture-specific
# (see LuaJIT's ALL_RM)
EXTRACLEAN += $(addprefix $(LUAJIT_SRC)/, \
	libluajit.a luajit libluajit.so host/minilua host/buildvm \
	lj_vm.S lj_bcdef.h lj_ffdef.h lj_libdef.h lj_recdef.h lj_folddef.h \
	host/buildvm_arch.h luajit.h luajit_relver.txt jit/vmdef.lua \
	*.o host/*.o)

# A host build of the same LuaJIT, to compile the built-in modules to
# bytecode (lua/embed.py --bytecode): from LuaJIT's own commit (git
# archive: not the target's objects, nor the bare-metal patch), in
# luajit-host/. Bytecode is GC64 on 64-bit targets (X), not on 32-bit (W).
# It is built again when LuaJIT's bytecode format or version may change.
LUAJIT_HOST_DIR = luajit-host
LUAJIT_HOST = $(LUAJIT_HOST_DIR)/src/luajit
LUAJIT_BC_MODE = $(if $(filter 64,$(strip $(AARCH))),X,W)

$(LUAJIT_HOST): $(LUAJIT_SRC)/lj_bcdump.h $(LUAJIT_SRC)/luajit_rolling.h
	@echo "  MAKE  LuaJIT for the host (the modules' bytecode)"
	@rm -rf $(LUAJIT_HOST_DIR) && mkdir -p $(LUAJIT_HOST_DIR)
	@cd $(LUAJIT_DIR) && git archive HEAD src dynasm | tar -x -C $(abspath $(LUAJIT_HOST_DIR))
	@env -u MAKEFLAGS -u MAKELEVEL $(MAKE) -s -j$(or $(JOBS),8) -C $(LUAJIT_HOST_DIR)/src luajit \
		CC=gcc BUILDMODE=static E=@:

# What the kernel has that is made from another file (../tools/generate.lua: the effects' rows for the Lua, the settings'
# defaults and the boot modes' names for the C++) is made again if it is stale, before anything is compiled, and said.
# They are committed: the host test "generated" refuses a commit that forgot them
generated: $(LUAJIT_HOST)
	@$(LUAJIT_HOST) ../tools/generate.lua --kernel ..
.PHONY: generated

# Lua modules built into the kernel: every lua/*.lua (and lua/*/*.lua), and the synth
# cores' (cores/NAME/lua) and the optional parts' (NAME/lua),
# compressed (raw deflate, in luaz/) and inflated when required
# (support/inflate.c), with each one's bytecode (above), which the kernel
# loads instead of parsing the source.
# lua/embed.py runs on every build, but only rewrites the files whose
# content changes; .incbin is not seen by -M, so luamodules.o depends on the
# Lua files explicitly.
# lua/buildinfo.lua (the version, the commit and its date: tools/buildinfo.py)
# is made first, at every make, so the wildcard finds it
BUILDINFO := $(shell python3 ../tools/buildinfo.py lua/buildinfo.lua $(CORES) $(FEATURES))
LUA_MODULES = $(sort $(wildcard lua/*.lua lua/*/*.lua)) \
	$(foreach p,$(CORES:%=cores/%) $(FEATURES),$(sort $(wildcard $(p)/lua/*.lua)))

# LUA_BYTECODE=0: the sources only (each parsed when required)
LUA_BYTECODE ?= 1
ifeq ($(strip $(LUA_BYTECODE)),1)
luamodules.S: FORCE $(LUAJIT_HOST) generated
	@for c in $(CORES); do $(LUAJIT_HOST) ../tools/corecheck.lua . $$c || exit 1; done
	@python3 lua/embed.py $@ luaz --bytecode $(LUAJIT_HOST) $(LUAJIT_BC_MODE) $(LUA_MODULES)
else
luamodules.S: FORCE
	@python3 lua/embed.py $@ luaz $(LUA_MODULES)
endif

luamodules.o: luamodules.S $(LUA_MODULES)

FORCE:

OBJS += luamodules.o support/inflate.o
EXTRACLEAN += luamodules.S luamodules.o luamodules.d luaz/*.z luaz/*.bcz luaz/*.bc luaz/*.bckey

# The rules in this file must not become make's default goal: clearing it
# makes the next target read ("all" in Circle's Rules.mk) the default
.DEFAULT_GOAL :=
