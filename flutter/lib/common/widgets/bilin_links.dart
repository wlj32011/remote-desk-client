import 'package:flutter_hbb/common.dart' show showToast;
import 'package:url_launcher/url_launcher.dart';

enum BilinLink {
  desktop('官网下载电脑端', '/#download'),
  privacy('隐私政策', '/guide/ios-privacy'),
  support('帮助与客服', '/guide/ios-support'),
  filing('工信部备案查询', '/', domain: 'beian.miit.gov.cn');

  const BilinLink(this.title, this.path, {this.domain = host});

  static const host = 'bilin.dccjin.cn';
  final String title;
  final String path;
  final String domain;
  Uri get url => Uri.parse('https://$domain$path');

  Future<void> open() async {
    try {
      if (await launchUrl(url, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // The OS may decline to open an external browser.
    }
    showToast('请在浏览器中打开 $url');
  }
}
