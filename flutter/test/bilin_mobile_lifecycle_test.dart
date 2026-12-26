// A plugin may finish a request after the user has already switched tabs.
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/desktop/pages/bilin_home.dart'
    show showBilinLoginDialog;
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/mobile/pages/bilin_mobile.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';

class _Binding extends Fake implements RustdeskImpl {
  @override
  bool isDisableAb({dynamic hint}) => false;

  @override
  bool isDisableGroupPanel({dynamic hint}) => false;

  @override
  bool isDisableAccount({dynamic hint}) => false;

  @override
  Future<void> mainSetOption(
      {required String key, required String value, dynamic hint}) async {}

  late Completer<String> server;
  bool requested = false;

  @override
  Future<String> mainGetApiServer({dynamic hint}) {
    requested = true;
    return server.future;
  }

  @override
  String mainGetLoginDeviceInfo({dynamic hint}) => '{}';

  @override
  Future<String> mainGetUuid({dynamic hint}) async => '';

  @override
  Future<String> mainGetMyId({dynamic hint}) async => '';

  final version = Completer<String>();
  final saved = Completer<void>();
  String? quality;

  @override
  Future<String> mainGetVersion({dynamic hint}) => version.future;

  @override
  String mainGetUserDefaultOption({required String key, dynamic hint}) => '';

  @override
  Future<void> mainSetUserDefaultOption(
      {required String key, required String value, dynamic hint}) {
    expect(key, 'image_quality');
    quality = value;
    return saved.future;
  }

  @override
  String mainGetLocalOption({required String key, dynamic hint}) => '';

  @override
  String mainGetOptionSync({required String key, dynamic hint}) => '';

  @override
  String getLocalFlutterOption({required String k, dynamic hint}) => '';

  @override
  String translate(
          {required String name, required String locale, dynamic hint}) =>
      name;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final binding = _Binding();
  setUpAll(() async {
    platformFFI.setBindingForTesting(binding);
    isTest = true;
    await initGlobalFFI();
  });

  testWidgets(
      'Leaving Mine while loading the version and saving quality is safe',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: BilinMobileMinePage()),
    ));
    await tester.pumpAndSettle();
    expect(find.text('均衡'), findsOneWidget);
    await tester.tap(find.text('均衡'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('清晰').last);
    await tester.pumpAndSettle();
    expect(binding.quality, 'best');
    await tester.pumpWidget(const SizedBox.shrink());
    binding.version.complete('0.6.3');
    await tester.pump();
    binding.saved.complete();
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('The App filing and lookup are visible without signing in',
      (tester) async {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(640, 1136);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: BilinMobileMinePage()),
    ));
    await tester.pumpAndSettle();
    expect(find.text('苏ICP备19038217号-11A'), findsOneWidget);
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    final messenger = tester.binding.defaultBinaryMessenger;
    String? opened;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'launch') return false;
      opened = call.arguments['url'] as String;
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final link = find.text('工信部备案查询');
    await tester.ensureVisible(link);
    await tester.pumpAndSettle();
    await tester.tap(link);
    await tester.pump();
    expect(opened, 'https://beian.miit.gov.cn/');
  });

  for (final action in ['获取验证码', '登录']) {
    testWidgets('Dismissing the SMS dialog while $action is pending',
        (tester) async {
      final wasMobile = isMobile;
      isMobile = true;
      addTearDown(() => isMobile = wasMobile);
      tester.view.devicePixelRatio = 2;
      tester.view.physicalSize = const Size(640, 1136);
      addTearDown(tester.view.reset);
      binding.requested = false;
      binding.server = Completer<String>();
      await tester
          .pumpWidget(const MaterialApp(home: Scaffold(body: SizedBox())));
      final page = tester.element(find.byType(Scaffold));
      final closed = showBilinLoginDialog(page);
      await tester.pumpAndSettle();
      await tester.tap(find.text('验证码登录'));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byType(TextField).first, '13'.padRight(11, '0'));
      if (action == '登录') {
        final code = find.byType(TextField).last;
        await tester.enterText(code, 'a1b2c3d4e5f6g7');
        await tester.pump();
        expect(tester.widget<TextField>(code).controller!.text, '123456');
        expect(tester.getSize(code).width, greaterThan(145));
      }
      await tester.ensureVisible(find.text(action));
      await tester.tap(find.text(action));
      await tester.pump();
      expect(binding.requested, isTrue);
      Navigator.of(page).pop();
      await tester.pumpAndSettle();
      await closed;
      expect(find.text('验证码登录'), findsNothing);
      // Fail before constructing a URL. Neither test sends an SMS or contacts an API.
      binding.server.completeError(StateError('offline'));
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  }
}
