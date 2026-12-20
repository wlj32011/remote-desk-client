import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/mobile/pages/bilin_delete_account.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('Deletion is scoped to the signed-in session, without a user ID',
      () async {
    final paths = <String>[];
    final client = MockClient((request) async {
      expect(request.method, 'POST');
      expect(request.url.origin, 'https://bilin.dccjin.cn');
      expect(request.headers['Authorization'], 'Bearer test-session');
      expect(request.followRedirects, isFalse);
      paths.add(request.url.path);
      if (request.url.path.endsWith('/delete-code')) {
        expect(jsonDecode(request.body), isEmpty);
        return http.Response('{"sent":true}', 200);
      }
      expect(jsonDecode(request.body), {'code': '000038', 'confirm': true});
      return http.Response('{"deleted":true}', 200);
    });
    final api = BilinDeleteApi('test-session', client);
    await api.requestCode();
    expect(() => api.delete('1'), throwsFormatException);
    await api.delete('000038');
    expect(paths, ['/api/bilin/delete-code', '/api/bilin/delete-account']);
    final bad = BilinDeleteApi('test-session',
        MockClient((r) async => http.Response('{"deleted":false}', 200)));
    await expectLater(bad.delete('000038'), throwsFormatException);
  });

  testWidgets('Six digits and explicit consent are required before deletion',
      (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var calls = 0;
    var sends = 0;
    bool? result;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
                builder: (context) => TextButton(
                    onPressed: () async {
                      result = await showDialog<bool>(
                          context: context,
                          builder: (_) => BilinDeleteDialog(
                              phone: '13000000001',
                              requestCode: () async {
                                sends++;
                              },
                              confirm: (code) async {
                                expect(code, '012345');
                                calls++;
                                if (calls == 1) {
                                  throw const FormatException('验证码不对');
                                }
                              }));
                    },
                    child: const Text('open'))))));
    Future<void> tap(String text) async {
      await tester.ensureVisible(find.text(text));
      await tester.pumpAndSettle();
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();
    }

    await tap('open');
    expect(find.textContaining('130****0001'), findsOneWidget);
    await tap('取消');
    expect(result, false);
    expect(calls, 0);
    expect(sends, 0);
    await tap('open');
    await tap('获取注销验证码');
    expect(sends, 1);
    await tester.enterText(find.byType(TextField), '012345');
    await tester.pump();
    await tap('永久注销');
    expect(calls, 0);
    await tap('我确认注销后无法恢复');
    await tap('永久注销');
    expect(calls, 1);
    expect(find.text('验证码不对'), findsOneWidget);
    await tap('永久注销');
    expect(calls, 2);
    expect(result, true);
    expect(find.byType(BilinDeleteDialog), findsNothing);
  });
}
