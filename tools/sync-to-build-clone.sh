#!/bin/bash
#
# Mirror this repo's working tree (including uncommitted and untracked,
# non-ignored files) into a clone on the Linux filesystem, for building there.
#
# Why: a checkout kept on a Windows drive has CRLF line endings (bash cannot
# run CRLF scripts), and building there from WSL is slow. Text files are copied with CRLF converted to LF. Only files
# whose content differs are written, so make does not rebuild everything.
# Files deleted from this tree are deleted from the clone too: those the
# clone's git tracks, and those an earlier sync copied (.git/synced-files).
# Submodules (circle-stdlib, Synth_Dexed) are not touched: the clone
# has its own, set up with tools/submod.sh.
#
# Usage: tools/sync-to-build-clone.sh [DEST]   (default DEST: ~/build/MiniDexed-qemu)
#
set -e
SRC=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)
DST=${1:-$HOME/build/MiniDexed-qemu}
# Piped into bash (as below), $0 says nothing: the repo is the current folder
[ -f "$SRC/tools/sync-to-build-clone.sh" ] && [ -d "$SRC/src/lua" ] ||
	{ echo "sync: $SRC is not MiniDexed (run it from the repo)" >&2; exit 1; }
[ -d "$DST/.git" ] || { echo "$DST is not a git clone (see notes/build.md)" >&2; exit 1; }
# (run from the clone itself: nothing to do, and where it was last synced from stays known)
[ "$SRC" -ef "$DST" ] && { echo "sync: $DST is this tree"; exit 0; }

python3 - "$SRC" "$DST" <<'PY'
import os, subprocess, sys
src, dst = sys.argv[1], sys.argv[2]
def files(repo):
    out = subprocess.run(['git', '-C', repo, 'ls-files', '-co', '--exclude-standard', '-z'],
                         capture_output=True, check=True).stdout
    subs = set(subprocess.run(['git', '-C', repo, 'config', '--file', '.gitmodules',
                               '--get-regexp', 'path'], capture_output=True).stdout.decode().split()[1::2])
    return {f for f in out.decode().split('\0') if f and f.split('/')[0] not in subs
            and os.path.isfile(os.path.join(repo, f))}
written = removed = 0
srcfiles = files(src)
for f in sorted(srcfiles):
    data = open(os.path.join(src, f), 'rb').read()
    if b'\0' not in data[:8192]:                  # text: normalise to LF
        data = data.replace(b'\r\n', b'\n')
    target = os.path.join(dst, f)
    if os.path.exists(target) and open(target, 'rb').read() == data:
        continue
    os.makedirs(os.path.dirname(target) or '.', exist_ok=True)
    mode = os.stat(os.path.join(src, f)).st_mode
    open(target, 'wb').write(data)
    if f.endswith('.sh') or (mode & 0o111 and data.startswith(b'#!')):
        os.chmod(target, 0o755)
    print('updated', f); written += 1
# files that no longer exist in the source tree: those tracked in the clone,
# and those an earlier sync copied there (listed in .git/synced-files)
tracked = subprocess.run(['git', '-C', dst, 'ls-files', '-z'], capture_output=True,
                         check=True).stdout.decode().split('\0')
listing = os.path.join(dst, '.git', 'synced-files')
try:
    tracked += open(listing).read().split('\0')
except OSError:
    pass
for f in sorted(set(tracked)):
    if f and f not in srcfiles and os.path.isfile(os.path.join(dst, f)) \
       and not os.path.exists(os.path.join(src, f)):
        os.remove(os.path.join(dst, f)); print('removed', f); removed += 1
        # make's dependency files that name it would stop the build
        base = os.path.basename(f)
        for root, _, names in os.walk(os.path.join(dst, 'src')):
            for n in names:
                d = os.path.join(root, n)
                if n.endswith('.d') and base in open(d, errors='replace').read():
                    os.remove(d)
                    obj = d[:-2] + '.o'
                    if os.path.exists(obj): os.remove(obj)
open(listing, 'w').write('\0'.join(sorted(srcfiles)))
# where it came from: tools/buildinfo.py reads the version from there
open(os.path.join(dst, '.git', 'synced-from'), 'w').write(src + '\n')
print(f'sync: {written} file(s) updated, {removed} removed -> {dst}')
PY
