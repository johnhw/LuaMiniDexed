#!/usr/bin/env python3
# Draws the README's pin map: the 40-pin header with the pins this setup uses
# (an I2S DAC, serial MIDI, two encoders, I2C, SPI 0) and those left free.
# The pins must agree with the README's settings and with lua/config.lua's
# HardwarePins.
#
# Usage: python3 tools/gpio-pinmap.py docs/images/gpio-pinmap.svg
import sys
from xml.sax.saxutils import escape as esc
C = {  # category: (fill, text, legend)
 'p33': ('#f4a259', '#222', '3.3 V'),
 'p5':  ('#d64545', '#fff', '5 V'),
 'gnd': ('#3a3a3a', '#fff', 'Ground'),
 'i2c': ('#4a86d0', '#fff', 'I2C: the DAC’s control, an I2C LCD or OLED'),
 'uart':('#8a5cc0', '#fff', 'Serial MIDI (UART)'),
 'i2s': ('#3a9a5c', '#fff', 'I2S: the DAC’s audio'),
 'spi': ('#d9679f', '#fff', 'SPI 0: an ST7789 display'),
 'enc': ('#f0c43c', '#222', 'Rotary encoders (KY-040)'),
 'free':('#ffffff', '#1d6b3a', 'Free: an LED or a button'),
 'res': ('#d6d6d6', '#555', 'Reserved (the HAT ID EEPROM)'),
}
P = {
 1:('3V3','p33','3.3 V: encoders’ +'), 2:('5V','p5','5 V'),
 3:('GPIO2','i2c','I2C SDA'), 4:('5V','p5','5 V'),
 5:('GPIO3','i2c','I2C SCL'), 6:('GND','gnd','Ground'),
 7:('GPIO4','free','free'), 8:('GPIO14','uart','MIDI OUT (TXD)'),
 9:('GND','gnd','Ground'), 10:('GPIO15','uart','MIDI IN (RXD)'),
 11:('GPIO17','free','free'), 12:('GPIO18','i2s','DAC BCK'),
 13:('GPIO27','free','free'), 14:('GND','gnd','Ground'),
 15:('GPIO22','free','free'), 16:('GPIO23','free','free'),
 17:('3V3','p33','3.3 V'), 18:('GPIO24','free','free'),
 19:('GPIO10','spi','SPI MOSI: display SDA'), 20:('GND','gnd','Ground'),
 21:('GPIO9','spi','display D/C'), 22:('GPIO25','spi','display RESET'),
 23:('GPIO11','spi','SPI SCLK: display SCL'), 24:('GPIO8','spi','SPI CE0: display CS'),
 25:('GND','gnd','Ground'), 26:('GPIO7','spi','SPI CE1'),
 27:('GPIO0','res','HAT ID: do not use'), 28:('GPIO1','res','HAT ID: do not use'),
 29:('GPIO5','enc','Encoder 1 (menu) CLK'), 30:('GND','gnd','Ground'),
 31:('GPIO6','enc','Encoder 1 (menu) DT'), 32:('GPIO12','enc','Encoder 2 (volume) CLK'),
 33:('GPIO13','enc','Encoder 1 (menu) SW'), 34:('GND','gnd','Ground'),
 35:('GPIO19','i2s','DAC LRCK'), 36:('GPIO16','enc','Encoder 2 (volume) DT'),
 37:('GPIO26','enc','Encoder 2 (volume) SW'), 38:('GPIO20','i2s','I2S in (kept for the DAC)'),
 39:('GND','gnd','Ground'), 40:('GPIO21','i2s','DAC DATA (DIN)'),
}
W = 860; top = 96; rh = 27; bw = 330
hx = W/2; lx = hx - 20; rx = hx + 20      # pin centres
o = []
a = o.append
font = "font-family=\"'DejaVu Sans', 'Segoe UI', Helvetica, Arial, sans-serif\""
mono = "font-family=\"'DejaVu Sans Mono', Consolas, Menlo, monospace\""
rows_h = 20 * rh
leg_y = top + rows_h + 34
notes = [
 'Encoders: + to 3.3 V (never 5 V), GND to ground. The Pi pulls CLK, DT and SW up itself.',
 'Buttons: from the pin to ground. LEDs: pin → 330 Ω → LED → ground.',
 'MIDI IN: through an optocoupler (6N138, H11L1) to RXD. MIDI OUT: TXD, with 3.3 V MIDI’s resistors.',
 'One display at a time: on I2C (an HD44780 backpack, an SSD1306) or on SPI (an ST7789).',
 'An HD44780 wired straight to the pins takes GPIO 4, 17 and 22-25 instead of I2C.',
]
H = leg_y + 5 * 24 + 22 + len(notes) * 20 + 24
a(f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}" {font}>')
a(f'<title>MiniDexed: the Raspberry Pi GPIO header, with a DAC, MIDI, encoders, I2C and SPI</title>')
a(f'<rect width="{W}" height="{H}" rx="10" fill="#fafaf7"/>')
a(f'<text x="{hx}" y="36" text-anchor="middle" font-size="21" font-weight="700" fill="#222">MiniDexed on the 40-pin GPIO header</text>')
a(f'<text x="{hx}" y="60" text-anchor="middle" font-size="13" fill="#555">Seen from above, the USB ports at the bottom: pin 1 (square) is at the top. GPIO numbers are BCM’s,</text>')
a(f'<text x="{hx}" y="77" text-anchor="middle" font-size="13" fill="#555">as the settings use them. An I2S DAC is fitted; the encoders’ pins avoid every display’s.</text>')
# header body
a(f'<rect x="{lx-19}" y="{top-8}" width="{rx-lx+38}" height="{rows_h+16}" rx="6" fill="#1f1f1f"/>')
for n in range(1, 41):
    row = (n - 1) // 2; left = n % 2 == 1
    cy = top + row * rh + rh/2
    name, cat, label = P[n]
    fill, tc, _ = C[cat]
    cx = lx if left else rx
    # label box
    bx = cx - 24 - bw if left else cx + 24
    dash = ' stroke="#3a9a5c" stroke-width="1.5" stroke-dasharray="4 3"' if cat == 'free' else ''
    a(f'<rect x="{bx}" y="{cy-11}" width="{bw}" height="22" rx="4" fill="{fill}"{dash}/>')
    # connector line
    x1, x2 = (bx + bw, cx - 10) if left else (cx + 10, bx)
    a(f'<line x1="{x1}" y1="{cy}" x2="{x2}" y2="{cy}" stroke="#999" stroke-width="1.5"/>')
    if cat == 'free': label = 'free: LED or button'
    pin_is_gpio = name.startswith('GPIO')
    if left:
        a(f'<text x="{bx+10}" y="{cy+4.5}" font-size="13" fill="{tc}">{esc(label)}</text>')
        a(f'<text x="{bx+bw-10}" y="{cy+4.5}" text-anchor="end" font-size="13" font-weight="700" fill="{tc}" {mono}>{name}</text>')
    else:
        a(f'<text x="{bx+10}" y="{cy+4.5}" font-size="13" font-weight="700" fill="{tc}" {mono}>{name}</text>')
        a(f'<text x="{bx+bw-10}" y="{cy+4.5}" text-anchor="end" font-size="13" fill="{tc}">{esc(label)}</text>')
    pf = fill if cat != 'free' else '#ffffff'
    if n == 1:
        a(f'<rect x="{cx-9}" y="{cy-9}" width="18" height="18" fill="{pf}" stroke="#fff" stroke-width="1"/>')
    else:
        a(f'<circle cx="{cx}" cy="{cy}" r="9.5" fill="{pf}" stroke="#fff" stroke-width="1"/>')
    a(f'<text x="{cx}" y="{cy+3.5}" text-anchor="middle" font-size="10" font-weight="700" fill="{"#1d6b3a" if cat=="free" else tc}">{n}</text>')
# legend: two columns
items = list(C.values())
a(f'<text x="40" y="{leg_y}" font-size="14" font-weight="700" fill="#222">Key</text>')
for i, (fill, tc, text) in enumerate(items):
    col = i % 2; r = i // 2
    x = 40 + col * 410; y = leg_y + 14 + r * 24
    dash = ' stroke="#3a9a5c" stroke-width="1.5" stroke-dasharray="4 3"' if fill == '#ffffff' else ''
    a(f'<rect x="{x}" y="{y}" width="26" height="16" rx="3" fill="{fill}"{dash}/>')
    a(f'<text x="{x+36}" y="{y+12.5}" font-size="13" fill="#333">{esc(text)}</text>')
ny = leg_y + 14 + 5 * 24 + 22
a(f'<text x="40" y="{ny}" font-size="14" font-weight="700" fill="#222">Wiring</text>')
for i, t in enumerate(notes):
    a(f'<text x="40" y="{ny + 22 + i*20}" font-size="13" fill="#333">• {esc(t)}</text>')
a('</svg>')
open(sys.argv[1], 'w', encoding='utf-8').write('\n'.join(o) + '\n')
