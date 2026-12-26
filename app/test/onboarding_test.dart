import 'package:baby_feed_tracker/models/entry.dart';
import 'package:baby_feed_tracker/onboarding/onboarding.dart';
import 'package:baby_feed_tracker/platform/browser.dart';
import 'package:flutter_test/flutter_test.dart';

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
}
