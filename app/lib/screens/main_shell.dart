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
import '../theme.dart';
import '../widgets/common.dart';
import 'calendar_screen.dart';
import 'login_screen.dart';
import 'profile_screen.dart';
import 'shared_log_screen.dart';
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
  bool _restoring = false;
  SharedLog? _team;
  bool _teamDirty = false;
  bool _restoreFailed = false;
  Future<bool> Function()? _tryLeave;
  late final StreamSubscription<void> _arrivals;
  late final Future<bool> Function(SharedLog log) _showTeam;

  /// The day shown on Today. Trends sets it when a day is tapped.
  late final _day = ValueNotifier<DateTime>(dateOnly(widget.store.now()));

  @override
  void initState() {
    super.initState();
    final store = widget.store;
    _showTeam = (log) async {
      if (!mounted) return false;
      if (_team?.id != log.id && !await _guardLeave()) return false;
      if (!mounted) return false;
      store.selectSharedLog(log.id);
      setState(() {
        _team = log;
        _restoring = false;
        _tab = 0;
      });
      return true;
    };
    store.onOpenTeam = _showTeam;
    _arrivals = inviteArrivals.listen((_) async {
      if (!await _guardLeave()) return;
      final invite = takeInvite();
      if (invite == null || !mounted || !store.signedIn) return;
      if (_restoring || _team != null) {
        store.selectSharedLog(null);
        setState(() {
          _restoring = false;
          _team = null;
        });
      }
      _handleInvite(invite);
    });
    final recovery = SessionRecovery.restore(store, takeRecovery());
    // Both flows start on the personal log. Only a successful join should
    // select a shared baby again, even if this tab previously had one open.
    if (recovery != null || pendingInvite != null) store.selectSharedLog(null);
    if (recovery != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _resumeRecovery(recovery));
      return;
    }
    final invite = takeInvite();
    if (invite != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _handleInvite(invite));
    } else if (store.signedIn && store.api != null) {
      _restoring = store.activeSharedId != null;
      _loadSharedLogs();
    }
  }

  Future<void> _loadSharedLogs() async {
    final store = widget.store;
    var failed = false;
    try {
      final family = await SyncService(store).family();
      if (!mounted || !_restoring) return;
      final log = family.shared.where((log) => log.id == store.activeSharedId).firstOrNull;
      if (log != null) {
        _team = log;
      } else {
        store.selectSharedLog(null);
      }
    } catch (_) {
      failed = true;
    }
    if (!mounted || !_restoring) return;
    setState(() {
      _restoreFailed = failed;
      if (!failed) _restoring = false;
    });
  }

  Future<bool> _guardLeave() async {
    final leave = _tryLeave;
    if (leave != null && !await leave()) {
      if (mounted && _teamDirty) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Retry or discard the unsaved entry first.')));
      }
      return false;
    }
    return true;
  }

  void _continueInvite() {
    if (_teamDirty || pendingInvite == null || !mounted) return;
    final invite = takeInvite();
    if (invite == null) return;
    widget.store.selectSharedLog(null);
    setState(() => _team = null);
    _handleInvite(invite);
  }

  Future<void> _resumeRecovery(SessionRecovery recovery) async {
    if (!mounted) return;
    final store = widget.store;
    store.requireSignIn();
    final restored = await recoverSession(context, store, recovery, returning: true);
    final invite = takeInvite();
    if (!mounted || !recovery.matches(store)) return;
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
    if (mounted) await _loadSharedLogs();
  }

  Future<void> _confirmInvite(String invite) async {
    final join = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Join a family?'),
        content: Text('Join as ${widget.store.userEmail} to track the same baby together? Your personal log stays separate.'),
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
    if (identical(widget.store.onOpenTeam, _showTeam)) widget.store.onOpenTeam = null;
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
    if (_restoring) {
      return Scaffold(
        body: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Text(_restoreFailed ? 'Could not open the family’s log.' : 'Opening the family’s log…'),
            if (_restoreFailed) TextButton(onPressed: _loadSharedLogs, child: const Text('Retry')),
            TextButton(
              onPressed: () {
                setState(() {
                  _restoring = false;
                  _restoreFailed = false;
                });
                widget.store.selectSharedLog(null);
              },
              child: const Text('Switch to personal log'),
            ),
          ]),
        ),
      );
    }
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            ListenableBuilder(
              listenable: widget.store,
              builder: (context, _) =>
                  widget.store.storageReady ? const SizedBox.shrink() : LinearProgressIndicator(minHeight: 3, color: c.primary),
            ),
            Expanded(
              child: IndexedStack(
                index: _tab,
                children: [
                  _team == null
                      ? TodayScreen(store: widget.store, day: _day, onOpenCalendar: () => setState(() => _tab = 2))
                      : SharedLogScreen(
                          key: ValueKey(_team!.id),
                          widget.store,
                          _team!,
                          onReady: (tryLeave) => _tryLeave = tryLeave,
                          onDirty: (dirty) {
                            if (_team == null) return;
                            _teamDirty = dirty;
                            if (!dirty) {
                              WidgetsBinding.instance.addPostFrameCallback((_) {
                                if (mounted) _continueInvite();
                              });
                            }
                          },
                          onClose: () async {
                            if (!await _guardLeave()) return;
                            if (!mounted) return;
                            widget.store.selectSharedLog(null);
                            _teamDirty = false;
                            _tryLeave = null;
                            setState(() => _team = null);
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              if (mounted) _continueInvite();
                            });
                          },
                        ),
                  TrendsScreen(store: widget.store, onOpenDay: _openDay),
                  CalendarScreen(store: widget.store),
                  ProfileScreen(store: widget.store, active: _tab == 3),
                ],
              ),
            ),
          ],
        ),
      ),
      floatingActionButton: _tab == 0 && _team == null
          ? FloatingActionButton.extended(
              onPressed: () => showAddEntry(context, widget.store),
              backgroundColor: c.primary,
              foregroundColor: c.onPrimary,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
              icon: const Icon(Icons.add),
              label: const Text('Add an entry', style: TextStyle(fontSize: 16)),
            )
          : null,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) {
          if (_team != null && (i == 1 || i == 2)) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Tap My log for this phone’s own trends and calendar.')),
            );
            return;
          }
          // Coming back to Today from the tab bar shows today again.
          if (i == 0 && _tab != 0) _day.value = dateOnly(widget.store.now());
          setState(() => _tab = i);
        },
        destinations: const [
          NavigationDestination(icon: Icon(Icons.today_outlined), selectedIcon: Icon(Icons.today), label: 'Today'),
          NavigationDestination(icon: Icon(Icons.auto_graph), selectedIcon: Icon(Icons.auto_graph), label: 'Trends'),
          NavigationDestination(
              icon: Icon(Icons.calendar_month_outlined), selectedIcon: Icon(Icons.calendar_month_rounded), label: 'Calendar'),
          NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: 'Profile'),
        ],
      ),
    );
  }
}
