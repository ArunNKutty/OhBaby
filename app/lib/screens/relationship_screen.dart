import 'package:flutter/material.dart';

import '../data/feeding_store.dart';
import '../sync/api_client.dart';
import '../sync/sync_service.dart';
import '../theme.dart';
import '../widgets/account_form.dart';
import '../widgets/relationship_picker.dart';

/// "Who are you to the baby?" opened from Profile, to change the answer given at sign-up.
class RelationshipScreen extends StatefulWidget {
  const RelationshipScreen({super.key, required this.store});

  final FeedingStore store;

  @override
  State<RelationshipScreen> createState() => _RelationshipScreenState();
}

class _RelationshipScreenState extends State<RelationshipScreen> {
  FeedingStore get store => widget.store;

  late String? _relationship = store.membershipRelationship.isEmpty ? null : store.membershipRelationship;
  String? _error;
  bool _busy = false;

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await SyncService(store).saveMembershipRelationship(_relationship!);
      // Back may already be closing this page; a second pop would close the one under it.
      if (mounted && ModalRoute.of(context)!.isCurrent) Navigator.pop(context);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.status == 401
            ? 'Sign in again under Account on Profile, then try again.'
            : 'Could not save. Check your connection and try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) => Theme(data: accountTheme(Theme.of(context).brightness), child: Builder(builder: _page));

  Widget _page(BuildContext context) {
    return Scaffold(
      appBar: AppBar(backgroundColor: context.colors.bg, surfaceTintColor: Colors.transparent),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('Who are you to the baby?', style: Theme.of(context).textTheme.headlineMedium),
                    const SizedBox(height: 6),
                    Text(
                      store.onTeam ? 'Your family will see this next to your name.' : 'Family you invite later will see this next to what you log.',
                      style: TextStyle(color: context.colors.muted, height: 1.35),
                    ),
                    const SizedBox(height: 20),
                    RelationshipPicker(selected: _relationship, onChanged: (value) => setState(() => _relationship = value)),
                    FormError(_error),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 12),
              child: FilledButton(
                onPressed: _busy || _relationship == null ? null : _save,
                child: Text(_busy ? 'Please wait…' : 'Save'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
