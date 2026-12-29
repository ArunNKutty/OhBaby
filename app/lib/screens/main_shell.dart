import 'dart:async';

import 'package:flutter/material.dart';

import '../auth/session_recovery.dart';
import '../data/feeding_store.dart';
import '../models/family.dart';
import '../models/trends.dart';
import '../platform/browser.dart';
import '../sheets/add_entry_sheet.dart';
import '../sheets/invite_sheet.dart';
import '../sync/sync_service.dart';
import '../sync/api_client.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'calendar_screen.dart';
import 'login_screen.dart';
import 'profile_screen.dart';
import 'join_family.dart';
import 'today_screen.dart';
import 'trends_screen.dart';

/// Today, Trends and Profile, with "Add an entry" on Today.
class MainShell extends StatefulWidget {
  const MainShell({super.key, required this.store});

  final FeedingStore store;

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _tab = 0;
  late final StreamSubscription<void> _arrivals;

  /// The day shown on Today. Trends sets it when a day is tapped.
  late final _day = ValueNotifier<DateTime>(dateOnly(widget.store.now()));

  @override
  void initState() {
    super.initState();
    final store = widget.store;
    _arrivals = inviteArrivals.listen((_) {
      final invite = takeInvite();
      if (invite == null || !mounted || !store.signedIn) return;
      _handleInvite(invite);
    });
    final recovery = SessionRecovery.restore(store, takeRecovery());
    if (recovery != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _resumeRecovery(recovery));
      return;
    }
    final invite = takeInvite();
    if (invite != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _handleInvite(invite));
    }
  }

  Future<void> _resumeRecovery(SessionRecovery recovery) async {
    if (!mounted) return;
    final store = widget.store;
    store.requireSignIn();
    final restored = await recoverSession(context, store, recovery, returning: true);
    final invite = takeInvite();
    if (!mounted || !recovery.matches(store)) return;
    // Setup sent them to sign in again before their role reached the server.
    if (restored && !store.onboardingComplete && store.membershipRelationship.isNotEmpty) {
      try {
        await SyncService(store).saveMembershipRelationship(store.membershipRelationship);
        await store.markOnboardingComplete();
      } on ApiException {
        // It must not hold up the invite below. Profile can save the role.
      }
      if (!mounted) return;
    }
    if (restored && invite != null) return _handleInvite(invite);
    if (recovery.draft != null) {
      await showInviteSheet(context, store, draft: recovery.draft, retry: restored);
    }
    if (mounted) setState(() => _tab = 3);
  }

  Future<void> _handleInvite(String invite) async {
    if (!mounted) return;
    if (inviteCode(invite) == null) {
      final input = await askText(
        context,
        title: 'Join as ${widget.store.userEmail}?',
        hint: 'Paste the invite link or code',
        done: 'Join',
        maxLength: 512,
      );
      if (mounted && input != null) await joinFamily(context, widget.store, input);
    } else {
      await _confirmInvite(invite);
    }
  }

  Future<void> _confirmInvite(String invite) async {
    final join = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Join a family?'),
        content: Text('Join as ${widget.store.userEmail} to track the same baby together? This phone will then show the family’s log, and anything you logged on your own stays saved in your account.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Join')),
        ],
      ),
    );
    if (mounted && join == true) await joinFamily(context, widget.store, invite);
  }

  @override
  void dispose() {
    _arrivals.cancel();
    _day.dispose();
    super.dispose();
  }

  void _openDay(DateTime day) {
    _day.value = day;
    setState(() => _tab = 0);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Scaffold(
      // The baby header reaches up behind the status bar. Profile has none.
      backgroundColor: _tab == 3 ? c.bg : c.panel,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            ListenableBuilder(
              listenable: widget.store,
              builder: (context, _) =>
                  widget.store.storageReady ? const SizedBox.shrink() : LinearProgressIndicator(minHeight: 3, color: c.accent),
            ),
            Expanded(
              child: Material(
                color: c.bg,
                child: IndexedStack(
                  index: _tab,
                  children: [
                    TodayScreen(
                      store: widget.store,
                      day: _day,
                      onOpenCalendar: () => setState(() => _tab = 2),
                      onOpenProfile: () => setState(() => _tab = 3),
                    ),
                    TrendsScreen(store: widget.store, onOpenDay: _openDay, onOpenProfile: () => setState(() => _tab = 3)),
                    CalendarScreen(store: widget.store, onOpenProfile: () => setState(() => _tab = 3)),
                    ProfileScreen(store: widget.store, active: _tab == 3),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      // A viewer in a family can look, not add.
      floatingActionButton: ListenableBuilder(
        listenable: widget.store,
        builder: (context, _) => _tab == 0 && widget.store.canEdit
            ? FloatingActionButton(
                tooltip: 'Add an entry',
                onPressed: () => showAddEntry(context, widget.store),
                backgroundColor: c.primary,
                foregroundColor: c.onPrimary,
                shape: const CircleBorder(),
                child: const Icon(Icons.add_rounded, size: 28),
              )
            : const SizedBox.shrink(),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) {
          // Coming back to Today from the tab bar shows today again.
          if (i == 0 && _tab != 0) _day.value = dateOnly(widget.store.now());
          setState(() => _tab = i);
        },
        destinations: const [
          NavigationDestination(icon: Icon(Icons.today_outlined), selectedIcon: Icon(Icons.today_rounded), label: 'Today'),
          NavigationDestination(icon: Icon(Icons.insights_outlined), selectedIcon: Icon(Icons.insights_rounded), label: 'Trends'),
          NavigationDestination(
              icon: Icon(Icons.calendar_month_outlined), selectedIcon: Icon(Icons.calendar_month_rounded), label: 'Calendar'),
          NavigationDestination(icon: Icon(Icons.person_outline_rounded), selectedIcon: Icon(Icons.person_rounded), label: 'Profile'),
        ],
      ),
    );
  }
}
