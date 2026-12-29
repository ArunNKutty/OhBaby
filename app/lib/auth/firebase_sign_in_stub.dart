import '../platform/browser.dart';
import '../sync/api_client.dart';

Future<String?> signInWithGoogleFirebase(FirebaseWebConfig config) async {
  if (displayMode() == 'standalone') return null;
  throw ApiException('Sign in with Google runs in the browser.');
}

Future<String?> completeGoogleRedirect(FirebaseWebConfig config) async => null;

Future<void> signOutFirebase() async {}

Future<void> deleteFirebaseAccount(FirebaseWebConfig config, String? email) async {}

Future<void> signUpWithEmailPassword(FirebaseWebConfig config, String email, String password) async {
  throw ApiException('Email sign up is not available on this platform.');
}

Future<String> signInWithEmailPassword(FirebaseWebConfig config, String email, String password) async {
  throw ApiException('Email sign in is not available on this platform.');
}

Future<String> firebaseIdTokenWhenVerified(FirebaseWebConfig config) async {
  throw ApiException('Email verification is not available on this platform.');
}

Future<void> resendEmailVerification(FirebaseWebConfig config) async {
  throw ApiException('Email verification is not available on this platform.');
}
