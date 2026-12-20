import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common/widgets/bilin_links.dart';
import 'package:http/http.dart' as http;

/// A deletion challenge has a different purpose from login or password reset.
/// The server derives the account and SMS recipient from the signed-in session.
class BilinDeleteApi {
  BilinDeleteApi(this._token, this._client);

  final String _token;
  final http.Client _client;

  Future<void> requestCode() => _post('delete-code', {}, 'sent');

  Future<void> delete(String code) {
    if (!RegExp(r'^[0-9]{6}$').hasMatch(code)) {
      throw const FormatException('请输入六位验证码');
    }
    return _post('delete-account', {'confirm': true, 'code': code}, 'deleted');
  }

  Future<void> _post(
      String path, Map<String, dynamic> data, String expected) async {
    if (_token.isEmpty) throw const FormatException('请重新登录后再试');
    final request =
        http.Request('POST', Uri.https(BilinLink.host, '/api/bilin/$path'))
          ..followRedirects = false
          ..headers.addAll({
            'Authorization': 'Bearer $_token',
            'Content-Type': 'application/json',
          })
          ..body = jsonEncode(data);
    final response = await _client
        .send(request)
        .then(http.Response.fromStream)
        .timeout(const Duration(seconds: 15));
    if (response.statusCode == 401) {
      throw const FormatException('登录已失效，请重新登录');
    }
    if (response.statusCode != 200 && response.statusCode != 400) {
      throw const FormatException('服务暂时不可用，请稍后再试');
    }
    final body = jsonDecode(utf8.decode(response.bodyBytes));
    if (body is Map && response.statusCode == 400 && body['error'] is String) {
      throw FormatException(body['error']);
    }
    if (response.statusCode != 200 || body is! Map || body[expected] != true) {
      throw const FormatException('未收到操作成功的确认，请稍后重试');
    }
  }
}

class BilinDeleteDialog extends StatefulWidget {
  const BilinDeleteDialog({
    super.key,
    required this.phone,
    required this.requestCode,
    required this.confirm,
  });

  final String phone;
  final Future<void> Function() requestCode;
  final Future<void> Function(String) confirm;

  @override
  State<BilinDeleteDialog> createState() => _BilinDeleteDialogState();
}

class _BilinDeleteDialogState extends State<BilinDeleteDialog> {
  final _code = TextEditingController();
  bool _busy = false;
  bool _agreed = false;
  int _seconds = 0;
  String _message = '';
  Timer? _ticker;

  @override
  void dispose() {
    _ticker?.cancel();
    _code.dispose();
    super.dispose();
  }

  Future<void> _submit({required bool deleting}) async {
    if (_busy || (deleting && (!_agreed || _code.text.length != 6))) return;
    setState(() {
      _busy = true;
      _message = '';
    });
    try {
      if (deleting) {
        await widget.confirm(_code.text);
        if (mounted) Navigator.of(context).pop(true);
        return;
      }
      await widget.requestCode();
      if (!mounted) return;
      _seconds = 60;
      _ticker?.cancel();
      _ticker = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!mounted) return timer.cancel();
        setState(() => _seconds--);
        if (_seconds <= 0) timer.cancel();
      });
    } on FormatException catch (e) {
      _message = e.source == null ? e.message : '服务响应异常，请稍后重试';
    } catch (_) {
      _message = deleting ? '未收到注销结果，请检查网络和登录状态' : '发送失败，请检查网络后重试';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final phone = widget.phone;
    final masked = phone.length == 11
        ? '${phone.substring(0, 3)}****${phone.substring(7)}'
        : '当前手机号';
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        scrollable: true,
        title: const Text('注销账号'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('注销后，账号、云端设备列表和分享记录将永久删除，所有设备上的登录将失效。电脑上的文件不会被删除。'),
            const SizedBox(height: 12),
            Text('验证手机号 $masked'),
            TextField(
              controller: _code,
              enabled: !_busy,
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(6),
              ],
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(hintText: '六位注销验证码'),
            ),
            TextButton(
              onPressed:
                  _busy || _seconds > 0 ? null : () => _submit(deleting: false),
              child: Text(_seconds > 0 ? '已发送，$_seconds 秒后可重发' : '获取注销验证码'),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text('我确认注销后无法恢复'),
              value: _agreed,
              onChanged:
                  _busy ? null : (v) => setState(() => _agreed = v == true),
            ),
            if (_message.isNotEmpty)
              Text(_message,
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ],
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            style: TextButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error),
            onPressed: !_busy && _agreed && _code.text.length == 6
                ? () => _submit(deleting: true)
                : null,
            child: const Text('永久注销'),
          ),
        ],
      ),
    );
  }
}
