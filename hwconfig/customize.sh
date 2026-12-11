#!/bin/sh

# This script creates a settings file, minidexed_NAME.lua, for each
# *.override file, to provide customized configurations for well-known
# hardware: the default settings (src/config/minidexed.lua) with the override's
# values. The overrides name the settings as the minidexed.ini of older
# versions did; tools/ini2lua.py applies them.

for file in *.override; do
    name=minidexed_$(echo "$file" | sed 's/\.override$//').lua
    set --

    # Configure genxnoise_desktop_module as USB gadget (as intended by the manufacturer)
    case "$file" in
      *genxnoise_desktop_module*)
        set -- --set USBGadget=1
        ;;
    esac

    python3 ../tools/ini2lua.py config --defaults --set-file "$file" "$@" -o "$name"

    case "$file" in
      *genxnoise_desktop_module*)
        {
            echo ""
            echo "-- CAUTION: To prevent hardware damage, DO NOT use the port labeled 'PWR'"
            echo "-- (the microUSB port near the edge of the device) when usb.gadget is true!"
            echo "-- You need to disable usb.gadget if you would like to use that port!"
            echo "-- See https://github.com/probonopd/MiniDexed/wiki/Hardware#usb-gadget-mode for more information"
        } >> "$name"
        ;;
    esac

    echo "Created $name"
done
