import 'dart:convert';

import 'package:intl/intl.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:print_bluetooth_thermal/print_bluetooth_thermal.dart';

import 'invoice_settings_store.dart';
import 'pdf_service.dart';
import 'settings_service.dart';

class BtDevice {
  final String name;
  final String mac;
  BtDevice(this.name, this.mac);
}

/// Bluetooth thermal printer (58mm = 32 chars, 80mm = 48 chars) using raw ESC/POS.
class BtPrinterService {
  BtPrinterService._();
  static final BtPrinterService instance = BtPrinterService._();

  int width = 32;

  Future<void> _permissions() async {
    try {
      await [Permission.bluetoothConnect, Permission.bluetoothScan].request();
    } catch (_) {}
  }

  Future<List<BtDevice>> pairedDevices() async {
    await _permissions();
    final enabled = await PrintBluetoothThermal.bluetoothEnabled;
    if (!enabled) return [];
    final list = await PrintBluetoothThermal.pairedBluetooths;
    return list.map((d) => BtDevice(d.name, d.macAdress)).toList();
  }

  Future<String?> printDoc(PrintDoc d) async {
    final s = SettingsService.instance;
    if (s.printerMac.isEmpty) return 'Select a Bluetooth printer in Settings first';
    await _permissions();
    var connected = await PrintBluetoothThermal.connectionStatus;
    if (!connected) {
      connected = await PrintBluetoothThermal.connect(macPrinterAddress: s.printerMac);
    }
    if (!connected) return 'Printer not connected';
    final ok = await PrintBluetoothThermal.writeBytes(_receipt(d));
    return ok ? null : 'Print failed';
  }

  // ---------------- ESC/POS ----------------
  static const _esc = 0x1B;
  static const _gs = 0x1D;

  List<int> _receipt(PrintDoc d) {
    final s = loadInvoiceSettings();
    final b = <int>[];
    void cmd(List<int> c) => b.addAll(c);
    void text(String t) => b.addAll(latin1.encode(_ascii(t)));
    void line(String t) => text('$t\n');
    void center(bool on) => cmd([_esc, 0x61, on ? 1 : 0]);
    void bold(bool on) => cmd([_esc, 0x45, on ? 1 : 0]);
    void big(bool on) => cmd([_gs, 0x21, on ? 0x11 : 0x00]);
    final sep = '-' * width;

    cmd([_esc, 0x40]); // init
    center(true);
    bold(true);
    big(true);
    line(s.businessName);
    big(false);
    bold(false);
    if (s.tagline.isNotEmpty) line(s.tagline);
    if (s.address.isNotEmpty) line(s.address);
    if (s.phone.isNotEmpty) line(s.phone);
    for (final c in s.contactList) {
      line(c.$2.isEmpty ? c.$1 : '${c.$1} ${c.$2}');
    }
    if (s.ntn.isNotEmpty) line('NTN: ${s.ntn}');
    line(sep);
    bold(true);
    line('${d.isInvoice ? s.title : d.title} ${d.number}');
    bold(false);
    line(DateFormat('dd-MM-yyyy hh:mm a').format(d.date));
    center(false);
    line(sep);
    for (final p in d.partyLines) {
      line(p);
    }
    if (d.partyLines.isNotEmpty) line(sep);

    // rows: first col name on its own line, rest right aligned
    for (var ri = 0; ri < d.rows.length; ri++) {
      final r = d.rows[ri];
      if (r.isEmpty) continue;
      line('${d.serial ? '${ri + 1}. ' : ''}${r.first}');
      final note = ri < d.rowNotes.length ? d.rowNotes[ri] : '';
      if (note.isNotEmpty) {
        line(_pair(note, r.last));
      } else if (r.length > 1) {
        final rest = r.sublist(1).join('  ');
        line(_right(rest));
      }
    }
    if (d.summaryLine.isNotEmpty) {
      line(sep);
      line(d.summaryLine);
    }
    line(sep);
    for (final t in d.totals) {
      line(_pair(t.key, t.value));
    }
    line(sep);
    if (d.note.isNotEmpty) line(d.note);
    center(true);
    if (d.isInvoice && s.terms.isNotEmpty) line(s.terms);
    final qrText = d.isInvoice && s.showQr ? s.qrText(d.qrData).isNotEmpty ? s.qrText(d.qrData) : (s.qrMode == 'image' ? s.qrLink.trim() : '') : '';
    if (qrText.isNotEmpty) {
      // ESC/POS QR (model 2): size, error level, store data, print
      final data = latin1.encode(_ascii(qrText));
      final len = data.length + 3;
      cmd([_gs, 0x28, 0x6B, 4, 0, 0x31, 0x41, 0x32, 0x00]);
      cmd([_gs, 0x28, 0x6B, 3, 0, 0x31, 0x43, s.qrModule(width > 40)]);
      cmd([_gs, 0x28, 0x6B, 3, 0, 0x31, 0x45, 0x30]);
      cmd([_gs, 0x28, 0x6B, len & 0xFF, (len >> 8) & 0xFF, 0x31, 0x50, 0x30, ...data]);
      cmd([_gs, 0x28, 0x6B, 3, 0, 0x31, 0x51, 0x30]);
      text('\n');
      if (s.qrCaption.trim().isNotEmpty) line(s.qrCaption.trim());
    }
    line(s.footer);
    line('Powered by CASHLIFYPOS');
    center(false);
    text('\n\n\n');
    cmd([_gs, 0x56, 0x00]); // cut
    return b;
  }

  String _ascii(String s) => s.replaceAll(RegExp(r'[^\x20-\x7E\n]'), '');

  String _right(String s) => s.length >= width ? s : ' ' * (width - s.length) + s;

  String _pair(String l, String r) {
    final space = width - l.length - r.length;
    if (space < 1) return '$l $r';
    return l + ' ' * space + r;
  }
}
