// Simulator-only entry point. The device archive always uses lib/main.dart.
import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hbb/main.dart' as app;
import 'package:flutter_hbb/common.dart' show gFFI;
import 'package:flutter_hbb/models/ab_model.dart' show DummyAb;
import 'package:flutter_hbb/models/peer_model.dart' show Peer;
import 'package:path_provider/path_provider.dart';

void _trace(String phase) {
  // simctl redirects this stream to the temporary simulator container.
  try {
    stderr.writeln('BiLinDriver: $phase');
  } catch (_) {}
}

Future<void> main(List<String> args) async {
  // Always start through the real entry point first. The screenshot runner
  // must never leave a blank screen when the host has not opted in.
  _trace('driver');
  await app.main(args);
  _trace('started');
  if (!kDebugMode || !Platform.isIOS) return;
  final Directory documents;
  try {
    documents = await getApplicationDocumentsDirectory();
  } catch (_) {
    _trace('no-documents');
    rethrow;
  }
  final dir = Directory('${documents.path}/bilin-screens');
  // The host creates this marker inside the data container of the fresh
  // simulator install. No path or account is accepted from the environment.
  final marker = File('${dir.path}/enable');
  if (!await marker.exists()) {
    _trace('no-marker');
    return;
  }
  final stages = File('${dir.path}/startup');
  void mark(String event) {
    stages.writeAsStringSync('$event\n', mode: FileMode.append, flush: true);
  }

  mark('driver');
  mark('binding');
  mark('started');
  _trace('ready');
  final errorHandler = FlutterError.onError;
  FlutterError.onError = (details) {
    mark('framework ${details.exception.runtimeType}');
    errorHandler?.call(details);
  };
  final dispatcher = WidgetsBinding.instance.platformDispatcher;
  dispatcher.onError = (e, stack) {
    mark('isolate ${e.runtimeType}');
    return false;
  };
  try {
    await _find('控制远程设备');
    await WidgetsBinding.instance.endOfFrame;
    mark('frame');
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

    // The production pages are unchanged. Show the quality picker and
    // device groups with fictitious data, without credentials or a login.
    Navigator.of(await _find('注册并登录')).pop();
    await Future<void>.delayed(const Duration(milliseconds: 700));
    await _tap('我的');
    final user = gFFI.userModel;
    final books = gFFI.abModel;
    final name = books.personalAddressBookName();
    if (user.isLogin || books.addressbooks.isNotEmpty) {
      throw StateError('Expected an unused simulator');
    }
    user.userName.value = '示例账号';
    await _find('示例账号');
    user.networkError.value = 'offline'; // Keep address book reads local.
    await capture('profile');
    final context = await _find('示例账号');
    await _tap('均衡');
    if (ModalRoute.of(context)?.isCurrent != false) {
      throw StateError('Quality selector was not opened');
    }
    await capture('quality');
    Navigator.of(context).pop(); // Close the quality selector.
    await Future<void>.delayed(const Duration(milliseconds: 700));
    await _tap('设备');
    await _find('我的设备');
    // The initial refresh has finished with an empty list. Remove the
    // sample before the production 30 s online status poll, even on failure.
    final clear = Timer(const Duration(seconds: 18), () {
      books.addressbooks.remove(name);
    });
    try {
      books.addressbooks[name] = _examples();
      await _find('在线 2 / 3');
      await _find('书房电脑');
      await capture('sync');
      await _tap('工作');
      await _find('在线 1 / 2');
      await _find('办公电脑');
      await capture('group');
    } finally {
      clear.cancel();
      books.addressbooks.remove(name);
      user.userName.value = '';
      user.networkError.value = '';
    }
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

// This is a read-only, in-memory fixture for App Store screenshots. Demo IDs
// start with zero and are never connected to, authenticated, queried or saved.
DummyAb _examples() {
  Peer computer(String name, String number, bool online,
      [List<String> tags = const []]) {
    return Peer.fromJson({
      'id': '000000$number',
      'alias': name,
      'platform': 'Linux',
      'tags': tags,
    })
      ..online = online;
  }

  return DummyAb()
    ..tags.addAll(['工作', '家人'])
    ..peers.addAll([
      computer('书房电脑', '101', true),
      computer('随身笔记本', '102', true),
      computer('客厅电脑', '103', false),
      computer('办公电脑', '201', true, ['工作']),
      computer('测试电脑', '202', false, ['工作']),
      computer('家里的电脑', '301', true, ['家人']),
    ]);
}
