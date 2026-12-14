import hashlib
import json
import socket
import subprocess
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from sys import argv


SERIAL = argv[1]
APK = Path(argv[2]).resolve()
PACKAGE = 'com.talkerapp.talker.ledgerjobsmoke'
ACTIVITY = f'{PACKAGE}/com.talkerapp.talker.LedgerArchiveSmokeActivity'
PORT = 18774
ROUTE = '/v1/ledger-archive/transfers'
TOKEN = 'synthetic-ledger-job-token-aaaaaaaaaa'
RECEIPT_TIME = '2026-12-14T07:30:00Z'


def adb(*args):
    return subprocess.run(['adb', '-s', SERIAL, *args], check=True,
                          capture_output=True, timeout=120).stdout


def text(*args):
    return adb(*args).decode('utf-8', 'replace').strip()


def await_log(marker):
    deadline = time.monotonic() + 50
    while time.monotonic() < deadline:
        logs = text('logcat', '-d', '-s', 'TalkerLedgerJobSmoke:I')
        if marker in logs:
            return
        if 'FAILED ' in logs:
            raise AssertionError(logs)
        time.sleep(.4)
    raise AssertionError(f'Missing {marker}: {logs}')


def configure(scenario, *, enabled=True, policy_only=False, **options):
    extras = ['--es', 'scenario', scenario, '--ez', 'enabled', str(enabled).lower()]
    if policy_only:
        extras += ['--ez', 'policyOnly', 'true']
    for key, value in options.items():
        extras += ['--ez' if isinstance(value, bool) else '--es', key, str(value).lower()
                   if isinstance(value, bool) else value]
    adb('shell', 'am', 'start', '-n', ACTIVITY, *extras)
    await_log(f'READY {scenario}')


def run(scenario, result, **options):
    configure(scenario, **options)
    adb('shell', 'cmd', 'jobscheduler', 'run', '-f', PACKAGE, '165')
    await_log(f'START {scenario}')
    await_log(f'RESULT {scenario} {result}')
    print(f'{scenario}: {result}', flush=True)


def private(path):
    return adb('exec-out', 'run-as', PACKAGE, 'cat', path)


class Fixture(BaseHTTPRequestHandler):
    manifest = None
    payload = b''
    completed = False
    pause_after_registration = True
    lose_chunk_response = True
    requests = []

    def log_message(self, *_):
        pass

    def exchange(self):
        state = type(self)
        assert self.headers['Authorization'] == 'Bearer ' + TOKEN
        body = self.rfile.read(int(self.headers.get('Content-Length', 0)))
        if self.path == ROUTE and self.command == 'POST':
            supplied = json.loads(body)
            assert state.manifest is None or state.manifest == supplied
            state.manifest = supplied
            state.requests.append('register')
            if state.pause_after_registration:
                state.pause_after_registration = False
                configure('revoke-in-flight', enabled=False, policy_only=True)
        elif self.command == 'PATCH':
            assert self.path == f'{ROUTE}/{state.manifest["transfer_id"]}?offset={len(state.payload)}'
            state.payload += body
            state.requests.append('chunk')
            if state.lose_chunk_response:
                state.lose_chunk_response = False
                self.close_connection = True
                self.connection.shutdown(socket.SHUT_RDWR)
                return
        else:
            assert self.command == 'POST' and self.path == f'{ROUTE}/{state.manifest["transfer_id"]}/finish'
            assert len(state.payload) == state.manifest['byte_count']
            assert hashlib.sha256(state.payload).hexdigest() == state.manifest['sha256']
            state.completed = True
            state.requests.append('finish')
        receipt = {'manifest': state.manifest, 'verified_at': RECEIPT_TIME} if state.completed else None
        result = json.dumps({'next_offset': len(state.payload), 'receipt': receipt}).encode()
        self.send_response(200)
        self.send_header('Content-Length', str(len(result)))
        self.end_headers()
        self.wfile.write(result)

    do_POST = exchange
    do_PATCH = exchange


def main():
    assert SERIAL.startswith('emulator-') and text('shell', 'getprop', 'ro.kernel.qemu') == '1'
    assert PORT not in {int(port.removeprefix('tcp:')) for line in text('reverse', '--list').splitlines()
                        for port in line.split()[1:2] if port.startswith('tcp:')}
    installed = reversed_port = False
    with ThreadingHTTPServer(('127.0.0.1', PORT), Fixture) as server:
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            assert PACKAGE not in text('shell', 'pm', 'list', 'packages', PACKAGE)
            assert 'Success' in text('install', str(APK))
            installed = True
            adb('reverse', f'tcp:{PORT}', f'tcp:{PORT}')
            reversed_port = True
            run('default-off', 'deferred', enabled=False)
            run('other-desktop', 'deferred', otherDesktop=True)
            run('missing-pairing-token', 'deferred', noToken=True)
            run('mobile-data-disallowed', 'deferred', network='mobileData')
            run('cairo-window-closed', 'deferred', now='2026-12-14T08:00:00Z')
            assert Fixture.requests == []
            [path] = text('shell', 'run-as', PACKAGE, 'find', 'no_backup/ledger-archives',
                          '-name', 'ledger-bundle.json').splitlines()
            folder = path.rsplit('/', 1)[0]
            source = private(path)
            manifest = private(f'{folder}/manifest.json')

            run('recheck-before-chunk', 'deferred')
            assert Fixture.requests == ['register'] and not Fixture.payload
            run('response-lost-after-commit', 'deferred')
            assert Fixture.requests == ['register', 'register', 'chunk']
            assert Fixture.payload == source and not Fixture.completed
            files = text('shell', 'run-as', PACKAGE, 'ls', folder)
            assert 'wireless-receipt.json' not in files

            adb('shell', 'am', 'force-stop', PACKAGE)
            run('resume-after-process-stop', 'completed')
            assert Fixture.requests == ['register', 'register', 'chunk', 'register', 'finish']
            proof = private(f'{folder}/wireless-receipt.json')
            assert json.loads(proof) == {'manifest': json.loads(manifest), 'verified_at': RECEIPT_TIME}
            run('already-confirmed', 'noPendingBundle')
            assert Fixture.requests[-2:] == ['register', 'finish'] and len(Fixture.requests) == 5
            assert private(path) == source and private(f'{folder}/manifest.json') == manifest
            assert private(f'{folder}/wireless-receipt.json') == proof
            print('Verified preserved fixture, one matched receipt, and no repeated chunks.', flush=True)
        finally:
            if reversed_port:
                adb('reverse', '--remove', f'tcp:{PORT}')
            if installed:
                adb('uninstall', PACKAGE)
            server.shutdown()


if __name__ == '__main__':
    main()
