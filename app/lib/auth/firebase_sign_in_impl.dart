import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';

import '../platform/browser.dart';
import '../sync/api_client.dart';

Future<void> _init(FirebaseWebConfig config) async {
  if (Firebase.apps.isNotEmpty) return;
  await Firebase.initializeApp(
    options: FirebaseOptions(
      apiKey: config.apiKey,
      appId: config.appId,
      messagingSenderId: config.messagingSenderId,
      projectId: config.projectId,
      authDomain: config.authDomain,
      storageBucket: config.storageBucket.isEmpty ? null : config.storageBucket,
    ),
  );
}

/// Returns the Firebase ID token, or null when the page is leaving for Google.
/// An app opened from the iPhone home screen cannot get a popup's answer back,
/// so it signs in with a full-page redirect and [completeGoogleRedirect] picks
/// up the result when the app loads again.
Future<String?> signInWithGoogleFirebase(FirebaseWebConfig config) async {
  await _init(config);
  if (displayMode() == 'standalone') {
    await FirebaseAuth.instance.signInWithRedirect(GoogleAuthProvider());
    return null;
  }
  final cred = await FirebaseAuth.instance.signInWithPopup(GoogleAuthProvider());
  return _token(cred);
}

/// The ID token from a redirect sign-in that just came back, or null if none.
Future<String?> completeGoogleRedirect(FirebaseWebConfig config) async {
  await _init(config);
  final cred = await FirebaseAuth.instance.getRedirectResult();
  if (cred.user == null) return null;
  return _token(cred);
}

Future<String> _token(UserCredential cred) async {
  final token = await cred.user?.getIdToken();
  if (token == null || token.isEmpty) {
    throw ApiException('Google did not return a sign-in token.');
  }
  return token;
}

Future<void> signOutFirebase() async {
  // Firebase starts only to sign in. After a reload, remove the login it keeps
  // in the browser, which also works offline.
  if (Firebase.apps.isEmpty) return deleteBrowserDatabase('firebaseLocalStorageDb');
  await FirebaseAuth.instance.signOut();
}

/// Deletes the login for [email]. Firebase only allows it soon after signing in.
Future<void> deleteFirebaseAccount(FirebaseWebConfig config, String? email) async {
  const signInFirst = 'To delete your account, log out and sign in again, then try within a few minutes.';
  await _init(config);
  final user = FirebaseAuth.instance.currentUser;
  // Someone who tried to sign in as another person leaves that login here.
  if (user == null || user.email?.toLowerCase() != email?.toLowerCase()) throw ApiException(signInFirst);
  try {
    await user.delete();
  } on FirebaseAuthException catch (e) {
    if (e.code != 'requires-recent-login' && e.code != 'user-token-expired') rethrow;
    throw ApiException(signInFirst);
  }
}

/// Creates the Firebase account and sends a verification email. Session exchange waits until verified.
Future<void> signUpWithEmailPassword(FirebaseWebConfig config, String email, String password) async {
  await _init(config);
  try {
    final cred =
        await FirebaseAuth.instance.createUserWithEmailAndPassword(email: email.trim(), password: password);
    await cred.user?.sendEmailVerification();
  } on FirebaseAuthException catch (e) {
    if (e.code != 'email-already-in-use') rethrow;
    throw ApiException('This email already has an account. Sign in instead.');
  }
}

Future<String> signInWithEmailPassword(FirebaseWebConfig config, String email, String password) async {
  await _init(config);
  final cred = await FirebaseAuth.instance.signInWithEmailAndPassword(email: email.trim(), password: password);
  await cred.user?.reload();
  final user = FirebaseAuth.instance.currentUser;
  if (user != null && !user.emailVerified) {
    await user.sendEmailVerification();
    throw ApiException('Verify your email using the link we sent, then sign in again.');
  }
  return _verifiedToken(user);
}

/// Firebase ID token after the user has opened the verification link.
Future<String> firebaseIdTokenWhenVerified(FirebaseWebConfig config) async {
  await _init(config);
  final user = FirebaseAuth.instance.currentUser;
  if (user == null) {
    throw ApiException('Sign in or create your account first.');
  }
  await user.reload();
  final fresh = FirebaseAuth.instance.currentUser;
  if (fresh == null || !fresh.emailVerified) {
    throw ApiException('Open the verification link in your email, then tap continue.');
  }
  return _verifiedToken(fresh);
}

Future<void> resendEmailVerification(FirebaseWebConfig config) async {
  await _init(config);
  final user = FirebaseAuth.instance.currentUser;
  if (user == null) {
    throw ApiException('Sign in or create your account first.');
  }
  await user.sendEmailVerification();
}

Future<String> _verifiedToken(User? user) async {
  final token = await user?.getIdToken();
  if (token == null || token.isEmpty) {
    throw ApiException('Sign-in did not return a token.');
  }
  return token;
}

/// Emails a link for setting a new password. An address with no account is not
/// an error, so the screen never tells who is registered.
Future<void> sendPasswordReset(FirebaseWebConfig config, String email) async {
  await _init(config);
  try {
    await FirebaseAuth.instance.sendPasswordResetEmail(email: email.trim());
  } on FirebaseAuthException catch (e) {
    if (e.code != 'user-not-found') rethrow;
  }
}

/// The email a reset link belongs to.
Future<String> passwordResetEmail(FirebaseWebConfig config, String code) =>
    _emailLink(config, () => FirebaseAuth.instance.verifyPasswordResetCode(code));

Future<void> setNewPassword(FirebaseWebConfig config, String code, String password) =>
    _emailLink(config, () => FirebaseAuth.instance.confirmPasswordReset(code: code, newPassword: password));

Future<void> verifyEmailAddress(FirebaseWebConfig config, String code) =>
    _emailLink(config, () => FirebaseAuth.instance.applyActionCode(code));

Future<T> _emailLink<T>(FirebaseWebConfig config, Future<T> Function() action) async {
  await _init(config);
  try {
    return await action();
  } on FirebaseAuthException catch (e) {
    if (e.code == 'expired-action-code' || e.code == 'invalid-action-code') {
      throw ApiException('This link has expired or was already used.', status: 400);
    }
    if (e.code == 'weak-password' || e.code == 'password-does-not-meet-requirements') {
      throw ApiException('Choose a stronger password.');
    }
    rethrow;
  }
}
