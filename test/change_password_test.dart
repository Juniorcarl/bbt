import 'dart:convert';
import 'dart:io';

import 'package:bbt/widgets/change_password.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  group('changePassword', () {
    late HttpServer server;
    late GoTrueClient auth;
    late List<String> calls;
    Map<String, dynamic>? update;

    // A pretend sign-in server on this computer. The right password is "old12345".
    setUp(() async {
      HttpOverrides.global = null; // flutter_test blocks all network calls, even to this computer
      calls = [];
      update = null;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final user = {
        'id': 'aaaaaaaa-0000-4000-8000-000000000001', 'aud': 'authenticated', 'email': 'a@example.com',
        'app_metadata': <String, dynamic>{}, 'user_metadata': <String, dynamic>{}, 'created_at': '2026-01-01T00:00:00Z',
      };
      String part(Object o) => base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');
      final jwt = '${part({'alg': 'HS256', 'typ': 'JWT'})}.${part({'sub': user['id'], 'exp': 4102444800})}.c2ln';
      server.listen((r) async {
        final text = await utf8.decoder.bind(r).join();
        final body = text.isEmpty ? <String, dynamic>{} : jsonDecode(text) as Map<String, dynamic>;
        calls.add('${r.method} ${r.uri}');
        Object reply = <String, dynamic>{};
        if (r.uri.path == '/token') {
          if (body['password'] == 'old12345') {
            reply = {'access_token': jwt, 'token_type': 'bearer', 'expires_in': 3600, 'refresh_token': 'r', 'user': user};
          } else {
            r.response.statusCode = 400;
            reply = {'code': 400, 'error_code': 'invalid_credentials', 'msg': 'Invalid login credentials'};
          }
        } else if (r.uri.path == '/user') {
          update = body;
          reply = user;
        }
        r.response.headers.contentType = ContentType.json;
        r.response.write(jsonEncode(reply));
        await r.response.close();
      });
      auth = GoTrueClient(
          url: 'http://127.0.0.1:${server.port}', autoRefreshToken: false, flowType: AuthFlowType.implicit);
    });
    tearDown(() => server.close(force: true));

    test('a wrong current password changes nothing', () async {
      await auth.signInWithPassword(email: 'a@example.com', password: 'old12345');
      expect(await changePassword(auth, 'guess123', 'new12345'), 'Your current password is wrong.');
      expect(update, isNull);
      expect(auth.currentSession, isNotNull, reason: 'the owner stays signed in');
    });

    test('the right one changes it and signs out other devices only', () async {
      await auth.signInWithPassword(email: 'a@example.com', password: 'old12345');
      expect(await changePassword(auth, 'old12345', 'new12345'), isNull);
      expect(update, containsPair('password', 'new12345'));
      expect(update, containsPair('current_password', 'old12345'));
      expect(calls.last, contains('scope=others'));
      expect(auth.currentSession, isNotNull);
    });

    test('signed out: does nothing', () async {
      expect(await changePassword(auth, 'old12345', 'new12345'), isNotNull);
      expect(calls, isEmpty);
    });
  });

  group('the dialog', () {
    Future<List<(String, String)>> open(WidgetTester tester, String? result) async {
      final sent = <(String, String)>[];
      await tester.pumpWidget(MaterialApp(
        home: ChangePasswordDialog(onChange: (c, n) async {
          sent.add((c, n));
          return result;
        }),
      ));
      return sent;
    }

    Future<void> submit(WidgetTester tester, String current, String next) async {
      await tester.enterText(find.byType(TextField).first, current);
      await tester.enterText(find.byType(TextField).last, next);
      await tester.tap(find.text('Change'));
      await tester.pumpAndSettle();
    }

    testWidgets('needs the current password and a decent new one', (tester) async {
      final sent = await open(tester, null);
      await submit(tester, '', 'new12345');
      expect(find.text('Enter your current password.'), findsOneWidget);
      for (final bad in ['short1', 'onlyletters', '1234567890']) {
        await submit(tester, 'old12345', bad);
        expect(find.textContaining('at least 8 characters'), findsOneWidget, reason: bad);
      }
      await submit(tester, 'old12345', 'old12345');
      expect(find.textContaining('not using now'), findsOneWidget);
      expect(sent, isEmpty);
    });

    testWidgets('stays open and explains when it fails', (tester) async {
      final sent = await open(tester, 'Your current password is wrong.');
      await submit(tester, 'guess123', 'new12345');
      expect(sent, [('guess123', 'new12345')]);
      expect(find.text('Your current password is wrong.'), findsOneWidget);
      expect(find.text('Change'), findsOneWidget);
    });
  });
}
