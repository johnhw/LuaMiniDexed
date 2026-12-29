# The host kernel's panel (tests/run-panel.sh; tests/hostkernel/panel.cpp): Ctrl-T, pauses, the menu knob
# turned right twice and clicked, a note from the keyboard (serial MIDI), a long press of the volume knob, Ctrl-T; then what the menu shows
wait 1500
....[C[C
..a............p
wait 4000
lua print("panel-check menu " .. table.concat({ require("menu").shown_text() }, "|"))
wait 6000
quit 0
