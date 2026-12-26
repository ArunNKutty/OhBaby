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

  test('logging in finds the baby the account already has, not the placeholder', () async {
    final store = await newStore(onboardingComplete: false);
    expect(hasExistingBaby(store), isFalse);
    await store.adoptBaby('baby-1', 'My baby');
    expect(hasExistingBaby(store), isFalse);
    await store.adoptBaby('baby-1', 'River');
    expect(hasExistingBaby(store), isTrue);
  });
}
