#!/bin/bash
#
# docker/mdx's own (docker/test-mdx.py): the build clone with a source and without, which Pi is meant, and what
# comes over mDNS. No Docker, no network.
#
# Usage: tests/host/mdx.sh
#
exec python3 "$(dirname "$0")/../../docker/test-mdx.py"
