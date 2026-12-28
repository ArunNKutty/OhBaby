import 'package:flutter/material.dart';

import '../onboarding/onboarding.dart';
import '../theme.dart';
import 'account_form.dart';

/// "Who are you to the baby?" choices. Other opens a field for their own word.
class RelationshipPicker extends StatefulWidget {
  const RelationshipPicker({super.key, required this.selected, required this.onChanged});

  final String? selected;
  final ValueChanged<String> onChanged;

  @override
  State<RelationshipPicker> createState() => _RelationshipPickerState();
}

class _RelationshipPickerState extends State<RelationshipPicker> {
  static const _other = 'Other';

  // Set by the chips, not by the word: someone typing "Mum's friend" passes "Mum".
  late bool _isOther = widget.selected != null && (widget.selected == _other || !onboardingRelationships.contains(widget.selected));

  late final _own = TextEditingController(text: _isOther && widget.selected != _other ? widget.selected : '');

  @override
  void dispose() {
    _own.dispose();
    super.dispose();
  }

  String get _ownWord => _own.text.trim().isEmpty ? _other : _own.text.trim();

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final role in onboardingRelationships)
              ChoiceChip(
                label: Text(role),
                selected: role == _other ? _isOther : !_isOther && role == widget.selected,
                onSelected: (_) {
                  setState(() => _isOther = role == _other);
                  widget.onChanged(_isOther ? _ownWord : role);
                },
              ),
          ],
        ),
        if (_isOther) ...[
          const SizedBox(height: 12),
          TextField(
            controller: _own,
            textCapitalization: TextCapitalization.sentences,
            inputFormatters: [maxBytes(40)],
            decoration: const InputDecoration(hintText: 'For example, Godmother'),
            onChanged: (_) => widget.onChanged(_ownWord),
          ),
        ],
      ],
    );
  }
}

/// Asks someone joining a family who they are to the baby. Null when dismissed.
Future<String?> askRelationship(BuildContext context, {String? initial}) {
  var role = initial;
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(24, 0, 24, MediaQuery.viewInsetsOf(context).bottom + 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Who are you to the baby?', style: Theme.of(context).textTheme.headlineMedium),
              const SizedBox(height: 6),
              Text('Your family will see this next to your name.', style: TextStyle(color: context.colors.muted)),
              const SizedBox(height: 16),
              RelationshipPicker(selected: role, onChanged: (value) => setState(() => role = value)),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: role == null ? null : () => Navigator.pop(context, role),
                child: const Text('Join'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
