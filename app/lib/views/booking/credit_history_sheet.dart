import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/app_config.dart';
import '../../controllers/accounts_controller.dart';
import '../../controllers/shop_controller.dart';
import '../../models/accounts.dart';
import '../widgets/common.dart';

/// Shop credit (khata) history for the booker: balance, limit, pending bills and recent entries.
Future<void> showShopCreditHistory(BuildContext context, String shopId) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _CreditHistory(shopId: shopId),
  );
}

class _CreditHistory extends StatelessWidget {
  final String shopId;
  const _CreditHistory({required this.shopId});

  @override
  Widget build(BuildContext context) {
    final shops = context.watch<ShopController>();
    final acc = context.watch<AccountsController>();
    final s = shops.shop(shopId);
    if (s == null) return const SizedBox(height: 200, child: EmptyState(text: 'Shop not found'));
    final cc = shops.creditCheck(shopId, 0);
    final bills = shops.pendingBills(shopId);
    final rows = acc.ledger(accountId: acc.sys(SysAcc.receivable).id, partyType: PartyType.shop, partyId: shopId);
    final recent = rows.reversed.take(15).toList();
    final oldest = bills.isEmpty ? 0 : bills.map((b) => b.ageDays).reduce((a, b) => a > b ? a : b);

    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.8,
      child: ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 24), children: [
        Text('${s.name} – credit history', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        Text('Khata ${s.khataNo.isEmpty ? '-' : s.khataNo}', style: const TextStyle(color: AppColors.muted)),
        const Gap(),
        AppCard(
          gradient: AppColors.soft(cc.exceeds ? AppColors.red : AppColors.navy),
          child: Row(children: [
            _cell('Outstanding', money(cc.outstanding)),
            _cell('Limit', cc.hasLimit ? money(cc.limit) : 'None'),
            _cell('Available', cc.hasLimit && cc.showAvailable ? money(cc.available) : '—'),
          ]),
        ),
        const Gap(8),
        Row(children: [
          Expanded(child: StatCard(title: 'Pending bills', value: '${bills.length}', icon: Icons.receipt_rounded, color: AppColors.amber)),
          const Gap(),
          Expanded(
            child: StatCard(
              title: 'Oldest bill (days)',
              value: '$oldest',
              icon: Icons.schedule_rounded,
              color: oldest > 30 ? AppColors.red : AppColors.teal,
            ),
          ),
        ]),
        SectionTitle('Pending bills (${bills.length})'),
        if (bills.isEmpty) const Text('No pending bills', style: TextStyle(color: AppColors.muted)),
        for (final b in bills)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: CircleAvatar(
              radius: 16,
              backgroundColor: (b.ageDays > 30 ? AppColors.red : AppColors.amber).withValues(alpha: 0.15),
              child: Text('${b.ageDays}', style: TextStyle(fontSize: 11, color: b.ageDays > 30 ? AppColors.red : AppColors.amber)),
            ),
            title: Text('Bill ${b.order.invoiceLabel} · ${dateFmt(b.order.invoicedAt ?? b.order.date)}'),
            subtitle: Text('Bill ${num0(b.order.net)} · received ${num0(b.recovered)}'),
            trailing: Text(num0(b.pending), style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
        if (!shops.isScoped) const SectionTitle('Recent khata entries'),
        if (!shops.isScoped && recent.isEmpty) const Text('No entries yet', style: TextStyle(color: AppColors.muted)),
        if (!shops.isScoped)
        for (final r in recent)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(r.debit > 0 ? Icons.north_east_rounded : Icons.south_west_rounded,
                color: r.debit > 0 ? AppColors.red : AppColors.green, size: 20),
            title: Text(r.narration.isEmpty ? r.voucherType : r.narration, style: const TextStyle(fontSize: 13)),
            subtitle: Text(dateTimeFmt(r.date)),
            trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(r.debit > 0 ? '+${num0(r.debit)}' : '-${num0(r.credit)}',
                  style: TextStyle(fontWeight: FontWeight.w700, color: r.debit > 0 ? AppColors.red : AppColors.green)),
              Text('Bal ${num0(r.balance)}', style: const TextStyle(fontSize: 11, color: AppColors.muted)),
            ]),
          ),
        const Gap(8),
        Text('+ = bill (udhaar), − = recovery / return. Amounts in ${AppConfig.currency}.',
            textAlign: TextAlign.center, style: const TextStyle(fontSize: 11, color: AppColors.muted)),
      ]),
    );
  }

  Widget _cell(String k, String v) => Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(k, style: const TextStyle(color: Colors.white70, fontSize: 11)),
          FittedBox(child: Text(v, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700))),
        ]),
      );
}
