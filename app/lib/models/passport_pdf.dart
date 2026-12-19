import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'passport.dart';

/// The passport as an A4 PDF, made on this device.
///
/// shortcut: [font] is Nunito, which has Latin and Cyrillic only; other scripts
/// and emoji come out blank. Bundle a fallback font when one is needed.
Future<Uint8List> passportPdf(Passport p, pw.Font font) {
  final doc = pw.Document(theme: pw.ThemeData.withFont(base: font, bold: font), title: p.title);
  pw.Widget line(String text, {double size = 11, PdfColor? color, double indent = 0}) => pw.Padding(
        padding: pw.EdgeInsets.only(left: indent, bottom: 3),
        // Lets a very long visit note run over to the next page.
        child: pw.Text(text, overflow: pw.TextOverflow.span, style: pw.TextStyle(fontSize: size, color: color)),
      );
  doc.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    maxPages: 200,
    build: (_) => [
      line(p.title, size: 20),
      line(p.subtitle, color: PdfColors.grey700),
      for (final (heading, lines) in p.sections) ...[
        pw.SizedBox(height: 12),
        line(heading, size: 13),
        pw.Divider(height: 6, thickness: 0.5, color: PdfColors.grey400),
        for (final l in lines) line(l.trimLeft(), indent: l.startsWith('  ') ? 14 : 0),
      ],
      pw.SizedBox(height: 16),
      line(Passport.footer, size: 9, color: PdfColors.grey700),
    ],
  ));
  return doc.save();
}
