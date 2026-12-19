#!/usr/bin/env python3
"""把 /tmp/delta.tar.gz 以 base64 分块写入仓库 src/，再由 CI 拼接还原。"""
import base64
import os
import sys

src = open('/tmp/delta.tar.gz', 'rb').read()
b64 = base64.b64encode(src).decode()
CHUNK = 5500
chunks = [b64[i:i + CHUNK] for i in range(0, len(b64), CHUNK)]
os.makedirs('/tmp/deltachunks', exist_ok=True)
for i, c in enumerate(chunks):
    with open(f'/tmp/deltachunks/d_{i:02d}', 'w') as f:
        f.write(c)
print(f'总长 {len(b64)}，切成 {len(chunks)} 块，最大 {max(len(c) for c in chunks)}B')
print('文件:', os.listdir('/tmp/deltachunks'))