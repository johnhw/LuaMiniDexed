#!/bin/bash
# The host test ble's long form: many more hostile phones and controllers (medium).
# Usage: tests/host/ble-long/ble-long-test.sh
exec "$(dirname "$0")/../ble/ble-test.sh" 10000 "$@"
