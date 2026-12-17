import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../models/invoice_settings.dart';
import 'image_service.dart';
import 'invoice_settings_store.dart';

/// Plain document data used by both PDF and Bluetooth receipt printing.
class PrintDoc {
  final String title; // e.g. INVOICE (invoices use the designer's title)
  final String number; // e.g. INV-1001
  final DateTime date;
  final List<String> partyLines; // shop name, khata, phone ...
  final List<String> headers;
  final List<List<String>> rows;
  final List<MapEntry<String, String>> totals;
  final String note;

  /// Invoice-only extras (designer controls paper size, QR, photos …)
  final bool isInvoice;
  final String qrData;
  final List<String> rowImageIds; // product photo per row ('' = none)
  /// Short line per row for narrow receipts, e.g. "2 box x 200 (TP 220 -20)" ('' = use the columns).
  final List<String> rowNotes;
  /// Adds a "#" (Sr. no.) column in front of the rows.
  final bool serial;
  /// Bold totals row under the table (same columns as [headers]); null = none.
  final List<String>? footerRow;
  /// One line for narrow receipts, e.g. "3 items · Qty 2 ctn 5 box".
  final String summaryLine;

  PrintDoc({
    required this.title,
    this.number = '',
    DateTime? date,
    this.partyLines = const [],
    required this.headers,
    required this.rows,
    this.totals = const [],
    this.note = '',
    this.isInvoice = false,
    this.qrData = '',
    this.rowImageIds = const [],
    this.rowNotes = const [],
    this.serial = false,
    this.footerRow,
    this.summaryLine = '',
  }) : date = date ?? DateTime.now();
}

class PdfService {
  PdfService._();
  static final PdfService instance = PdfService._();

  Future<pw.MemoryImage?> _img(String id) async {
    if (id.isEmpty) return null;
    try {
      final f = await ImageService.instance.file(id);
      if (f == null) return null;
      return pw.MemoryImage(await f.readAsBytes());
    } catch (_) {
      return null;
    }
  }

  PdfPageFormat _format(InvoiceSettings s, PrintDoc d, bool landscape) {
    if (!d.isInvoice) return landscape ? PdfPageFormat.a4.landscape : PdfPageFormat.a4;
    switch (s.paper) {
      case 'a5':
        return PdfPageFormat.a5;
      case '80mm':
        return PdfPageFormat.roll80;
      case '58mm':
        return PdfPageFormat.roll57;
      default:
        return PdfPageFormat.a4;
    }
  }

  /// Builds any document with the client's design. [settings] lets the designer preview unsaved changes.
  Future<Uint8List> build(PrintDoc d, {bool landscape = false, InvoiceSettings? settings}) async {
    final s = settings ?? loadInvoiceSettings();
    final logo = s.showLogo ? await _img(s.logoId) : null;
    final qrImg = d.isInvoice && s.showQr && s.qrMode == 'image' ? await _img(s.qrImageId) : null;
    final qrData = d.isInvoice && s.showQr ? s.qrText(d.qrData) : '';
    pw.Widget? qr(double size) {
      final pw.Widget? code = qrImg != null
          ? pw.Image(qrImg, width: size, height: size, fit: pw.BoxFit.contain)
          : (qrData.isNotEmpty ? _qr(qrData, size) : null);
      if (code == null) return null;
      // white backing so the QR stays scannable on the coloured "modern" header band
      return pw.Container(
        padding: const pw.EdgeInsets.all(3),
        decoration: pw.BoxDecoration(color: PdfColors.white, borderRadius: pw.BorderRadius.circular(3)),
        child: pw.Column(mainAxisSize: pw.MainAxisSize.min, children: [
          code,
          if (s.qrCaption.trim().isNotEmpty) ...[
            pw.SizedBox(height: 2),
            pw.SizedBox(
              width: size + 24,
              child: pw.Text(s.qrCaption.trim(),
                  textAlign: pw.TextAlign.center, style: pw.TextStyle(fontSize: _f(s, 6.5), color: PdfColors.grey800)),
            ),
          ],
        ]),
      );
    }

    final photos = <pw.MemoryImage?>[];
    final withPhotos = d.isInvoice && s.showPhotos && d.rowImageIds.isNotEmpty;
    if (withPhotos) {
      for (final id in d.rowImageIds) {
        photos.add(await _img(id));
      }
    }
    final format = _format(s, d, landscape);
    final doc = pw.Document();
    if (format.height == double.infinity) {
      doc.addPage(pw.Page(
        pageFormat: format.copyWith(marginLeft: 6, marginRight: 6, marginTop: 8, marginBottom: 8),
        build: (_) => _roll(d, s, logo, qr(s.qrPoints(roll: true, narrow: format.width < 170))),
      ));
    } else {
      final small = format == PdfPageFormat.a5;
      doc.addPage(pw.MultiPage(
        pageFormat: format,
        margin: pw.EdgeInsets.all(small ? 18 : 28),
        header: (ctx) => ctx.pageNumber == 1 ? _header(d, s, logo, qr(s.qrPoints(roll: false, narrow: small)), s.qrPoints(roll: false, narrow: small)) : pw.SizedBox(),
        footer: (ctx) => _footer(s, ctx),
        build: (ctx) => _body(d, s, photos, withPhotos),
      ));
    }
    return doc.save();
  }

  // ---------------- A4 / A5 ----------------
  double _f(InvoiceSettings s, double size) => size * s.fontScale;

  /// Light tint of [c] (PDF fills ignore alpha, so blend with white instead).
  PdfColor _tint(PdfColor c, double amount) => PdfColor(
        1 - (1 - c.red) * amount,
        1 - (1 - c.green) * amount,
        1 - (1 - c.blue) * amount,
      );

  pw.Widget _qr(String data, double size) =>
      pw.BarcodeWidget(barcode: pw.Barcode.qrCode(), data: data, width: size, height: size, drawText: false);

  pw.Widget _header(PrintDoc d, InvoiceSettings s, pw.MemoryImage? logo, pw.Widget? qrW, [double qrSide = 60]) {
    final color = PdfColor.fromInt(s.color);
    final modern = s.template == 'modern';
    final minimal = s.template == 'minimal';
    final txt = modern ? PdfColors.white : (minimal ? PdfColors.black : color);
    final sub = modern ? PdfColors.white : PdfColors.grey800;
    final center = s.headerAlign == 'center';

    final business = pw.Column(
      crossAxisAlignment: center ? pw.CrossAxisAlignment.center : pw.CrossAxisAlignment.start,
      children: [
        pw.Text(s.businessName, style: pw.TextStyle(fontSize: _f(s, 20), fontWeight: pw.FontWeight.bold, color: txt)),
        if (s.tagline.isNotEmpty) pw.Text(s.tagline.toUpperCase(), style: pw.TextStyle(fontSize: _f(s, 9), color: sub, letterSpacing: 1)),
        if (s.address.isNotEmpty) pw.Text(s.address, style: pw.TextStyle(fontSize: _f(s, 8.5), color: sub)),
        if (s.phone.isNotEmpty || s.email.isNotEmpty)
          pw.Text([s.phone, s.email].where((e) => e.isNotEmpty).join('  ·  '), style: pw.TextStyle(fontSize: _f(s, 8.5), color: sub)),
        if (s.ntn.isNotEmpty) pw.Text('NTN: ${s.ntn}', style: pw.TextStyle(fontSize: _f(s, 8.5), color: sub)),
        if (s.contactList.isNotEmpty) ...[
          pw.SizedBox(height: 6),
          // owners' numbers with names, side by side (like the printed bill book)
          pw.Wrap(
            alignment: center ? pw.WrapAlignment.center : pw.WrapAlignment.start,
            runSpacing: 4,
            children: [
              for (var i = 0; i < s.contactList.length; i++)
                pw.Container(
                  padding: pw.EdgeInsets.only(left: i == 0 ? 0 : 7, right: 7),
                  decoration: i == 0 ? null : pw.BoxDecoration(border: pw.Border(left: pw.BorderSide(color: sub, width: 0.8))),
                  child: pw.Column(children: [
                    pw.Text(s.contactList[i].$1, style: pw.TextStyle(fontSize: _f(s, 8.5), fontWeight: pw.FontWeight.bold, color: txt)),
                    if (s.contactList[i].$2.isNotEmpty) pw.Text(s.contactList[i].$2, style: pw.TextStyle(fontSize: _f(s, 7.5), color: sub)),
                  ]),
                ),
            ],
          ),
        ],
      ],
    );
    final logoW = logo == null ? null : pw.Container(width: 54, height: 54, child: pw.Image(logo, fit: pw.BoxFit.contain));
    pw.Widget content;
    if (center) {
      content = pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.center, children: [
        if (qrW != null) pw.SizedBox(width: qrSide),
        pw.Expanded(
          child: pw.Column(children: [
            if (logoW != null) logoW,
            if (logoW != null) pw.SizedBox(height: 4),
            business,
          ]),
        ),
        if (qrW != null) qrW,
      ]);
    } else {
      content = pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        if (logoW != null) logoW,
        if (logoW != null) pw.SizedBox(width: 10),
        pw.Expanded(child: business),
        if (qrW != null) pw.SizedBox(width: 10),
        if (qrW != null) qrW,
      ]);
    }

    return pw.Column(children: [
      if (modern)
        pw.Container(
          padding: const pw.EdgeInsets.all(12),
          decoration: pw.BoxDecoration(color: color, borderRadius: pw.BorderRadius.circular(6)),
          child: content,
        )
      else
        content,
      pw.SizedBox(height: 8),
      if (!modern) pw.Divider(color: minimal ? PdfColors.black : color, thickness: minimal ? 0.6 : 1.4),
      pw.SizedBox(height: 6),
    ]);
  }

  /// INVOICE / number / date – sits on the right of the party box.
  pw.Widget _titleBlock(PrintDoc d, InvoiceSettings s) {
    final color = PdfColor.fromInt(s.color);
    final txt = s.template == 'minimal' ? PdfColors.black : color;
    final title = d.isInvoice ? s.title : d.title;
    final df = DateFormat('dd-MM-yyyy hh:mm a');
    return pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
      pw.Text(title, style: pw.TextStyle(fontSize: _f(s, 18), fontWeight: pw.FontWeight.bold, color: txt)),
      if (d.number.isNotEmpty)
        pw.Text(d.number, style: pw.TextStyle(fontSize: _f(s, 11), color: PdfColors.grey800, fontWeight: pw.FontWeight.bold)),
      pw.Text(df.format(d.date), style: pw.TextStyle(fontSize: _f(s, 8.5), color: PdfColors.grey800)),
    ]);
  }

  List<pw.Widget> _body(PrintDoc d, InvoiceSettings s, List<pw.MemoryImage?> photos, bool withPhotos) {
    final color = PdfColor.fromInt(s.color);
    final minimal = s.template == 'minimal';
    final light = minimal ? PdfColors.white : _tint(color, 0.08);
    final headBg = minimal ? PdfColors.white : (s.template == 'modern' ? PdfColors.grey800 : color);
    final headTxt = minimal ? PdfColors.black : PdfColors.white;

    final sr = d.serial;
    final headers = [if (withPhotos) '', if (sr) '#', ...d.headers];
    final firstText = (withPhotos ? 1 : 0) + (sr ? 1 : 0); // index of the description column
    final cellStyle = pw.TextStyle(fontSize: _f(s, 8.5));
    final table = pw.Table(
      border: minimal
          ? const pw.TableBorder(
              horizontalInside: pw.BorderSide(color: PdfColors.grey400, width: 0.4),
              bottom: pw.BorderSide(color: PdfColors.black, width: 0.6),
              top: pw.BorderSide(color: PdfColors.black, width: 0.6))
          : null,
      columnWidths: {
        if (withPhotos) 0: const pw.FixedColumnWidth(30),
        if (sr) (withPhotos ? 1 : 0): const pw.FixedColumnWidth(22),
        firstText: const pw.FlexColumnWidth(3),
      },
      children: [
        pw.TableRow(
          decoration: pw.BoxDecoration(color: headBg),
          children: [
            for (final h in headers)
              pw.Padding(
                padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 5),
                child: pw.Text(h, style: pw.TextStyle(fontSize: _f(s, 8.5), fontWeight: pw.FontWeight.bold, color: headTxt)),
              ),
          ],
        ),
        for (var r = 0; r < d.rows.length; r++)
          pw.TableRow(
            decoration: pw.BoxDecoration(color: r.isOdd ? light : PdfColors.white),
            verticalAlignment: pw.TableCellVerticalAlignment.middle,
            children: [
              if (withPhotos)
                pw.Padding(
                  padding: const pw.EdgeInsets.all(2),
                  child: (r < photos.length && photos[r] != null)
                      ? pw.Image(photos[r]!, width: 26, height: 26, fit: pw.BoxFit.contain)
                      : pw.SizedBox(width: 26, height: 26),
                ),
              if (sr)
                pw.Padding(
                  padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                  child: pw.Text('${r + 1}', style: cellStyle),
                ),
              for (var c = 0; c < d.rows[r].length; c++)
                pw.Padding(
                  padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4),
                  child: pw.Text(d.rows[r][c],
                      style: cellStyle, textAlign: c == 0 ? pw.TextAlign.left : pw.TextAlign.right),
                ),
            ],
          ),
        if (d.footerRow != null)
          pw.TableRow(
            decoration: pw.BoxDecoration(
              color: minimal ? null : _tint(color, 0.14),
              border: const pw.Border(top: pw.BorderSide(color: PdfColors.grey700, width: 0.8)),
            ),
            children: [
              if (withPhotos) pw.SizedBox(),
              if (sr) pw.SizedBox(),
              for (var c = 0; c < d.footerRow!.length; c++)
                pw.Padding(
                  padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 5),
                  child: pw.Text(d.footerRow![c],
                      style: pw.TextStyle(fontSize: _f(s, 8.5), fontWeight: pw.FontWeight.bold),
                      textAlign: c == 0 ? pw.TextAlign.left : pw.TextAlign.right),
                ),
            ],
          ),
      ],
    );

    return [
      pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 10),
        child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          if (d.partyLines.isNotEmpty)
            pw.Expanded(
              child: pw.Container(
                padding: const pw.EdgeInsets.all(8),
                decoration: pw.BoxDecoration(
                  color: minimal ? null : light,
                  border: minimal ? pw.Border.all(color: PdfColors.grey500, width: 0.5) : null,
                  borderRadius: pw.BorderRadius.circular(4),
                ),
                child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                  for (var i = 0; i < d.partyLines.length; i++)
                    pw.Text(d.partyLines[i],
                        style: pw.TextStyle(fontSize: _f(s, i == 0 ? 11 : 8.5), fontWeight: i == 0 ? pw.FontWeight.bold : null)),
                ]),
              ),
            )
          else
            pw.Spacer(),
          pw.SizedBox(width: 14),
          _titleBlock(d, s),
        ]),
      ),
      table,
      if (d.totals.isNotEmpty) pw.SizedBox(height: 10),
      if (d.totals.isNotEmpty)
        pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Container(
            width: 240,
            padding: const pw.EdgeInsets.all(8),
            decoration: pw.BoxDecoration(
              color: s.template == 'modern' ? light : null,
              border: minimal ? null : pw.Border.all(color: _tint(color, 0.35), width: 0.6),
              borderRadius: pw.BorderRadius.circular(4),
            ),
            child: pw.Column(children: [
              for (var i = 0; i < d.totals.length; i++)
                pw.Padding(
                  padding: const pw.EdgeInsets.symmetric(vertical: 2),
                  child: pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
                    pw.Text(d.totals[i].key, style: pw.TextStyle(fontSize: _f(s, 9.5))),
                    pw.Text(d.totals[i].value,
                        style: pw.TextStyle(
                          fontSize: _f(s, d.totals[i].key.toLowerCase().contains('net') ? 11 : 9.5),
                          fontWeight: pw.FontWeight.bold,
                          color: d.totals[i].key.toLowerCase().contains('net') && !minimal ? color : null,
                        )),
                  ]),
                ),
            ]),
          ),
        ),
      if (d.note.isNotEmpty) pw.SizedBox(height: 10),
      if (d.note.isNotEmpty) pw.Text('Note: ${d.note}', style: pw.TextStyle(fontSize: _f(s, 8.5))),
      if (d.isInvoice && s.terms.isNotEmpty) ...[
        pw.SizedBox(height: 12),
        pw.Text('Terms & conditions', style: pw.TextStyle(fontSize: _f(s, 9), fontWeight: pw.FontWeight.bold)),
        pw.Text(s.terms, style: pw.TextStyle(fontSize: _f(s, 8), color: PdfColors.grey800)),
      ],
      if (d.isInvoice && s.showSignatures) ...[
        pw.SizedBox(height: 40),
        pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
          _sign('Received by (shop)', s),
          _sign('Authorized signature', s),
        ]),
      ],
    ];
  }

  pw.Widget _sign(String label, InvoiceSettings s) => pw.Column(children: [
        pw.Container(width: 150, height: 0.8, color: PdfColors.grey700),
        pw.SizedBox(height: 3),
        pw.Text(label, style: pw.TextStyle(fontSize: _f(s, 8), color: PdfColors.grey700)),
      ]);

  pw.Widget _footer(InvoiceSettings s, pw.Context ctx) {
    final color = PdfColor.fromInt(s.color);
    return pw.Column(children: [
      if (s.template == 'modern') pw.Container(height: 3, color: color, margin: const pw.EdgeInsets.only(bottom: 4)),
      pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
        pw.Text(s.footer, style: pw.TextStyle(fontSize: _f(s, 8), color: PdfColors.grey700)),
        pw.Text('Page ${ctx.pageNumber}/${ctx.pagesCount}', style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700)),
      ]),
    ]);
  }

  // ---------------- 80 / 58 mm thermal roll ----------------
  pw.Widget _roll(PrintDoc d, InvoiceSettings s, pw.MemoryImage? logo, pw.Widget? qrW) {
    final small = s.paper == '58mm';
    double f(double v) => (small ? v * 0.85 : v) * s.fontScale;
    final df = DateFormat('dd-MM-yyyy hh:mm a');
    pw.Widget line() => pw.Padding(
          padding: const pw.EdgeInsets.symmetric(vertical: 3),
          child: pw.Divider(height: 1, thickness: 0.5),
        );
    final title = d.isInvoice ? s.title : d.title;
    return pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
      if (logo != null) pw.Center(child: pw.Image(logo, width: small ? 36 : 46, height: small ? 36 : 46)),
      pw.Center(child: pw.Text(s.businessName, style: pw.TextStyle(fontSize: f(13), fontWeight: pw.FontWeight.bold))),
      if (s.tagline.isNotEmpty) pw.Center(child: pw.Text(s.tagline, style: pw.TextStyle(fontSize: f(7.5)))),
      if (s.address.isNotEmpty) pw.Center(child: pw.Text(s.address, textAlign: pw.TextAlign.center, style: pw.TextStyle(fontSize: f(7.5)))),
      if (s.phone.isNotEmpty) pw.Center(child: pw.Text(s.phone, style: pw.TextStyle(fontSize: f(7.5)))),
      for (final c in s.contactList)
        pw.Center(child: pw.Text(c.$2.isEmpty ? c.$1 : '${c.$1}  ${c.$2}', style: pw.TextStyle(fontSize: f(7.5)))),
      if (s.ntn.isNotEmpty) pw.Center(child: pw.Text('NTN: ${s.ntn}', style: pw.TextStyle(fontSize: f(7.5)))),
      line(),
      pw.Center(child: pw.Text('$title ${d.number}', style: pw.TextStyle(fontSize: f(10), fontWeight: pw.FontWeight.bold))),
      pw.Center(child: pw.Text(df.format(d.date), style: pw.TextStyle(fontSize: f(7.5)))),
      line(),
      for (final p in d.partyLines) pw.Text(p, style: pw.TextStyle(fontSize: f(8))),
      if (d.partyLines.isNotEmpty) line(),
      for (var ri = 0; ri < d.rows.length; ri++) ...[
        pw.Text('${d.serial ? '${ri + 1}. ' : ''}${d.rows[ri].first}', style: pw.TextStyle(fontSize: f(8.5), fontWeight: pw.FontWeight.bold)),
        if (d.rows[ri].length > 1)
          pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
            pw.Expanded(
              child: pw.Text(
                  ri < d.rowNotes.length && d.rowNotes[ri].isNotEmpty
                      ? d.rowNotes[ri]
                      : d.rows[ri].sublist(1, d.rows[ri].length - 1).where((e) => e.isNotEmpty && e != '0').join('  '),
                  style: pw.TextStyle(fontSize: f(7.5))),
            ),
            pw.Text(d.rows[ri].last, style: pw.TextStyle(fontSize: f(8.5))),
          ]),
        pw.SizedBox(height: 2),
      ],
      if (d.summaryLine.isNotEmpty) ...[
        line(),
        pw.Text(d.summaryLine, style: pw.TextStyle(fontSize: f(8), fontWeight: pw.FontWeight.bold)),
      ],
      line(),
      for (final t in d.totals)
        pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
          pw.Text(t.key, style: pw.TextStyle(fontSize: f(8.5))),
          pw.Text(t.value, style: pw.TextStyle(fontSize: f(8.5), fontWeight: pw.FontWeight.bold)),
        ]),
      if (d.note.isNotEmpty) ...[line(), pw.Text(d.note, style: pw.TextStyle(fontSize: f(7.5)))],
      if (d.isInvoice && s.terms.isNotEmpty) ...[line(), pw.Text(s.terms, style: pw.TextStyle(fontSize: f(7)))],
      if (qrW != null) ...[
        pw.SizedBox(height: 6),
        pw.Center(child: qrW),
      ],
      pw.SizedBox(height: 6),
      pw.Center(child: pw.Text(s.footer, textAlign: pw.TextAlign.center, style: pw.TextStyle(fontSize: f(7.5)))),
      pw.Center(child: pw.Text('Powered by CASHLIFYPOS', style: pw.TextStyle(fontSize: f(6.5), color: PdfColors.grey700))),
    ]);
  }

  // ---------------- Share / print ----------------
  /// Opens the Android share sheet (WhatsApp etc.)
  Future<void> share(PrintDoc d, String filename, {bool landscape = false}) async {
    final bytes = await build(d, landscape: landscape);
    await Printing.sharePdf(bytes: bytes, filename: filename);
  }

  /// Opens the Android print dialog.
  Future<void> printDoc(PrintDoc d, {bool landscape = false}) async {
    final bytes = await build(d, landscape: landscape);
    await Printing.layoutPdf(onLayout: (_) async => bytes, name: d.title);
  }
}
