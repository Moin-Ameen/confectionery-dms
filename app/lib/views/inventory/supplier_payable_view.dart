import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/app_config.dart';
import '../../controllers/accounts_controller.dart';
import '../../controllers/auth_controller.dart';
import '../../controllers/inventory_controller.dart';
import '../../controllers/permissions.dart';
import '../../models/accounts.dart';
import '../../models/product.dart';
import '../../models/user.dart';
import '../../services/pdf_service.dart';
import '../shell/shell_page.dart';
import '../widgets/common.dart';

/// Per company: purchases, returns, payments and what we still owe; pay later from here.
class SupplierPayableView extends StatelessWidget {
  const SupplierPayableView({super.key});

  @override
  Widget build(BuildContext context) {
    final inv = context.watch<InventoryController>();
    final acc = context.watch<AccountsController>();
    final rows = [
      for (final c in inv.companies)
        (
          company: c,
          purchased: inv.purchases.where((p) => p.companyId == c.id && !p.isReturn).fold(0.0, (s, p) => s + p.net),
          returned: inv.purchases.where((p) => p.companyId == c.id && p.isReturn).fold(0.0, (s, p) => s + p.net),
          due: acc.companyPayable(c.id),
        )
    ]..sort((a, b) => b.due.compareTo(a.due));
    final total = rows.fold(0.0, (s, r) => s + (r.due > 0 ? r.due : 0));

    PrintDoc doc() => PrintDoc(
          title: 'SUPPLIER PAYABLE',
          headers: ['Company', 'Purchases', 'Returns', 'Paid', 'To pay'],
          rows: [
            for (final r in rows)
              [r.company.name, num0(r.purchased), num0(r.returned), num0(r.purchased - r.returned - r.due), num0(r.due)]
          ],
          totals: [MapEntry('Total to pay', money(total))],
        );

    return ShellPage(
      title: 'Supplier Payable',
      actions: [
        PrintMenu(
          onShare: () => PdfService.instance.share(doc(), 'supplier_payable.pdf'),
          onPrint: () => PdfService.instance.printDoc(doc()),
        ),
      ],
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), children: [
        AppCard(
          gradient: AppColors.soft(AppColors.red),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Total payable to companies', style: TextStyle(color: Colors.white70)),
            Text(money(total), style: const TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w800)),
          ]),
        ),
        const Gap(),
        if (rows.isEmpty) const EmptyState(icon: Icons.factory_outlined, text: 'No companies yet'),
        for (var i = 0; i < rows.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: AppCard(
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => SupplierDetailView(company: rows[i].company))),
              child: Column(children: [
                Row(children: [
                  const Icon(Icons.factory_rounded, color: AppColors.navy),
                  const SizedBox(width: 10),
                  Expanded(child: Text(rows[i].company.name, style: const TextStyle(fontWeight: FontWeight.w700))),
                  Text(money(rows[i].due),
                      style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: rows[i].due > 0.5 ? AppColors.red : AppColors.green)),
                  const Icon(Icons.chevron_right_rounded),
                ]),
                const Gap(8),
                Row(children: [
                  _cell('Purchases', num0(rows[i].purchased)),
                  _cell('Returns', num0(rows[i].returned)),
                  _cell('Paid', num0(rows[i].purchased - rows[i].returned - rows[i].due)),
                  _cell('To pay', num0(rows[i].due)),
                ]),
              ]),
            ).entrance(i),
          ),
      ]),
    );
  }
}

Widget _cell(String k, String v) => Expanded(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(k, style: const TextStyle(fontSize: 11, color: AppColors.muted)),
        FittedBox(child: Text(v, style: const TextStyle(fontWeight: FontWeight.w700))),
      ]),
    );

/// Opens the "Pay company" sheet. Returns true when a payment was saved.
Future<bool> showSupplierPaySheet(BuildContext context, Company company) async {
  final acc = context.read<AccountsController>();
  final due = acc.companyPayable(company.id);
  final accounts = acc.cashBankAccounts;
  final amount = TextEditingController(text: due > 0 ? due.toStringAsFixed(0) : '');
  final note = TextEditingController();
  var accountId = accounts.isEmpty ? '' : accounts.firstWhere((a) => a.isCash, orElse: () => accounts.first).id;
  var date = DateTime.now();
  final ok = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(c).viewInsets.bottom),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Pay ${company.name}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          Text('Payable now ${money(due)}', style: const TextStyle(color: AppColors.muted)),
          const Gap(12),
          NumField(amount, 'Amount (${AppConfig.currency})'),
          const Gap(10),
          if (accounts.length > 1)
            DropdownButtonFormField<String>(
              initialValue: accountId,
              decoration: const InputDecoration(labelText: 'Paid from'),
              items: [for (final a in accounts) DropdownMenuItem(value: a.id, child: Text(a.name))],
              onChanged: (v) => set(() => accountId = v ?? accountId),
            ),
          const Gap(10),
          OutlinedButton.icon(
            icon: const Icon(Icons.event_rounded),
            label: Text('Date ${dateFmt(date)}'),
            onPressed: () async {
              final d = await showDatePicker(context: c, initialDate: date, firstDate: DateTime(2020), lastDate: DateTime.now());
              if (d != null) set(() => date = d);
            },
          ),
          const Gap(10),
          TextField(controller: note, decoration: const InputDecoration(labelText: 'Note (cheque no., bank ref…)')),
          const Gap(16),
          FilledButton.icon(
            style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
            icon: const Icon(Icons.payments_rounded),
            label: const Text('Save payment'),
            onPressed: () async {
              final v = double.tryParse(amount.text.trim()) ?? 0;
              if (v <= 0) {
                showSnack(c, 'Enter the amount', error: true);
                return;
              }
              await acc.postSupplierPayment(
                companyId: company.id,
                amount: v,
                accountId: accountId,
                date: date,
                narration: 'Payment to ${company.name}${note.text.trim().isEmpty ? '' : ' – ${note.text.trim()}'}',
              );
              if (c.mounted) Navigator.pop(c, true);
            },
          ),
        ]),
      ),
    ),
  );
  if (ok == true && context.mounted) showSnack(context, 'Payment saved – khata updated');
  return ok == true;
}

/// One company: history (purchases, payments, returns) and purchase-wise paid / unpaid.
class SupplierDetailView extends StatelessWidget {
  final Company company;
  const SupplierDetailView({super.key, required this.company});

  @override
  Widget build(BuildContext context) {
    final inv = context.watch<InventoryController>();
    final acc = context.watch<AccountsController>();
    final auth = context.watch<AuthController>();
    final canPay = auth.can(Scr.supplierPayable, PermAction.add);
    final due = acc.companyPayable(company.id);
    final ledger = acc.ledger(partyType: PartyType.company, partyId: company.id);

    // purchase-wise status: payments / returns settle the oldest purchase first
    final buys = inv.purchases.where((p) => p.companyId == company.id && !p.isReturn).toList()
      ..sort((a, b) => a.date.compareTo(b.date));
    var pool = buys.fold(0.0, (s, p) => s + p.net) - due;
    final status = <String, double>{}; // purchase id -> still to pay
    for (final p in buys) {
      final settled = pool <= 0 ? 0.0 : (pool >= p.net ? p.net : pool);
      pool -= settled;
      status[p.id] = p.net - settled;
    }

    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Text(company.name),
          bottom: const TabBar(tabs: [Tab(text: 'History'), Tab(text: 'Purchases')]),
        ),
        floatingActionButton: canPay
            ? FloatingActionButton.extended(
                onPressed: () => showSupplierPaySheet(context, company),
                icon: const Icon(Icons.payments_rounded),
                label: const Text('Pay'),
              )
            : null,
        body: TabBarView(children: [
          ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 96), children: [
            AppCard(
              gradient: AppColors.soft(due > 0.5 ? AppColors.red : AppColors.green),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('To pay now', style: TextStyle(color: Colors.white70)),
                Text(money(due), style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w800)),
              ]),
            ),
            const Gap(),
            if (ledger.isEmpty) const EmptyState(icon: Icons.history_rounded, text: 'No entries'),
            for (final r in ledger.reversed)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: AppCard(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                  child: Row(children: [
                    Icon(r.credit > 0 ? Icons.inventory_rounded : Icons.payments_rounded,
                        color: r.credit > 0 ? AppColors.navy : AppColors.green),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(r.narration, style: const TextStyle(fontWeight: FontWeight.w600)),
                        Text('${dateFmt(r.date)} · ${r.voucherType}', style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                      ]),
                    ),
                    Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                      Text(r.credit > 0 ? '+${num0(r.credit)}' : '−${num0(r.debit)}',
                          style: TextStyle(fontWeight: FontWeight.w700, color: r.credit > 0 ? AppColors.navy : AppColors.green)),
                      Text('Baqi ${num0(r.balance)}', style: const TextStyle(fontSize: 11, color: AppColors.muted)),
                    ]),
                  ]),
                ),
              ),
          ]),
          ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 96), children: [
            if (buys.isEmpty) const EmptyState(icon: Icons.inventory_2_outlined, text: 'No purchases'),
            for (final p in buys.reversed)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: AppCard(
                  child: Row(children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('Purchase #${p.no} · ${money(p.net)}', style: const TextStyle(fontWeight: FontWeight.w600)),
                        Text('${dateFmt(p.date)} · ${p.items.length} items', style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                      ]),
                    ),
                    Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                      StatusChip((status[p.id] ?? 0) < 0.5 ? 'Paid' : ((status[p.id] ?? 0) + 0.5 >= p.net ? 'Unpaid' : 'Partial')),
                      if ((status[p.id] ?? 0) > 0.5)
                        Text('baqi ${num0(status[p.id]!)}', style: const TextStyle(fontSize: 11, color: AppColors.red)),
                    ]),
                  ]),
                ),
              ),
          ]),
        ]),
      ),
    );
  }
}
