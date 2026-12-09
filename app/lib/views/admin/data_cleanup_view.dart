import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/app_config.dart';
import '../../controllers/auth_controller.dart';
import '../../controllers/cleanup_controller.dart';
import '../../controllers/inventory_controller.dart';
import '../../controllers/shop_controller.dart';
import '../../controllers/user_controller.dart';
import '../../models/user.dart';
import '../../services/local_db.dart';
import '../shell/shell_page.dart';
import '../widgets/common.dart';

/// Owner: delete test / wrong data safely (preview → password + DELETE → backup → delete → sync),
/// and search every deleted record.
class DataCleanupView extends StatelessWidget {
  const DataCleanupView({super.key});

  @override
  Widget build(BuildContext context) {
    final me = context.watch<AuthController>().user!;
    if (me.role != UserRole.owner) {
      return const ShellPage(
        title: 'Data Cleanup',
        body: EmptyState(icon: Icons.lock_rounded, text: 'Only the owner can delete data'),
      );
    }
    return const DefaultTabController(
      length: 2,
      child: ShellPage(
        title: 'Data Cleanup',
        bottom: TabBar(tabs: [Tab(text: 'Delete data'), Tab(text: 'Deleted records')]),
        body: TabBarView(children: [_DeleteTab(), _DeletedTab()]),
      ),
    );
  }
}

// ======================================================================= delete
class _DeleteTab extends StatefulWidget {
  const _DeleteTab();

  @override
  State<_DeleteTab> createState() => _DeleteTabState();
}

class _DeleteTabState extends State<_DeleteTab> {
  CleanupMode _mode = CleanupMode.range;
  DateTimeRange? _range;
  final Set<String> _cats = {CleanupCat.orders};
  String _userId = '';
  bool _deleteUser = false;
  String _singleCol = Col.shops;
  String _singleId = '';
  bool _keepStock = true;
  final _reason = TextEditingController();

  static const _modes = [
    (CleanupMode.range, Icons.date_range_rounded, 'Date range', 'Orders, recoveries, purchases… between two dates'),
    (CleanupMode.user, Icons.person_off_rounded, 'One user\'s data', 'e.g. a test booker – his orders, bills, GPS'),
    (CleanupMode.single, Icons.storefront_rounded, 'One shop / product / route / user', 'Only if nothing is linked to it'),
    (CleanupMode.resetTransactions, Icons.restart_alt_rounded, 'Transactions reset', 'All entries go – products, shops, routes, users stay'),
    (CleanupMode.resetAll, Icons.warning_rounded, 'Full reset', 'Everything goes – only owner & settings stay'),
  ];

  CleanupRequest _request() => CleanupRequest(
        mode: _mode,
        from: _range?.start,
        to: _range?.end,
        cats: _cats,
        userId: _userId,
        deleteUser: _deleteUser,
        singleCol: _singleCol,
        singleId: _singleId,
        keepStock: _keepStock,
      );

  String? _inputError() {
    switch (_mode) {
      case CleanupMode.range:
        if (_range == null) return 'Choose the dates';
        if (_cats.isEmpty) return 'Choose what to delete';
      case CleanupMode.user:
        if (_userId.isEmpty) return 'Choose the user';
      case CleanupMode.single:
        if (_singleId.isEmpty) return 'Choose the record';
      default:
        break;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final users = context.watch<UserController>();
    final shops = context.watch<ShopController>();
    final inv = context.watch<InventoryController>();
    final others = users.users.where((u) => u.role != UserRole.owner).toList();

    List<(String, String)> singleItems() => switch (_singleCol) {
          Col.shops => [for (final s in shops.shops) if (s.id != 'walk-in') (s.id, s.name)],
          Col.products => [for (final p in inv.products) (p.id, p.name)],
          Col.routes => [for (final r in shops.routes) (r.id, r.name)],
          Col.users => [for (final u in others) (u.id, '${u.name} (${u.role.label})')],
          Col.companies => [for (final c in inv.companies) (c.id, c.name)],
          _ => const [],
        };

    return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 32), children: [
      AppCard(
        gradient: AppColors.soft(AppColors.red),
        child: const Row(children: [
          Icon(Icons.shield_rounded, color: Colors.white),
          SizedBox(width: 10),
          Expanded(
            child: Text(
              'Safe delete: you see a preview first, then owner password + typing DELETE. '
              'A server backup is taken before anything is deleted, and every deleted record stays searchable.',
              style: TextStyle(color: Colors.white, fontSize: 12.5),
            ),
          ),
        ]),
      ),
      const SectionTitle('What do you want to delete?'),
      for (final m in _modes)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: AppCard(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            onTap: () => setState(() => _mode = m.$1),
            child: RadioListTile<CleanupMode>(
              value: m.$1,
              groupValue: _mode,
              onChanged: (v) => setState(() => _mode = v!),
              secondary: Icon(m.$2, color: m.$1 == CleanupMode.resetAll ? AppColors.red : AppColors.navy),
              title: Text(m.$3, style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text(m.$4, style: const TextStyle(fontSize: 12)),
            ),
          ),
        ),
      const Gap(),
      // ---- options of the chosen mode ----
      if (_mode == CleanupMode.range) ...[
        OutlinedButton.icon(
          icon: const Icon(Icons.date_range_rounded),
          label: Text(_range == null ? 'Choose dates' : '${dateFmt(_range!.start)} – ${dateFmt(_range!.end)}'),
          onPressed: () async {
            final now = DateTime.now();
            final r = await showDateRangePicker(
              context: context,
              firstDate: DateTime(2020),
              lastDate: now,
              initialDateRange: _range ?? DateTimeRange(start: now.subtract(const Duration(days: 7)), end: now),
            );
            if (r != null) setState(() => _range = r);
          },
        ),
        const Gap(8),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final c in CleanupCat.all)
            FilterChip(
              label: Text(CleanupCat.titles[c]!),
              selected: _cats.contains(c),
              onSelected: (v) => setState(() => v ? _cats.add(c) : _cats.remove(c)),
            ),
        ]),
      ],
      if (_mode == CleanupMode.user) ...[
        DropdownButtonFormField<String>(
          initialValue: _userId.isEmpty ? null : _userId,
          decoration: const InputDecoration(labelText: 'User'),
          items: [for (final u in others) DropdownMenuItem(value: u.id, child: Text('${u.name} (${u.role.label})'))],
          onChanged: (v) => setState(() => _userId = v ?? ''),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: _deleteUser,
          onChanged: (v) => setState(() => _deleteUser = v),
          title: const Text('Also delete the user account'),
        ),
      ],
      if (_mode == CleanupMode.single) ...[
        SegmentedButton<String>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: Col.shops, label: Text('Shop')),
            ButtonSegment(value: Col.products, label: Text('Product')),
            ButtonSegment(value: Col.routes, label: Text('Route')),
            ButtonSegment(value: Col.users, label: Text('User')),
          ],
          selected: {_singleCol},
          onSelectionChanged: (v) => setState(() {
            _singleCol = v.first;
            _singleId = '';
          }),
        ),
        const Gap(8),
        OutlinedButton.icon(
          icon: const Icon(Icons.search_rounded),
          label: Text(_singleId.isEmpty
              ? 'Choose…'
              : singleItems().firstWhere((e) => e.$1 == _singleId, orElse: () => (_singleId, '?')).$2),
          onPressed: () async {
            final picked = await pickFromList<(String, String)>(
              context,
              title: 'Choose',
              items: singleItems(),
              label: (e) => e.$2,
            );
            if (picked != null) setState(() => _singleId = picked.$1);
          },
        ),
      ],
      if (_mode == CleanupMode.resetTransactions)
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: _keepStock,
          onChanged: (v) => setState(() => _keepStock = v),
          title: const Text('Keep current stock'),
          subtitle: const Text('Today\'s stock is saved again as opening stock', style: TextStyle(fontSize: 12)),
        ),
      if (_mode == CleanupMode.resetAll)
        const AppCard(
          child: Text(
            'Deletes ALL shops, products, routes, users (except owners), orders, khata, stock and GPS. '
            'Use only to start fresh.',
            style: TextStyle(color: AppColors.red, fontWeight: FontWeight.w600),
          ),
        ),
      const Gap(),
      TextField(controller: _reason, decoration: const InputDecoration(labelText: 'Reason (saved with the deleted records)')),
      const Gap(16),
      FilledButton.icon(
        style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
        icon: const Icon(Icons.visibility_rounded),
        label: const Text('Preview what will be deleted'),
        onPressed: () {
          final e = _inputError();
          if (e != null) {
            showSnack(context, e, error: true);
            return;
          }
          _preview(context);
        },
      ),
    ]);
  }

  Future<void> _preview(BuildContext context) async {
    final cc = context.read<CleanupController>();
    final plan = cc.preview(_request());
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(plan.blocked != null ? 'Cannot delete' : 'This will be deleted',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const Gap(10),
            if (plan.blocked != null)
              Text(plan.blocked!, style: const TextStyle(color: AppColors.red))
            else ...[
              for (final l in plan.lines)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(children: [
                    const Icon(Icons.delete_outline_rounded, size: 18, color: AppColors.red),
                    const SizedBox(width: 8),
                    Expanded(child: Text(l)),
                  ]),
                ),
              if (plan.total > 0) ...[
                const Divider(),
                Text('Total ${plan.total} records', style: const TextStyle(fontWeight: FontWeight.w700)),
              ],
            ],
            for (final n in plan.notes)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('• $n', style: const TextStyle(fontSize: 12, color: AppColors.muted)),
              ),
            const Gap(16),
            if (plan.blocked == null && plan.total > 0)
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: AppColors.red, padding: const EdgeInsets.symmetric(vertical: 14)),
                icon: const Icon(Icons.delete_forever_rounded),
                label: Text('Delete ${plan.total} records'),
                onPressed: () async {
                  Navigator.pop(c);
                  await _confirmAndRun(context, plan);
                },
              ),
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
          ]),
        ),
      ),
    );
  }

  Future<void> _confirmAndRun(BuildContext context, CleanupPlan plan) async {
    final pass = TextEditingController();
    final word = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('Confirm delete'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('${plan.total} records will be deleted from the server and every phone. A backup is taken first.',
                style: const TextStyle(fontSize: 13)),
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
              decoration: const InputDecoration(labelText: 'Type DELETE'),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppColors.red),
              onPressed: word.text.trim().toUpperCase() == 'DELETE' ? () => Navigator.pop(c, true) : null,
              child: const Text('Delete'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !context.mounted) return;
    final status = ValueNotifier('Starting…');
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false,
        child: AlertDialog(
          content: Row(children: [
            const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5)),
            const SizedBox(width: 16),
            Expanded(child: ValueListenableBuilder<String>(valueListenable: status, builder: (_, v, __) => Text(v))),
          ]),
        ),
      ),
    );
    final err = await context.read<CleanupController>().execute(
          plan,
          password: pass.text,
          reason: _reason.text.trim(),
          progress: (s) => status.value = s,
        );
    if (!context.mounted) return;
    Navigator.of(context, rootNavigator: true).pop();
    if (handleResult(context, err, success: 'Deleted. All phones will update on their next sync.')) {
      setState(() {
        _singleId = '';
        _reason.clear();
      });
    }
  }
}

// ======================================================================= deleted records
class _DeletedTab extends StatefulWidget {
  const _DeletedTab();

  @override
  State<_DeletedTab> createState() => _DeletedTabState();
}

class _DeletedTabState extends State<_DeletedTab> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final list = context.watch<CleanupController>().deletedRecords(q: _q);
    return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), children: [
      SearchField(hint: 'Search INV no. / order no. / shop', onChanged: (v) => setState(() => _q = v)),
      const Gap(),
      if (list.isEmpty) const EmptyState(icon: Icons.inventory_2_outlined, text: 'No deleted records'),
      for (final r in list) Padding(padding: const EdgeInsets.only(bottom: 8), child: DeletedRecordCard(r)),
    ]);
  }
}

/// "This record was deleted" card – also used by invoice / order search.
class DeletedRecordCard extends StatelessWidget {
  final DeletedRecord r;
  const DeletedRecordCard(this.r, {super.key});

  @override
  Widget build(BuildContext context) => AppCard(
        child: Row(children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(color: AppColors.red.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(10)),
            child: const Icon(Icons.delete_forever_rounded, color: AppColors.red),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(r.label, style: const TextStyle(fontWeight: FontWeight.w600)),
              Text('Deleted by ${r.byName} · ${dateTimeFmt(r.at)}${r.reason.isEmpty ? '' : ' · ${r.reason}'}',
                  style: const TextStyle(fontSize: 12, color: AppColors.red)),
            ]),
          ),
        ]),
      );
}
