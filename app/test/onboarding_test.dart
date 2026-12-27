import 'dart:convert';

import 'package:baby_feed_tracker/models/entry.dart';
import 'package:baby_feed_tracker/onboarding/onboarding.dart';
import 'package:baby_feed_tracker/platform/browser.dart';
import 'package:baby_feed_tracker/screens/main_shell.dart';
import 'package:baby_feed_tracker/screens/onboarding_flow.dart';
import 'package:baby_feed_tracker/sync/api_client.dart';
import 'package:baby_feed_tracker/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'helpers.dart';

void main() {
  test('invite links start on the invite onboarding path', () async {
    final store = await newStore(signedIn: false);
    saveInvite('https://app.example/#/j/ABCD1234');
    expect(resolveOnboardingKind(store, signedIn: false), OnboardingKind.inviteNewUser);
    saveInvite(null);
    expect(resolveOnboardingKind(store, signedIn: false), OnboardingKind.ownerNewUser);
    expect(showsBabyStep(OnboardingKind.inviteNewUser), isFalse);
    expect(onboardingStepCount(OnboardingKind.ownerNewUser), 4);
  });

  test('signed-in user with empty profile still needs onboarding', () async {
    final store = await newStore(onboardingComplete: false);
    expect(needsOnboarding(store), isTrue);
    await store.setUserProfile(displayName: 'Alex', relationship: 'Dad');
    await store.setBabyName('River');
    await store.setBirthDate(DateTime(2026, 8, 1));
    await store.markOnboardingComplete();
    expect(needsOnboarding(store), isFalse);
  });

  test('an account that already has a baby skips setup, except to accept an invite', () async {
    final store = await newStore(onboardingComplete: false);
    await store.adoptBaby('baby-1', 'My baby');
    expect(needsOnboarding(store), isTrue);
    await store.adoptBaby('baby-1', 'My baby', birthDate: '2026-09-01');
    expect(needsOnboarding(store), isFalse);
    await store.adoptBaby('baby-1', 'River');
    expect(needsOnboarding(store), isFalse);

    saveInvite('https://app.example/#/j/ABCD1234');
    addTearDown(() => saveInvite(null));
    expect(needsOnboarding(store), isTrue);
  });

  test('a log or a family counts as a baby even without a name', () async {
    final logged = await newStore(onboardingComplete: false);
    await logged.applyRemote([entry(EntryType.bottle, testNow, ml: 90)], deletedIds: const {});
    expect(needsOnboarding(logged), isFalse);

    final member = await newStore(onboardingComplete: false);
    await member.setBabyAccess(team: true, canEdit: true);
    expect(needsOnboarding(member), isFalse);
  });

  test('a failed sync on an empty phone is not taken as an empty account', () async {
    final store = await newStore(onboardingComplete: false);
    expect(syncLeftAccountUnknown(store), isFalse);
    store.setSyncResult(error: 'offline');
    expect(syncLeftAccountUnknown(store), isTrue);
    await store.adoptBaby('baby-1', 'River');
    expect(syncLeftAccountUnknown(store), isFalse);
  });

  for (final existing in [true, false]) {
    testWidgets('signed-in Continue ${existing ? 'opens the dashboard for an existing baby' : 'asks a new account about the baby'}',
        (tester) async {
      phoneSize(tester);
      final store = await newStore(onboardingComplete: false);
      final patches = <Map<String, dynamic>>[];
      store.api = ApiClient(httpClient: MockClient((request) async {
        if (request.method == 'PATCH') patches.add(jsonDecode(request.body) as Map<String, dynamic>);
        return http.Response(
            jsonEncode(request.url.path.endsWith('/status') ? {'configured': true, 'web': {}} : {}), 200);
      }));
      var synced = false;
      store.performSync = () async {
        synced = true;
        if (existing) await store.adoptBaby('baby-1', 'River');
      };
      await tester.pumpWidget(MaterialApp(
        theme: buildTheme(Brightness.light),
        home: OnboardingFlow(store: store, kind: OnboardingKind.returningUser, initialStep: 2),
      ));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Dad'));
      await tester.tap(find.text('Dad'));
      store.setSyncing(true); // Another sync is under way: wait for it.
      await tester.tap(find.text('Continue'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(synced, isFalse);
      store.setSyncing(false);
      await tester.pumpAndSettle();
      expect(synced, isTrue);

      expect(find.byType(MainShell), existing ? findsOneWidget : findsNothing);
      expect(patches.any((p) => p['relationship'] == 'Dad' && p['baby_id'] == 'baby-1'), existing);
    });
  }

  test('a sync still running is not taken as an empty account', () async {
    final store = await newStore(onboardingComplete: false);
    store.setSyncing(true);
    expect(syncLeftAccountUnknown(store), isTrue);
  });

  testWidgets('a failed sync keeps a signed-in parent off the baby step', (tester) async {
    phoneSize(tester);
    final store = await newStore(onboardingComplete: false);
    store.api = ApiClient(
        httpClient: MockClient((request) async => http.Response(
            jsonEncode(request.url.path.endsWith('/status') ? {'configured': true, 'web': {}} : {}), 200)));
    store.performSync = () async => store.setSyncResult(error: 'offline');
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: OnboardingFlow(store: store, kind: OnboardingKind.returningUser, initialStep: 2),
    ));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Dad'));
    await tester.tap(find.text('Dad'));
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    expect(find.text('offline'), findsOneWidget);
    expect(find.text('Baby\'s name'), findsNothing);
  });

  testWidgets('a parent who signed in during setup is not offered account creation', (tester) async {
    phoneSize(tester);
    final store = await newStore(signedIn: false);
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: OnboardingFlow(store: store, kind: OnboardingKind.ownerNewUser, initialStep: 2),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Create account'), findsOneWidget);

    await store.rememberSession(accessToken: 'a', refreshToken: 'r', userId: 'user-1', email: 'parent@example.com');
    await tester.ensureVisible(find.text('Dad'));
    await tester.tap(find.text('Dad')); // Rebuilds the step, as a failed log in does.
    await tester.pumpAndSettle();
    expect(find.text('Create account'), findsNothing);
    expect(find.text('Continue'), findsOneWidget);
  });
}
