MiniDexed @VERSION@ patch editor
@UNDERLINE@

Edits whole MiniDexed performances in a web browser (Chrome, Edge or
Firefox), playing the Pi's own sound engine, then saves them as files to
copy to the Pi's SD card.

Open minidexed-editor.html in Chrome or Edge. That one file is the whole
editor: nothing else is needed. Its Live page is minidexed-live.html (keep
the two in one folder).

The folder site/ is the same editor in its separate files, for a web server
of your own. serve.py (Python 3) is a small one, which opens it in the browser:

    python3 serve.py

It plays from the computer keyboard, a MIDI keyboard (MIDI in: Chrome,
Edge or Firefox) or a MIDI file.

The editor's Help tab is its guide (also docs/patch_editor.md in the
release's other zips). The Pi loads the .json performance files it
exports from a performance bank, for example
SD:/performance/001_Bank/000010_My Pad.json.

The fonts (Comfortaa and Inter, in site/fonts) are under the SIL Open Font
Licence (OFL.txt and Inter-OFL.txt there). MiniDexed is GPL-3.0.
