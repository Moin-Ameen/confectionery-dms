import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/app_config.dart';
import '../../controllers/order_controller.dart';
import '../../controllers/shop_controller.dart';
import '../../controllers/user_controller.dart';
import '../../models/order.dart';
import '../../models/shop.dart';
import '../../models/user.dart';
import '../shell/shell_page.dart';
import '../widgets/common.dart';

/// Admin: enter a booker's old (previous) bills so the shop khata and the booker's
/// outstanding show the real balance to both admin and booker.
class PreviousBillsView extends StatefulWidget {
  const PreviousBillsView({super.key});

  @override
  State<PreviousBillsView> createState() => _PreviousBillsViewState();
}

class _PreviousBillsViewState extends State<PreviousBillsView> {
  String? _booker;
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final oc = context.watch<OrderController>();
    final shops = context.watch<ShopController>();
    final users = context.watch<UserController>();
    final staff = users.fieldUsers;
    final all = oc.previousBills;
    final list = all
        .where((o) =>
            (_booker == null || o.bookerId == _booker) &&
            (_q.isEmpty || shops.shopName(o.shopId).toLowerCase().contains(_q) || o.oldBillNo.toLowerCase().contains(_q)))
        .toList();
    final total = list.fold(0.0, (s, o) => s + o.net);
    final pending = list.fold(0.0, (s, o) => s + (o.net - oc.recoveredOn(o.id)).clamp(0, double.infinity));

    return ShellPage(
      title: 'Previous Bills',
      fab: FloatingActionButton.extended(
        onPressed: () => _edit(context, null, defaultBooker: _booker),
        icon: const Icon(Icons.add_rounded),
        label: const Text('Add old bill'),
      ),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 96), children: [
        AppCard(
          gradient: AppColors.soft(AppColors.purple),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_booker == null ? 'All old bills' : 'Old bills of ${users.nameOf(_booker!)}',
                    style: const TextStyle(color: Colors.white70)),
                Text(money(total), style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w800)),
                Text('${list.length} bills', style: const TextStyle(color: Colors.white70, fontSize: 12)),
              ]),
            ),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              const Text('Still pending', style: TextStyle(color: Colors.white70, fontSize: 12)),
              Text(money(pending), style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700)),
            ]),
          ]),
        ),
        const Gap(),
        SearchField(hint: 'Search shop / bill no', onChanged: (v) => setState(() => _q = v.toLowerCase())),
        const Gap(8),
        SizedBox(
          height: 42,
          child: ListView(scrollDirection: Axis.horizontal, children: [
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ChoiceChip(label: const Text('All bookers'), selected: _booker == null, onSelected: (_) => setState(() => _booker = null)),
            ),
            for (final u in staff)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(label: Text(u.name), selected: _booker == u.id, onSelected: (_) => setState(() => _booker = u.id)),
              ),
          ]),
        ),
        const Gap(),
        if (list.isEmpty)
          const EmptyState(icon: Icons.receipt_long_outlined, text: 'No old bills yet – tap "Add old bill"'),
        for (var i = 0; i < list.length; i++)
          Builder(builder: (_) {
            final o = list[i];
            final rec = oc.recoveredOn(o.id);
            final left = o.net - rec;
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: AppCard(
                onTap: () => _edit(context, o),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(shops.shopName(o.shopId), style: const TextStyle(fontWeight: FontWeight.w600)),
                      Text(
                        '${o.oldBillNo.isEmpty ? 'No bill no.' : 'Bill #${o.oldBillNo}'} · ${dateFmt(o.date)} · ${users.nameOf(o.bookerId)}',
                        style: const TextStyle(fontSize: 12, color: AppColors.muted),
                      ),
                    ]),
                  ),
                  Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                    Text(money(o.net), style: const TextStyle(fontWeight: FontWeight.w800)),
                    if (rec > 0.5)
                      Text(left > 0.5 ? 'left ${num0(left)}' : 'Recovered',
                          style: TextStyle(fontSize: 12, color: left > 0.5 ? AppColors.amber : AppColors.green)),
                  ]),
                ]),
              ).entrance(i),
            );
          }),
      ]),
    );
  }

  Future<void> _edit(BuildContext context, SaleOrder? o, {String? defaultBooker}) async {
    final oc = context.read<OrderController>();
    final shops = context.read<ShopController>();
    final users = context.read<UserController>();
    final staff = users.fieldUsers;
    var bookerId = o?.bookerId ?? defaultBooker ?? (staff.length == 1 ? staff.first.id : '');
    var shopId = o?.shopId ?? '';
    var date = o?.date ?? DateTime.now();
    final billNo = TextEditingController(text: o?.oldBillNo ?? '');
    final amount = TextEditingController(text: o == null ? '' : o.net.toStringAsFixed(0));
    final notes = TextEditingController(text: o?.notes ?? '');

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => StatefulBuilder(builder: (c, set) {
        final AppUser? booker = staff.where((u) => u.id == bookerId).firstOrNull;
        final shop = shopId.isEmpty ? null : shops.shop(shopId);
        return Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(c).viewInsets.bottom),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(o == null ? 'Add old bill' : 'Edit old bill', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              const Gap(12),
              _pickTile(
                icon: Icons.person_rounded,
                label: 'Booker',
                value: booker?.name ?? 'Choose booker',
                onTap: () async {
                  final u = await pickFromList<AppUser>(
                    c,
                    title: 'Booker',
                    items: staff,
                    label: (u) => u.name,
                    subtitle: (u) => u.role.label,
                  );
                  if (u != null) {
                    set(() {
                      bookerId = u.id;
                      // keep the shop only if it is on this booker's routes
                      final s = shops.shop(shopId);
                      if (s != null && u.allRouteIds.isNotEmpty && !u.allRouteIds.contains(s.routeId)) shopId = '';
                    });
                  }
                },
              ),
              const Gap(8),
              _pickTile(
                icon: Icons.storefront_rounded,
                label: 'Shop',
                value: shop?.name ?? 'Choose shop',
                onTap: () async {
                  var list = shops.activeShops.where((s) => s.id != OrderController.walkInId).toList();
                  if (booker != null && booker.allRouteIds.isNotEmpty) {
                    list = [
                      ...list.where((s) => booker.allRouteIds.contains(s.routeId)),
                      ...list.where((s) => !booker.allRouteIds.contains(s.routeId)),
                    ];
                  }
                  final s = await pickFromList<Shop>(
                    c,
                    title: 'Shop',
                    items: list,
                    label: (s) => s.name,
                    subtitle: (s) => '${s.khataNo} · ${shops.routeName(s.routeId)}',
                  );
                  if (s != null) set(() => shopId = s.id);
                },
              ),
              const Gap(8),
              _pickTile(
                icon: Icons.event_rounded,
                label: 'Bill date',
                value: dateFmt(date),
                onTap: () async {
                  final d = await showDatePicker(context: c, initialDate: date, firstDate: DateTime(2015), lastDate: DateTime.now());
                  if (d != null) set(() => date = d);
                },
              ),
              const Gap(10),
              Row(children: [
                Expanded(
                  child: TextField(controller: billNo, decoration: const InputDecoration(labelText: 'Old bill no. (optional)')),
                ),
                const SizedBox(width: 10),
                Expanded(child: NumField(amount, 'Amount (${AppConfig.currency})')),
              ]),
              const Gap(10),
              TextField(controller: notes, decoration: const InputDecoration(labelText: 'Notes (optional)')),
              const Gap(16),
              FilledButton.icon(
                style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
                icon: const Icon(Icons.save_rounded),
                label: Text(o == null ? 'Save bill' : 'Update bill'),
                onPressed: () async {
                  final err = await oc.savePreviousBill(
                    existing: o,
                    bookerId: bookerId,
                    shopId: shopId,
                    billNo: billNo.text,
                    date: date,
                    amount: double.tryParse(amount.text.trim()) ?? 0,
                    notes: notes.text,
                  );
                  if (!c.mounted) return;
                  if (err != null) {
                    showSnack(c, err, error: true);
                    return;
                  }
                  Navigator.pop(c);
                  if (context.mounted) showSnack(context, o == null ? 'Old bill added to khata' : 'Old bill updated');
                },
              ),
              if (o != null) ...[
                const Gap(8),
                TextButton.icon(
                  icon: const Icon(Icons.delete_outline_rounded, color: AppColors.red),
                  label: const Text('Delete bill', style: TextStyle(color: AppColors.red)),
                  onPressed: () async {
                    final ok = await confirmDialog(c, 'Delete old bill', 'Remove this bill from the shop khata?');
                    if (!ok) return;
                    final err = await oc.deletePreviousBill(o);
                    if (!c.mounted) return;
                    if (err != null) {
                      showSnack(c, err, error: true);
                      return;
                    }
                    Navigator.pop(c);
                  },
                ),
              ],
            ]),
          ),
        );
      }),
    );
  }

  Widget _pickTile({required IconData icon, required String label, required String value, required VoidCallback onTap}) => Material(
        color: AppColors.navy.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(children: [
              Icon(icon, color: AppColors.navy),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(label, style: const TextStyle(fontSize: 11, color: AppColors.muted)),
                  Text(value, style: const TextStyle(fontWeight: FontWeight.w600)),
                ]),
              ),
              const Icon(Icons.chevron_right_rounded),
            ]),
          ),
        ),
      );
}
