#!/usr/bin/env python3
"""Test fixture: a small fake Toss Front eMMC backup with the same layout as the real one
(GPT -> super with liblp metadata -> system_a (two extents) + vendor_a, ext4). Needs mkfs.ext4 (Linux).
    python3 make_fake_backup.py <out_dir>    -> <out_dir>/emmc.img and <out_dir>/expected.json (sha256 of the files the extractor must find)
"""
import hashlib, json, os, struct, subprocess, sys

out = sys.argv[1]
os.makedirs(out, exist_ok=True)
tree = os.path.join(out, 'tree')
files = {
    'sys/system/priv-app/SunmiPayHardwareService/SunmiPayHardwareService.apk': 3_000_000,
    'sys/system/priv-app/SunmiPayHardwareService/lib/arm64/libbase.so': 120_000,
    'sys/system/etc/permissions/privapp-permissions-sunmi.xml': 300,
    'sys/system/app/Calculator/Calculator.apk': 50_000,
    'ven/lib64/libsunmi_sp.so': 70_000,
}
expect = {}
for rel, n in files.items():
    p = os.path.join(tree, rel); os.makedirs(os.path.dirname(p), exist_ok=True)
    data = hashlib.sha256(rel.encode()).digest() * (n // 32 + 1)
    open(p, 'wb').write(data[:n])
    if 'Calculator' not in rel:
        key = ('system_a' + rel[3:]) if rel.startswith('sys/') else ('vendor_a/' + rel[4:])
        expect[key] = hashlib.sha256(data[:n]).hexdigest()
for i in range(300):
    open(os.path.join(tree, 'sys/system/etc/f%d.txt' % i), 'w').write('x')
for name, d, size in (('system.img', 'sys', '40M'), ('vendor.img', 'ven', '8M')):
    subprocess.run(['mkfs.ext4', '-q', '-b', '4096', '-O', '^has_journal', '-d', os.path.join(tree, d), os.path.join(out, name), size], check=True)
sysimg = open(os.path.join(out, 'system.img'), 'rb').read(); venimg = open(os.path.join(out, 'vendor.img'), 'rb').read()
S = 512; data_off = 1 << 20; half = len(sysimg) // 2
sys1_at = data_off; ven_at = sys1_at + half; sys2_at = ven_at + len(venimg)
sup = bytearray(sys2_at + (len(sysimg) - half) + (1 << 20))
sup[sys1_at:sys1_at + half] = sysimg[:half]; sup[ven_at:ven_at + len(venimg)] = venimg; sup[sys2_at:sys2_at + len(sysimg) - half] = sysimg[half:]
geo = struct.pack('<II32sIII', 0x616C4467, 52, bytes(32), 65536, 2, 4096)
sup[4096:4096 + len(geo)] = geo; sup[8192:8192 + len(geo)] = geo
parts = [(b'system_a', 0, 2), (b'vendor_a', 2, 1), (b'product_a', 3, 0)]
ext = [(half // S, 0, sys1_at // S, 0), ((len(sysimg) - half) // S, 0, sys2_at // S, 0), (len(venimg) // S, 0, ven_at // S, 0)]
pt = b''.join(n.ljust(36, b'\0') + struct.pack('<IIII', 0, f, c, 0) for n, f, c in parts)
et = b''.join(struct.pack('<QIQI', *e) for e in ext)
tables = pt + et; hsize = 128
h = struct.pack('<IHHI32sI32s', 0x414C5030, 10, 0, hsize, bytes(32), len(tables), bytes(32))
h += struct.pack('<IIIIIIIIIIII', 0, len(parts), 52, len(pt), len(ext), 24, 0, 0, 48, 0, 0, 64)
sup[12288:12288 + hsize] = h.ljust(hsize, b'\0'); sup[12288 + hsize:12288 + hsize + len(tables)] = tables
first = 2048
disk = bytearray(first * S + len(sup) + 4096 * S)
disk[first * S:first * S + len(sup)] = sup
def ent(name, f, l): return b'\x11' * 16 + b'\x22' * 16 + struct.pack('<QQQ', f, l, 0) + name.encode('utf-16-le').ljust(72, b'\0')
entries = (ent('misc', 64, 127) + ent('super', first, first + len(sup) // S - 1)).ljust(128 * 128, b'\0')
hdr = b'EFI PART' + struct.pack('<IIIIQQQQ16sQII', 0x10000, 92, 0, 0, 1, 0, 34, 0, bytes(16), 2, 128, 128)
disk[S:S + len(hdr)] = hdr; disk[2 * S:2 * S + len(entries)] = entries
open(os.path.join(out, 'emmc.img'), 'wb').write(disk)
json.dump(expect, open(os.path.join(out, 'expected.json'), 'w'), indent=1)
print('fake backup:', os.path.join(out, 'emmc.img'), len(disk))
