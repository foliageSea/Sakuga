#!/usr/bin/env python3
"""Build Flutter Web and run the same-origin Dart gateway for local development."""

import argparse
import base64
import fcntl
import os
from pathlib import Path
import secrets
import select
import shutil
import signal
import subprocess
import sys
import termios
import tty


ROOT = Path(__file__).resolve().parents[1]


def ensure_secret(path, value):
    try:
        with path.open('x', encoding='ascii') as output:
            output.write(value + '\n')
    except FileExistsError:
        if not path.is_file() or path.stat().st_size == 0:
            raise ValueError(f'秘密文件无效：{path}') from None


class Console:
    def __init__(self, stdin):
        self.stdin = stdin
        self.stopping = False

    def stop(self, _signum, _frame):
        self.stopping = True

    def wait(self, process=None):
        """Return 'r'/'q' for a command or None when the child exits."""
        while not self.stopping:
            readable, _, _ = select.select([self.stdin], [], [], 0.2)
            if self.stopping:
                break
            if readable:
                keys = os.read(self.stdin, 4096).lower()
                if not keys or b'q' in keys:
                    return 'q'
                if b'r' in keys:
                    return 'r'
            if process is not None and process.poll() is not None:
                return None
        return 'q'

    def run(self, command, *, cwd=ROOT, env=None):
        # Flutter and asset fetching can spawn subprocesses. Keep the whole
        # command in its own process group and reserve terminal input for us.
        with subprocess.Popen(command, cwd=cwd, env=env,
                              stdin=subprocess.DEVNULL, start_new_session=True) as process:
            try:
                action = self.wait(process)
                return action if action is not None else process.returncode
            finally:
                if process.poll() is None:
                    signal_group(process, signal.SIGTERM)
                    try:
                        process.wait(timeout=5)
                    except subprocess.TimeoutExpired:
                        pass
                    signal_group(process, signal.SIGKILL)


def signal_group(process, sig):
    try:
        os.killpg(process.pid, sig)
    except ProcessLookupError:
        pass


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--port', type=int, default=os.environ.get('SAKUGA_WEB_PORT', '8080'),
                        help='loopback HTTP port (default: 8080 or SAKUGA_WEB_PORT)')
    parser.add_argument('--state-dir', type=Path, default=ROOT / '.sakuga-web-dev',
                        help='directory for local credentials, database and build output')
    args = parser.parse_args()
    if not 1 <= args.port <= 65535:
        parser.error('--port must be in the range 1–65535')

    sdk = ROOT / '.fvm' / 'flutter_sdk' / 'bin'
    if all(os.access(sdk / tool, os.X_OK) for tool in ('flutter', 'dart')):
        flutter, dart = [sdk / 'flutter'], [sdk / 'dart']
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
        return serve(state, args.port, flutter, dart)


def serve(state, port, flutter, dart):
    key, password = state / 'storage.key', state / 'site.password'
    previous_umask = os.umask(0o077)
    try:
        ensure_secret(key, base64.b64encode(secrets.token_bytes(32)).decode('ascii'))
        ensure_secret(password, secrets.token_hex(24))
    finally:
        os.umask(previous_umask)
    web_root = state / 'web'
    url = f'http://127.0.0.1:{port}'
    env = os.environ.copy()
    env.pop('SAKUGA_PASSWORD', None)
    env.update(SAKUGA_HOST='127.0.0.1', SAKUGA_PORT=str(port),
               SAKUGA_PUBLIC_ORIGIN=env.get('SAKUGA_PUBLIC_ORIGIN') or '*',
               SAKUGA_WEB_ROOT=str(web_root),
               SAKUGA_DATA_DIR=str(state / 'data'), SAKUGA_KEY_FILE=str(key),
               SAKUGA_PASSWORD_FILE=str(password))
    backend = ROOT / 'backend'
    steps = [
        ('构建 Flutter Web', [*flutter, 'build', 'web', '--debug', '--csp',
          '--no-web-resources-cdn', '--no-wasm-dry-run', '--output', web_root], ROOT, None),
        ('准备 Web 播放资源', ['sh', 'deploy/fetch-web-assets.sh', web_root], ROOT, None),
        ('准备网关依赖', [*dart, 'pub', 'get'], backend, None),
        ('启动 Dart 网关', [*dart, 'bin/server.dart'], backend, env),
    ]

    console = Console(sys.stdin.fileno())
    for sig in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
        signal.signal(sig, console.stop)
    terminal = termios.tcgetattr(console.stdin) if sys.stdin.isatty() else None
    try:
        if terminal is not None:
            tty.setcbreak(console.stdin)
        print(f'Web 开发地址：{url}（网关启动后访问）\n站点密码文件：{password}', flush=True)
        print('r：重新构建前端并重启网关；q / Ctrl+C：退出。', flush=True)
        while not console.stopping:
            for label, command, cwd, environment in steps:
                print(f'==> {label}', flush=True)
                result = console.run(command, cwd=cwd, env=environment)
                if result != 0:
                    break
            if isinstance(result, int):
                print(f'{label}已退出（状态 {result}）。按 r 重试，q 退出。', flush=True)
                result = console.wait()
            if result == 'q':
                break
            print('重新启动；网关启动后请刷新浏览器。', flush=True)
    finally:
        if terminal is not None:
            termios.tcsetattr(console.stdin, termios.TCSAFLUSH, terminal)
    return 0


if __name__ == '__main__':
    try:
        sys.exit(main())
    except (OSError, ValueError) as error:
        sys.exit(f'Web 开发启动失败：{error}')
