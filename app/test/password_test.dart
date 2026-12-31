import 'dart:async';
import 'dart:convert';

import 'package:baby_feed_tracker/auth/firebase_sign_in.dart';
import 'package:baby_feed_tracker/data/feeding_store.dart';
import 'package:baby_feed_tracker/main.dart';
import 'package:baby_feed_tracker/platform/browser.dart';
import 'package:baby_feed_tracker/screens/password_screens.dart';
import 'package:baby_feed_tracker/sync/api_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'helpers.dart';

Future<FeedingStore> signedOut(WidgetTester tester) async {
  phoneSize(tester);
  final store = FeedingStore();
  await store.load();
  store.api = ApiClient(
    base: 'http://api.test',
    httpClient: MockClient((_) async => http.Response(jsonEncode({'configured': true, 'web': {}}), 200)),
  );
  return store;
}

Future<void> openApp(WidgetTester tester, FeedingStore store) async {
  await tester.pumpWidget(BabyFeedTrackerApp(store: store));
  await tester.pumpAndSettle();
}

Future<void> tap(WidgetTester tester, String text) async {
  await tester.ensureVisible(find.text(text).last);
  await tester.pumpAndSettle();
  await tester.tap(find.text(text).last);
  await tester.pumpAndSettle();
}

Finder box(String label) => find.widgetWithText(TextField, label);

void main() {
  setUp(() {
    stubSendPasswordReset = null;
    stubPasswordResetEmail = null;
    stubSetNewPassword = null;
    stubVerifyEmail = null;
    takeEmailAction();
  });

  testWidgets('forgot password: the typed email is carried over, checked, then sent a link', (tester) async {
    final sent = <String>[];
    stubSendPasswordReset = (email) async => sent.add(email);
    await openApp(tester, await signedOut(tester));
    await tap(tester, 'I already have an account');
    await tester.enterText(box('Email'), 'asha');

    // Equal gaps above and below the link, which is 48 px tall.
    final link = tester.getRect(find.widgetWithText(TextButton, 'Forgot password?'));
    expect(link.height, 48);
    expect(link.top - tester.getRect(box('Password')).bottom, 12);
    expect(tester.getRect(find.widgetWithText(FilledButton, 'Sign in')).top - link.bottom, 12);

    await tap(tester, 'Forgot password?');
    expect(find.widgetWithText(TextField, 'asha'), findsOneWidget);
    await tap(tester, 'Send reset link');
    expect(find.text('Enter a valid email address.'), findsOneWidget);
    expect(sent, isEmpty);

    await tester.enterText(box('Email'), ' asha@example.com ');
    await tap(tester, 'Send reset link');
    expect(sent, ['asha@example.com']);
    expect(find.text('Welcome back'), findsOneWidget);
    expect(find.text('If there’s an account for this email, we’ve sent a link.'), findsOneWidget);
  });

  testWidgets('an invited person is told to come back to the tab that holds the invite', (tester) async {
    stubSendPasswordReset = (_) async {};
    final store = await signedOut(tester);
    saveInvite('AbC-0123456789_xyzABCD');
    addTearDown(() => saveInvite(null));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(onPressed: () => openForgotPassword(context, store, 'asha@example.com'), child: const Text('open')),
        ),
      ),
    ));
    await tap(tester, 'open');
    await tap(tester, 'Send reset link');
    expect(find.textContaining('come back to this tab'), findsOneWidget);
  });

  testWidgets('a reset email that cannot be sent says so, and can be tried again', (tester) async {
    var fail = true;
    stubSendPasswordReset = (_) async {
      if (fail) throw Exception('too many requests');
    };
    await openApp(tester, await signedOut(tester));
    await tap(tester, 'I already have an account');
    await tap(tester, 'Forgot password?');
    await tester.enterText(box('Email'), 'asha@example.com');
    await tap(tester, 'Send reset link');
    expect(find.text('Could not send the email. Try again later.'), findsOneWidget);
    fail = false;
    await tap(tester, 'Send reset link');
    expect(find.text('Welcome back'), findsOneWidget);
  });

  testWidgets('a password that cannot be saved says why and stays on the screen', (tester) async {
    Object error = ApiException('Choose a stronger password.');
    stubPasswordResetEmail = (_) async => 'asha@example.com';
    stubSetNewPassword = (_, __) async => throw error;
    captureEmailAction(Uri.parse('https://app.test/?mode=resetPassword&oobCode=abc'));
    await openApp(tester, await signedOut(tester));
    await tester.enterText(box('New password'), 'long enough');
    await tester.enterText(box('Confirm new password'), 'long enough');
    for (final (thrown, shown) in [
      (error, 'Choose a stronger password.'),
      (ApiException('This link has expired or was already used.', status: 400), 'Go back and tap “Forgot password?” for a new one.'),
      (Exception('offline'), 'Could not change your password. Try again in a moment.'),
    ]) {
      error = thrown;
      await tap(tester, 'Forgot Password');
      expect(find.textContaining(shown), findsOneWidget);
      expect(find.byType(NewPasswordScreen), findsOneWidget);
    }
  });

  testWidgets('Back while the email is being sent leaves sign-in on screen', (tester) async {
    final sent = Completer<void>();
    stubSendPasswordReset = (_) => sent.future;
    await openApp(tester, await signedOut(tester));
    await tap(tester, 'I already have an account');
    await tap(tester, 'Forgot password?');
    await tester.enterText(box('Email'), 'asha@example.com');
    await tester.tap(find.text('Send reset link'));
    await tester.pump();
    await tester.tap(find.byTooltip('Back'));
    await tester.pump(const Duration(milliseconds: 50)); // still leaving
    sent.complete();
    await tester.pumpAndSettle();
    expect(find.text('Welcome back'), findsOneWidget);
  });

  testWidgets('forgot password is not offered while creating an account', (tester) async {
    await openApp(tester, await signedOut(tester));
    await tap(tester, 'I already have an account');
    expect(find.text('Forgot password?'), findsOneWidget);
    await tap(tester, 'New here? Create an account');
    expect(find.text('Create your account'), findsOneWidget);
    expect(find.text('Forgot password?'), findsNothing);
  });

  testWidgets('the emailed link sets a new password and lands on sign-in', (tester) async {
    final saved = <(String, String)>[];
    stubPasswordResetEmail = (code) async => 'asha@example.com';
    stubSetNewPassword = (code, password) async => saved.add((code, password));
    captureEmailAction(Uri.parse('https://app.test/?mode=resetPassword&oobCode=abc&apiKey=k'));
    await openApp(tester, await signedOut(tester));

    expect(find.byType(NewPasswordScreen), findsOneWidget);
    expect(find.widgetWithText(TextField, 'asha@example.com'), findsOneWidget);
    await tester.enterText(box('New password'), 'short');
    await tap(tester, 'Forgot Password');
    expect(find.text('Enter a valid email and a password of at least 8 characters.'), findsOneWidget);
    await tester.enterText(box('New password'), 'long enough');
    await tester.enterText(box('Confirm new password'), 'long enouhg');
    await tap(tester, 'Forgot Password');
    expect(find.text('The two passwords don’t match.'), findsOneWidget);
    expect(saved, isEmpty);

    // One eye shows both.
    await tester.tap(find.byTooltip('Show password').last);
    await tester.pump();
    expect(tester.widget<TextField>(box('New password')).obscureText, isFalse);
    expect(tester.widget<TextField>(box('Confirm new password')).obscureText, isFalse);

    await tester.enterText(box('Confirm new password'), 'long enough');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(saved, [('abc', 'long enough')]);
    expect(find.text('Welcome back'), findsOneWidget);
    expect(find.text('Password changed. Sign in with your new password.'), findsOneWidget);
  });

  testWidgets('a used link says so and offers nothing to submit; back changes nothing', (tester) async {
    var saves = 0;
    stubPasswordResetEmail = (_) async => throw ApiException('This link has expired or was already used.', status: 400);
    stubSetNewPassword = (_, __) async => saves++;
    captureEmailAction(Uri.parse('https://app.test/?mode=resetPassword&oobCode=old'));
    await openApp(tester, await signedOut(tester));

    expect(find.textContaining('This link has expired or was already used.'), findsOneWidget);
    expect(find.byType(FilledButton).hitTestable(), findsNothing);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Welcome back'), findsOneWidget);
    expect(saves, 0);
  });

  testWidgets('a verification link verifies the email and sends them back to where they signed up', (tester) async {
    final codes = <String>[];
    stubVerifyEmail = (code) async => codes.add(code);
    captureEmailAction(Uri.parse('https://app.test/?mode=verifyEmail&oobCode=v1'));
    await openApp(tester, await signedOut(tester));

    expect(codes, ['v1']);
    // Not the sign-in form: an invite would be lost by signing in here.
    expect(find.text('Get started'), findsOneWidget);
    expect(find.text('Email verified. Go back to where you signed up to carry on.'), findsOneWidget);
  });

  testWidgets('someone still signed in is not told to sign in', (tester) async {
    phoneSize(tester);
    stubPasswordResetEmail = (_) async => 'parent@example.com';
    stubSetNewPassword = (_, __) async {};
    final store = await newStore();
    store.api = ApiClient(httpClient: MockClient((_) async => http.Response(jsonEncode({'configured': true, 'web': {}}), 200)));
    captureEmailAction(Uri.parse('https://app.test/?mode=resetPassword&oobCode=abc'));
    await openApp(tester, store);
    await tester.enterText(box('New password'), 'long enough');
    await tester.enterText(box('Confirm new password'), 'long enough');
    await tap(tester, 'Forgot Password');
    expect(find.text('Password changed.'), findsOneWidget);
  });

  test('other links are not email actions, and other kinds of email go to Firebase', () {
    for (final url in ['https://app.test/', 'https://app.test/?mode=resetPassword']) {
      stubRedirect = null;
      captureEmailAction(Uri.parse(url));
      expect((takeEmailAction(), stubRedirect), (null, null), reason: url);
    }
    captureEmailAction(Uri.parse('https://app.test/?mode=recoverEmail&oobCode=x&apiKey=k'));
    expect(takeEmailAction(), isNull);
    expect(stubRedirect, '/__/auth/action?mode=recoverEmail&oobCode=x&apiKey=k');
  });
}
