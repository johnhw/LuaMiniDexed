#!/bin/bash
#
# The submodules that a build here needs, a path a line: .gitmodules', without those that only a build with NAME=1 has
# ("only = NAME" there), unless $NAME is 1.
#
# Usage: [BLE=1] tools/submodules.sh [--missing | --moved]     those not checked out; or at another commit than this tree's
#
case $1 in
''|--missing|--moved) ;;
*) echo "submodules.sh: $1? --missing or --moved, or nothing" >&2; exit 2 ;;
esac
cd "$(dirname "$0")/.." || exit 1
git config -f .gitmodules --get-regexp '\.path$' | while read -r key path; do
	only=$(git config -f .gitmodules "${key%.path}.only")
	[ -z "$only" ] || [ "${!only}" = 1 ] || continue
	case $1 in
	--missing) git submodule status -- "$path" | grep -q '^-' || continue ;;
	--moved) git submodule status -- "$path" | grep -q '^+' || continue ;;
	esac
	echo "$path"
done
