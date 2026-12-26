import 'package:baby_feed_tracker/data/feeding_store.dart';
import 'package:baby_feed_tracker/onboarding/onboarding.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

void main() {
  test('invite links start on the invite onboarding path', () async {
    final store = await newStore(signedIn: false);
    expect(resolveOnboardingKind(store, signedIn: false), OnboardingKind.ownerNewUser);
    expect(showsBabyStep(OnboardingKind.inviteNewUser), isFalse);
    expect(onboardingStepCount(OnboardingKind.ownerNewUser), 4);
  });

  test('signed-in user with empty profile still needs onboarding', () async {
    final store = await newStore();
    expect(needsOnboarding(store), isTrue);
    await store.setUserProfile(displayName: 'Alex', relationship: 'Dad');
    await store.setBabyName('River');
    await store.setBirthDate(DateTime(2026, 8, 1));
    await store.markOnboardingComplete();
    expect(needsOnboarding(store), isFalse);
  });
}