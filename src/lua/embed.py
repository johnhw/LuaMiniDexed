#!/usr/bin/env python3
#
# Builds the Lua modules into the kernel, compressed: writes an assembler
# file with a table LuaEmbeddedModules { name, start, end, size, hash,
# bytecode, its end, size, hash } ending in a null entry (see luaengine.cpp),
# and one raw deflate file (zlib level 9, no header) per module in OUTDIR,
# which the assembler file includes. The kernel inflates a module when it is required (inflate.c)
# and checks its size and FNV-1a hash.
#
# lua/foo/bar.lua becomes "foo.bar"; third-party modules keep their own
# names: lua/3rdparty/inspect.lua is "inspect".
#
# The build stamp (LuaEmbeddedBuild) is a hash of every module's name and
# content: the same modules give the same stamp.
#
# With --bytecode LUAJIT MODE, each module is also compiled to LuaJIT
# bytecode (debug info kept: errors name the same lines), MODE X for 64-bit
# targets (GC64), W for 32-bit, by LUAJIT, a host build of the same LuaJIT
# (src/LuaJIT.mk), and kept compressed beside the source: the kernel loads
# that (a parse saved: about 80 ms of the boot on a Pi 4), and the source
# when the bytecode does not load. The source stays for
# lua.restore_modules. A module's bytecode is cached in OUTDIR by the hash
# of its source, the mode and LUAJIT.
#
# Files are only rewritten when their content changes, so make does not
# rebuild needlessly.
#
# usage: embed.py OUT.S OUTDIR [--bytecode LUAJIT MODE] lua/config.lua ...
#        embed.py --sd DIR [lua/config.lua ...]
#   --sd: the modules for the SD card instead, where require() finds them
#   (no files: every module, lua/*.lua, lua/*/*.lua and the synth cores',
#   cores/NAME/lua for each in $SYNTH_CORE (dexed), as src/LuaJIT.mk
#   builds in; run in src/)
#   (DIR/name.lua, DIR/foo/bar.lua for "foo.bar"), each with a last line that
#   has the hash of the text before it: the kernel uses such a copy only once it is edited
#   (luaengine.cpp's CopyMark). And for the kernels of lua-1.6 and before, which do not know
#   that line (they go with what reads them, lua-1.9: notes/open.md): DIR/BUILD, the build stamp, and
#   DIR/MANIFEST, each file's SHA-1 and path ("sha1  foo/bar.lua")

import glob
import hashlib
import os
import subprocess
import sys
import zlib


def module_name(path):
    name = path
    if name.startswith("cores/"):       # (a synth core's: cores/NAME/lua/voices.lua is "voices")
        name = name.split("/", 2)[2]
    elif name.startswith("ble/"):       # (Bluetooth's, with BLE=1: ble/lua/bluetooth.lua)
        name = name.split("/", 1)[1]
    for prefix in ("lua/3rdparty/", "lua/"):
        if name.startswith(prefix):
            name = name[len(prefix):]
            break
    return name[:-len(".lua")].replace("/", ".")


def fnv1a(data):
    h = 2166136261
    for b in data:
        h = ((h ^ b) * 16777619) & 0xFFFFFFFF
    return h


def write_if_changed(path, data):
    try:
        with open(path, "rb") as f:
            if f.read() == data:
                return
    except OSError:
        pass
    with open(path, "wb") as f:
        f.write(data)


def build_stamp(modules):
    """modules: [(name, data)]"""
    return fnv1a(b"".join(f"{name}:{fnv1a(data):08X}\n".encode()
                          for name, data in sorted(modules)))


def write_sd(out_dir, files):
    modules = []
    manifest = []
    for path in files:
        with open(path, "rb") as f:
            data = f.read()
        name = module_name(path)
        target = os.path.join(out_dir, *name.split(".")) + ".lua"
        os.makedirs(os.path.dirname(target), exist_ok=True)
        copy = data + f"--@ as built: {fnv1a(data):08X}\n".encode()
        with open(target, "wb") as f:
            f.write(copy)
        modules.append((name, data))
        manifest.append(f"{hashlib.sha1(copy).hexdigest()}  {name.replace('.', '/')}.lua\n")
    with open(os.path.join(out_dir, "BUILD"), "w") as f:
        f.write(f"{build_stamp(modules):08X}\n")
    with open(os.path.join(out_dir, "MANIFEST"), "w") as f:
        f.write("".join(sorted(manifest)))


def deflate(data):
    c = zlib.compressobj(9, zlib.DEFLATED, -15, 9)
    return c.compress(data) + c.flush()


def bytecode(luajit, mode, out_dir, name, path, data):
    """The module's bytecode (chunk name @lua/NAME.lua, as the kernel gives
    a module loaded from source), from the cache if its key is the same"""
    with open(luajit, "rb") as f:
        tool = hashlib.sha1(f.read()).hexdigest()
    key = f"{hashlib.sha1(data).hexdigest()} {mode} {tool}\n".encode()
    bc_path = os.path.join(out_dir, name + ".bc")
    key_path = os.path.join(out_dir, name + ".bckey")
    try:
        with open(key_path, "rb") as f, open(bc_path, "rb") as g:
            if f.read() == key:
                return g.read()
    except OSError:
        pass
    env = dict(os.environ)
    env["LUA_PATH"] = os.path.join(os.path.dirname(os.path.abspath(luajit)), "?.lua") + ";;"
    subprocess.run([luajit, "-b", "-g", "-d", "-" + mode, "-t", "raw",
                    "-F", f"lua/{name}.lua", path, bc_path], check=True, env=env)
    with open(bc_path, "rb") as f:
        bc = f.read()
    write_if_changed(key_path, key)
    return bc


def main():
    if sys.argv[1] == "--sd":
        write_sd(sys.argv[2], sys.argv[3:] or sorted(
            glob.glob("lua/*.lua") + glob.glob("lua/*/*.lua")
            + [f for c in (os.environ.get("SYNTH_CORE") or "dexed").split()
               for f in glob.glob(f"cores/{c}/lua/*.lua")]))
        return
    out_s, out_dir, files = sys.argv[1], sys.argv[2], sys.argv[3:]
    luajit = mode = None
    if files and files[0] == "--bytecode":
        luajit, mode, files = files[1], files[2], files[3:]
        assert mode in ("W", "X"), "--bytecode MODE: W (32-bit) or X (64-bit)"
    os.makedirs(out_dir, exist_ok=True)

    lines = ["// Generated by lua/embed.py - do not edit",
             "\t.section .rodata",
             "\t.balign 8",
             "\t.global LuaEmbeddedModules",
             "LuaEmbeddedModules:"]
    blobs = []
    modules = []
    total, packed, bc_packed = 0, 0, 0
    for i, path in enumerate(files):
        with open(path, "rb") as f:
            data = f.read()
        assert data.endswith(b"\n"), f"{path}: no newline at its end"     # (a copy's last line comes after it)
        z = deflate(data)
        name = module_name(path)
        modules.append((name, data))
        zpath = os.path.join(out_dir, name + ".z")
        write_if_changed(zpath, z)
        entry = f"\t.dc.a .Lname{i}, .Lstart{i}, .Lend{i}, {len(data)}, 0x{fnv1a(data):08X}"
        blobs += [f".Lname{i}:\t.asciz \"{name}\"",
                  f".Lstart{i}:\t.incbin \"{zpath}\"",
                  f".Lend{i}:"]
        if luajit:
            bc = bytecode(luajit, mode, out_dir, name, path, data)
            bz = deflate(bc)
            bzpath = os.path.join(out_dir, name + ".bcz")
            write_if_changed(bzpath, bz)
            entry += f", .Lbc{i}, .Lbcend{i}, {len(bc)}, 0x{fnv1a(bc):08X}"
            blobs += [f".Lbc{i}:\t.incbin \"{bzpath}\"", f".Lbcend{i}:"]
            bc_packed += len(bz)
        else:
            entry += ", 0, 0, 0, 0"
        lines.append(entry)
        total += len(data)
        packed += len(z)
    lines.append("\t.dc.a 0, 0, 0, 0, 0, 0, 0, 0, 0")
    lines += ["\t.global LuaEmbeddedBuild",
              f"LuaEmbeddedBuild:\t.asciz \"{build_stamp(modules):08X}\""]
    lines += blobs
    lines.append(f"// {len(files)} modules, {total} bytes, {packed} compressed"
                 + (f", bytecode {bc_packed} compressed" if luajit else ""))
    write_if_changed(out_s, ("\n".join(lines) + "\n").encode())


main()
