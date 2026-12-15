#pragma once
#include <stdint.h>
class CIPAddress { public: CIPAddress () {} CIPAddress (const uint8_t *) {} CIPAddress (uint32_t) {} void Set (const uint8_t *) {} void Set (uint32_t) {} };
