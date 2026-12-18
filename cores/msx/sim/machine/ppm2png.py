# SPDX-License-Identifier: GPL-3.0-or-later
"""PPM (P6) to PNG, standard library only: the frames tb_machine --ppm writes, to look at.   python3 -I ppm2png.py a.ppm [b.ppm ...]  (writes a.png next to it)"""
import sys, zlib, struct
def conv(src, dst):
    d = open(src,'rb').read()
    parts = d.split(b'\n', 3)
    w, h = map(int, parts[1].split()); pix = parts[3]
    raw = b''.join(b'\x00' + pix[y*w*3:(y+1)*w*3] for y in range(h))
    def chunk(t, c): return struct.pack('>I', len(c)) + t + c + struct.pack('>I', zlib.crc32(t+c) & 0xffffffff)
    png = b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0)) + chunk(b'IDAT', zlib.compress(raw, 6)) + chunk(b'IEND', b'')
    open(dst,'wb').write(png)
for s in sys.argv[1:]: conv(s, s[:-4]+'.png')
