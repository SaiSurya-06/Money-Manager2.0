"""Publishes test results as annotations, which are readable without signing in."""
import base64
import glob
import re
import sys

CHUNK = 3500  # GitHub truncates a message at about 4096 characters.


def emit(level, title, text, chunks=8):
    for start in range(0, min(len(text), CHUNK * chunks), CHUNK):
        part = text[start:start + CHUNK].replace('%', '%25').replace('\r', '').replace('\n', '%0A')
        print(f'::{level} title={title} {start // CHUNK + 1}::{part}')


lines = open(sys.argv[1], encoding='utf-8', errors='replace').read().split('\n')
summary = [line for line in lines if re.match(r'\d+:\d+ \+\d+', line)]
emit('notice', 'Flutter tests', summary[-1] if summary else 'no result line')
emit('notice', 'Ledger baseline', '\n'.join(line for line in lines if line.startswith('PERF ')), 1)
failures = ['\n'.join(lines[max(0, i - 45):i + 12]) for i, line in enumerate(lines) if line.endswith('[E]')]
emit('error', 'Flutter failures', '\n=====\n'.join(failures))
for image in glob.glob('test/failures/*_testImage.png'):
    emit('notice', 'golden', base64.b64encode(open(image, 'rb').read()).decode())
