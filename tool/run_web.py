#!/usr/bin/env python3
"""Run Flutter Web with fast incremental hot reload behind a same-origin proxy."""

import argparse
import asyncio
import base64
import fcntl
import mimetypes
import os
from pathlib import Path
import secrets
import select
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import termios
import threading
import time
import tty
from urllib.parse import urlsplit


ROOT = Path(__file__).resolve().parents[1]
HLS_ASSET_REL = Path('hls.js/1.7.4/hls.min.js')
ANIME4K_ASSET_REL = Path('anime4k-webgpu/1.0.0/index.js')
JASSUB_ASSET_RELS = (
    Path('jassub/1.8.8/jassub.umd.js'),
    Path('jassub/1.8.8/jassub-worker.js'),
    Path('jassub/1.8.8/jassub-worker.wasm'),
    Path('jassub/1.8.8/jassub-worker-modern.wasm'),
    Path('jassub/1.8.8/default.woff2'),
)
ROBO_ASSET_REL = Path('flutter-fonts/roboto/v32/KFOmCnqEu92Fr1Me4GZLCzYlKw.woff2')

mimetypes.add_type('application/wasm', '.wasm')
mimetypes.add_type('font/woff2', '.woff2')


def ensure_secret(path, value):
    try:
        with path.open('x', encoding='ascii') as output:
            output.write(value + '\n')
    except FileExistsError:
        if not path.is_file() or path.stat().st_size == 0:
            raise ValueError(f'秘密文件无效：{path}') from None


def free_loopback_port():
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as sock:
        sock.bind(('127.0.0.1', 0))
        return sock.getsockname()[1]


def wait_for_port(port, process, timeout=30.0):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if process.poll() is not None:
            return False
        try:
            with socket.create_connection(('127.0.0.1', port), timeout=0.2):
                return True
        except OSError:
            time.sleep(0.1)
    return False


def signal_group(process, sig):
    try:
        os.killpg(process.pid, sig)
    except ProcessLookupError:
        pass


def terminate_process(process):
    if process is None or process.poll() is not None:
        return
    signal_group(process, signal.SIGTERM)
    try:
        process.wait(timeout=5)
    except subprocess.TimeoutExpired:
        signal_group(process, signal.SIGKILL)
        try:
            process.wait(timeout=2)
        except subprocess.TimeoutExpired:
            pass


def ensure_backend_deps(dart, backend):
    pkg_config = backend / '.dart_tool' / 'package_config.json'
    pubspec = backend / 'pubspec.yaml'
    pubspec_lock = backend / 'pubspec.lock'
    if pkg_config.is_file():
        config_mtime = pkg_config.stat().st_mtime
        newest_spec = max(
            p.stat().st_mtime for p in (pubspec, pubspec_lock) if p.is_file()
        )
        if config_mtime >= newest_spec:
            return
    print('==> 准备网关依赖', flush=True)
    subprocess.run([*dart, 'pub', 'get'], cwd=backend, check=True)


def ensure_vendor_cache(state):
    vendor_dir = state / 'vendor'
    if (
        (vendor_dir / HLS_ASSET_REL).is_file()
        and (vendor_dir / ANIME4K_ASSET_REL).is_file()
        and all((vendor_dir / rel).is_file() for rel in JASSUB_ASSET_RELS)
        and (vendor_dir / ROBO_ASSET_REL).is_file()
    ):
        return vendor_dir
    print('==> 准备 Web 播放资源（首次下载后自动缓存）', flush=True)
    with tempfile.TemporaryDirectory(dir=state, prefix='.vendor-stage-') as tmp:
        stage = Path(tmp)
        # fetch-web-assets.sh expects main.dart.js to exist as a sanity check.
        (stage / 'main.dart.js').write_text('', encoding='ascii')
        subprocess.run(
            ['sh', 'deploy/fetch-web-assets.sh', str(stage)],
            cwd=ROOT,
            check=True,
        )
        if vendor_dir.exists():
            shutil.rmtree(vendor_dir)
        shutil.copytree(stage / 'vendor', vendor_dir)
    return vendor_dir


class DevProxy:
    """Same-origin HTTP/1.1 + WebSocket reverse proxy for Flutter Web + Gateway."""

    def __init__(self, listen_port, gateway_port, flutter_port, vendor_dir):
        self.listen_port = listen_port
        self.gateway_port = gateway_port
        self.flutter_port = flutter_port
        self.vendor_dir = vendor_dir.resolve()
        self._loop = None
        self._server = None
        self._thread = None
        self._ready = threading.Event()
        self._error = None

    def start(self):
        self._thread = threading.Thread(target=self._run, daemon=True)
        self._thread.start()
        self._ready.wait()
        if self._error is not None:
            raise self._error

    def stop(self):
        if self._loop is not None:
            self._loop.call_soon_threadsafe(self._stop_loop)
        if self._thread is not None:
            self._thread.join(timeout=3)

    def _stop_loop(self):
        if self._server is not None:
            self._server.close()
        self._loop.stop()

    def _run(self):
        loop = asyncio.new_event_loop()
        asyncio.set_event_loop(loop)
        self._loop = loop
        try:
            self._server = loop.run_until_complete(
                asyncio.start_server(
                    self._handle_client,
                    host='127.0.0.1',
                    port=self.listen_port,
                )
            )
        except OSError as error:
            self._error = error
            self._ready.set()
            loop.close()
            return
        self._ready.set()
        try:
            loop.run_forever()
        finally:
            pending = asyncio.all_tasks(loop)
            for task in pending:
                task.cancel()
            if pending:
                loop.run_until_complete(
                    asyncio.gather(*pending, return_exceptions=True)
                )
            loop.close()

    async def _pipe(self, reader, writer):
        try:
            while True:
                chunk = await reader.read(65536)
                if not chunk:
                    break
                writer.write(chunk)
                await writer.drain()
        except (ConnectionError, asyncio.CancelledError, OSError):
            pass
        finally:
            try:
                if writer.can_write_eof():
                    writer.write_eof()
            except OSError:
                pass

    async def _send_simple(self, writer, status, body=b'', content_type='text/plain'):
        header = (
            f'HTTP/1.1 {status}\r\n'
            f'Content-Type: {content_type}\r\n'
            f'Content-Length: {len(body)}\r\n'
            f'Connection: close\r\n\r\n'
        ).encode('ascii')
        writer.write(header + body)
        await writer.drain()

    async def _serve_vendor(self, method, path, writer):
        if method not in ('GET', 'HEAD'):
            await self._send_simple(writer, '405 Method Not Allowed')
            return
        rel = path[len('/vendor/'):].lstrip('/')
        target = (self.vendor_dir / rel).resolve()
        try:
            target.relative_to(self.vendor_dir)
        except ValueError:
            await self._send_simple(writer, '404 Not Found')
            return
        if not target.is_file():
            await self._send_simple(writer, '404 Not Found')
            return
        content_type, _ = mimetypes.guess_type(target.name)
        if target.suffix == '.woff2':
            content_type = 'font/woff2'
        elif target.suffix == '.js':
            content_type = 'application/javascript; charset=utf-8'
        content_type = content_type or 'application/octet-stream'
        data = target.read_bytes()
        header = (
            f'HTTP/1.1 200 OK\r\n'
            f'Content-Type: {content_type}\r\n'
            f'Content-Length: {len(data)}\r\n'
            f'Cache-Control: public, max-age=3600\r\n'
            f'Connection: close\r\n\r\n'
        ).encode('ascii')
        writer.write(header)
        if method != 'HEAD':
            writer.write(data)
        await writer.drain()

    async def _forward_request_body(self, reader, upstream_writer, headers):
        te = headers.get('transfer-encoding', '').lower()
        if 'chunked' in te:
            while True:
                line = await reader.readline()
                if not line:
                    break
                upstream_writer.write(line)
                size_hex = line.split(b';', 1)[0].strip()
                size = int(size_hex, 16)
                if size == 0:
                    while True:
                        trailer = await reader.readline()
                        upstream_writer.write(trailer)
                        if trailer in (b'\r\n', b'\n', b''):
                            break
                    break
                data = await reader.readexactly(size + 2)
                upstream_writer.write(data)
                await upstream_writer.drain()
            await upstream_writer.drain()
            return
        length = int(headers.get('content-length', '0') or '0')
        remaining = length
        while remaining > 0:
            chunk = await reader.read(min(65536, remaining))
            if not chunk:
                break
            upstream_writer.write(chunk)
            await upstream_writer.drain()
            remaining -= len(chunk)

    async def _handle_client(self, reader, writer):
        upstream_writer = None
        try:
            head = await reader.readuntil(b'\r\n\r\n')
        except (asyncio.IncompleteReadError, asyncio.LimitOverrunError, OSError):
            writer.close()
            return

        try:
            lines = head[:-4].split(b'\r\n')
            request_line = lines[0].decode('latin-1')
            parts = request_line.split(' ', 2)
            if len(parts) != 3:
                await self._send_simple(writer, '400 Bad Request')
                return
            method, target, version = parts
            path = urlsplit(target).path
            header_pairs = []
            headers_lower = {}
            for raw in lines[1:]:
                if b':' not in raw:
                    continue
                k, v = raw.split(b':', 1)
                ks = k.decode('latin-1').strip()
                vs = v.decode('latin-1').strip()
                header_pairs.append((ks, vs))
                headers_lower[ks.lower()] = vs

            if path.startswith('/vendor/'):
                await self._serve_vendor(method, path, writer)
                return

            is_api = path.startswith('/api/v1/') or path.startswith('/media/')
            upstream_port = self.gateway_port if is_api else self.flutter_port
            is_upgrade = 'upgrade' in headers_lower

            try:
                upstream_reader, upstream_writer = await asyncio.open_connection(
                    '127.0.0.1', upstream_port
                )
            except OSError:
                await self._send_simple(
                    writer,
                    '503 Service Unavailable',
                    b'Upstream dev server is starting...\n',
                )
                return

            if is_upgrade:
                upstream_writer.write(head)
                await upstream_writer.drain()
                await asyncio.gather(
                    self._pipe(reader, upstream_writer),
                    self._pipe(upstream_reader, writer),
                    return_exceptions=True,
                )
                return

            out_lines = [f'{method} {target} {version}']
            for ks, vs in header_pairs:
                kl = ks.lower()
                if kl in ('connection', 'proxy-connection', 'keep-alive'):
                    continue
                out_lines.append(f'{ks}: {vs}')
            out_lines.append('Connection: close')
            upstream_writer.write(
                ('\r\n'.join(out_lines) + '\r\n\r\n').encode('latin-1')
            )
            await upstream_writer.drain()
            await self._forward_request_body(
                reader, upstream_writer, headers_lower
            )

            # Stream response head (force Connection: close so next browser
            # request can safely route to a different upstream).
            try:
                resp_head = await upstream_reader.readuntil(b'\r\n\r\n')
            except (asyncio.IncompleteReadError, asyncio.LimitOverrunError):
                return
            resp_lines = resp_head[:-4].split(b'\r\n')
            rewritten = [resp_lines[0]]
            for raw in resp_lines[1:]:
                lower = raw.lower()
                if lower.startswith(b'connection:') or lower.startswith(
                    b'keep-alive:'
                ):
                    continue
                rewritten.append(raw)
            rewritten.append(b'Connection: close')
            writer.write(b'\r\n'.join(rewritten) + b'\r\n\r\n')
            await writer.drain()
            await self._pipe(upstream_reader, writer)
        except (ConnectionError, asyncio.CancelledError, OSError):
            pass
        finally:
            if upstream_writer is not None:
                upstream_writer.close()
            writer.close()


class Console:
    def __init__(self, stdin):
        self.stdin = stdin
        self.stopping = False

    def stop(self, _signum, _frame):
        self.stopping = True

    def read_key(self, timeout=0.2):
        if self.stopping:
            return 'q'
        readable, _, _ = select.select([self.stdin], [], [], timeout)
        if self.stopping:
            return 'q'
        if not readable:
            return None
        data = os.read(self.stdin, 4096)
        if not data or b'\x03' in data or b'q' in data.lower():
            return 'q'
        if b'R' in data:
            return 'R'
        if b'r' in data:
            return 'r'
        if b'b' in data.lower():
            return 'b'
        return None

    def run(self, command, *, cwd=ROOT, env=None):
        with subprocess.Popen(
            command,
            cwd=cwd,
            env=env,
            stdin=subprocess.DEVNULL,
            start_new_session=True,
        ) as process:
            try:
                while not self.stopping:
                    key = self.read_key(0.2)
                    if key in ('r', 'R', 'q'):
                        return key.lower()
                    if process.poll() is not None:
                        return process.returncode
                return 'q'
            finally:
                terminate_process(process)


def prepare_state(state):
    key, password = state / 'storage.key', state / 'site.password'
    previous_umask = os.umask(0o077)
    try:
        ensure_secret(
            key, base64.b64encode(secrets.token_bytes(32)).decode('ascii')
        )
        ensure_secret(password, secrets.token_hex(24))
    finally:
        os.umask(previous_umask)
    return key, password


def gateway_env(state, port, key, password, web_root=None):
    env = os.environ.copy()
    env.pop('SAKUGA_PASSWORD', None)
    env.pop('SAKUGA_WEB_ROOT', None)
    env.update(
        SAKUGA_HOST='127.0.0.1',
        SAKUGA_PORT=str(port),
        SAKUGA_PUBLIC_ORIGIN=env.get('SAKUGA_PUBLIC_ORIGIN') or '*',
        SAKUGA_DATA_DIR=str(state / 'data'),
        SAKUGA_KEY_FILE=str(key),
        SAKUGA_PASSWORD_FILE=str(password),
        SAKUGA_DEV_ALLOW_LOOPBACK='1',
    )
    if web_root is not None:
        env['SAKUGA_WEB_ROOT'] = str(web_root)
    return env


def serve_hot(state, port, flutter, dart):
    key, password = prepare_state(state)
    backend = ROOT / 'backend'
    ensure_backend_deps(dart, backend)
    vendor_dir = ensure_vendor_cache(state)

    gateway_port = free_loopback_port()
    flutter_port = free_loopback_port()
    url = f'http://127.0.0.1:{port}'

    def start_gateway():
        print(f'==> 启动 Dart 网关（127.0.0.1:{gateway_port}）', flush=True)
        proc = subprocess.Popen(
            [*dart, 'bin/server.dart'],
            cwd=backend,
            env=gateway_env(state, gateway_port, key, password),
            stdin=subprocess.DEVNULL,
            start_new_session=True,
        )
        if not wait_for_port(gateway_port, proc, timeout=20.0):
            terminate_process(proc)
            raise RuntimeError('Dart 网关启动失败或超时。')
        return proc

    console = Console(sys.stdin.fileno())
    for sig in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
        signal.signal(sig, console.stop)
    terminal = termios.tcgetattr(console.stdin) if sys.stdin.isatty() else None
    gateway = None
    flutter_proc = None
    proxy = None
    try:
        if terminal is not None:
            tty.setcbreak(console.stdin)
        gateway = start_gateway()
        proxy = DevProxy(port, gateway_port, flutter_port, vendor_dir)
        proxy.start()
        print(
            f'Web 开发地址：{url}\n'
            f'站点密码文件：{password}\n'
            'r：热重载（Hot Reload）；R：热重启（Hot Restart）；'
            'b：重启 Dart 网关；q / Ctrl+C：退出。',
            flush=True,
        )
        print(
            f'==> 启动 Flutter Web 增量开发服务（127.0.0.1:{flutter_port}）',
            flush=True,
        )
        flutter_proc = subprocess.Popen(
            [
                *flutter,
                'run',
                '-d',
                'web-server',
                '--web-hostname',
                '127.0.0.1',
                '--web-port',
                str(flutter_port),
            ],
            cwd=ROOT,
            stdin=subprocess.PIPE,
            start_new_session=True,
        )
        while not console.stopping:
            key_pressed = console.read_key(0.2)
            if key_pressed == 'q':
                break
            if key_pressed in ('r', 'R'):
                if flutter_proc.poll() is None and flutter_proc.stdin:
                    try:
                        flutter_proc.stdin.write(key_pressed.encode('ascii'))
                        flutter_proc.stdin.flush()
                    except OSError:
                        pass
            elif key_pressed == 'b':
                print('==> 重启 Dart 网关', flush=True)
                terminate_process(gateway)
                gateway = start_gateway()
                print('==> Dart 网关已就绪', flush=True)
            if flutter_proc.poll() is not None:
                print(
                    f'Flutter Web 服务已退出（状态 {flutter_proc.returncode}）。',
                    flush=True,
                )
                break
            if gateway.poll() is not None:
                print(
                    f'Dart 网关已退出（状态 {gateway.returncode}）。按 b 重启，q 退出。',
                    flush=True,
                )
    finally:
        terminate_process(flutter_proc)
        if proxy is not None:
            proxy.stop()
        terminate_process(gateway)
        if terminal is not None:
            termios.tcsetattr(console.stdin, termios.TCSAFLUSH, terminal)
    return 0


def serve_build(state, port, flutter, dart):
    key, password = prepare_state(state)
    backend = ROOT / 'backend'
    ensure_backend_deps(dart, backend)
    vendor_dir = ensure_vendor_cache(state)
    web_root = state / 'web'
    url = f'http://127.0.0.1:{port}'
    env = gateway_env(state, port, key, password, web_root=web_root)

    console = Console(sys.stdin.fileno())
    for sig in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
        signal.signal(sig, console.stop)
    terminal = termios.tcgetattr(console.stdin) if sys.stdin.isatty() else None
    try:
        if terminal is not None:
            tty.setcbreak(console.stdin)
        print(
            f'Web 构建预览地址：{url}（网关启动后访问）\n站点密码文件：{password}',
            flush=True,
        )
        print('r：重新构建前端并重启网关；q / Ctrl+C：退出。', flush=True)
        while not console.stopping:
            print('==> 构建 Flutter Web', flush=True)
            result = console.run(
                [
                    *flutter,
                    'build',
                    'web',
                    '--debug',
                    '--csp',
                    '--no-web-resources-cdn',
                    '--no-wasm-dry-run',
                    '--output',
                    str(web_root),
                ],
                cwd=ROOT,
            )
            if result == 0:
                target_vendor = web_root / 'vendor'
                if target_vendor.exists():
                    shutil.rmtree(target_vendor)
                shutil.copytree(vendor_dir, target_vendor)
                print('==> 启动 Dart 网关', flush=True)
                result = console.run(
                    [*dart, 'bin/server.dart'], cwd=backend, env=env
                )
            if isinstance(result, int):
                print(f'进程已退出（状态 {result}）。按 r 重试，q 退出。', flush=True)
                while not console.stopping:
                    action = console.read_key(0.2)
                    if action in ('r', 'R', 'q'):
                        result = action.lower()
                        break
            if result == 'q' or console.stopping:
                break
            print('重新构建并启动；网关启动后请刷新浏览器。', flush=True)
    finally:
        if terminal is not None:
            termios.tcsetattr(console.stdin, termios.TCSAFLUSH, terminal)
    return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        '--port',
        type=int,
        default=os.environ.get('SAKUGA_WEB_PORT', '8080'),
        help='loopback HTTP port (default: 8080 or SAKUGA_WEB_PORT)',
    )
    parser.add_argument(
        '--state-dir',
        type=Path,
        default=ROOT / '.sakuga-web-dev',
        help='directory for local credentials, database and build output',
    )
    parser.add_argument(
        '--build',
        action='store_true',
        help='use full flutter build web (--csp) + WebHost instead of incremental hot reload',
    )
    args = parser.parse_args()
    if not 1 <= args.port <= 65535:
        parser.error('--port must be in the range 1–65535')

    sdk = ROOT / '.fvm' / 'flutter_sdk' / 'bin'
    if all(os.access(sdk / tool, os.X_OK) for tool in ('flutter', 'dart')):
        flutter, dart = [str(sdk / 'flutter')], [str(sdk / 'dart')]
    elif shutil.which('fvm'):
        flutter, dart = ['fvm', 'flutter'], ['fvm', 'dart']
    else:
        parser.exit(1, '未找到项目的 Flutter SDK，请先安装 FVM 并运行 fvm install。\n')

    state = args.state_dir.resolve()
    state.mkdir(mode=0o700, parents=True, exist_ok=True)
    with (state / '.lock').open('a') as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            parser.exit(1, f'已有 Web 开发进程在使用 {state}。\n')
        if args.build:
            return serve_build(state, args.port, flutter, dart)
        return serve_hot(state, args.port, flutter, dart)


if __name__ == '__main__':
    try:
        sys.exit(main())
    except (OSError, ValueError, RuntimeError, subprocess.CalledProcessError) as error:
        sys.exit(f'Web 开发启动失败：{error}')
