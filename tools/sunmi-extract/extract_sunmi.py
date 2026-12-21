#!/usr/bin/env python3
"""Pull the Sunmi payment-hardware service (and anything else Sunmi / pay related) out of a stock Toss Front
full eMMC backup, without the device and without root:  emmc.img -> GPT -> super (dynamic partitions, liblp)
-> system / system_ext / product / vendor / odm (ext4) -> files whose path matches Sunmi / pay keywords.

Read only. Pure Python 3 (no packages), runs on Windows or Linux.

    python extract_sunmi.py <emmc.img> <out.zip>

The zip holds the APKs, their native libraries and permission files, plus list.txt (every matching path).
It does not contain any user data, keys or the rest of the firmware.
"""
import io
import os
import re
import struct
import sys
import zipfile

SECTOR = 512
KEEP = re.compile(r'(sunmi|payhardware|pay_hardware|hardware_v3|paysdk|paylib|libbase|sp_|smartcard|nfc|emv|picc|rfcard)', re.I)
APP_DIRS = ('app/', 'priv-app/', 'framework/', 'lib/', 'lib64/', 'etc/permissions/', 'etc/', 'bin/', 'overlay/')
MAX_FILE = 200 * 1024 * 1024
MAX_TOTAL = 900 * 1024 * 1024


class Img:
    """A byte range of the backup file (a partition)."""
    def __init__(self, f, base, size):
        self.f, self.base, self.size = f, base, size

    def read(self, off, n):
        if off < 0 or off + n > self.size:
            raise ValueError('read past the end of the partition')
        self.f.seek(self.base + off)
        b = self.f.read(n)
        if len(b) != n:
            raise ValueError('short read')
        return b


# ── GPT ──
def gpt_partitions(f, total):
    for lba in (1,):
        f.seek(lba * SECTOR)
        h = f.read(92)
        if h[:8] != b'EFI PART':
            continue
        ent_lba, n, size = struct.unpack_from('<QII', h, 72)
        f.seek(ent_lba * SECTOR)
        table = f.read(n * size)
        parts = {}
        for i in range(n):
            e = table[i * size:(i + 1) * size]
            if e[:16] == bytes(16):
                continue
            first, last = struct.unpack_from('<QQ', e, 32)
            name = e[56:128].decode('utf-16-le', 'replace').split('\0')[0]
            if last >= first and (last + 1) * SECTOR <= total:
                parts[name] = (first * SECTOR, (last - first + 1) * SECTOR)
        return parts
    raise ValueError('GPT 가 없습니다 (eMMC 전체 백업이 아닙니다)')


# ── liblp (super) ──
def lp_partitions(img):
    geo = img.read(4096, 52)
    magic, _ssize = struct.unpack_from('<II', geo, 0)
    if magic != 0x616C4467:
        raise ValueError('super 에 LP 정보가 없습니다')
    meta_max, slots, lbs = struct.unpack_from('<III', geo, 40)
    hdr_at = 4096 + 4096 * 2                       # reserved + primary/backup geometry
    h = img.read(hdr_at, 256)
    if struct.unpack_from('<I', h, 0)[0] != 0x414C5030:
        raise ValueError('LP 머리말이 없습니다')
    hsize = struct.unpack_from('<I', h, 8)[0]
    tables_size = struct.unpack_from('<I', h, 44)[0]
    po, pn, pes, eo, en, ees = struct.unpack_from('<IIIIII', h, 80)
    t = img.read(hdr_at + hsize, tables_size)
    extents = []
    for i in range(en):
        num_sectors, ttype, tdata, _src = struct.unpack_from('<QIQI', t, eo + i * ees)
        extents.append((num_sectors, ttype, tdata))
    out = {}
    for i in range(pn):
        e = t[po + i * pes:po + (i + 1) * pes]
        name = e[:36].split(b'\0')[0].decode('ascii', 'replace')
        _attr, first, count, _grp = struct.unpack_from('<IIII', e, 36)
        out[name] = extents[first:first + count]
    return out


class Concat:
    """A logical partition made of linear extents inside super."""
    def __init__(self, img, extents):
        self.img, self.runs, pos = img, [], 0
        for n, ttype, tdata in extents:
            self.runs.append((pos, n * SECTOR, ttype, tdata * SECTOR))
            pos += n * SECTOR
        self.size = pos

    def read(self, off, n):
        out = bytearray()
        while n > 0:
            for start, length, ttype, phys in self.runs:
                if start <= off < start + length:
                    k = min(n, start + length - off)
                    out += bytes(k) if ttype == 1 else self.img.read(phys + off - start, k)
                    off += k; n -= k
                    break
            else:
                raise ValueError('read past the end of the logical partition')
        return bytes(out)


# ── ext4 (read only: extents, linear/htree dirs read as linear) ──
class Ext4:
    def __init__(self, dev):
        self.d = dev
        sb = dev.read(1024, 1024)
        if struct.unpack_from('<H', sb, 56)[0] != 0xEF53:
            raise ValueError('ext4 가 아닙니다')
        self.bs = 1024 << struct.unpack_from('<I', sb, 24)[0]
        self.ipg = struct.unpack_from('<I', sb, 40)[0]
        self.isize = struct.unpack_from('<H', sb, 88)[0] if struct.unpack_from('<I', sb, 76)[0] else 128
        incompat = struct.unpack_from('<I', sb, 96)[0]
        self.desc = struct.unpack_from('<H', sb, 254)[0] if incompat & 0x80 else 32
        if self.desc < 32:
            self.desc = 32
        first = struct.unpack_from('<I', sb, 20)[0]
        self.gdt = (first + 1) * self.bs
        self.cache = {}

    def blk(self, n, count=1):
        return self.d.read(n * self.bs, count * self.bs)

    def inode(self, ino):
        g, idx = divmod(ino - 1, self.ipg)
        gd = self.d.read(self.gdt + g * self.desc, self.desc)
        table = struct.unpack_from('<I', gd, 8)[0] | ((struct.unpack_from('<I', gd, 0x28)[0] << 32) if self.desc >= 64 else 0)
        return self.d.read(table * self.bs + idx * self.isize, self.isize)

    def runs(self, ino_bytes):
        flags = struct.unpack_from('<I', ino_bytes, 32)[0]
        iblock = ino_bytes[40:100]
        if flags & 0x10000000:                      # inline data
            return None
        if not flags & 0x80000:                     # old block map: only direct blocks (enough for small files)
            return [(i, b, 1) for i, b in enumerate(struct.unpack_from('<12I', iblock)) if b]
        out = []

        def walk(node):
            magic, entries, _max, depth = struct.unpack_from('<HHHH', node, 0)
            if magic != 0xF30A:
                return
            for i in range(entries):
                e = node[12 + i * 12:24 + i * 12]
                if depth == 0:
                    lblk, ln, hi, lo = struct.unpack('<IHHI', e)
                    if ln > 32768:
                        ln -= 32768                 # unwritten extent: reads as zeros, keep length
                    out.append((lblk, (hi << 32) | lo, ln))
                else:
                    lblk, lo, hi, _ = struct.unpack('<IIHH', e)
                    walk(self.blk((hi << 32) | lo))
        walk(iblock)
        return out

    def data(self, ino, limit=None):
        ib = self.inode(ino)
        size = struct.unpack_from('<I', ib, 4)[0] | (struct.unpack_from('<I', ib, 108)[0] << 32)
        if limit and size > limit:
            return None, size
        rs = self.runs(ib)
        if rs is None:
            return ib[40:40 + min(size, 60)], size
        buf = bytearray(size)
        for lblk, pblk, ln in rs:
            off = lblk * self.bs
            if off >= size:
                continue
            chunk = self.blk(pblk, ln)
            buf[off:off + len(chunk)] = chunk[:max(0, size - off)]
        return bytes(buf[:size]), size

    def mode(self, ino):
        return struct.unpack_from('<H', self.inode(ino), 0)[0] & 0xF000

    def listdir(self, ino):
        raw, _ = self.data(ino)
        i, out = 0, []
        while raw and i + 8 <= len(raw):
            child, rec, nlen, ftype = struct.unpack_from('<IHBB', raw, i)
            if rec < 8:
                i = (i // self.bs + 1) * self.bs     # damaged / htree tail: next block
                continue
            name = raw[i + 8:i + 8 + nlen].decode('utf-8', 'replace')
            if child and name not in ('.', '..'):
                out.append((name, child, ftype))
            i += rec
        return out

    def walk(self, ino=2, path=''):
        for name, child, ftype in self.listdir(ino):
            p = path + '/' + name
            if ftype == 2 or (ftype == 0 and self.mode(child) == 0x4000):
                yield from self.walk(child, p)
            elif ftype in (1, 0):
                yield p, child


def main():
    if len(sys.argv) != 3:
        print(__doc__)
        return 2
    src, dst = sys.argv[1], sys.argv[2]
    total = os.path.getsize(src)
    print('백업 파일:', src, '(%.1f GB)' % (total / 1e9))
    found, kept = [], 0
    with open(src, 'rb') as f, zipfile.ZipFile(dst + '.part', 'w', zipfile.ZIP_DEFLATED) as z:
        gpt = gpt_partitions(f, total)
        print('GPT 파티션:', ', '.join(sorted(gpt)))
        devs = {}
        if 'super' in gpt:
            sup = Img(f, *gpt['super'])
            for name, ext in lp_partitions(sup).items():
                if ext:
                    devs[name] = Concat(sup, ext)
        for name in ('system', 'system_a', 'vendor', 'vendor_a', 'odm', 'odm_a', 'product', 'product_a', 'oem'):
            if name in gpt and name not in devs:
                devs[name] = Img(f, *gpt[name])
        for name in sorted(devs):
            if not re.match(r'^(system|system_ext|product|vendor|odm|oem)(_[ab])?$', name):
                continue
            try:
                fs = Ext4(devs[name])
            except Exception as e:
                print('  %s: 건너뜀 (%s)' % (name, e))
                continue
            n = 0
            print('  %s 살펴보는 중...' % name, flush=True)
            for path, ino in fs.walk():
                if not KEEP.search(path) or not any(d in path for d in APP_DIRS):
                    continue
                found.append('%s:%s' % (name, path))
                data, size = fs.data(ino, MAX_FILE)
                if data is None or kept + size > MAX_TOTAL:
                    found[-1] += '  (크기 %d — 넣지 않음)' % size
                    continue
                z.writestr(name + path, data)
                kept += size; n += 1
            print('  %s: %d개 파일' % (name, n))
        z.writestr('list.txt', '\n'.join(found) + '\n')
    os.replace(dst + '.part', dst)
    print('완료: %s  (파일 %d개, %.1f MB)' % (dst, len(found), kept / 1e6))
    return 0 if found else 1


if __name__ == '__main__':
    sys.exit(main())
