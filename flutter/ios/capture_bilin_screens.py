"""Capture the real Flutter app on disposable Apple simulators, with no user login."""

import json
import os
import re
import plistlib
import subprocess
import sys
import time
from pathlib import Path

APP_ID = 'cn.bilinyuancheng.remote'
VIEWS = ('remote', 'mine', 'devices', 'login', 'register', 'profile', 'quality', 'sync', 'group')


def sim(*args, timeout=120, env=None):
    cmd = ['xcrun', 'simctl', *map(str, args)]
    return subprocess.check_output(cmd, text=True, timeout=timeout, env=env).strip()


def devices():
    data = json.loads(sim('list', 'devices', 'available', '--json'))['devices']
    rows = [(runtime, d) for runtime, devices in data.items() if '.iOS-' in runtime
            for d in devices if d.get('isAvailable') and d.get('deviceTypeIdentifier')]
    for label, names in [
            ('phone', ('iPhone 17 Pro', 'iPhone 17', 'iPhone 16 Pro', 'iPhone 16',
                       'iPhone 15 Pro', 'iPhone 15', 'iPhone 14 Pro')),
            ('phone-large', ('iPhone 17 Pro Max', 'iPhone 16 Pro Max', 'iPhone 16 Plus',
                             'iPhone 15 Pro Max', 'iPhone 14 Pro Max')),
            ('pad', ('iPad Pro 13-inch', 'iPad Pro (13-inch)', 'iPad Pro (12.9-inch)'))]:
        for name in names:
            hits = sorted(((rt, d['deviceTypeIdentifier'], d['name']) for rt, d in rows
                           if d['name'] == name or (label == 'pad' and name in d['name'])), reverse=True)
            if hits:
                yield label, hits[0]
                break
        else:
            if label != 'phone-large':
                raise RuntimeError(f'No {label} simulator in {[d["name"] for _, d in rows]}')


def diagnostics(label, signals):
    # The raw process streams stay inside the disposable app's sandbox. Only
    # fixed identifiers and source locations are appropriate for a public log.
    stages = signals / 'startup'
    events = stages.read_text().splitlines()[:18] if stages.is_file() else []
    print(label, 'startup:', [e for e in events if re.fullmatch(
        r'driver|binding|started|frame|(?:framework|isolate) [A-Za-z_]{1,50}', e)])
    data = '\n'.join(p.read_bytes()[-300000:].decode(errors='ignore')
                     for p in [signals / 'app.out', signals / 'app.err'] if p.is_file())
    labels = ('launch args', 'initializing FFI', 'Failed to get documents directory',
              'initialize failed', 'info1-id', '_globalFFI init', '_globalFFI init end',
              'MissingPluginException', 'PlatformException', 'LateInitializationError',
              'Failed to lookup symbol', 'Unhandled Exception', 'Unsupported operation',
              'Error connecting to the service protocol', 'Could not launch engine',
              'No such file or directory', 'Operation not permitted', 'shader',
              'Impeller', 'Dart VM service', 'permission denied', 'assertion',
              'Invalid argument', 'not initialized', 'Missing control', 'overflowed',
              'EXCEPTION CAUGHT', 'Could not prepare isolate', 'VM snapshot')
    print(label, 'log bytes', len(data), 'markers', [m for m in labels if m in data])
    frames = list(dict.fromkeys(re.findall(
        r'(?:package:|dart:)([a-zA-Z0-9_/]+\.dart:\d+:\d+)', data)))
    print(label, 'frames:', frames[:20])
    print(label, 'errors:', sorted(set(re.findall(
        r'\b[A-Za-z_]{1,45}(?:Error|Exception)\b', data)))[:15])
    print(label, 'missing symbols:', sorted(set(re.findall(
        r"lookup symbol ['\"]((?:wire_|frb_|session_)[a-z_0-9]+)['\"]", data)))[:10])


def capture(app, dest, label, target):
    runtime, device_type, model = target
    udid = sim('create', 'BiLin-' + label, device_type, runtime)
    print(label, model, runtime, flush=True)
    try:
        sim('boot', udid)
        sim('bootstatus', udid, '-b', timeout=250)
        sim('ui', udid, 'appearance', 'light')
        sim('install', udid, app)
        container = Path(sim('get_app_container', udid, APP_ID, 'data'))
        signals = container / 'tmp' / 'bilin-screens'
        sim('status_bar', udid, 'override', '--time', '9:41', '--batteryLevel', '100')
        signals.mkdir(parents=True, exist_ok=True)
        assert '/CoreSimulator/Devices/' in str(signals)
        sim('launch', '--stdout=' + str(signals / 'app.out'), '--stderr=' + str(signals / 'app.err'),
            udid, APP_ID, '-AppleLanguages', '(zh-Hans)', '-AppleLocale', 'zh_CN',
            '--disable-vm-service-publication',
            env=dict(os.environ, SIMCTL_CHILD_BILIN_CAPTURE_DIR=str(signals)))
        for name in VIEWS:
            until = time.monotonic() + 80
            while not (signals / (name + '.ready')).exists():
                if (signals / 'error').exists() or time.monotonic() >= until:
                    diagnostics(label, signals)
                    sim('io', udid, 'screenshot', dest / (label + '-diagnostic.png'))
                    diagnostic = signals / 'error'
                    error = diagnostic.read_text()[:120] if diagnostic.is_file() else 'Timed out'
                    if not re.fullmatch(r'[A-Za-z ]+(?:[: ]+[a-z]+)?', error):
                        error = 'Unexpected application error'
                    raise RuntimeError(f'App did not reach {name} ({error})')
                time.sleep(.25)
            output = dest / f'{label}-{name}.png'
            sim('io', udid, 'screenshot', '--type=png', output)
            if output.stat().st_size < 5000:
                raise RuntimeError(f'Invalid screenshot for {name}')
            (signals / (name + '.done')).touch()
            print(output.name, output.stat().st_size, flush=True)
        diagnostics(label, signals)
        stages = (signals / 'startup').read_text().splitlines()
        if any(e.startswith(('framework ', 'isolate ')) for e in stages):
            raise RuntimeError('Unexpected Flutter error during the capture')
    finally:
        sim('shutdown', udid)


def main():
    app = Path('build/ios/iphonesimulator/Runner.app').resolve(strict=True)
    info = plistlib.loads((app / 'Info.plist').read_bytes())
    assert info['CFBundleIdentifier'] == APP_ID and info['DTPlatformName'] == 'iphonesimulator'
    dest = Path('build/screens')
    dest.mkdir(parents=True, exist_ok=True)
    failed = False
    for label, target in devices():
        try:
            capture(app, dest.resolve(), label, target)
        except Exception as exc:
            print(label, str(exc), file=sys.stderr)
            failed = True
    if failed:
        raise SystemExit(1)


if __name__ == '__main__':
    main()
