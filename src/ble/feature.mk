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
NIMBLE_OBJS := $(patsubst %.c,%.o,$(shell sh ble/nimble.sh $(NIMBLE) sources)) \
	ble/npl.o ble/service.o ble/transport.o ble/h4.o
OBJS += $(NIMBLE_OBJS) ble/btuart.o ble/blemidi.o ble/bluetooth.o
# (for these alone: ble/port/ has an assert.h of its own)
$(NIMBLE_OBJS) $(NIMBLE_OBJS:.o=.d) $(NIMBLE_OBJS:.o=.command): INCLUDE := -I ble/port -I ble \
	$(addprefix -I ,$(shell sh ble/nimble.sh $(NIMBLE) include)) $(INCLUDE)
endif
