import 'dart:async';
import 'dart:convert';

import 'package:baby_feed_tracker/screens/profile_screen.dart';
import 'package:baby_feed_tracker/sync/api_client.dart';
import 'package:baby_feed_tracker/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'helpers.dart';

void main() {
  testWidgets('the account stays until the login is deleted, and a retry does not delete the login twice', (tester) async {
    phoneSize(tester);
    final store = await newStore();
    var serverDeletes = 0;
    var serverStatus = 500;
    var answer = Completer<void>();
    store.api = ApiClient(httpClient: MockClient((req) async {
      if (req.method == 'DELETE' && req.url.path == '/v1/me') {
        serverDeletes++;
        await answer.future;
        return http.Response('', serverStatus);
      }
      return http.Response(jsonEncode({'configured': true, 'web': {}, 'invites': []}), 200);
    }));
    var logins = 0;
    Object? loginError = ApiException('Sign in again first.');
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: Scaffold(
        body: ProfileScreen(
          store: store,
          deleteLogin: (_, email) async {
            expect(email, store.userEmail);
            logins++;
            await answer.future;
            if (loginError != null) throw loginError;
          },
        ),
      ),
    ));
    await tester.pumpAndSettle();

    Future<void> delete() async {
      answer = Completer<void>();
      await tester.scrollUntilVisible(find.text('Delete account'), 200, scrollable: find.byType(Scrollable).first);
      await tester.ensureVisible(find.text('Delete account'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete account'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.bySemanticsLabel('Please wait'), findsOneWidget);
      answer.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.bySemanticsLabel('Please wait'), findsNothing, reason: 'the spinner goes when the server has answered');
    }

    await delete();
    expect(find.text('Sign in again first.'), findsOneWidget);
    expect((logins, serverDeletes, store.signedIn), (1, 0, true));
    await tester.pumpAndSettle(const Duration(seconds: 5));

    loginError = null;
    await delete();
    expect((logins, serverDeletes, store.signedIn), (2, 1, true));
    await tester.pumpAndSettle(const Duration(seconds: 5));

    serverStatus = 204;
    await delete();
    await tester.pumpAndSettle();
    expect((logins, serverDeletes, store.signedIn), (2, 2, false));
  });
}
