//
// main.cpp
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program.  If not, see <http://www.gnu.org/licenses/>.
//
#include "bootmark.h"
#include "kernel.h"
#include "bootguard.h"
#include <circle/startup.h>

int main (void)
{
	CBootGuard::Install ();		// the watchdog, and a halt restarts the Pi
	BootMark ("main");
	// cannot return here because some destructors used in CKernel are not implemented

	// On the heap: CKernel is far bigger (the screen's cells) than the
	// 128 KB boot stack, and as a local it pushed the stack below
	// MEM_KERNEL_END, where xHCI refuses DMA buffers (a USB keyboard's LEDs)
	CKernel &Kernel = *new CKernel;
	if (!Kernel.Initialize ())
	{
		halt ();
		return EXIT_HALT;
	}
	
	CStdlibApp::TShutdownMode ShutdownMode = Kernel.Run ();

	Kernel.Cleanup ();

	switch (ShutdownMode)
	{
	case CStdlibApp::ShutdownReboot:
		reboot ();
		return EXIT_REBOOT;

	case CStdlibApp::ShutdownHalt:
	default:
		halt ();
		return EXIT_HALT;
	}
}
