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
failed = [i for i, line in enumerate(lines) if line.endswith('[E]')]
# Every failing test name in one annotation, so none is lost to the per-step annotation limit.
names = list(dict.fromkeys(re.sub(r'^\d+:\d+ [+~-][^:]*: ', '', lines[i]) for i in failed))
emit('error', 'Failing tests (%d)' % len(names), '\n'.join(names), 2)
def brief(i):
    body = [x.strip()[:150] for x in lines[i + 1:i + 9] if x.strip() and not x.startswith('package:')]
    return re.sub(r'^\d+:\d+ [+~-][^:]*: \S*?test/', 'test/', lines[i])[:150] + ' => ' + ' | '.join(body[:5])
emit('error', 'Failure details', '\n'.join(dict.fromkeys(brief(i) for i in failed)), 5)
def cause(i):
    # The framework prints the real reason (Expected/Actual, overflow, exception) before the [E] line.
    start = next((j for j in range(i - 1, max(i - 80, -1), -1) if 'EXCEPTION CAUGHT' in lines[j]), None)
    if start is None:
        return ''
    body = [x.strip()[:160] for x in lines[start + 1:i] if x.strip() and not x.startswith(('package:', '#', '\u2550'))]
    return ' | '.join(body[:10])
emit('error', 'Failure causes', '\n'.join(dict.fromkeys(
    re.sub(r'^\d+:\d+ [+~-][^:]*: \S*?test/', 'test/', lines[i])[:110] + ' => ' + cause(i) for i in failed)), 5)
emit('error', 'Flutter failures', '\n=====\n'.join('\n'.join(lines[max(0, i - 2):i + 14]) for i in failed[:2]), 1)
for image in glob.glob('test/failures/*_testImage.png'):
    emit('notice', 'golden', base64.b64encode(open(image, 'rb').read()).decode())
