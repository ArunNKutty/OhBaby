import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';

import '../data/feeding_store.dart';
import '../models/passport.dart';
import '../models/passport_pdf.dart';
import '../models/trends.dart';
import '../sheets/presets.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// One page to show or send a doctor. It only reads what is already logged.
class PassportScreen extends StatefulWidget {
  const PassportScreen({super.key, required this.store, this.sharePdf});

  final FeedingStore store;

  /// Replaces the system share sheet in tests.
  final Future<void> Function(Uint8List pdf, String fileName)? sharePdf;

  @override
  State<PassportScreen> createState() => _PassportScreenState();
}

class _PassportScreenState extends State<PassportScreen> {
  int _window = 7;
  bool _sharing = false;

  // Loaded ahead of the tap: browsers only open the share sheet soon after one.
  late Future<ByteData> _regular;
  late Future<ByteData> _bold;

  void _loadFonts() {
    _regular = rootBundle.load('assets/fonts/Nunito-Regular.ttf')..ignore();
    _bold = rootBundle.load('assets/fonts/Nunito-Bold.ttf')..ignore();
  }

  @override
  void initState() {
    super.initState();
    _loadFonts();
  }

  Passport _passport() {
    final store = widget.store;
    return Passport.of(
      entries: store.entries,
      appointments: store.appointments,
      name: store.babyName,
      birth: store.birthDate,
      now: store.now(),
      window: _window,
    );
  }

  Future<void> _share(BuildContext button) async {
    setState(() => _sharing = true);
    final box = button.findRenderObject()! as RenderBox;
    final origin = box.localToGlobal(Offset.zero) & box.size;
    final passport = _passport();
    try {
      final pdf = await passportPdf(passport, regular: pw.Font.ttf(await _regular), bold: pw.Font.ttf(await _bold));
      final name = 'health-passport-${DateFormat('yyyy-MM-dd').format(passport.now)}.pdf';
      if (widget.sharePdf != null) {
        await widget.sharePdf!(pdf, name);
      } else {
        // Where the browser cannot share a file, this downloads it instead.
        await SharePlus.instance.share(ShareParams(
          files: [XFile.fromData(pdf, mimeType: 'application/pdf', name: name)],
          fileNameOverrides: [name],
          subject: passport.title,
          sharePositionOrigin: origin,
        ));
      }
    } catch (_) {
      _loadFonts(); // A font that did not load is tried again next time.
      await _copy(passport, 'The PDF could not be shared. The text was copied instead.');
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  Future<void> _copy(Passport passport, [String message = 'Copied. Paste it into a message or email.']) async {
    var said = message;
    try {
      await Clipboard.setData(ClipboardData(text: passport.text));
    } catch (_) {
      said = 'This browser did not allow copying.';
    }
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(said)));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final textTheme = Theme.of(context).textTheme;
    final muted = TextStyle(fontSize: 13, color: c.muted);
    return Scaffold(
      body: SafeArea(
        child: ListenableBuilder(
          listenable: widget.store,
          builder: (context, _) {
            final p = _passport();
            final date = DateFormat('d MMM yyyy');
            // The year only when it is not this one.
            String short(DateTime d) => DateFormat(d.year == p.now.year ? 'd MMM' : 'd MMM y').format(d);
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 20, 8),
                  child: Row(
                    children: [
                      const BackButton(),
                      const SizedBox(width: 4),
                      Expanded(child: Text('Health passport', style: textTheme.titleLarge, overflow: TextOverflow.ellipsis)),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                    children: [
                      AppCard(
                        padding: const EdgeInsets.all(20),
                        child: Row(
                          children: [
                            BabyAvatar(photo: widget.store.babyPhoto, size: 64),
                            const SizedBox(width: 16),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(p.name, style: textTheme.titleLarge),
                                  Text(p.born ?? (widget.store.canEdit ? 'Add the date of birth in Profile' : 'Date of birth not set'), style: textTheme.bodyMedium),
                                  Text('Updated ${DateFormat('d MMM yyyy, HH:mm').format(p.now)}', style: muted),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      _Section(
                        title: 'Latest measurements',
                        empty: 'No weight or temperature logged yet.',
                        rows: [
                          for (final m in p.measurements)
                            _Row(
                              icon: presetIcon(m.title, Icons.straighten_rounded),
                              title: m.title,
                              subtitle: [
                                date.format(m.latest.at),
                                if (m.previous != null) '${formatChange(m.change!, m.unit)} since ${short(m.previous!.at)}',
                              ].join(' · '),
                              trailing: latestReading(m),
                            ),
                        ],
                      ),
                      _Section(
                        title: 'Vaccinations',
                        empty: 'No vaccines logged yet.',
                        rows: [
                          for (final e in p.vaccines)
                            _Row(icon: Icons.vaccines_rounded, title: vaccineName(e), trailing: date.format(e.start)),
                        ],
                      ),
                      _Section(
                        title: 'Medicines and vitamins',
                        empty: 'No medicines logged yet.',
                        rows: [
                          for (final m in p.medicines)
                            _Row(
                              icon: Icons.medication_liquid_rounded,
                              title: m.name,
                              subtitle: m.count == 1 ? 'Once' : '${m.count} times since ${short(m.first)}',
                              trailing: 'Last ${short(m.last)}',
                            ),
                        ],
                      ),
                      if (p.visits.isNotEmpty)
                        _Section(
                          title: 'Recent visits',
                          empty: '',
                          rows: [
                            for (final a in p.visits)
                              _Row(icon: a.kind.icon, title: a.title, subtitle: a.visitNotes.trim(), trailing: date.format(a.start)),
                          ],
                        ),
                      _Section(
                        title: 'Daily averages',
                        header: Segmented<int>(
                          expand: true,
                          options: const {7: '7 days', 14: '14', 30: '30'},
                          selected: _window,
                          onChanged: (v) => setState(() => _window = v),
                        ),
                        empty: p.days == 0 ? 'Averages appear after the first full day.' : 'Nothing was logged on those days.',
                        caption: p.days < _window
                            ? 'Over the ${p.days == 1 ? '1 finished day' : '${p.days} finished days'} logged so far.'
                            : 'Over the last $_window finished days.',
                        rows: [
                          for (final a in p.averages)
                            _Row(
                              icon: a.type == null ? Icons.restaurant_rounded : iconFor(a.type!),
                              title: a.label,
                              subtitle: a.detail,
                              trailing: a.value,
                            ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text('Logged by parents in this app. Not a medical record.', style: muted, textAlign: TextAlign.center),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                  decoration: BoxDecoration(border: Border(top: BorderSide(color: c.selected))),
                  child: Row(
                    children: [
                      Expanded(
                        child: Builder(
                          builder: (button) => FilledButton.icon(
                            onPressed: _sharing ? null : () => _share(button),
                            icon: const Icon(Icons.ios_share_rounded),
                            label: const Text('Share'),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      OutlinedButton.icon(
                        onPressed: () => _copy(_passport()),
                        icon: const Icon(Icons.content_copy_rounded, size: 20),
                        label: const Text('Copy'),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.rows, required this.empty, this.header, this.caption});

  final String title;
  final List<_Row> rows;
  final String empty;
  final Widget? header;
  final String? caption;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: AppCard(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            if (header != null) Padding(padding: const EdgeInsets.only(top: 10), child: header),
            const SizedBox(height: 8),
            if (rows.isEmpty)
              Text(empty, style: TextStyle(color: c.muted))
            else ...[
              for (final (i, row) in rows.indexed) ...[if (i > 0) const Divider(height: 1), row],
              if (caption != null)
                Padding(padding: const EdgeInsets.only(top: 8), child: Text(caption!, style: TextStyle(fontSize: 13, color: c.muted))),
            ],
          ],
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.icon, required this.title, required this.trailing, this.subtitle = ''});

  final IconData icon;
  final String title;
  final String subtitle;
  final String trailing;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Icon(icon, size: 20, color: c.muted),
          const SizedBox(width: 12),
          Expanded(
            flex: 3,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title),
                if (subtitle.isNotEmpty) Text(subtitle, style: TextStyle(fontSize: 13, color: c.muted)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Expanded(flex: 2, child: Text(trailing, textAlign: TextAlign.end, style: const TextStyle(fontWeight: FontWeight.w600))),
        ],
      ),
    );
  }
}
