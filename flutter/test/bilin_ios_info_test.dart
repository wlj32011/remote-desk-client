import 'package:flutter/services.dart';
import 'package:flutter_hbb/common/widgets/bilin_ios_info.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('iOS privacy and support open public URLs without account data',
      () async {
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

    await BilinIosInfo.privacy.open();
    await BilinIosInfo.support.open();

    expect(urls, [
      'https://bilin.dccjin.cn/guide/ios-privacy',
      'https://bilin.dccjin.cn/guide/ios-support',
    ]);
  });
}
