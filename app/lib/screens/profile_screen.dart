import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';

import '../auth/firebase_sign_in.dart';
import '../auth/session_recovery.dart';
import '../auth/sign_in_flow.dart';
import '../data/feeding_store.dart';
import '../models/entry.dart';
import '../models/trends.dart';
import '../sheets/invite_sheet.dart';
import '../sync/api_client.dart';
import '../sync/sync_service.dart';
import '../theme.dart';
import '../widgets/baby_photo_button.dart';
import '../widgets/common.dart';
import '../widgets/family_card.dart';
import '../onboarding/onboarding.dart';
import 'login_screen.dart';
import 'onboarding_flow.dart';
import 'passport_screen.dart';
import 'relationship_screen.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key, required this.store, this.pickPhoto, this.active = true, this.deleteLogin = deleteFirebaseAccount});

  final FeedingStore store;
  final bool active;

  /// Replaces the photo picker in tests.
  final Future<XFile?> Function()? pickPhoto;

  /// Replaces deleting the Firebase login in tests.
  final Future<void> Function(FirebaseWebConfig config, String? email) deleteLogin;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  String? _error;
  int _familyRevision = 0;

  /// The login is gone but the server's copy is not, so a retry skips the login.
  bool _loginDeleted = false;

  FeedingStore get store => widget.store;

  Future<void> _editName() async {
    final name = await askText(
      context,
      title: "Baby's name",
      initial: store.babyName == 'My baby' ? '' : store.babyName,
      hint: 'Name',
      done: 'Save',
      capitalization: TextCapitalization.words,
    );
    if (name == null) return;
    if (name.trim().isEmpty) {
      setState(() => _error = 'Enter a name.');
      return;
    }
    await store.setBabyName(name);
  }

  Future<void> _editBirthDate() async {
    final now = store.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: store.birthDate ?? now,
      firstDate: DateTime(now.year - 6),
      lastDate: now,
      helpText: 'Date of birth',
    );
    if (picked != null) await store.setBirthDate(picked);
  }

  Future<void> _signOut() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Log out?'),
        content: const Text('This phone will clear its local log. You can sign in again to load your synced entries.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Log out')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    // A save may still be backing up: wait for it, then send what is left.
    await whileBusy(context, SyncService(store).syncAfterRunning);
    if (!mounted) return;
    if (store.outbox.isNotEmpty || store.babyDirty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Sync your unsaved changes before logging out.')));
      return;
    }
    // Best effort: without a connection the phone is still cleared.
    final refresh = store.refreshToken;
    if (refresh != null) {
      try {
        await whileBusy(context, () async => store.api?.logout(refresh));
      } catch (_) {}
    }
    try {
      await signOutFirebase();
    } catch (_) {}
    await store.signOutLocal();
    _toLogin();
  }

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete account?'),
        content: const Text(
          'This removes the account and everything stored on the server, and signs you out of Google on this device. Entries on this phone are cleared too.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
        ],
      ),
    );
    if (confirmed != true || !mounted || store.accessToken == null) return;
    try {
      await whileBusy(context, () async {
        if (!_loginDeleted) {
          await widget.deleteLogin(webConfig(store, await store.api!.firebaseStatus()), store.userEmail);
          _loginDeleted = true;
        }
        await store.api!.deleteAccount(store.accessToken!);
      });
    } catch (e) {
      if (!mounted) return;
      final message = e is ApiException ? e.message : 'Could not delete your account. Check your connection and try again.';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
      return;
    }
    try {
      await signOutFirebase();
    } catch (_) {}
    await store.signOutLocal();
    _toLogin();
  }

  void _toLogin() {
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute<void>(
        builder: (_) => OnboardingFlow(store: store, kind: resolveOnboardingKind(store, signedIn: false)),
      ),
      (_) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final textTheme = Theme.of(context).textTheme;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final birth = store.birthDate;
        final now = store.now();
        return ListView(
          padding: const EdgeInsets.only(bottom: 40),
          children: [
            const AppHeader(),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: AppCard(
                raised: true,
                padding: const EdgeInsets.fromLTRB(24, 28, 24, 8),
                child: Column(
                  children: [
                    BabyPhotoButton(
                      store: store,
                      size: 104,
                      pickPhoto: widget.pickPhoto,
                      onResult: (error) {
                        if (mounted) setState(() => _error = error);
                      },
                    ),
                    const SizedBox(height: 14),
                    Text(store.babyName, style: textTheme.headlineSmall, textAlign: TextAlign.center),
                    if (birth != null) Text(ageLabel(birth, now), style: textTheme.bodyMedium),
                    const SizedBox(height: 4),
                    Text('Your family sees this photo', style: textTheme.bodySmall?.copyWith(color: c.muted)),
                    const SizedBox(height: 12),
                    const Divider(),
                    _ProfileRow(label: 'Name', value: store.babyName, onTap: store.canEdit ? _editName : null),
                    const Divider(),
                    _ProfileRow(
                      label: 'Date of birth',
                      value: birth == null ? (store.canEdit ? 'Add' : 'Not set') : DateFormat('d MMMM y').format(birth),
                      onTap: store.canEdit ? _editBirthDate : null,
                    ),
                    const Divider(),
                    // Their own, so someone who may only look can change it too.
                    _ProfileRow(
                      label: 'Relationship',
                      value: store.membershipRelationship.isEmpty ? 'Add' : store.membershipRelationship,
                      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => RelationshipScreen(store: store))),
                    ),
                  ],
                ),
              ),
            ),
            if (_error != null)
              Padding(padding: const EdgeInsets.fromLTRB(20, 12, 20, 0), child: Text(_error!, style: TextStyle(color: c.ink, fontWeight: FontWeight.w700))),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
              child: AppCard(
                raised: true,
                padding: EdgeInsets.zero,
                child: Material(
                  type: MaterialType.transparency,
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
                    leading: const TypeIcon(EntryType.pump, icon: Icons.health_and_safety_rounded),
                    title: Text('Health passport', style: textTheme.titleMedium),
                    subtitle: Text(
                      'Latest measurements, vaccines, medicines and daily averages to share with your doctor',
                      style: TextStyle(fontSize: 13, color: c.muted),
                    ),
                    trailing: Icon(Icons.chevron_right_rounded, color: c.ink),
                    onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PassportScreen(store: store))),
                  ),
                ),
              ),
            ),
            if (widget.active && store.signedIn && store.api != null) ...[
              const Padding(padding: EdgeInsets.fromLTRB(20, 26, 20, 10), child: SectionLabel('Family')),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: FamilyCard(key: ValueKey((store.babyId, _familyRevision)), store: store),
              ),
            ],
            const Padding(padding: EdgeInsets.fromLTRB(20, 26, 20, 10), child: SectionLabel('Account')),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: AppCard(
                raised: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (store.needsSignIn) ...[
                      Text('Session expired', style: textTheme.titleLarge),
                      const SizedBox(height: 6),
                      Text(
                        'Your entries are still on this device. Sign in as ${store.userEmail} to resume syncing.',
                        style: textTheme.bodyMedium?.copyWith(fontSize: 15),
                      ),
                    ] else
                      Row(
                        children: [
                          CircleAvatar(
                            radius: 22,
                            backgroundColor: c.chosen,
                            foregroundColor: c.onChosen,
                            child: Text(ownerName(store).characters.first.toUpperCase()),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(ownerName(store), overflow: TextOverflow.ellipsis, style: textTheme.titleMedium),
                                Text(store.userEmail ?? '', overflow: TextOverflow.ellipsis, style: TextStyle(color: c.muted)),
                              ],
                            ),
                          ),
                        ],
                      ),
                    if (!store.needsSignIn && store.syncError != null) ...[
                      const SizedBox(height: 8),
                      Text(store.syncError!, style: TextStyle(color: c.ink)),
                    ],
                    if (store.syncing) const Padding(padding: EdgeInsets.only(top: 12), child: LinearProgressIndicator()),
                    const SizedBox(height: 18),
                    if (store.needsSignIn)
                      FilledButton(
                        onPressed: () async {
                          final restored = await recoverSession(context, store, SessionRecovery(store));
                          if (restored && mounted) setState(() => _familyRevision++);
                        },
                        child: const Text('Sign in'),
                      )
                    else ...[
                      OutlinedButton.icon(
                        onPressed: _signOut,
                        // The red is too dark to read on the dark theme.
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(48),
                          foregroundColor: Theme.of(context).brightness == Brightness.dark ? c.ink : c.danger,
                          side: BorderSide(color: c.divider, width: 1.5),
                        ),
                        icon: const Icon(Icons.logout_rounded, size: 20),
                        label: const Text('Log out'),
                      ),
                      const SizedBox(height: 4),
                      TextButton(onPressed: _delete, child: const Text('Delete account')),
                    ],
                  ],
                ),
              ),
            ),
            const Padding(padding: EdgeInsets.fromLTRB(20, 26, 20, 10), child: SectionLabel('Appearance')),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Segmented<ThemeMode>(
                expand: true,
                options: const {ThemeMode.system: 'Match phone', ThemeMode.light: 'Light', ThemeMode.dark: 'Dark'},
                selected: store.themeMode,
                onChanged: store.setThemeMode,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 0),
              child: SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('Share usage', style: textTheme.titleMedium),
                subtitle: const Text('Tells us things like “a bottle was saved” and when, linked to your account. Never names, notes or amounts. Off until you turn it on.'),
                value: store.analyticsEnabled,
                onChanged: store.setAnalyticsEnabled,
              ),
            ),
          ],
        );
      },
    );
  }
}

class _ProfileRow extends StatelessWidget {
  const _ProfileRow({required this.label, required this.value, required this.onTap});

  final String label;
  final String value;
  /// Null when this account may only look.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Row(
          children: [
            Expanded(child: Text(label, style: Theme.of(context).textTheme.titleMedium)),
            const SizedBox(width: 12),
            Expanded(
              child: Text(value, textAlign: TextAlign.right, style: TextStyle(color: c.muted, fontSize: 16), overflow: TextOverflow.ellipsis),
            ),
            const SizedBox(width: 4),
            if (onTap != null) Icon(Icons.chevron_right_rounded, color: c.ink),
          ],
        ),
      ),
    );
  }
}
