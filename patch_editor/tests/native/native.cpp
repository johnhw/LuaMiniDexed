// native.cpp: the browser's C API (wasm/engine.cpp) as this computer runs it, for native.sh: a voice of a synth core
// played by TG 1, its samples written out, to be compared with the wasm's (cores.test.mjs).
//
// Usage: native < CASES > SAMPLES     words, of these commands:
//        call NAME N ARGUMENT...    a native of the core's (coreapi.h), with its N arguments: a number, "none" (0), a
//                                   text ("\"name"), or a list of numbers, "[ 3 1 2 3" (how many, then they). Its answer is kept
//        file NAME PATH             the file PATH, which the natives open as NAME
//        until NAME N ARGUMENT...   the same, over and over until it answers 1 or more
//        play COUNT VALUE...        a voice, COUNT parameters; "$": the answer of the last call. Chunks chunks of it are
//                                   written, left and right in turn, floats; the note goes up after half of them. Settle
//                                   chunks before it are not: a TG that has just been given its synth plays it from the next
#include "luaapi.h"
#include <stdio.h>
#include <stdlib.h>
#include <string>
#include <type_traits>
#include <vector>
#include <utility>

extern "C" {
int ed_init (unsigned nRate, unsigned nTGs, unsigned nPolyphony, unsigned nEngine);
unsigned ed_chunk_frames (void);
float *ed_render (void);
void ed_keydown (unsigned nTG, unsigned nNote, unsigned nVelocity);
void ed_keyup (unsigned nTG, unsigned nNote);
void ed_file (const char *pName, const uint8_t *pBytes, unsigned nBytes);
int ed_voice_params (unsigned nTG, const float *pValues, unsigned nCount);
}

static const unsigned Chunks = 200, Settle = 4, Note = 57;

struct TArgument
{
	double f = 0;
	std::vector<float> List;
	std::string Text;
	template <class T> T As (void) const
	{
		if constexpr (std::is_arithmetic_v<T>) return (T) f;
		else if constexpr (std::is_same_v<T, const float *>) return List.empty () ? 0 : List.data ();
		else if constexpr (std::is_same_v<T, const char *>) return Text.empty () ? 0 : Text.c_str ();
		else return 0;		// (a place to write to: none)
	}
};

static std::string Word (void)
{
	char Buffer[256];
	if (scanf ("%255s", Buffer) != 1) exit (1);
	return Buffer;
}
static TArgument Argument (void)
{
	TArgument a;
	const std::string s = Word ();
	if (s == "[") for (int n = atoi (Word ().c_str ()); n > 0; n--) a.List.push_back ((float) atof (Word ().c_str ()));
	else if (s[0] == '"') a.Text = s.substr (1);
	else if (s != "none") a.f = atof (s.c_str ());
	return a;
}

template <class R, class... A, size_t... I>
static double Call (R (*pFunction) (A...), const std::vector<TArgument> &rArguments, std::index_sequence<I...>)
{
	if (rArguments.size () != sizeof... (A)) exit (1);
	if constexpr (std::is_arithmetic_v<R>) return (double) pFunction (rArguments[I].template As<A> ()...);
	else
	{
		pFunction (rArguments[I].template As<A> ()...);
		return 0;
	}
}
template <class R, class... A> static double Call (R (*pFunction) (A...), const std::vector<TArgument> &rArguments)
{
	return Call (pFunction, rArguments, std::index_sequence_for<A...> ());
}
static double Native (const std::string &rName, const std::vector<TArgument> &rArguments)
{
#define TRY(type, name, params)	if (rName == #name) return Call (name, rArguments);
	CORE_FUNCTIONS (TRY)
	fprintf (stderr, "no native %s\n", rName.c_str ());
	exit (1);
}

int main (void)
{
	if (!ed_init (48000, 1, 16, 0)) return 1;
	double fAnswer = 0;
	char Buffer[16];
	while (scanf ("%15s", Buffer) == 1)
	{
		const std::string Command = Buffer;
		if (Command == "play")
		{
			std::vector<float> Values (atoi (Word ().c_str ()));
			for (float &f : Values)
			{
				const std::string s = Word ();
				f = s == "$" ? (float) fAnswer : (float) atof (s.c_str ());
			}
			if (!ed_voice_params (0, Values.data (), (unsigned) Values.size ())) return 1;
			for (unsigned i = 0; i < Settle; i++) ed_render ();
			for (unsigned i = 0; i < Chunks; i++)
			{
				if (i == 0) ed_keydown (0, Note, 100);
				if (i == Chunks / 2) ed_keyup (0, Note);
				fwrite (ed_render (), sizeof (float), 2 * ed_chunk_frames (), stdout);
			}
			continue;
		}
		const std::string Name = Word ();
		if (Command == "file")
		{
			static std::vector<uint8_t> Bytes;	// (one: it is read where it is)
			FILE *pFile = fopen (Word ().c_str (), "rb");
			if (pFile == 0) return 1;
			for (int c; (c = fgetc (pFile)) != EOF;) Bytes.push_back ((uint8_t) c);
			fclose (pFile);
			ed_file (Name.c_str (), Bytes.data (), (unsigned) Bytes.size ());
			continue;
		}
		std::vector<TArgument> Arguments (atoi (Word ().c_str ()));
		for (TArgument &r : Arguments) r = Argument ();
		if (Command == "call") fAnswer = Native (Name, Arguments);
		else while (Native (Name, Arguments) < 1) {}
	}
	return 0;
}
