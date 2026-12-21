#!/usr/bin/env python3
# Draws the README's pin map: the 40-pin header with the pins this setup uses
# (an I2S DAC, serial MIDI, two encoders, I2C, SPI 0) and those left free.
# The pins must agree with the release's board preset,
# hwconfig/luaminidexed.lua (the README's settings), and with
# lua/config.lua's HardwarePins.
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
MW = 260                                  # the board's minimap, left of the table
TW = W + MW
a(f'<svg xmlns="http://www.w3.org/2000/svg" width="{TW}" height="{H}" viewBox="0 0 {TW} {H}" {font}>')
a(f'<title>MiniDexed: the Raspberry Pi GPIO header, with a DAC, MIDI, encoders, I2C and SPI</title>')
a(f'<rect width="{TW}" height="{H}" rx="10" fill="#fafaf7"/>')
a(f'<text x="{TW/2}" y="36" text-anchor="middle" font-size="21" font-weight="700" fill="#222">MiniDexed on the 40-pin GPIO header</text>')
a(f'<text x="{TW/2}" y="60" text-anchor="middle" font-size="13" fill="#555">Seen from above, the USB ports at the bottom: pin 1 (square) is at the top. GPIO numbers are BCM’s,</text>')
a(f'<text x="{TW/2}" y="77" text-anchor="middle" font-size="13" fill="#555">as the settings use them. An I2S DAC is fitted; the encoders’ pins avoid every display’s.</text>')
# The minimap: a Pi 4 (85 x 56 mm) turned so the USB ports are at the
# bottom; the header along its right edge, pin 1 at the top of the inner
# row; then lines from its header to the table's ends
s = 3.3                                   # px per mm
bx0 = 34; by0 = top + rows_h / 2 - 85 * s / 2   # the board's top left: centred on the table
bwid, bht = 56 * s, 85 * s
def mm(x, y): return bx0 + x * s, by0 + y * s
a(f'<text x="{bx0 + bwid/2}" y="{by0 - 44}" text-anchor="middle" font-size="13" font-weight="700" fill="#222">The board</text>')
a(f'<text x="{bx0 + bwid/2}" y="{by0 - 27}" text-anchor="middle" font-size="12" fill="#555">(a Pi 4; the others alike)</text>')
x, y = mm(9, -2.5)
a(f'<rect x="{x}" y="{y}" width="{11*s}" height="{4*s}" rx="2" fill="none" stroke="#777" stroke-dasharray="3 2"/>')
a(f'<text x="{x + 5.5*s}" y="{y - 6}" text-anchor="middle" font-size="11" fill="#666">SD card (below)</text>')
a(f'<rect x="{bx0}" y="{by0}" width="{bwid}" height="{bht}" rx="{3*s}" fill="#2f7d4f" stroke="#1d5233" stroke-width="1.5"/>')
for hx_, hy_ in ((3.5, 3.5), (52.5, 3.5), (3.5, 61.5), (52.5, 61.5)):
    x, y = mm(hx_, hy_)
    a(f'<circle cx="{x}" cy="{y}" r="{1.4*s}" fill="#fafaf7" stroke="#c9b26a" stroke-width="1.5"/>')
x, y = mm(18, 24)
a(f'<rect x="{x}" y="{y}" width="{15*s}" height="{15*s}" rx="2" fill="#9aa3a8" stroke="#6b7378"/>')
for px_, w_, h_, lab in ((2, 15, 18, 'USB'), (20, 15, 18, 'USB'), (38, 16, 21, 'Ethernet')):
    x, y = mm(px_, 85 - h_ + 3)
    a(f'<rect x="{x}" y="{y}" width="{w_*s}" height="{h_*s}" rx="2" fill="#c8ccd0" stroke="#888"/>')
    a(f'<text x="{x + w_*s/2}" y="{y + h_*s/2 + 4}" text-anchor="middle" font-size="10" fill="#333">{lab}</text>')
for py_, h_ in ((3.5 + 7.7 - 4.5, 9), (3.5 + 7.7 + 14.8 - 3.5, 7), (3.5 + 7.7 + 14.8 + 13.5 - 3.5, 7)):
    x, y = mm(-1.5, py_)
    a(f'<rect x="{x}" y="{y}" width="{7.5*s}" height="{h_*s}" rx="2" fill="#c8ccd0" stroke="#888"/>')
x, y = mm(-1.5, 3.5 + 7.7 + 14.8 + 13.5 + 7)
a(f'<rect x="{x}" y="{y}" width="{6*s}" height="{6*s}" rx="3" fill="#333"/>')
a(f'<text x="{bx0 - 8}" y="{by0 + 26*s}" text-anchor="middle" font-size="11" fill="#666" transform="rotate(-90 {bx0 - 8} {by0 + 26*s})">power, HDMI, audio</text>')
a(f'<text x="{bx0 + bwid/2}" y="{by0 + bht + 22}" text-anchor="middle" font-size="12" fill="#555">the USB ports</text>')
# the header: 2 x 20 at 2.54 mm, pin 1 at 8.1 mm from the top, rows at 1.1 and 3.6 mm in from the right edge
hx1, hy1 = mm(56 - 3.6 - 1.6, 8.1 - 1.6)
hw_, hh_ = (2.54 + 3.2) * s, (19 * 2.54 + 3.2) * s
a(f'<rect x="{hx1}" y="{hy1}" width="{hw_}" height="{hh_}" fill="#1f1f1f"/>')
for n in range(1, 41):
    row = (n - 1) // 2
    px_ = 56 - 3.6 + (0 if n % 2 else 2.54)
    x, y = mm(px_, 8.1 + row * 2.54)
    fill = C[P[n][1]][0]
    if n == 1:
        a(f'<rect x="{x - 0.95*s}" y="{y - 0.95*s}" width="{1.9*s}" height="{1.9*s}" fill="{fill}" stroke="#fff" stroke-width="0.8"/>')
    else:
        a(f'<circle cx="{x}" cy="{y}" r="{0.9*s}" fill="{fill}"/>')
x, y = mm(56 - 3.6, 8.1)
a(f'<text x="{x - 10}" y="{y + 4}" text-anchor="end" font-size="11" font-weight="700" fill="#fff">pin 1</text>')
# lines from the board's header to the table's top and bottom
t0, t1 = top - 8, top + rows_h + 8
a(f'<line x1="{hx1 + hw_}" y1="{hy1}" x2="{MW + lx - 24 - bw}" y2="{t0}" stroke="#888" stroke-width="1.2" stroke-dasharray="5 4"/>')
a(f'<line x1="{hx1 + hw_}" y1="{hy1 + hh_}" x2="{MW + lx - 24 - bw}" y2="{t1}" stroke="#888" stroke-width="1.2" stroke-dasharray="5 4"/>')
a(f'<g transform="translate({MW},0)">')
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
a('</g>')
a('</svg>')
open(sys.argv[1], 'w', encoding='utf-8').write('\n'.join(o) + '\n')
