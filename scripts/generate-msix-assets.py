"""Generate Microsoft Store MSIX visual assets from assets/branding/app-icon-dark.svg.

Uses headless Chrome via CDP (stdlib-only WebSocket client) to produce crisp,
properly qualified PNGs without unqualified duplicate filenames (so makepri.exe
accepts them cleanly).
"""

import base64
import json
import os
import shutil
import socket
import struct
import subprocess
import sys
import time
import urllib.parse
import urllib.request

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..'))
SVG_PATH = os.path.join(ROOT, 'assets', 'branding', 'app-icon-dark.svg')
OUT_DIR = os.path.join(ROOT, 'app', 'windows', 'msix', 'Assets')
CHROME_CANDIDATES = [
    r'C:\Program Files\Google\Chrome\Application\chrome.exe',
    r'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe',
    r'C:\Program Files\Microsoft\Edge\Application\msedge.exe',
]
PORT = 9231


def find_browser():
    for path in CHROME_CANDIDATES:
        if os.path.exists(path):
            return path
    raise RuntimeError('No Chrome or Edge executable found for SVG rasterization.')


def wait_for_json(url, timeout=15):
    t0 = time.time()
    while time.time() - t0 < timeout:
        try:
            with urllib.request.urlopen(url, timeout=2) as r:
                return json.loads(r.read().decode())
        except Exception:
            time.sleep(0.2)
    raise RuntimeError(f'Timed out waiting for {url}')


class SimpleWsClient:
    def __init__(self, ws_url):
        u = urllib.parse.urlparse(ws_url)
        host = u.hostname or '127.0.0.1'
        port = u.port or 80
        path = u.path or '/'
        self.sock = socket.create_connection((host, port), timeout=20)
        key = base64.b64encode(os.urandom(16)).decode()
        req = (
            f'GET {path} HTTP/1.1\r\n'
            f'Host: {host}:{port}\r\n'
            f'Upgrade: websocket\r\n'
            f'Connection: Upgrade\r\n'
            f'Sec-WebSocket-Key: {key}\r\n'
            f'Sec-WebSocket-Version: 13\r\n\r\n'
        )
        self.sock.sendall(req.encode())
        buf = b''
        while b'\r\n\r\n' not in buf:
            chunk = self.sock.recv(4096)
            if not chunk:
                raise RuntimeError('WS handshake closed')
            buf += chunk
        header, rest = buf.split(b'\r\n\r\n', 1)
        if b'101' not in header.split(b'\r\n', 1)[0]:
            raise RuntimeError(f'WS handshake failed: {header!r}')
        self.buf = bytearray(rest)
        self.msg_id = 0

    def _read_exact(self, n):
        while len(self.buf) < n:
            chunk = self.sock.recv(65536)
            if not chunk:
                raise RuntimeError('WS closed unexpectedly')
            self.buf.extend(chunk)
        out = bytes(self.buf[:n])
        del self.buf[:n]
        return out

    def _recv_frame(self):
        b1, b2 = self._read_exact(2)
        opcode = b1 & 0x0F
        masked = (b2 & 0x80) != 0
        length = b2 & 0x7F
        if length == 126:
            length = struct.unpack('!H', self._read_exact(2))[0]
        elif length == 127:
            length = struct.unpack('!Q', self._read_exact(8))[0]
        mask = self._read_exact(4) if masked else None
        payload = self._read_exact(length)
        if masked and mask:
            payload = bytes(payload[i] ^ mask[i % 4] for i in range(length))
        return opcode, payload

    def send(self, method, params=None):
        self.msg_id += 1
        mid = self.msg_id
        data = json.dumps({'id': mid, 'method': method, **({'params': params} if params else {})}).encode('utf-8')
        mask = os.urandom(4)
        header = bytearray([0x81])
        n = len(data)
        if n < 126:
            header.append(0x80 | n)
        elif n < 65536:
            header.append(0x80 | 126)
            header.extend(struct.pack('!H', n))
        else:
            header.append(0x80 | 127)
            header.extend(struct.pack('!Q', n))
        header.extend(mask)
        masked = bytes(data[i] ^ mask[i % 4] for i in range(n))
        self.sock.sendall(bytes(header) + masked)
        while True:
            opcode, payload = self._recv_frame()
            if opcode == 9:
                self.sock.sendall(bytes([0x8A, 0x80]) + os.urandom(4))
                continue
            if opcode == 8:
                raise RuntimeError('WS closed by remote')
            if opcode != 1:
                continue
            msg = json.loads(payload.decode('utf-8'))
            if msg.get('id') == mid:
                if 'error' in msg:
                    raise RuntimeError(f'CDP error in {method}: {msg["error"]}')
                return msg.get('result', {})

    def close(self):
        try:
            self.sock.close()
        except Exception:
            pass


def build_asset_specs():
    specs = []
    # (filename, width, height, bg_hex_or_None, icon_height_fraction)
    for scale, px in [(100, 50), (125, 63), (150, 75), (200, 100), (400, 200)]:
        specs.append((f'StoreLogo.scale-{scale}.png', px, px, None, 0.96))

    for scale, px in [(100, 44), (125, 55), (150, 66), (200, 88), (400, 176)]:
        specs.append((f'Square44x44Logo.scale-{scale}.png', px, px, None, 0.96))

    for px in [16, 24, 32, 48, 256]:
        specs.append((f'Square44x44Logo.targetsize-{px}.png', px, px, None, 0.96))
        specs.append((f'Square44x44Logo.altform-unplated_targetsize-{px}.png', px, px, None, 0.96))

    for scale, px in [(100, 71), (200, 142)]:
        specs.append((f'Square71x71Logo.scale-{scale}.png', px, px, None, 0.90))

    for scale, px in [(100, 150), (125, 188), (150, 225), (200, 300), (400, 600)]:
        specs.append((f'Square150x150Logo.scale-{scale}.png', px, px, None, 0.72))

    for scale, px in [(100, 310), (200, 620)]:
        specs.append((f'Square310x310Logo.scale-{scale}.png', px, px, None, 0.62))

    for scale, w, h in [(100, 310, 150), (125, 388, 188), (150, 465, 225), (200, 620, 300), (400, 1240, 600)]:
        specs.append((f'Wide310x150Logo.scale-{scale}.png', w, h, '#111214', 0.68))

    for scale, w, h in [(100, 620, 300), (200, 1240, 600)]:
        specs.append((f'SplashScreen.scale-{scale}.png', w, h, '#111214', 0.62))

    return specs


def main():
    browser = find_browser()
    if os.path.exists(OUT_DIR):
        shutil.rmtree(OUT_DIR)
    os.makedirs(OUT_DIR, exist_ok=True)

    with open(SVG_PATH, 'r', encoding='utf-8') as f:
        svg_text = f.read()
    svg_b64 = base64.b64encode(svg_text.encode('utf-8')).decode('ascii')

    user_data = os.path.join(os.environ['TEMP'], 'jukebox_msix_asset_gen')
    proc = subprocess.Popen([
        browser,
        '--headless=new',
        f'--remote-debugging-port={PORT}',
        '--disable-gpu',
        '--no-first-run',
        '--no-default-browser-check',
        f'--user-data-dir={user_data}',
        'about:blank',
    ], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    try:
        targets = wait_for_json(f'http://127.0.0.1:{PORT}/json/list')
        page = next(t for t in targets if t.get('type') == 'page')
        cdp = SimpleWsClient(page['webSocketDebuggerUrl'])
        try:
            specs = build_asset_specs()
            for filename, width, height, bg, icon_frac in specs:
                icon_size = int(round(min(width, height) * icon_frac))
                bg_css = bg if bg else 'transparent'
                html = (
                    '<!DOCTYPE html><html><head><style>'
                    f'html,body{{margin:0;padding:0;width:{width}px;height:{height}px;'
                    f'overflow:hidden;background:{bg_css};display:flex;'
                    'align-items:center;justify-content:center;}'
                    f'img{{width:{icon_size}px;height:{icon_size}px;display:block;}}'
                    '</style></head><body>'
                    f'<img src="data:image/svg+xml;base64,{svg_b64}" />'
                    '</body></html>'
                )
                cdp.send('Emulation.setDeviceMetricsOverride', {
                    'width': width,
                    'height': height,
                    'deviceScaleFactor': 1,
                    'mobile': False,
                })
                cdp.send('Emulation.setDefaultBackgroundColorOverride', {
                    'color': {'r': 0, 'g': 0, 'b': 0, 'a': 0} if bg is None else {'r': 17, 'g': 18, 'b': 20, 'a': 1},
                })
                data_url = 'data:text/html;base64,' + base64.b64encode(html.encode('utf-8')).decode('ascii')
                cdp.send('Page.navigate', {'url': data_url})
                time.sleep(0.08)
                res = cdp.send('Page.captureScreenshot', {
                    'format': 'png',
                    'clip': {'x': 0, 'y': 0, 'width': width, 'height': height, 'scale': 1},
                })
                out_path = os.path.join(OUT_DIR, filename)
                with open(out_path, 'wb') as out_f:
                    out_f.write(base64.b64decode(res['data']))
            print(f'GENERATED {len(specs)} assets in {OUT_DIR}')
        finally:
            cdp.close()
    finally:
        proc.terminate()
        try:
            proc.wait(timeout=5)
        except Exception:
            proc.kill()
        shutil.rmtree(user_data, ignore_errors=True)


if __name__ == '__main__':
    main()
