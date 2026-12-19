import 'package:flutter_hbb/common.dart' show showToast;
import 'package:url_launcher/url_launcher.dart';

enum BilinIosInfo {
  privacy('隐私政策', 'ios-privacy'),
  support('帮助与客服', 'ios-support');

  const BilinIosInfo(this.title, this.slug);

  final String title;
  final String slug;

  Future<void> open() async {
    final url = Uri.https('bilin.dccjin.cn', '/guide/$slug');
    try {
      if (await launchUrl(url, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // The OS may decline to open an external browser.
    }
    showToast('请在浏览器中打开 $url');
  }
}
