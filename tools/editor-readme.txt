MiniDexed @VERSION@ patch editor
@UNDERLINE@

Open minidexed-editor.html in Chrome or Edge. Click inside the
page to enable sound, then play with the Z row of your keyboard. The
editor plays and edits whole LuaMiniDexed performances on your computer.

Use Export to keep a JSON copy or Pi over MIDI to send the performance
to a connected instrument. Use minidexed-live.html to edit the sound
already playing on a Pi. Keep both HTML files in the same folder.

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
