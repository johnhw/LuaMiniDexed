//
// voicing.h (the core piano): made by tests/host/piano/voicing.sh, for the sound at 48 kHz. For each key from A0 up, the soundboard's noise that gives its
// strings the most even partials, and the level in dB that makes the keys as loud as each other
//
#ifndef _piano_voicing_h
#define _piano_voicing_h

namespace piano
{

static const struct { uint32_t nSeed; float fLevel; } Voicing[88] =
{
	{ 0x47D2BE71, 3.5f }, { 0x6DF7DDCE, 4.2f }, { 0xE3779B10, 2.0f }, { 0x27EC2FFF, 2.6f },
	{ 0xF3051C11, 2.4f }, { 0x8FF34739, 1.5f }, { 0x96AF9A3D, 0.9f }, { 0x935170BB, 0.2f },
	{ 0x2D5F347A, 3.5f }, { 0x01494E89, 2.0f }, { 0xA851F637, 2.6f }, { 0xDF4DE51E, 1.8f },
	{ 0x0C2F577F, 3.9f }, { 0x6DF7DDCE, 2.7f }, { 0xC4DA5B27, 3.6f }, { 0xA4F3CCB5, 1.7f },
	{ 0xBE1E0823, 1.8f }, { 0xA851F637, 2.4f }, { 0x6DF7DDCE, 2.5f }, { 0x9C229EB8, -1.3f },
	{ 0x0B63CB0F, 1.0f }, { 0xCEF4D7AD, -1.9f }, { 0x32D238F5, 2.4f }, { 0xDBEFBB9C, -0.1f },
	{ 0x41166B6D, -1.2f }, { 0xC623A9B0, 2.7f }, { 0xEFA6F28F, -2.0f }, { 0x0B63CB0F, -0.6f },
	{ 0x7C3C1046, 1.3f }, { 0x96AF9A3D, 0.0f }, { 0x6BE302D5, -3.4f }, { 0x0805A18D, 1.1f },
	{ 0xD109B2A6, -0.5f }, { 0x0D78A608, -2.1f }, { 0x56E27D59, 4.1f }, { 0xDBEFBB9C, -2.4f },
	{ 0x22792B84, -0.4f }, { 0x71560750, -4.3f }, { 0x08D12DFD, 0.7f }, { 0xC83884A9, -4.3f },
	{ 0x28B7BC6F, -5.9f }, { 0x96AF9A3D, -2.6f }, { 0xC623A9B0, -4.2f }, { 0x10D6CF8A, -4.4f },
	{ 0x3F019074, -5.0f }, { 0x38453D70, -7.1f }, { 0x19A7FD87, -6.3f }, { 0xBE1E0823, 1.0f },
	{ 0x0F8D8101, -9.5f }, { 0xA195A333, -5.7f }, { 0x248E067D, -6.4f }, { 0xE4C0E999, -0.5f },
	{ 0x7D855ECF, -9.7f }, { 0x5EE81EE6, -5.1f }, { 0x47D2BE71, -9.6f }, { 0x2C15E5F1, -8.9f },
	{ 0x850D3E43, -6.1f }, { 0xDBEFBB9C, -9.2f }, { 0xB54CDA26, 0.2f }, { 0x5B89F564, -7.1f },
	{ 0xB337FF2D, -4.7f }, { 0xF878208C, -0.9f }, { 0x248E067D, -8.5f }, { 0x0805A18D, -10.0f },
	{ 0x729F55D9, -9.2f }, { 0x5EE81EE6, -5.9f }, { 0x1BBCD880, -7.9f }, { 0x9A0DC3BF, -2.8f },
	{ 0xE3779B10, 2.7f }, { 0xE81F131B, 0.6f }, { 0x1FE68E72, 0.2f }, { 0x19A7FD87, 2.1f },
	{ 0x30BD5DFC, -9.8f }, { 0x98C47536, -8.3f }, { 0x26A2E176, -12.7f }, { 0x8BC99147, -14.4f },
	{ 0x035E2982, -5.1f }, { 0xFA8CFB85, -20.6f }, { 0x9D6BED41, -16.4f }, { 0x32D238F5, -17.6f },
	{ 0x76C90BCB, -16.6f }, { 0x4BFC7463, -17.6f }, { 0xE60A3822, -12.9f }, { 0x516F78DE, -10.1f },
	{ 0xA708A7AE, -9.5f }, { 0xA0CA16C3, -7.0f }, { 0xC0B0A535, -6.2f }, { 0x8BC99147, -9.3f },
};

}

#endif
