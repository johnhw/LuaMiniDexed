#!/usr/bin/env python3
# Generates minidexed.ini test cases into OUTDIR (copied to SD:/test/config
# by qemu/make-sd.sh), which the "test config" console command loads with
# lua/config.lua (tests/lua/config.lua). Generated rather than stored, so
# that CRLF and binary cases survive git and the build clone sync.
#
# usage: gen-config-tests.py OUTDIR
import os, re, sys

out = sys.argv[1]
repo = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
os.makedirs(out, exist_ok=True)
for f in os.listdir(out):
    if f.endswith('.ini'):
        os.remove(os.path.join(out, f))

def write(name, data):
    if isinstance(data, str):
        data = data.encode('latin-1')
    with open(os.path.join(out, name), 'wb') as f:
        f.write(data)

# Every key the loader knows, taken from lua/config.lua: its settings
# table ({ "Key", "type", ... }) and the keys it reads itself (p:number,
# p:string, p:ip, thru_ports)
src = open(os.path.join(repo, 'src', 'lua', 'config.lua')).read()
table = re.findall(r'\{\s*"(\w+)",\s*"(number|bool|string|ip)"', src)
calls = re.findall(r'p:(number|string|ip)\("(\w+)"', src)
calls += [('string', k) for k in re.findall(r'thru_ports\(p, "(\w+)"\)', src)]
kinds = [(t, k) for k, t in table] + calls
keys = sorted(set(k for _, k in kinds))
ips = set(k for t, k in kinds if t == 'ip')
strings = set(k for t, k in kinds if t == 'string')

write('empty.ini', '')

# Every key set to a non-default value
lines = []
for i, k in enumerate(keys):
    if k in ips:
        lines.append('%s=10.%d.%d.%d' % (k, i, i * 3 % 256, 255 - i))
    elif k in strings:
        lines.append('%s=value_%d' % (k, i))
    else:
        lines.append('%s=%d' % (k, i * 7 + 3))
write('allkeys.ini', '\n'.join(lines) + '\n')

# Every key with an invalid or odd value
lines = []
for k in keys:
    if k in ips:
        lines.append('%s=1.2.3' % k)
    elif k in strings:
        lines.append('%s=' % k)
    else:
        lines.append('%s=12abc' % k)
write('invalid.ini', '\n'.join(lines) + '\n')

# Empty values read as 0 for numbers
write('emptyval.ini', ''.join('%s=\n' % k for k in keys if k not in ips and k not in strings)
      + 'SoundDevice\nNetworkIPAddress=\n')

write('numbers.ini', '''\
SampleRate=0xBB80
ChunkSize=0400
MIDIBaudRate=+31250
LCDColumns=-0
LCDRows=08
SPIBus=0x
SPIMode=0X3
SPIClockKHz=4294967295
MasterVolume=4294967296
DoubleClickTimeout=18446744073709551616
LongPressTimeout=-18446744073709551615
MIDIButtonCh=-1
EncoderPinClock=  7
EncoderPinData=7 7
ToneGenerators=16
Polyphony=33
''')

write('syntax.ini', '''\
# comment line
   # indented comment
SampleRate 44100
ChunkSize == 512
MIDIBaudRate =\t38400   
SoundDevice=i2s # not a comment
LCDColumns=20
LCDColumns=40
LCDRows=
ButtonActionBack=#click
NetworkHostname=  my-host.local  
\t\tMasterVolume=100
EngineType=2
EncoderResolution=half
MIDIThru=umidi1,ttyS1
MIDIThru2=,ttyS1
''')

# A tab inside or after a value is a syntax error
write('tabval.ini', 'SampleRate=44100\nMIDIBaudRate=38400\t\nChunkSize=64\n')
write('tabval2.ini', 'SampleRate=44100\nNetworkHostname=a\tb\nChunkSize=64\n')

write('thru.ini', '''\
MIDIThru=a,b,c
MIDIThru2=nocomma
EngineType=3
EncoderResolution=quarter
''')

write('thru2.ini', '''\
MIDIThru=a,
MIDIThru2=,
EngineType=7
EncoderResolution=Full
''')

write('ip.ini', '''\
NetworkIPAddress=192.168.1.10
NetworkSubnetMask=255.255.255.0
NetworkDefaultGateway=1..2.3
NetworkDNSServer=1.2.3.
NetworkSyslogServerIPAddress=256.1.1.1
UDPMIDIIPAddress=1.2.3.4.5
''')

write('ip2.ini', '''\
NetworkIPAddress=-1.2.3.4
NetworkSubnetMask=1.2.3.4x
NetworkDefaultGateway=.1.2.3
NetworkDNSServer=0x1.2.3.4
NetworkSyslogServerIPAddress= 1.2.3.4
UDPMIDIIPAddress=1.2.3.4 
''')

write('hdmi.ini', 'SoundDevice=hdmi\nQuadDAC8Chan=1\nToneGenerators=8\n')
write('quaddac.ini', 'SoundDevice=i2s\nQuadDAC8Chan=1\nUSBGadget=1\n')
write('chunk.ini', 'SoundDevice=hdmi\nChunkSize=128\n')

write('section.ini', '''\
SampleRate=44100
[extra]
SampleRate=22050
ChunkSize=64
''')

write('section2.ini', '''\
[only]
SampleRate=22050
''')

# A parse error keeps the properties read so far
write('error1.ini', 'SampleRate=44100\nChunkSize=512\nBad!Name=1\nLCDRows=4\n')

# A parse error after a section leaves that section selected
write('error2.ini', 'SampleRate=44100\n[sec]\nChunkSize=512\nLCDRows=4\n=5\nLCDColumns=40\n')

# Two section headers in a row are an error
write('error3.ini', 'SampleRate=44100\n[a]\n[b]\nChunkSize=64\n')

write('error4.ini', 'SampleRate=44100\n[]\nChunkSize=64\n')
write('error5.ini', 'SampleRate=44100\n[a b]\nChunkSize=64\n')

# Non-ASCII byte in a value
write('binary.ini', b'SampleRate=44100\nNetworkHostname=caf\xe9\nChunkSize=64\n')

# Names and values at and beyond the length limits
write('long.ini', 'NetworkHostname=' + 'x' * 498 + '\nSampleRate=44100\n')
write('toolong.ini', 'SampleRate=44100\nNetworkHostname=' + 'x' * 499 + '\nChunkSize=64\n')
write('longname.ini', 'A' * 98 + '=1\nSampleRate=44100\n' + 'B' * 99 + '=1\nChunkSize=64\n')

# CRLF line ends, no newline at the end of the file
write('crlf.ini', 'SampleRate=44100\r\nChunkSize=512\r\nNetworkHostname=crlf host \r\nLCDRows=4')
write('noeol.ini', 'SampleRate=44100\nNetworkHostname=last')
write('noeol2.ini', 'SampleRate=44100\nLCDRows')

print('Wrote %d test files to %s' % (len([f for f in os.listdir(out) if f.endswith('.ini')]), out))
