"""Publish only customer-facing release notes, never development changelogs."""
import argparse
from pathlib import Path
import re

def release_notes(platform, version, source=None):
    source = source or Path(__file__).resolve().parents[1] / 'RELEASE_NOTES.md'
    text = Path(source).read_text(encoding='utf-8')
    title = platform + ' ' + version
    match = re.search(r'^## ' + re.escape(title) + r'\s*\n(.*?)(?=^## |\Z)', text, re.M | re.S)
    if not match:
        raise ValueError('Missing customer release notes: ' + title)
    body = match[1].strip()
    if not body or len(body) > 800:
        raise ValueError('Release notes must be brief and customer-facing')
    if re.search(r'(?i)SHA256|COMMIT|BUILD INFORMATION|WORKFLOW|STDOUT|STDERR|WIDGET|SQLITE|\bDPI\b|哈希|静态分析|测试|字节|代码字段|工程日志|UI/UX Pro Max', body):
        raise ValueError('Engineering details are not allowed in customer release notes')
    return body + '\n'

if __name__ == '__main__':
    p = argparse.ArgumentParser()
    p.add_argument('platform', choices=['Windows', 'Android'])
    p.add_argument('version')
    p.add_argument('--out', required=True)
    args = p.parse_args()
    Path(args.out).write_text(release_notes(args.platform, args.version), encoding='utf-8')
