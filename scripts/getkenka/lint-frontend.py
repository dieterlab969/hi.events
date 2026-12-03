import json
import re
import subprocess
import sys


def git(*args):
    return subprocess.check_output(['git', *args], text=True)


base = sys.argv[1]
if not base or base == '0' * 40:
    base = git('hash-object', '-t', 'tree', '/dev/null').strip()

paths = [
    path for path in git('diff', '--name-only', '-z', '--diff-filter=ACMRT', base, 'HEAD', '--', 'frontend/src').split('\0')
    if path.endswith(('.ts', '.tsx'))
]
if not paths:
    sys.exit(0)

result = subprocess.run(
    ['node_modules/.bin/eslint', '--format', 'json', '--rule', 'lingui/no-unlocalized-strings: off', '--',
     *(path.removeprefix('frontend/') for path in paths)],
    cwd='frontend', capture_output=True, text=True,
)
if result.returncode > 1:
    sys.stderr.write(result.stderr)
    sys.exit(result.returncode)

failed = False
for file in json.loads(result.stdout):
    path = 'frontend/' + file['filePath'].rsplit('/frontend/', 1)[1]
    diff = git('diff', '--no-ext-diff', '--unified=0', base, 'HEAD', '--', path)
    ranges = [
        (int(start), int(start) + (int(count) if count else 1))
        for start, count in re.findall(r'^@@ .* \+(\d+)(?:,(\d+))? @@', diff, re.MULTILINE)
    ]
    for message in file['messages']:
        line = message.get('line', 0)
        last_line = message.get('endLine', line)
        if message.get('fatal') or any(line < end and last_line >= start for start, end in ranges):
            print(f"{path}:{line}: {message['message']} ({message.get('ruleId') or 'eslint'})")
            failed = True

sys.exit(int(failed))
