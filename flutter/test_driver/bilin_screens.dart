// Simulator-only entry point. The device archive always uses lib/main.dart.
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hbb/main.dart' as app;

Future<void> main() async {
  if (!kDebugMode ||
      !Platform.isIOS ||
      !Platform.environment.containsKey('SIMULATOR_UDID')) {
    throw UnsupportedError('Only run inside the iOS simulator');
  }
  final dir = Directory('${Directory.systemTemp.path}/bilin-screens');
  await dir.create(recursive: true);
  try {
    await app.main(const []);
    await _find('控制远程设备');
    Future<void> capture(String name) async {
      FocusManager.instance.primaryFocus?.unfocus();
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      await File('${dir.path}/$name.ready').writeAsString(name);
      final done = File('${dir.path}/$name.done');
      for (var i = 0; i < 250; i++) {
        if (await done.exists()) return;
        await Future<void>.delayed(const Duration(milliseconds: 160));
      }
      throw StateError('No screenshot response for $name');
    }

    await capture('remote');
    await _tap('我的');
    await _find('帮助与客服');
    await capture('mine');
    await _tap('设备');
    await _find('登录 / 注册');
    await capture('devices');
    await _tap('登录 / 注册');
    await _find('登录比邻远程');
    await capture('login');
    await _tap('没有账号？用手机号注册');
    await _find('注册并登录');
    await capture('register');
  } catch (e) {
    await File('${dir.path}/error').writeAsString(e.runtimeType.toString());
    rethrow;
  }
}

Future<Element> _find(String label) async {
  for (var attempt = 0; attempt < 200; attempt++) {
    Element? found;
    void visit(Element node) {
      if (found != null || !node.mounted) return;
      final w = node.widget;
      if (w is Offstage && w.offstage) return;
      if (w is Text && w.data == label) {
        final box = node.findRenderObject();
        if (box is RenderBox &&
            box.attached &&
            box.hasSize &&
            !box.size.isEmpty) found = node;
      }
      node.visitChildren(visit);
    }

    await Future<void>.delayed(const Duration(milliseconds: 120));
    final root = WidgetsBinding.instance.rootElement;
    if (root != null) visit(root);
    if (found != null) return found!;
  }
  throw StateError('Missing control: $label');
}

int _pointer = 1;
Future<void> _tap(String label) async {
  final node = await _find(label);
  await Scrollable.ensureVisible(node, alignment: .5);
  await Future<void>.delayed(const Duration(milliseconds: 420));
  final box = node.findRenderObject()! as RenderBox;
  final point = box.localToGlobal(box.size.center(Offset.zero));
  final id = _pointer++;
  GestureBinding.instance
      .handlePointerEvent(PointerDownEvent(pointer: id, position: point));
  await Future<void>.delayed(const Duration(milliseconds: 80));
  GestureBinding.instance
      .handlePointerEvent(PointerUpEvent(pointer: id, position: point));
  await Future<void>.delayed(const Duration(milliseconds: 460));
}
