//
// h4.cpp
//
#include "h4.h"
#include <string.h>
#include <syscfg/syscfg.h>
#include <os/os_mbuf.h>
#include <nimble/transport.h>

static const uint8_t TypeACL = 2, TypeEvent = 4;

void CH4Reader::Reset (void)
{
	if (m_pEvent)
	{
		ble_transport_free (m_pEvent);
	}
	if (m_pACL)
	{
		os_mbuf_free_chain (m_pACL);
	}
	*this = CH4Reader ();
}

// The header is whole: a buffer for the packet. False: there is none now
bool CH4Reader::Begin (void)
{
	if (m_Header[0] == TypeEvent)
	{
		m_nLeft = m_Header[2];
		if (2 + m_nLeft > MYNEWT_VAL (BLE_TRANSPORT_EVT_SIZE))
		{
			m_nDropped++;
			return true;
		}
		m_pEvent = (uint8_t *) ble_transport_alloc_evt (0);
		if (!m_pEvent)
		{
			return false;
		}
		memcpy (m_pEvent, m_Header + 1, 2);
		m_nEvent = 2;
		return true;
	}
	m_nLeft = m_Header[3] | m_Header[4] << 8;
	if (m_nLeft > MYNEWT_VAL (BLE_TRANSPORT_ACL_SIZE))
	{
		m_nDropped++;
		return true;
	}
	m_pACL = ble_transport_alloc_acl_from_ll ();
	return m_pACL && os_mbuf_append (m_pACL, m_Header + 1, 4) == 0;
}

size_t CH4Reader::Read (const uint8_t *pData, size_t nLength)
{
	size_t nDone = 0;
	while (nDone < nLength && !m_bLost)
	{
		if (!m_bBody)
		{
			const uint8_t uchByte = pData[nDone];
			if (m_nHeader == 0 && uchByte != TypeACL && uchByte != TypeEvent)
			{
				m_bLost = true;
				break;
			}
			m_Header[m_nHeader++] = uchByte;
			if (m_nHeader == (m_Header[0] == TypeEvent ? 3u : 5u))
			{
				if (!Begin ())
				{
					m_nHeader--;	// (this byte is asked for again)
					break;
				}
				m_bBody = true;
			}
			nDone++;
		}
		else
		{
			size_t n = nLength - nDone < m_nLeft ? nLength - nDone : m_nLeft;
			if (m_pEvent)
			{
				memcpy (m_pEvent + m_nEvent, pData + nDone, n);
				m_nEvent += n;
			}
			else if (m_pACL && os_mbuf_append (m_pACL, pData + nDone, n) != 0)
			{
				m_bLost = true;		// (cannot be: the buffer holds the largest)
				break;
			}
			nDone += n;
			m_nLeft -= n;
		}
		if (m_bBody && m_nLeft == 0)
		{
			uint8_t *pEvent = m_pEvent;
			os_mbuf *pACL = m_pACL;
			m_pEvent = 0;
			m_pACL = 0;
			m_bBody = false;
			m_nHeader = 0;
			if (pEvent && ble_transport_to_hs_evt (pEvent) != 0)
			{
				// (freed by the host)
			}
			if (pACL)
			{
				ble_transport_to_hs_acl (pACL);
			}
		}
	}
	return m_bLost ? nLength : nDone;
}
