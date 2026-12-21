import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../config/app_config.dart';
import '../../controllers/auth_controller.dart';
import '../../controllers/cleanup_controller.dart';
import '../../models/user.dart';
import '../../services/backup_service.dart';
import '../shell/shell_page.dart';
import '../widgets/common.dart';

/// Data backup: automatic daily server backup (02:30 night), "Backup now", download / WhatsApp share,
/// and a phone copy of this device's data (works offline).
class BackupView extends StatefulWidget {
  const BackupView({super.key});

  @override
  State<BackupView> createState() => _BackupViewState();
}

class _BackupViewState extends State<BackupView> {
  final _svc = BackupService.instance;
  BackupInfo? _info;
  String? _error;
  bool _loading = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final i = await _svc.load();
      if (mounted) setState(() => _info = i);
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not reach the server. Check internet and try again.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _share(File f, String text) async {
    await SharePlus.instance.share(ShareParams(files: [XFile(f.path)], text: text));
  }

  Future<void> _backupNow() async {
    setState(() => _busy = true);
    final err = await _svc.runNow();
    if (!mounted) return;
    setState(() => _busy = false);
    if (handleResult(context, err, success: 'Backup saved on server')) await _load();
  }

  Future<void> _download(BackupFile f) async {
    setState(() => _busy = true);
    try {
      final file = await _svc.download(f);
      if (mounted) await _share(file, 'Data backup ${f.at == null ? '' : dateTimeFmt(f.at!)}');
    } catch (_) {
      if (mounted) showSnack(context, 'Download failed – check internet', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _phoneCopy() async {
    setState(() => _busy = true);
    try {
      final file = await _svc.phoneCopy();
      if (mounted) await _share(file, 'Phone data backup ${dateTimeFmt(DateTime.now())}');
    } catch (_) {
      if (mounted) showSnack(context, 'Could not make the phone copy', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restore(BackupFile f) async {
    final pass = TextEditingController();
    final word = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('Restore backup'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(
              'All data will go back to ${f.at == null ? f.name : dateTimeFmt(f.at!)}. '
              'Everything entered after that will be removed (a backup of today\'s data is taken first). '
              'Activity log and deleted-records list are kept.',
              style: const TextStyle(fontSize: 13),
            ),
            const Gap(12),
            TextField(
              controller: pass,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Owner password', prefixIcon: Icon(Icons.lock_rounded)),
            ),
            const Gap(8),
            TextField(
              controller: word,
              onChanged: (_) => set(() {}),
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(labelText: 'Type RESTORE'),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppColors.red),
              onPressed: word.text.trim().toUpperCase() == 'RESTORE' ? () => Navigator.pop(c, true) : null,
              child: const Text('Restore'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    final err = await context.read<CleanupController>().restore(f, password: pass.text);
    if (!mounted) return;
    setState(() => _busy = false);
    if (handleResult(context, err, success: 'Backup restored. Other phones update on their next sync.')) await _load();
  }

  String _size(int b) => b > 1024 * 1024 ? '${(b / 1024 / 1024).toStringAsFixed(1)} MB' : '${(b / 1024).toStringAsFixed(0)} KB';

  @override
  Widget build(BuildContext context) {
    final last = _info?.lastAt;
    final old = last == null || DateTime.now().difference(last).inHours > 36;
    return ShellPage(
      title: 'Data Backup',
      actions: [IconButton(tooltip: 'Refresh', icon: const Icon(Icons.refresh_rounded), onPressed: _loading ? null : _load)],
      body: Stack(children: [
        RefreshIndicator(
          onRefresh: _load,
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), children: [
            AppCard(
              gradient: AppColors.soft(old ? AppColors.amber : AppColors.green),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Icon(old ? Icons.warning_amber_rounded : Icons.verified_rounded, color: Colors.white),
                  const SizedBox(width: 8),
                  const Text('Last server backup', style: TextStyle(color: Colors.white70)),
                ]),
                const Gap(4),
                Text(
                  _loading && _info == null ? 'Checking…' : (last == null ? 'No backup yet' : dateTimeFmt(last)),
                  style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800),
                ),
                const Gap(4),
                const Text('Automatic backup every night at 2:30 AM. Last 7 backups are kept.',
                    style: TextStyle(color: Colors.white70, fontSize: 12)),
              ]),
            ),
            const Gap(),
            FilledButton.icon(
              style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
              icon: const Icon(Icons.cloud_upload_rounded),
              label: const Text('Backup now'),
              onPressed: _busy ? null : _backupNow,
            ),
            const Gap(8),
            if ((_info?.files ?? []).isNotEmpty) ...[
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14), foregroundColor: AppColors.red),
                icon: const Icon(Icons.settings_backup_restore_rounded),
                label: Text('Restore latest backup (${_info!.files.first.at == null ? _info!.files.first.name : dateTimeFmt(_info!.files.first.at!)})'),
                onPressed: _busy ? null : () => _restore(_info!.files.first),
              ),
              const Gap(8),
            ],
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
              icon: const Icon(Icons.phone_android_rounded),
              label: const Text('Save phone copy (works offline)'),
              onPressed: _busy ? null : _phoneCopy,
            ),
            const SectionTitle('Server backups'),
            if (_error != null)
              AppCard(child: Text(_error!, style: const TextStyle(color: AppColors.red)))
            else if (_loading && _info == null)
              const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
            else if ((_info?.files ?? []).isEmpty)
              const EmptyState(icon: Icons.cloud_off_rounded, text: 'No backups yet – tap "Backup now"')
            else
              for (final f in _info!.files)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: AppCard(
                    child: Row(children: [
                      const Icon(Icons.inventory_2_rounded, color: AppColors.navy),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(f.at == null ? f.name : dateTimeFmt(f.at!), style: const TextStyle(fontWeight: FontWeight.w600)),
                          Text('${_size(f.size)} · ${f.trigger == 'manual' ? 'Manual' : 'Automatic'}',
                              style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                        ]),
                      ),
                      if (context.watch<AuthController>().user?.role == UserRole.owner)
                        IconButton(
                          tooltip: 'Restore this backup',
                          icon: const Icon(Icons.settings_backup_restore_rounded, color: AppColors.red),
                          onPressed: _busy ? null : () => _restore(f),
                        ),
                      IconButton(
                        tooltip: 'Download / share',
                        icon: const Icon(Icons.download_rounded),
                        onPressed: _busy ? null : () => _download(f),
                      ),
                    ]),
                  ),
                ),
            const Gap(),
            const Text(
              'All data is safely kept on the server and every phone syncs with it. '
              'Download a backup to keep a copy on WhatsApp / Google Drive.',
              style: TextStyle(fontSize: 12, color: AppColors.muted),
            ),
          ]),
        ),
        if (_busy) const LinearProgressIndicator(minHeight: 3),
      ]),
    );
  }
}
