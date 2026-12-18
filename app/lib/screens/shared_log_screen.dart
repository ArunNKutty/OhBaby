import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../auth/session_recovery.dart';
import '../data/feeding_store.dart';
import '../models/entry.dart';
import '../models/family.dart';
import '../models/live_timer.dart';
import '../models/trends.dart';
import '../platform/browser.dart';
import '../sheets/add_entry_sheet.dart';
import '../sheets/entry_sheet_scaffold.dart';
import '../sync/api_client.dart';
import '../sync/sync_service.dart';
import '../widgets/timeline.dart';
import 'login_screen.dart';

Future<void> joinFamily(BuildContext context, FeedingStore store, String input) async {
  try {
    final code = inviteCode(input);
    if (code == null) throw ApiException('Invalid link', status: 400);
    final sync = SyncService(store);
    SharedLog log;
    try {
      log = await sync.acceptInvite(code);
    } on ApiException catch (e) {
      if (e.status != 401 || !context.mounted) rethrow;
      // A standalone sign-in redirects away from this page.
      saveInvite(code);
      try {
        if (!await recoverSession(context, store, SessionRecovery(store)) || !context.mounted) return;
      } finally {
        takeInvite();
      }
      log = await sync.acceptInvite(code);
    }
    if (context.mounted) await openSharedLog(context, store, log);
  } on ApiException catch (e) {
    if (!context.mounted) return;
    final message = e.status == 400 || e.status == 404
        ? 'This invite is invalid, expired or already used. Ask for a new link.'
        : 'Could not join. Check your connection and open the link again.';
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }
}

Future<void> openSharedLog(BuildContext context, FeedingStore store, SharedLog log) async {
  final open = store.onOpenTeam;
  if (open != null) {
    await open(log);
    return;
  }
  store.selectSharedLog(log.id);
  await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => SharedLogScreen(store, log)));
  if (store.activeSharedId == log.id) store.selectSharedLog(null);
}

class SharedLogScreen extends StatefulWidget {
  const SharedLogScreen(this.account, this.log, {super.key, this.onClose, this.onDirty, this.onReady});
  final FeedingStore account;
  final SharedLog log;

  /// Leaves the family's entries and shows the log stored on this phone.
  final VoidCallback? onClose;

  /// True while an entry is saved on this screen and not yet on the server.
  final ValueChanged<bool>? onDirty;

  /// The shell calls the given function before leaving this baby.
  final void Function(Future<bool> Function() tryLeave)? onReady;

  @override
  State<SharedLogScreen> createState() => _SharedLogScreenState();
}

class _SharedLogScreenState extends State<SharedLogScreen> {
  final _log = FeedingStore();
  bool _busy = true;
  String? _error;

  String get _timerKey => 'familyTimer:${widget.account.userId}:${widget.log.id}';

  @override
  void initState() {
    super.initState();
    widget.onReady?.call(_tryLeave);
    _log.addListener(_onLog);
    _boot();
  }

  @override
  void dispose() {
    _log.removeListener(_onLog);
    super.dispose();
  }

  Future<void> _boot() async {
    await _log.adoptBaby(widget.log.id, widget.log.name);
    final raw = readTabValue(_timerKey);
    if (raw != null) {
      try {
        final timer = LiveTimer.fromJson(jsonDecode(raw) as Map<String, dynamic>);
        if (timer != null) await _log.setLiveTimer(timer);
      } catch (_) {}
    }
    await _sync();
  }

  void _onLog() {
    final timer = _log.liveTimer;
    writeTabValue(_timerKey, timer == null ? null : jsonEncode(timer.toJson()));
    if (mounted) setState(() {});
  }

  /// False when an unsaved entry or a timer the person kept should stay.
  Future<bool> _tryLeave() async {
    if (!mounted) return true;
    if (_log.outbox.isNotEmpty) return false;
    if (_log.liveTimer == null) return true;
    final discard = await confirmDiscardTimer(context);
    if (discard != true || !mounted) return false;
    await _log.setLiveTimer(null);
    return true;
  }

  Future<void> _sync() async {
    if (!mounted) return;
    setState(() => _busy = true);
    var closed = false;
    try {
      await SyncService(widget.account).syncShared(_log);
      _error = null;
    } catch (e) {
      if (e is ApiException && e.status == 404) {
        if (mounted) {
          widget.account.setSharedLogs(widget.account.sharedLogs.where((log) => log.id != widget.log.id).toList());
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('This log is no longer shared with you.')));
          _close();
          closed = true;
        }
        return;
      }
      _error = _log.outbox.isEmpty ? 'Could not load this log.' : 'Not saved. Retry before leaving or your edits will be lost.';
    } finally {
      if (mounted && !closed) widget.onDirty?.call(_log.outbox.isNotEmpty);
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _edit([Entry? entry]) async {
    if (entry == null) {
      await showAddEntry(context, _log);
    } else {
      await openEntrySheet(context, _log, entry.type, existing: entry);
    }
    if (_log.outbox.isNotEmpty) {
      widget.onDirty?.call(true);
      await _sync();
    }
  }

  void _close() {
    final close = widget.onClose;
    if (close != null) {
      close();
    } else {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final entries = _log.entries.toList()..sort((a, b) => b.start.compareTo(a.start));
    final canEdit = widget.log.canEdit && !_busy && _error == null;
    final embedded = widget.onClose != null;
    return PopScope(
      canPop: !embedded && _log.outbox.isEmpty,
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: !embedded,
          leading: embedded
              ? IconButton(
                  tooltip: 'My log',
                  onPressed: _log.outbox.isEmpty ? _close : null,
                  icon: const Icon(Icons.arrow_back),
                )
              : null,
          title: Text(widget.log.name),
          actions: [IconButton(onPressed: _busy ? null : _sync, tooltip: 'Refresh', icon: const Icon(Icons.refresh))],
        ),
        body: Column(children: [
          Text(permissions[widget.log.canEdit]!),
          if (_log.liveTimer case final timer?) Text('Timing ${formatClock(timer.totalAt(widget.account.now()))}'),
          if (_busy) const LinearProgressIndicator(),
          if (_error != null) ...[
            Text(_error!),
            TextButton(onPressed: _busy ? null : _sync, child: const Text('Retry')),
            if (_log.outbox.isNotEmpty)
              TextButton(onPressed: _busy ? null : _close, child: const Text('Discard edits and leave')),
          ] else if (!_busy && entries.isEmpty)
            const Padding(padding: EdgeInsets.all(32), child: Text('No entries yet.')),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 100),
              itemCount: entries.length,
              itemBuilder: (context, i) {
                final e = entries[i];
                final first = i == 0 || !DateUtils.isSameDay(e.start, entries[i - 1].start);
                final last = i == entries.length - 1 || !DateUtils.isSameDay(e.start, entries[i + 1].start);
                return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (first) Text(DateFormat.yMMMd().format(e.start), style: Theme.of(context).textTheme.titleMedium),
                  TimelineRow(entry: e, first: first, last: last, onTap: canEdit ? () => _edit(e) : null),
                ]);
              },
            ),
          ),
        ]),
        floatingActionButton: canEdit
            ? FloatingActionButton.extended(onPressed: _edit, icon: const Icon(Icons.add), label: const Text('Add an entry'))
            : null,
      ),
    );
  }
}
