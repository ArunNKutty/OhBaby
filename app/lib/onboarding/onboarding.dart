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
  if (!hasExistingBaby(store)) return true;
  // A pending invite is accepted during setup, so only a finished profile skips it.
  final hasProfile = store.userDisplayName.isNotEmpty && store.membershipRelationship.isNotEmpty;
  return pendingInvite != null && !hasProfile;
}

/// After a sync, whether the account came with a baby: a family's, or its own
/// with details or a log. The sync creates an empty "My baby" for a new account.
bool hasExistingBaby(FeedingStore store) =>
    store.onTeam ||
    store.babyName != 'My baby' ||
    store.birthDate != null ||
    store.entries.isNotEmpty ||
    store.appointments.isNotEmpty;

/// The sync failed or is still running and nothing is here, so the account may
/// or may not have a baby.
bool syncLeftAccountUnknown(FeedingStore store) =>
    (store.syncing || store.syncError != null) && !hasExistingBaby(store);

bool showsBabyStep(OnboardingKind kind) => kind != OnboardingKind.inviteNewUser;

/// After the welcome (0) and what the app does (1).
const accountStep = 2;
const relationshipStep = 3;
const babyStep = 4;

int onboardingStepCount(OnboardingKind kind) => showsBabyStep(kind) ? 5 : 4;