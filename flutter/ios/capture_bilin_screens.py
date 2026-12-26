"""Capture the real Flutter app on disposable Apple simulators, with no user login."""

import json
import re
import plistlib
import subprocess
import sys
import time
from pathlib import Path

APP_ID = 'cn.bilinyuancheng.remote'
# Keep the same debug launch arguments for the normal and automated entry points.
ARGS = ('--enable-checked-mode', '--verify-entry-points', '--disable-vm-service-publication',
        '-AppleLanguages', '(zh-Hans)', '-AppleLocale', 'zh_CN')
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


def simulator_events(udid):
    # os_log, used by the Flutter embedder, may not reach simctl's stderr.
    # Keep it in memory and only return a fixed set of diagnostic markers.
    try:
        return sim('spawn', udid, 'log', 'show', '--last', '150s',
                   '--style', 'compact', '--predicate', 'process == "Runner"', timeout=25)[-800000:]
    except (subprocess.SubprocessError, OSError, UnicodeError):
        return ''


def diagnostics(label, signals, unified=''):
    # The raw process streams stay inside the disposable app's sandbox. Only
    # fixed identifiers and source locations are appropriate for a public log.
    stages = signals / 'startup'
    events = stages.read_text().splitlines()[:18] if stages.is_file() else []
    print(label, 'startup:', [e for e in events if re.fullmatch(
        r'driver|binding|started|frame|(?:framework|isolate) [A-Za-z_]{1,50}', e)])
    data = '\n'.join(p.read_bytes()[-300000:].decode(errors='ignore')
                     for p in [signals / 'app.out', signals / 'app.err'] if p.is_file())
    # Do not use the system log to infer the success of this process. It
    # may also contain a previous launch or third-party framework output.
    phases = ('driver', 'started', 'ready', 'no-documents', 'no-marker')
    print(label, 'driver:', [e for e in re.findall(r'BiLinDriver: ([a-z-]+)', data)
                             if e in phases])
    events = re.findall(r'BiLinLaunch: ([a-z-]+)', data)
    print(label, 'native:', [e for e in events if e in
                            ('application', 'native-ready', 'scene', 'engine-created',
                             'engine-running', 'engine-failed', 'controller', 'plugins-ready')])
    labels = ('launch args', 'initializing FFI', 'Failed to get documents directory',
              'initialize failed', 'info1-id', '_globalFFI init', '_globalFFI init end',
              'MissingPluginException', 'PlatformException', 'LateInitializationError',
              'Failed to lookup symbol', 'Unhandled Exception', 'Unsupported operation',
              'Error connecting to the service protocol', 'Could not launch engine',
              'No such file or directory', 'Operation not permitted', 'shader',
              'Impeller', 'Dart VM service', 'permission denied', 'assertion',
              'Invalid argument', 'not initialized', 'Missing control', 'overflowed',
              'EXCEPTION CAUGHT', 'Could not prepare isolate', 'VM snapshot',
              'DART-START', 'DART-ARG-OK', 'DART-DIR-OK',
              'Unknown class', 'storyboard', 'SceneDelegate', 'UIScene', 'configuration',
              'not found', 'FlutterEngine', 'FlutterViewController', 'FlutterAppDelegate',
              'debug mode', 'debug-mode', 'without Flutter tooling', 'Flutter CLI',
              'FlutterDartProject', 'Running', 'runWithEntrypoint', 'kernel_blob.bin',
              'flutter_assets', 'FlutterObservatoryPublisher', 'AVAudioSession',
              'unrecognized selector', 'not responding', 'Could not', 'unknown option',
              'No such module', 'Failed to initialize', 'Failed to find', 'VM Service',
              'Failed to load', 'FATAL', 'Dart Error', 'Dart isolate', 'Metal',
              'not allowed', 'failed assertion', 'panicked', 'mprotect', 'deny',
              'Failed to create', 'missing', 'cannot be used', 'not supported', 'awaiting',
              'unable to', 'unsupported', 'Invalid', 'thread', 'hang', 'not registered',
              'UIKit', 'XPC', 'CA Event', 'launch measurements', 'app launch',
              'SplashScreen', 'application:didFinish', 'application delegate')
    if 'DART-START' not in data:
        # Restrict startup hints to known SDK terms. Do not emit process streams.
        vocabulary = set('''application scene window sdk ios launch running run classes class
          not could cannot unable setup create engine view controller failure failed warning
          dart flutter error reporting crash framework command line options flag root
          delegate connection media audio engine storyboard domain plugin request service
          file process unsupported failed default load return main initialization initialize
          background environment runtime unable find missing debug device mode permissions
          time out invalid resolve bundle project exception code simulator suspended cannot
          duplicate display platform graphics ui api using metal memory provisioned
          called impeller metal renderer process plugin isolate registration rendering
          app first frame metrics client hang type event entering active foreground
          symbol version library extension log enabled disabled deprecation ignored'''.split())
        terms = re.findall(r'\b[a-zA-Z]+\b', data.lower())
        print(label, 'SDK terms', [word for word in terms if word in vocabulary][:48])
    if unified:
        print(label, 'system markers:', [m for m in labels if m in unified])
        markers = ('StateError', 'UnsupportedError', 'FileSystemException', 'ArgumentError',
                   'NoSuchMethodError', 'TypeError', 'NoSuchMethod', 'Bad state',
                   'Could not locate entrypoint', 'NoSuchMethodException', 'main function',
                   'entry-point', 'App.framework', 'Dart_LoadScriptFromKernel',
                   'main(List<String>', 'MissingPluginException', 'bilin_screens.dart',
                   'Unhandled Exception', 'Failed to handle route information',
                   'UnimplementedError', 'FileSystemError', 'LateInitializationError')
        print(label, 'system errors:', [m for m in markers if m in unified])
        print(label, 'test lines:', sorted(set(re.findall(
            r'\bbilin_screens\.dart:(\d{1,4}:\d{1,4})', unified)))[:12])
    print(label, 'log bytes', len(data), 'markers', [m for m in labels if m in data])
    frames = list(dict.fromkeys(re.findall(
        r'(?:package:|dart:)([a-zA-Z0-9_/]+\.dart:\d+:\d+)', data)))
    print(label, 'frames:', frames[:20])
    print(label, 'errors:', sorted(set(re.findall(
        r'\b[A-Za-z_]{1,45}(?:Error|Exception)\b', data)))[:15])
    print(label, 'missing symbols:', sorted(set(re.findall(
        r"lookup symbol ['\"]((?:wire_|frb_|session_)[a-z_0-9]+)['\"]", data)))[:10])


# simctl can capture a black window or an unfinished transition even after
# Flutter has signalled readiness. The blue bar is dimmed behind dialogs.
def screenshot(udid, output):
    # AppKit is part of the macOS runner. Sample both Y origins.
    sample = """
import AppKit
let bitmap = NSBitmapImageRep(data: FileHandle.standardInput.readDataToEndOfFile())!
let y = bitmap.pixelsHigh / 25
let blue = [y, bitmap.pixelsHigh - y].map { row -> CGFloat in
    let pixel = bitmap.colorAt(x: bitmap.pixelsWide * 3 / 10, y: row)!.usingColorSpace(.sRGB)!
    return pixel.blueComponent - pixel.redComponent
}
print(Int(blue.max()! * 255))
"""
    dialog = output.stem.endswith(('-login', '-register'))
    low, high = (65, 145) if dialog else (150, 255)
    for attempt in range(6):
        if attempt:
            time.sleep(3)
        sim('io', udid, 'screenshot', '--type=png', output)
        if output.stat().st_size < 5000:
            continue
        blue = int(subprocess.check_output(['xcrun', 'swift', '-e', sample],
                                           input=output.read_bytes(), timeout=45))
        if low <= blue <= high:
            return
    raise RuntimeError(f'Incomplete simulator frame for {output.name}')


def check_launch(app, udid, label, dest):
    # Run the default entry point on a fresh installation, without the driver.
    # Inspect this image independently of the images selected for the store.
    dest.mkdir(parents=True, exist_ok=True)
    sim('install', udid, app)
    try:
        container = Path(sim('get_app_container', udid, APP_ID, 'data'))
        signals = container / 'tmp' / 'bilin-launch'
        signals.mkdir(parents=True, exist_ok=True)
        sim('launch', '--stdout=' + str(signals / 'app.out'), '--stderr=' + str(signals / 'app.err'),
            udid, APP_ID, *ARGS)
        time.sleep(10)
        shot = dest / f'{label}-launch.png'
        screenshot(udid, shot)
        print(label, 'default entry', shot.stat().st_size, flush=True)
        diagnostics(label, signals)
    finally:
        sim('uninstall', udid, APP_ID)


def capture(app, plain, dest, label, target):
    runtime, device_type, model = target
    udid = sim('create', 'BiLin-' + label, device_type, runtime)
    print(label, model, runtime, flush=True)
    try:
        sim('boot', udid)
        sim('bootstatus', udid, '-b', timeout=380)
        sim('ui', udid, 'appearance', 'light')
        sim('status_bar', udid, 'override', '--time', '9:41', '--batteryLevel', '100')
        check_launch(plain, udid, label, dest.parent / 'launch')
        sim('install', udid, app)
        container = Path(sim('get_app_container', udid, APP_ID, 'data'))
        signals = container / 'Documents' / 'bilin-screens'
        signals.mkdir(parents=True, exist_ok=True)
        assert '/CoreSimulator/Devices/' in str(signals)
        (signals / 'enable').touch(exist_ok=False)
        sim('launch', '--stdout=' + str(signals / 'app.out'), '--stderr=' + str(signals / 'app.err'),
            udid, APP_ID, *ARGS)
        for name in VIEWS:
            until = time.monotonic() + 80
            while not (signals / (name + '.ready')).exists():
                if (signals / 'error').exists() or time.monotonic() >= until:
                    diagnostics(label, signals, simulator_events(udid))
                    sim('io', udid, 'screenshot', dest / (label + '-diagnostic.png'))
                    diagnostic = signals / 'error'
                    error = diagnostic.read_text()[:120] if diagnostic.is_file() else 'Timed out'
                    if not re.fullmatch(r'[A-Za-z ]+(?:[: ]+[a-z]+)?', error):
                        error = 'Unexpected application error'
                    raise RuntimeError(f'App did not reach {name} ({error})')
                time.sleep(.25)
            output = dest / f'{label}-{name}.png'
            screenshot(udid, output)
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
    plain = Path(sys.argv[1]).resolve(strict=True)
    plain_info = plistlib.loads((plain / 'Info.plist').read_bytes())
    assert plain != app and all(plain_info[k] == info[k] for k in
                                ('CFBundleIdentifier', 'DTPlatformName', 'CFBundleVersion',
                                 'CFBundleShortVersionString'))
    dest = Path('build/screens')
    dest.mkdir(parents=True, exist_ok=True)
    failed = False
    for label, target in devices():
        try:
            capture(app, plain, dest.resolve(), label, target)
        except Exception as exc:
            print(label, str(exc), file=sys.stderr)
            failed = True
    if failed:
        raise SystemExit(1)


if __name__ == '__main__':
    main()
