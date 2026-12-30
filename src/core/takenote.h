//
// takenote.h
//
// MiniDexed - Dexed FM synthesizer for bare metal Raspberry Pi
// Copyright (C) 2026  The MiniDexed Team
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
// The note beside a recording that is being written: recording-unfinished.txt at the volume's root, which names the
// file. If the power goes, CTakeWriter::Mend finds the file by it at the next start.
//
#ifndef _takenote_h
#define _takenote_h

class CTakeNote
{
public:
	static const char Name[];
	static const int ErrorRoom = -7;		// (FR_DENIED: the volume is full)
	static const int ErrorUnmended = -107;		// one is there already, another recording's

	CTakeNote (void)			{ m_Path[0] = '\0'; }

	// On the volume of a path ("SD:/a/b.wav", "SD:"); false: it names none
	bool SetVolume (const char *pPath);
	const char *GetPath (void) const	{ return m_Path; }

	// It names pFile: 0, or an error (then there is none of this file's)
	int Make (const char *pFile);
	// FR_OK, also if there was none
	int Remove (void);

private:
	char m_Path[40];
};

#endif
