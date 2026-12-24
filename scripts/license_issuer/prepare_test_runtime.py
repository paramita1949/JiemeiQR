#!/usr/bin/env python3
"""Prepare the pinned upstream Windows runtime for native CI tests."""
import hashlib
import os
from pathlib import Path
import sys
import urllib.request
import zipfile

if sys.platform != 'win32':
    raise SystemExit('Windows runtime only; Linux CI uses its system libsodium')
directory = Path(os.environ['RUNNER_TEMP']) / 'jiemei-verified-sodium'
directory.mkdir(parents=True, exist_ok=True)
archive = directory / 'libsodium.zip'
url = 'https://download.libsodium.org/libsodium/releases/libsodium-1.0.20-stable-msvc.zip'
with urllib.request.urlopen(url, timeout=90) as response:
    data = response.read(32 * 1024 * 1024 + 1)
if len(data) > 32 * 1024 * 1024 or hashlib.sha256(data).hexdigest() != 'ebaa204fdfcedc51dc1ee1bbd03c8d552a14b3372f87f94e44c71a8533f77df4':
    raise SystemExit('libsodium archive digest/size mismatch')
archive.write_bytes(data)
with zipfile.ZipFile(archive) as package:
    dll = package.read('libsodium/x64/Release/v143/dynamic/libsodium.dll')
if hashlib.sha256(dll).hexdigest() != 'bc857fdfeb05237142c611c9de0109f70f77380fadd759fd428b13d70de8e242':
    raise SystemExit('libsodium DLL digest mismatch')
target = directory / 'libsodium.dll'
target.write_bytes(dll)
with open(os.environ['GITHUB_ENV'], 'a', encoding='utf-8') as environment:
    environment.write(f'JIEMEI_TEST_SODIUM_DLL={target}\n')
print(f'Verified native test runtime: {target}')
