"""Capture the real Flutter app on disposable Apple simulators, with no user login."""

import json
import re
import plistlib
import subprocess
import sys
import time
from pathlib import Path

APP_ID = 'cn.bilinyuancheng.remote'
VIEWS = ('remote', 'mine', 'devices', 'login', 'register', 'profile', 'quality', 'sync', 'group')


def sim(*args, timeout=120):
    cmd = ['xcrun', 'simctl', *map(str, args)]
    return subprocess.check_output(cmd, text=True, timeout=timeout).strip()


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
        sim('launch', udid, APP_ID, '-AppleLanguages', '(zh-Hans)',
            '-AppleLocale', 'zh_CN', '--disable-vm-service-publication')
        for name in VIEWS:
            until = time.monotonic() + 80
            while not (signals / (name + '.ready')).exists():
                if (signals / 'error').exists() or time.monotonic() >= until:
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
