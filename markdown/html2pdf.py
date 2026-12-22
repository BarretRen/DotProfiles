#!/usr/bin/env python3
# html2pdf.py — 用系统 Edge 把 HTML 转成带书签的 PDF（CDP generateDocumentOutline）
# 依赖: pip install websockets
# 用法: python html2pdf.py <input.html> <output.pdf> [-nobg]
import asyncio
import base64
import json
import subprocess
import sys
import tempfile
import urllib.request
from pathlib import Path

import websockets


async def main():
    if len(sys.argv) < 3:
        print('用法: python html2pdf.py <input.html> <output.pdf> [-nobg]（-nobg 不打印背景）')
        sys.exit(1)
    in_file, out_file = sys.argv[1], sys.argv[2]
    bg = '-nobg' not in sys.argv[3:]
    port = 9333

    edge = next((p for p in [
        Path(r'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe'),
        Path(r'C:\Program Files\Microsoft\Edge\Application\msedge.exe'),
    ] if p.exists()), None)
    if not edge:
        raise RuntimeError('未找到 Edge')

    proc = subprocess.Popen([str(edge), '--headless=new', f'--remote-debugging-port={port}',
                             '--no-first-run', rf'--user-data-dir={tempfile.gettempdir()}\edge-cdp',
                             'about:blank'])
    try:
        page = None
        for _ in range(50):  # 等调试端口就绪
            try:
                page = next(t for t in json.load(urllib.request.urlopen(
                    f'http://127.0.0.1:{port}/json/list')) if t['type'] == 'page')
                break
            except Exception:
                await asyncio.sleep(0.2)
        if not page:
            raise RuntimeError('无法连接 Edge 调试端口')

        async with websockets.connect(page['webSocketDebuggerUrl'], max_size=None) as ws:
            mid = 0

            async def send(method, params=None):
                nonlocal mid
                mid += 1
                await ws.send(json.dumps({'id': mid, 'method': method, 'params': params or {}}))
                while True:  # 跳过事件消息，等到自己的响应
                    m = json.loads(await ws.recv())
                    if m.get('id') == mid:
                        return m

            async def wait_event(name):
                while True:
                    m = json.loads(await ws.recv())
                    if m.get('method') == name:
                        return

            await send('Page.enable')
            await send('Page.navigate',
                       {'url': 'file:///' + str(Path(in_file).resolve()).replace('\\', '/')})
            await wait_event('Page.loadEventFired')
            await asyncio.sleep(2)  # 公式/图片渲染等待，可按需调大

            r = await send('Page.printToPDF', {
                'printBackground': bg,
                'generateDocumentOutline': True,   # 生成书签
                'paperWidth': 8.27, 'paperHeight': 11.69})  # A4，单位英寸
            Path(out_file).write_bytes(base64.b64decode(r['result']['data']))
            print('已生成', out_file)
    finally:
        proc.kill()


if __name__ == '__main__':
    asyncio.run(main())
