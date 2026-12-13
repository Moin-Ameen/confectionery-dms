import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'local_db.dart';
import 'settings_service.dart';

class BackupFile {
  final String id;
  final String name;
  final int size;
  final DateTime? at;
  final String trigger;
  BackupFile(this.id, this.name, this.size, this.at, this.trigger);
}

class BackupInfo {
  final DateTime? lastAt;
  final List<BackupFile> files;
  BackupInfo(this.lastAt, this.files);
}

/// Server backups (daily automatic + "Backup now") and a phone copy of local data.
class BackupService {
  BackupService._();
  static final BackupService instance = BackupService._();

  final _s = SettingsService.instance;

  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        if (_s.apiToken.isNotEmpty) 'Authorization': 'Bearer ${_s.apiToken}',
      };

  String _url(String path) {
    var base = _s.apiBaseUrl;
    if (base.endsWith('/')) base = base.substring(0, base.length - 1);
    return '$base$path';
  }

  /// Last backup time + list of server backups (newest first).
  Future<BackupInfo> load() async {
    final res = await http.get(Uri.parse(_url('/api/admin/backups')), headers: _headers).timeout(const Duration(seconds: 60));
    if (res.statusCode != 200) throw Exception('Server error ${res.statusCode}');
    final list = (jsonDecode(res.body) as List).cast<Map<String, dynamic>>();
    final files = [
      for (final m in list)
        BackupFile(
          '${m['id']}',
          '${m['name'] ?? ''}',
          (m['size'] as num?)?.toInt() ?? 0,
          DateTime.tryParse('${m['at'] ?? ''}')?.toLocal(),
          '${m['trigger'] ?? ''}',
        )
    ];
    return BackupInfo(files.isEmpty ? null : files.first.at, files);
  }

  /// Runs a full backup on the server now. Returns an error message or null.
  Future<String?> runNow() async {
    try {
      final res = await http.post(Uri.parse(_url('/api/admin/backups')), headers: _headers).timeout(const Duration(minutes: 3));
      if (res.statusCode == 409) return 'A backup is already running – try again in a minute';
      if (res.statusCode >= 300) return 'Backup failed (server ${res.statusCode})';
      return null;
    } catch (e) {
      return 'No internet / server not reachable';
    }
  }

  /// Owner restores a server backup. The server checks the owner password again and takes a safety
  /// backup of the current data first. Returns an error message or null.
  Future<String?> restore(BackupFile f, {required String username, required String password}) async {
    try {
      final res = await http
          .post(
            Uri.parse(_url('/api/admin/backups/${Uri.encodeComponent(f.id)}/restore')),
            headers: _headers,
            body: jsonEncode({'username': username, 'password': password}),
          )
          .timeout(const Duration(minutes: 5));
      if (res.statusCode == 403) return 'Owner password is wrong';
      if (res.statusCode == 409) return 'A backup is running – try again in a minute';
      if (res.statusCode >= 300) return 'Restore failed (server ${res.statusCode})';
      return null;
    } catch (_) {
      return 'No internet / server not reachable';
    }
  }

  /// Owner: renumber all invoices on the server as INV-0001, 0002 … (date order). Error or null.
  Future<String?> renumberInvoices({required String username, required String password}) async {
    try {
      final res = await http
          .post(Uri.parse(_url('/api/admin/invoices/renumber')),
              headers: _headers, body: jsonEncode({'username': username, 'password': password}))
          .timeout(const Duration(minutes: 3));
      if (res.statusCode == 403) return 'Owner password is wrong';
      if (res.statusCode == 409) return 'A backup is running – try again in a minute';
      if (res.statusCode >= 300) return 'Renumber failed (server ${res.statusCode})';
      return null;
    } catch (_) {
      return 'No internet / server not reachable';
    }
  }

  /// Downloads a server backup to the phone; returns the file.
  Future<File> download(BackupFile f) async {
    final res = await http
        .get(Uri.parse(_url('/api/admin/backups/${Uri.encodeComponent(f.id)}')), headers: _headers)
        .timeout(const Duration(minutes: 5));
    if (res.statusCode != 200) throw Exception('Download failed (${res.statusCode})');
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/${f.name.isEmpty ? 'backup.json.gz' : f.name}');
    await file.writeAsBytes(res.bodyBytes, flush: true);
    return file;
  }

  /// Everything stored on this phone as one gzip JSON file (works offline).
  Future<File> phoneCopy() async {
    final db = LocalDb.instance;
    final now = DateTime.now();
    final data = <String, dynamic>{
      'createdAt': now.toIso8601String(),
      'source': 'phone',
      'collections': {for (final c in Col.all) c: db.all(c)},
    };
    final gz = gzip.encode(utf8.encode(jsonEncode(data)));
    final dir = await getTemporaryDirectory();
    final stamp = now.toIso8601String().substring(0, 16).replaceAll(':', '-');
    final file = File('${dir.path}/phone-backup-$stamp.json.gz');
    await file.writeAsBytes(gz, flush: true);
    return file;
  }
}
