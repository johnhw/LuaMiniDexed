// What Circle's gadget code includes of the rest of Circle, for gadget-test.cpp:
// the USB stack's stand-ins, and these.
#pragma once
#include "../xhci/standins.h"

#define USB_GADGET_VENDOR_ID 0x1209
#define USB_GADGET_DEVICE_ID_MIDI 1
#define USB_GADGET_DEVICE_ID_BASE 1

// bcm2835.h: where the registers are; an address for the DMA is one the test finds again
#define ARM_IO_BASE 0
#define ARM_USB_CORE_BASE 0x1000
#define ARM_USB_DEV_BASE 0x2000
#define ARM_USB_HOST_BASE 0x3000
#define ARM_USB_POWER 0x4000
#define ARM_IRQ_USB 9
u32 BusAddress (uintptr nAddress);
#define BUS_ADDRESS(p) BusAddress (p)

// (the firmware: the power is on)
enum { DEVICE_ID_USB_HCD = 3, POWER_STATE_ON = 1, POWER_STATE_WAIT = 2, POWER_STATE_NO_DEVICE = 2, PROPTAG_SET_POWER_STATE = 99 };
struct TPropertyTagPowerState { u32 nDeviceId, nState; };
struct CPowerTags
{
	boolean GetTag (u32, void *pTag, unsigned) { ((TPropertyTagPowerState *) pTag)->nState = POWER_STATE_ON; return TRUE; }
};
#define CBcmPropertyTags CPowerTags

enum TMachineModel { MachineModelA, MachineModelAPlus, MachineModelZero, MachineModelZeroW, MachineModelZero2W,
		     MachineModel3APlus, MachineModel4B, MachineModel400, MachineModelCM0 };
struct CMachineInfo
{
	static CMachineInfo *Get (void) { static CMachineInfo s; return &s; }
	TMachineModel GetMachineModel (void) { return MachineModel4B; }
};
