MiniDexed @VERSION@ patch editor
@UNDERLINE@

Edits whole MiniDexed performances in a web browser (Chrome, Edge or
Firefox), playing the Pi's own sound engine, then saves them as files to
copy to the Pi's SD card.

To open it, run serve.py with Python 3 (on Windows, double-clicking it
works if Python is installed):

    python3 serve.py

It opens the editor in the browser. Ctrl-C (or closing its window) stops
it. Any other web server works too: serve the site/ folder.

It plays from the computer keyboard, a MIDI keyboard (MIDI in: Chrome,
Edge or Firefox) or a MIDI file.

The editor's Help tab is its guide (also docs/patch_editor.md in the
release's other zips). The Pi loads the .json performance files it
exports from a performance bank, for example
SD:/performance/001_Bank/000010_My Pad.json.

The fonts are under the SIL Open Font Licence: Comfortaa
(site/fonts/Comfortaa.ttf, licence site/fonts/OFL.txt) and DSEG
(site/fonts/DSEG*.woff2, licence site/fonts/DSEG-LICENSE.txt).
MiniDexed is GPL-3.0.
