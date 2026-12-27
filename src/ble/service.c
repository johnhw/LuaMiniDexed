//
// service.c
//
#include <string.h>
#include "host/ble_hs.h"
#include "services/gap/ble_svc_gap.h"
#include "services/gatt/ble_svc_gatt.h"
#include "service.h"

// 03B80E5A-EDE8-4B33-A751-6CE34EC4C700 and 7772E5DB-3868-4112-A1A9-F2669D106BF3 (BLE MIDI 1.0)
static const ble_uuid128_t MIDIService = BLE_UUID128_INIT (0x00, 0xC7, 0xC4, 0x4E, 0xE3, 0x6C, 0x51, 0xA7,
							   0x33, 0x4B, 0xE8, 0xED, 0x5A, 0x0E, 0xB8, 0x03);
static const ble_uuid128_t MIDIData = BLE_UUID128_INIT (0xF3, 0x6B, 0x10, 0x9D, 0x66, 0xF2, 0xA9, 0xA1,
							0x12, 0x41, 0x68, 0x38, 0xDB, 0xE5, 0x72, 0x77);
// 6E400001 (2: to us, 3: from us)-B5A3-F393-E0A9-E50E24DCCA9E (Nordic's UART)
#define NUS(n) BLE_UUID128_INIT (0x9E, 0xCA, 0xDC, 0x24, 0x0E, 0xE5, 0xA9, 0xE0, 0x93, 0xF3, 0xA3, 0xB5, n, 0x00, 0x40, 0x6E)
static const ble_uuid128_t UARTService = NUS (1), UARTIn = NUS (2), UARTOut = NUS (3);

static uint16_t s_midi, s_uart;			// their values' handles
static uint16_t s_conn = BLE_HS_CONN_HANDLE_NONE;
static bool s_midi_on, s_uart_on, s_ready;	// subscribed; the controller answered
static uint8_t s_addr_type;

static int access_cb (uint16_t conn, uint16_t attr, struct ble_gatt_access_ctxt *ctxt, void *arg)
{
	(void) conn;
	(void) attr;
	if (ctxt->op == BLE_GATT_ACCESS_OP_WRITE_CHR)
	{
		uint8_t data[MYNEWT_VAL (BLE_ATT_PREFERRED_MTU)];
		uint16_t length;
		if (ble_hs_mbuf_to_flat (ctxt->om, data, sizeof data, &length) != 0)
		{
			return BLE_ATT_ERR_INVALID_ATTR_VALUE_LEN;
		}
		if (arg == &s_midi)
		{
			ble_service_midi (data, length);
		}
		else
		{
			ble_service_uart (data, length);
		}
	}
	return 0;		// (a read of the MIDI value gives nothing, as the specification asks)
}

static const struct ble_gatt_svc_def Services[] =
{
	{
		.type = BLE_GATT_SVC_TYPE_PRIMARY,
		.uuid = &MIDIService.u,
		.characteristics = (struct ble_gatt_chr_def[])
		{
			{ .uuid = &MIDIData.u, .access_cb = access_cb, .arg = &s_midi, .val_handle = &s_midi,
			  .flags = BLE_GATT_CHR_F_READ | BLE_GATT_CHR_F_WRITE_NO_RSP | BLE_GATT_CHR_F_NOTIFY },
			{ 0 }
		}
	},
	{ 0 }
};

static const struct ble_gatt_svc_def Console[] =
{
	{
		.type = BLE_GATT_SVC_TYPE_PRIMARY,
		.uuid = &UARTService.u,
		.characteristics = (struct ble_gatt_chr_def[])
		{
			{ .uuid = &UARTOut.u, .access_cb = access_cb, .arg = &s_uart, .val_handle = &s_uart,
			  .flags = BLE_GATT_CHR_F_NOTIFY },
			{ .uuid = &UARTIn.u, .access_cb = access_cb, .arg = &s_uart,
			  .flags = BLE_GATT_CHR_F_WRITE | BLE_GATT_CHR_F_WRITE_NO_RSP },
			{ 0 }
		}
	},
	{ 0 }
};

static void advertise (void);

static int gap_event (struct ble_gap_event *event, void *arg)
{
	(void) arg;
	switch (event->type)
	{
	case BLE_GAP_EVENT_CONNECT:
		if (event->connect.status == 0)
		{
			// 7.5 to 15 ms, please: what it gives is its own choice
			struct ble_gap_upd_params params =
			{
				.itvl_min = 6, .itvl_max = 12, .latency = 0, .supervision_timeout = 200
			};
			s_conn = event->connect.conn_handle;
			ble_gap_update_params (s_conn, &params);
			ble_service_link (true);
		}
		else
		{
			advertise ();
		}
		break;

	case BLE_GAP_EVENT_DISCONNECT:
		s_conn = BLE_HS_CONN_HANDLE_NONE;
		s_midi_on = s_uart_on = false;
		ble_service_link (false);
		advertise ();
		break;

	case BLE_GAP_EVENT_SUBSCRIBE:
		if (event->subscribe.attr_handle == s_midi)
		{
			s_midi_on = event->subscribe.cur_notify;
		}
		else if (event->subscribe.attr_handle == s_uart)
		{
			s_uart_on = event->subscribe.cur_notify;
		}
		break;

	case BLE_GAP_EVENT_ADV_COMPLETE:
		advertise ();
		break;
	}
	return 0;
}

static void advertise (void)
{
	struct ble_hs_adv_fields fields, answer;
	memset (&fields, 0, sizeof fields);
	fields.flags = BLE_HS_ADV_F_DISC_GEN | BLE_HS_ADV_F_BREDR_UNSUP;
	fields.uuids128 = &MIDIService;
	fields.num_uuids128 = 1;
	fields.uuids128_is_complete = 1;
	memset (&answer, 0, sizeof answer);
	answer.name = (const uint8_t *) ble_svc_gap_device_name ();
	answer.name_len = strlen (ble_svc_gap_device_name ());
	answer.name_is_complete = 1;

	struct ble_gap_adv_params params;
	memset (&params, 0, sizeof params);
	params.conn_mode = BLE_GAP_CONN_MODE_UND;
	params.disc_mode = BLE_GAP_DISC_MODE_GEN;
	s_ready =    ble_gap_adv_set_fields (&fields) == 0
		  && ble_gap_adv_rsp_set_fields (&answer) == 0
		  && ble_gap_adv_start (s_addr_type, NULL, BLE_HS_FOREVER, &params, gap_event, NULL) == 0;
}

static void on_sync (void)
{
	if (ble_hs_id_infer_auto (0, &s_addr_type) == 0)
	{
		advertise ();
	}
}

static void on_reset (int reason)
{
	(void) reason;
	s_ready = false;
}

bool ble_service_init (const char *name, bool uart)
{
	s_conn = BLE_HS_CONN_HANDLE_NONE;
	s_midi_on = s_uart_on = s_ready = false;
	ble_hs_cfg.sync_cb = on_sync;
	ble_hs_cfg.reset_cb = on_reset;
	ble_svc_gap_init ();
	ble_svc_gatt_init ();
	return    ble_svc_gap_device_name_set (name) == 0
	       && ble_gatts_count_cfg (Services) == 0
	       && ble_gatts_add_svcs (Services) == 0
	       && (   !uart
		   || (   ble_gatts_count_cfg (Console) == 0
		       && ble_gatts_add_svcs (Console) == 0));
}

bool ble_service_ready (void)
{
	return s_ready;
}

size_t ble_service_max (void)
{
	uint16_t mtu = s_conn != BLE_HS_CONN_HANDLE_NONE && s_midi_on ? ble_att_mtu (s_conn) : 0;
	return mtu > 3 ? mtu - 3 : 0;
}

static bool send_to (bool on, uint16_t attr, const uint8_t *data, size_t length)
{
	struct os_mbuf *om;
	if (s_conn == BLE_HS_CONN_HANDLE_NONE || !on)
	{
		return false;
	}
	om = ble_hs_mbuf_from_flat (data, length);
	return om && ble_gatts_notify_custom (s_conn, attr, om) == 0;
}

bool ble_service_send_midi (const uint8_t *packet, size_t length)
{
	return send_to (s_midi_on, s_midi, packet, length);
}

bool ble_service_send_uart (const uint8_t *data, size_t length)
{
	return send_to (s_uart_on, s_uart, data, length);
}

unsigned ble_service_interval (void)
{
	struct ble_gap_conn_desc desc;
	return s_conn != BLE_HS_CONN_HANDLE_NONE && ble_gap_conn_find (s_conn, &desc) == 0 ? desc.conn_itvl * 1250 : 0;
}
