#
# feature.mk: Bluetooth LE, only with make BLE=1 (included by ../Makefile: notes/optional-parts.md; notes/ble.md)
#
ifeq ($(filter 3 4,$(MODEL)),)
$(warning BLE=1 is for a Pi 3 or 4: this kernel has no Bluetooth)
FEATURES := $(filter-out ble,$(FEATURES))
else
ifneq ($(shell sh cores/apply-patches.sh ../ble),yes)
$(error ble: the diffs do not go on its upstream/ (is NimBLE there? BLE=1 tools/submod.sh))
endif
NIMBLE := ble/upstream
NIMBLE_OBJS := $(addprefix $(NIMBLE)/porting/nimble/src/,endian.o mem.o nimble_port.o os_mbuf.o os_mempool.o os_msys.o) \
	$(NIMBLE)/nimble/transport/src/transport.o \
	$(NIMBLE)/nimble/host/services/gap/src/ble_svc_gap.o $(NIMBLE)/nimble/host/services/gatt/src/ble_svc_gatt.o \
	$(patsubst %.c,%.o,$(filter-out %/ble_gatts_lcl.c,$(wildcard $(NIMBLE)/nimble/host/src/*.c))) \
	ble/npl.o ble/service.o ble/transport.o ble/h4.o
OBJS += $(NIMBLE_OBJS) ble/btuart.o ble/blemidi.o ble/bluetooth.o
# (for these alone: ble/port/ has an assert.h of its own)
$(NIMBLE_OBJS) $(NIMBLE_OBJS:.o=.d) $(NIMBLE_OBJS:.o=.command): INCLUDE := -I ble/port -I ble $(addprefix -I $(NIMBLE)/,nimble/include nimble/host/include \
	nimble/host/services/gap/include nimble/host/services/gatt/include nimble/transport/include porting/nimble/include) $(INCLUDE)
endif
