import '../data/feeding_store.dart';
import '../platform/browser.dart';

/// Roles shown during onboarding ("Who are you to the baby?").
const onboardingRelationships = [
  'Mum',
  'Dad',
  'Parent',
  'Grandparent',
  'Nanny',
  'Aunt or uncle',
  'Family friend',
  'Other',
];

enum OnboardingKind {
  /// Secondary parent following an invite link, not signed up yet.
  inviteNewUser,

  /// Primary parent creating an account and first baby.
  ownerNewUser,

  /// Signed-in parent completing profile and baby details.
  returningUser,
}

OnboardingKind resolveOnboardingKind(FeedingStore store, {required bool signedIn}) {
  if (signedIn) return OnboardingKind.returningUser;
  if (pendingInvite != null) return OnboardingKind.inviteNewUser;
  return OnboardingKind.ownerNewUser;
}

bool needsOnboarding(FeedingStore store) {
  if (!store.signedIn) return true;
  if (store.onboardingComplete) return false;
  final hasBaby = _namedBaby(store);
  final hasProfile = store.userDisplayName.isNotEmpty && store.membershipRelationship.isNotEmpty;
  if (hasBaby && hasProfile && !store.onTeam) return false;
  if (store.onTeam && hasProfile) return false;
  return true;
}

bool _namedBaby(FeedingStore store) => store.babyName != 'My baby' || store.birthDate != null;

/// After a sync, whether the account came with a baby: its own that was set up,
/// or a family's. The sync creates a "My baby" placeholder for an empty account.
bool hasExistingBaby(FeedingStore store) => store.onTeam || _namedBaby(store);

bool showsBabyStep(OnboardingKind kind) => kind != OnboardingKind.inviteNewUser;

int onboardingStepCount(OnboardingKind kind) => showsBabyStep(kind) ? 4 : 3;