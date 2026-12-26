import 'package:flutter/services.dart';
import 'package:flutter_hbb/common/widgets/bilin_links.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Mobile download and help links contain no account data', () async {
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final urls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'launch') return false;
      urls.add(call.arguments['url'] as String);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await BilinLink.desktop.open();
    await BilinLink.privacy.open();
    await BilinLink.support.open();
    await BilinLink.filing.open();

    expect(urls, [
      'https://bilin.dccjin.cn/#download',
      'https://bilin.dccjin.cn/guide/ios-privacy',
      'https://bilin.dccjin.cn/guide/ios-support',
      'https://beian.miit.gov.cn/',
    ]);
  });
}
