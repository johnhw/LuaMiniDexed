//
// transport.c: what NimBLE sends to the controller, for the kernel (the host test has its own)
//
#include <os/os_mbuf.h>
#include <nimble/transport.h>

void ble_port_send (unsigned type, const uint8_t *data, unsigned length);	// bluetooth.cpp

int ble_transport_to_ll_cmd_impl (void *buf)
{
	ble_port_send (1, buf, 3 + ((const uint8_t *) buf)[2]);
	ble_transport_free (buf);
	return 0;
}

int ble_transport_to_ll_acl_impl (struct os_mbuf *om)
{
	uint8_t data[4 + MYNEWT_VAL (BLE_TRANSPORT_ACL_SIZE)];
	const unsigned length = OS_MBUF_PKTLEN (om);
	if (length <= sizeof data)
	{
		os_mbuf_copydata (om, 0, length, data);
		ble_port_send (2, data, length);
	}
	os_mbuf_free_chain (om);
	return 0;
}

int ble_transport_to_ll_iso_impl (struct os_mbuf *om)	{ os_mbuf_free_chain (om); return 0; }
void ble_transport_ll_init (void)			{ }
