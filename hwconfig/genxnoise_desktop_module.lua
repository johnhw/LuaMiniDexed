-- genXnoise desktop module
-- https://www.genxnoise.com/product-page/minidexed-midi-tone-module
--
-- A board preset (lua/config.lua): board = "genxnoise_desktop_module" in minidexed.lua sets
-- these, and minidexed.lua's own settings change any of them.

sound.device = "i2s"
display.type = "ssd1306"
usb.gadget = true

-- CAUTION: To prevent hardware damage, DO NOT use the port labeled 'PWR'
-- (the microUSB port near the edge of the device) when usb.gadget is true!
-- You need to set usb.gadget = false if you would like to use that port!
-- See https://github.com/probonopd/MiniDexed/wiki/Hardware#usb-gadget-mode for more information
