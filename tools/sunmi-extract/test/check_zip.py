#!/usr/bin/env python3
"""Test: the zip made by the extractor holds exactly the expected files, byte for byte (by sha256)."""
import hashlib, json, sys, zipfile
z = zipfile.ZipFile(sys.argv[1]); exp = json.load(open(sys.argv[2]))
names = set(z.namelist()) - {'list.txt'}
bad = [k for k, v in exp.items() if k not in names or hashlib.sha256(z.read(k)).hexdigest() != v]
extra = sorted(n for n in names if n not in exp)
print('expected', len(exp), 'got', len(names), 'missing/wrong', bad, 'extra', extra)
sys.exit(1 if bad or extra else 0)
