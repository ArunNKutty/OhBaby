import 'dart:convert';

import 'package:baby_feed_tracker/auth/session_recovery.dart';
import 'package:baby_feed_tracker/data/feeding_store.dart';
import 'package:baby_feed_tracker/models/entry.dart';
import 'package:baby_feed_tracker/onboarding/onboarding.dart';
import 'package:baby_feed_tracker/platform/browser.dart';
import 'package:baby_feed_tracker/screens/main_shell.dart';
import 'package:baby_feed_tracker/screens/login_screen.dart';
import 'package:baby_feed_tracker/screens/onboarding_flow.dart';
import 'package:baby_feed_tracker/sync/api_client.dart';
import 'package:baby_feed_tracker/sync/sync_service.dart';
import 'package:baby_feed_tracker/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image_picker/image_picker.dart';

import 'helpers.dart';

void main() {
  test('invite links start on the invite onboarding path', () async {
    final store = await newStore(signedIn: false);
    saveInvite('https://app.example/#/j/ABCD1234');
    expect(resolveOnboardingKind(store, signedIn: false), OnboardingKind.inviteNewUser);
    saveInvite(null);
    expect(resolveOnboardingKind(store, signedIn: false), OnboardingKind.ownerNewUser);
    expect(showsBabyStep(OnboardingKind.inviteNewUser), isFalse);
    expect(onboardingStepCount(OnboardingKind.ownerNewUser), 5);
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
        home: OnboardingFlow(store: store, kind: OnboardingKind.returningUser, initialStep: relationshipStep),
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

  for (final renewable in [true, false]) {
    testWidgets('an expired token on the name step is ${renewable ? 'renewed' : 'followed by signing in again'}',
        (tester) async {
      phoneSize(tester);
      final store = await newStore(onboardingComplete: false);
      await store.rememberSession(accessToken: 'old', refreshToken: 'r', userId: 'user-1', email: 'parent@example.com');
      final names = <String>[];
      store.api = ApiClient(httpClient: MockClient((request) async {
        http.Response answer(Object body) => http.Response(jsonEncode(body), 200);
        if (request.url.path.endsWith('/status')) return answer({'configured': true, 'web': {}});
        if (request.url.path == '/v1/auth/refresh') {
          return renewable ? answer({'access_token': 'new', 'refresh_token': 'next'}) : http.Response('', 401);
        }
        if (request.headers['Authorization'] != 'Bearer new') return http.Response('', 401);
        final body = request.method == 'PATCH' ? jsonDecode(request.body) as Map<String, dynamic> : const {};
        if (body['display_name'] case final String name) names.add(name);
        return answer({});
      }));
      store.performSync = () async {};
      await tester.pumpWidget(MaterialApp(
        theme: buildTheme(Brightness.light),
        home: OnboardingFlow(store: store, kind: OnboardingKind.returningUser, initialStep: relationshipStep),
      ));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Dad'));
      await tester.tap(find.text('Dad'));
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();

      expect(find.textContaining('401'), findsNothing);
      expect(names, renewable ? ['parent'] : isEmpty);
      expect(find.text('Baby\'s name'), renewable ? findsOneWidget : findsNothing);
      expect(find.byType(LoginScreen), renewable ? findsNothing : findsOneWidget);
    });
  }

  testWidgets('a sign-in the sync cannot renew asks them to sign in, not for the baby', (tester) async {
    phoneSize(tester);
    final store = await newStore(onboardingComplete: false);
    await store.rememberSession(
        accessToken: 'old', refreshToken: 'r', userId: 'user-1', email: 'parent@example.com', displayName: 'Sam');
    store.api = ApiClient(
        httpClient: MockClient((request) async => http.Response(jsonEncode({'configured': true, 'web': {}}), 200)));
    store.performSync = () async => store.requireSignIn();
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: OnboardingFlow(store: store, kind: OnboardingKind.returningUser, initialStep: relationshipStep),
    ));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Dad'));
    await tester.tap(find.text('Dad'));
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    expect(find.byType(LoginScreen), findsOneWidget);
  });

  testWidgets('signing in again clears the message, also when it changes the baby', (tester) async {
    phoneSize(tester);
    final store = await newStore(onboardingComplete: false);
    Future<void> signIn() => store.rememberSession(
        accessToken: 'new', refreshToken: 'r', userId: 'user-1', email: 'parent@example.com', displayName: 'Sam');
    await signIn();
    store.api = ApiClient(
        httpClient: MockClient((request) async => http.Response(jsonEncode({'configured': false}), 200)));
    store.performSync = () async => store.requireSignIn();
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: OnboardingFlow(store: store, kind: OnboardingKind.returningUser, initialStep: relationshipStep),
    ));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Dad'));
    await tester.tap(find.text('Dad'));
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    await signIn();
    await store.adoptBaby('baby-1', 'River');
    Navigator.of(tester.element(find.byType(LoginScreen))).pop(true);
    await tester.pumpAndSettle();

    expect(find.textContaining('ran out'), findsNothing);
  });

  testWidgets('signing in again after setup was cut short still sends the role', (tester) async {
    phoneSize(tester);
    final store = await newStore(onboardingComplete: false);
    Future<void> signIn() =>
        store.rememberSession(accessToken: 'new', refreshToken: 'r', userId: 'user-1', email: 'parent@example.com');
    await signIn();
    await store.adoptBaby('baby-1', 'River');
    await store.setUserProfile(relationship: 'Dad');
    final patches = <Map<String, dynamic>>[];
    store.api = ApiClient(httpClient: MockClient((request) async {
      if (request.method == 'PATCH') patches.add(jsonDecode(request.body) as Map<String, dynamic>);
      return http.Response(jsonEncode({'configured': false}), 200);
    }));
    saveRecovery(SessionRecovery(store).encode());
    await tester.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: MainShell(store: store)));
    await tester.pumpAndSettle();

    await signIn();
    Navigator.of(tester.element(find.byType(LoginScreen))).pop(true);
    await tester.pumpAndSettle();

    expect(patches, [{'relationship': 'Dad', 'baby_id': 'baby-1'}]);
    expect(store.onboardingComplete, isTrue);
  });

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
      home: OnboardingFlow(store: store, kind: OnboardingKind.returningUser, initialStep: relationshipStep),
    ));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Dad'));
    await tester.tap(find.text('Dad'));
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    expect(find.text('offline'), findsOneWidget);
    expect(find.text('Baby\'s name'), findsNothing);
  });

  Future<FeedingStore> open(WidgetTester tester,
      {bool signedIn = false, OnboardingKind kind = OnboardingKind.ownerNewUser, int step = 0, Future<XFile?> Function()? pickPhoto}) async {
    phoneSize(tester);
    final store = await newStore(signedIn: signedIn, onboardingComplete: false);
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: OnboardingFlow(store: store, kind: kind, initialStep: step, pickPhoto: pickPhoto),
    ));
    await tester.pumpAndSettle();
    return store;
  }

  Future<void> tap(WidgetTester tester, String label) async {
    await tester.ensureVisible(find.text(label));
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
  }

  testWidgets('a new parent sees what the app does, then creates an account without the role question', (tester) async {
    await open(tester);
    await tap(tester, 'Get started');
    expect(find.text('Everything in one place, even at 3am.'), findsOneWidget);
    await tap(tester, 'Skip');
    expect(find.text('Create your account'), findsOneWidget);
    expect(find.text('Sign up with Google'), findsOneWidget);
    expect(find.text('Who are you to the baby?'), findsNothing);
    await tap(tester, 'Create account');
    expect(find.text('Enter your name.'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Your name'), 'Alex');
    await tester.enterText(find.widgetWithText(TextField, 'Email'), 'alex.example.com');
    await tester.enterText(find.widgetWithText(TextField, 'Password'), 'long enough');
    await tap(tester, 'Create account');
    expect(find.textContaining('Enter a valid email'), findsOneWidget);
  });

  testWidgets('an existing parent signs in from the first screen, and can move between the two forms', (tester) async {
    await open(tester);
    await tap(tester, 'I already have an account');
    expect(find.text('Welcome back'), findsOneWidget);
    expect(find.text('Your name'), findsNothing);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Get started'), findsOneWidget);
    await tap(tester, 'I already have an account');
    await tap(tester, 'New here? Create an account');
    expect(find.text('Create your account'), findsOneWidget);
    await tap(tester, 'Already have an account? Sign in');
    expect(find.text('Continue with Google'), findsOneWidget);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Create your account'), findsOneWidget);
  });

  testWidgets('a parent who is already signed in is asked who they are, not to create an account', (tester) async {
    final store = await open(tester, step: 1);
    await store.rememberSession(accessToken: 'a', refreshToken: 'r', userId: 'user-1', email: 'parent@example.com');
    await tap(tester, 'Continue');
    expect(find.text('Create account'), findsNothing);
    expect(find.text('Who are you to the baby?'), findsOneWidget);
    expect(find.byTooltip('Back'), findsNothing);
    expect(find.text('Your name'), findsOneWidget, reason: 'the account has no name yet');
  });

  testWidgets('Other keeps the word the parent types', (tester) async {
    final store = await open(tester, signedIn: true, kind: OnboardingKind.returningUser, step: relationshipStep);
    await tap(tester, 'Continue');
    expect(find.text('Choose who you are to the baby.'), findsOneWidget);
    await tap(tester, 'Other');
    // Passing a chip's own word on the way keeps the field open.
    await tester.enterText(find.byType(TextField).last, 'Mum');
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Mum\'s friend');
    await tap(tester, 'Continue');
    expect(store.membershipRelationship, 'Mum\'s friend');
    expect(find.text('Baby\'s name'), findsOneWidget);
  });

  testWidgets('a photo can be added on the baby step, and a failure is shown', (tester) async {
    final photo = base64Decode('R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7');
    var fails = true;
    final store = await open(tester,
        signedIn: true,
        kind: OnboardingKind.returningUser,
        step: babyStep,
        pickPhoto: () async => fails ? throw Exception('no access') : XFile.fromData(photo));
    // The picture itself can be pressed with a screen reader too.
    expect(tester.widget<Semantics>(find.byWidgetPredicate((w) => w is Semantics && w.properties.label == 'Add a photo')).properties.onTap, isNotNull);
    await tap(tester, 'Add a photo');
    expect(find.text('The photo could not be added.'), findsOneWidget);
    fails = false;
    await tap(tester, 'Add a photo');
    expect(store.babyPhoto, photo);
    expect(find.text('The photo could not be added.'), findsNothing);
    expect(find.text('Change photo'), findsOneWidget);
    fails = true;
    await tap(tester, 'Change photo');
    await tap(tester, 'Choose another photo');
    expect(find.text('The photo could not be added.'), findsOneWidget);
    await tap(tester, 'Change photo');
    await tap(tester, 'Remove photo');
    expect(store.babyPhoto, isNull);
    expect(find.text('The photo could not be added.'), findsNothing);
  });

  testWidgets('joining a family sends who they are, and a failed try can be repeated', (tester) async {
    phoneSize(tester);
    saveInvite('https://app.example/#/j/AbC-0123456789_xyzABCD');
    addTearDown(() => saveInvite(null));
    final store = await newStore(onboardingComplete: false);
    final sent = <Map<String, dynamic>>[];
    var fail = true;
    store.api = ApiClient(httpClient: MockClient((request) async {
      final path = request.url.path;
      if (path == '/v1/me' && request.method == 'PATCH') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        if (body.containsKey('relationship')) {
          if (fail) return http.Response('{}', 500);
          sent.add(body);
        }
      }
      return http.Response(jsonEncode(path.endsWith('/accept') ? {'id': 'family-baby'} : {}), 200);
    }));
    store.performSync = () => store.switchBaby('family-baby', 'Bea', team: true);
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: OnboardingFlow(store: store, kind: OnboardingKind.inviteNewUser, initialStep: relationshipStep),
    ));
    await tester.pumpAndSettle();
    await tap(tester, 'Nanny');
    await tap(tester, 'Continue');
    expect(find.byType(MainShell), findsNothing);
    expect(pendingInvite, isNotNull);
    fail = false;
    await tap(tester, 'Continue');
    expect(sent, [{'relationship': 'Nanny', 'baby_id': 'family-baby'}]);
    expect(pendingInvite, isNull);
    expect(find.byType(MainShell), findsOneWidget);
  });

  for (final status in [404, 409]) {
    testWidgets('a refused invite ($status) says why and goes on to a baby of their own', (tester) async {
      phoneSize(tester);
      saveInvite('https://app.example/#/j/AbC-0123456789_xyzABCD');
      addTearDown(() => saveInvite(null));
      final store = await newStore(onboardingComplete: false);
      store.api = ApiClient(httpClient: MockClient((request) async =>
          http.Response('{}', request.url.path.endsWith('/accept') ? status : 200)));
      store.performSync = () async {};
      await tester.pumpWidget(MaterialApp(
        theme: buildTheme(Brightness.light),
        home: OnboardingFlow(store: store, kind: OnboardingKind.inviteNewUser, initialStep: relationshipStep),
      ));
      await tester.pumpAndSettle();
      await tap(tester, 'Nanny');
      await tap(tester, 'Continue');
      expect(find.textContaining(status == 404 ? 'invalid, expired' : 'already have a family'), findsOneWidget);
      expect(find.text('Baby\'s name'), findsOneWidget);
      expect(pendingInvite, isNull);
    });
  }

  testWidgets('a refused invite leaves the role for a baby they already have alone', (tester) async {
    phoneSize(tester);
    saveInvite('https://app.example/#/j/AbC-0123456789_xyzABCD');
    addTearDown(() => saveInvite(null));
    final store = await newStore(onboardingComplete: false);
    await store.adoptBaby('baby-1', 'River');
    final sent = <String>[];
    store.api = ApiClient(httpClient: MockClient((request) async {
      if (request.method == 'PATCH') sent.add(request.body);
      return http.Response('{}', request.url.path.endsWith('/accept') ? 409 : 200);
    }));
    store.performSync = () async {};
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: OnboardingFlow(store: store, kind: OnboardingKind.inviteNewUser, initialStep: relationshipStep),
    ));
    await tester.pumpAndSettle();
    await tap(tester, 'Nanny');
    await tap(tester, 'Continue');
    expect(find.byType(MainShell), findsOneWidget);
    expect(sent.where((body) => body.contains('relationship')), isEmpty);
    expect(store.membershipRelationship, isEmpty);
  });

  test('a sync that switches babies during a join does not fail it', () async {
    final store = await newStore();
    store.performSync = () async {};
    store.api = ApiClient(httpClient: MockClient((request) async {
      if (request.method == 'PATCH') await store.switchBaby('family-baby', 'Bea', team: true);
      return http.Response(jsonEncode({'id': 'family-baby'}), 200);
    }));
    expect(await SyncService(store).acceptInvite('code', relationship: 'Nanny'), isTrue);
    expect(store.membershipRelationship, 'Nanny');
  });

  testWidgets('no step overflows on a small phone with large text', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final store = await newStore(signedIn: false);
    for (var step = 0; step <= babyStep; step++) {
      await tester.pumpWidget(MaterialApp(
        key: ValueKey(step),
        theme: buildTheme(Brightness.light),
        home: OnboardingFlow(store: store, kind: OnboardingKind.ownerNewUser, initialStep: step),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'step $step');
    }
  });
}
