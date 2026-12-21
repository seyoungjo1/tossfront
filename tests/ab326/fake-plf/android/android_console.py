"""Fake android_console.py for tests: answers SHELL scripts like the USB diagnostic console would.
FAKE_GSF = content | db | none | down (console not answering)."""
import os
import sys

args = sys.argv[1:]
script = open(args[args.index('--script') + 1], encoding='utf-8').read() if '--script' in args else ''
mode = os.environ.get('FAKE_GSF', 'content')
with open(os.environ['FAKE_LOG'], 'a') as log:
    log.write('console %s %s\n' % (args[args.index('--model') + 1], 'refresh' if 'pm clear' in script else 'gsf'))
if mode == 'down':
    print('RuntimeError: Expected exactly one matching Android diagnostic device', file=sys.stderr)
    sys.exit(1)
if 'pm clear com.android.vending' in script:
    print('Success\nPLAY_CLEARED')
    sys.exit(0)
print('GSF_TRY_CONTENT')
if mode == 'content':
    print('Row: 0 name=android_id, value=4384541193911539105')
else:
    print('No result found.')
if mode == 'db':
    print('GSF_TRY_DB /data/user/0/com.google.android.gsf/databases/gservices.db')
    print('android_id4384541193911539105')
print('GSF_DONE')
