#!/usr/bin/env python3
"""Add a KERNEL32 import table to a PE produced from ELF objects by ld.

The assembly runtime keeps one 8-byte slot per Win32 function in a section
named .winimp (see rt_win.s), listed in winapi.txt in the same order.  This
script:
  * turns those slots into the FirstThunk array (OriginalFirstThunk = 0,
    so the loader uses FirstThunk itself for lookup, then overwrites it),
  * appends a .vimp section holding the import descriptor and IMAGE_IMPORT_BY_NAME
    entries, and points DataDirectory[1] at it.
"""
import struct
import sys
from pathlib import Path

u16 = lambda d, o: struct.unpack_from('<H', d, o)[0]
u32 = lambda d, o: struct.unpack_from('<I', d, o)[0]
def align(v, a):
    return (v + a - 1) // a * a

def parse(d):
    if d[:2] != b'MZ':
        sys.exit('pewrap: not MZ')
    pe = u32(d, 0x3C)
    if d[pe:pe + 4] != b'PE\0\0':
        sys.exit('pewrap: no PE signature')
    nsec = u16(d, pe + 6)
    optsz = u16(d, pe + 20)
    opt = pe + 24
    if u16(d, opt) != 0x20b:
        sys.exit('pewrap: not PE32+')
    sec_align = u32(d, opt + 32)
    file_align = u32(d, opt + 36)
    size_image = u32(d, opt + 56)
    dd = opt + 112
    secs = []
    st = opt + optsz
    for i in range(nsec):
        o = st + i * 40
        name = d[o:o + 8].rstrip(b'\0').decode('latin1')
        vs, va, rs, rp = struct.unpack_from('<IIII', d, o + 8)
        ch = u32(d, o + 36)
        secs.append(dict(hdr=o, name=name, vs=vs, va=va, rs=rs, rp=rp, ch=ch))
    return dict(pe=pe, opt=opt, dd=dd, secs=secs, sec_align=sec_align,
                file_align=file_align, size_image=size_image, optsz=optsz, nsec=nsec)

def main():
    if len(sys.argv) != 3:
        sys.exit('usage: pewrap.py <in.exe> <out.exe>')
    src, dst = map(Path, sys.argv[1:])
    names = (Path(__file__).with_name('winapi.txt')).read_text().split()
    d = bytearray(src.read_bytes())
    p = parse(d)

    win = next((s for s in p['secs'] if s['name'] == '.winimp'), None)
    if win is None:
        sys.exit('pewrap: no .winimp section')
    nslots = win['vs'] // 8
    if nslots != len(names):
        sys.exit(f'pewrap: .winimp has {nslots} slots, manifest has {len(names)}')

    # make sure the IAT is writable
    struct.pack_into('<I', d, win['hdr'] + 36, win['ch'] | 0x80000000)

    # keep every section ld emitted; the placeholder .idata is superseded
    secs = p['secs']
    nsec = len(secs)
    st = p['opt'] + p['optsz']
    va = align(p['size_image'], p['sec_align'])
    slot_va = win['va']

    # build .vimp content
    body = bytearray()
    desc_off = 0
    body += b'\0' * 40                      # descriptor + null terminator
    name_rva_off = len(body)
    body += b'KERNEL32.dll\0'               # filled in below
    names_rva = []
    for fn in names:
        names_rva.append(len(body))
        body += struct.pack('<H', 0) + fn.encode() + b'\0'
        if len(body) % 2:
            body += b'\0'
    name_rva = va + name_rva_off

    # descriptor: Name RVA, FirstThunk = slot array
    struct.pack_into('<I', body, 12, name_rva)
    struct.pack_into('<I', body, 16, slot_va)

    # fill the slots: each entry is an IMAGE_IMPORT_BY_NAME RVA
    for i, nrva in enumerate(names_rva):
        struct.pack_into('<Q', d, win['rp'] + i * 8, va + nrva)

    raw = align(len(d), p['file_align'])
    while len(d) < raw:
        d.append(0)
    body = bytes(body)
    rawsz = align(len(body), p['file_align'])
    d += body + b'\0' * (rawsz - len(body))

    # section header for .vimp (header space is still free at st + nsec*40)
    hdr = st + nsec * 40
    if hdr + 40 > 0x400 and hdr + 40 > min(s['rp'] for s in secs if s['rp']):
        sys.exit('pewrap: no room for another section header')
    d[hdr:hdr + 40] = b'.vimp\0\0\0' + struct.pack(
        '<IIIIIIHHI', align(len(body), p['sec_align']), va, rawsz, raw,
        0, 0, 0, 0, 0x40000040)

    struct.pack_into('<H', d, p['pe'] + 6, nsec + 1)
    size_image = align(va + len(body), p['sec_align'])
    struct.pack_into('<I', d, p['opt'] + 56, size_image)
    struct.pack_into('<II', d, p['dd'] + 8, va, 40)   # import directory

    dst.write_bytes(d)
    print(f'pewrap: {dst} imports={len(names)} iat@{slot_va:#x} idata@{va:#x}')

if __name__ == '__main__':
    main()
