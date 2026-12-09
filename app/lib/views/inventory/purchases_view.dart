import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/app_config.dart';
import '../../controllers/accounts_controller.dart';
import '../../controllers/auth_controller.dart';
import '../../controllers/inventory_controller.dart';
import '../../controllers/permissions.dart';
import '../../models/base_model.dart';
import '../../models/product.dart';
import '../../models/user.dart';
import '../../services/pdf_service.dart';
import '../shell/shell_page.dart';
import '../widgets/common.dart';
import '../widgets/product_image.dart';
import 'supplier_payable_view.dart';

class PurchasesView extends StatelessWidget {
  const PurchasesView({super.key});

  @override
  Widget build(BuildContext context) {
    final inv = context.watch<InventoryController>();
    final auth = context.watch<AuthController>();
    final list = inv.purchases;
    return ShellPage(
      title: 'Purchases',
      fab: auth.can(Scr.purchases, PermAction.add)
          ? FloatingActionButton.extended(
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PurchaseForm())),
              icon: const Icon(Icons.add_rounded),
              label: const Text('Purchase'),
            )
          : null,
      body: list.isEmpty
          ? const EmptyState(icon: Icons.inventory_outlined, text: 'No purchases yet', sub: 'Stock comes in through purchases')
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 90),
              itemCount: list.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (_, i) {
                final p = list[i];
                return AppCard(
                  onTap: () => _show(context, inv, p),
                  child: Row(children: [
                    Avatar(p.isReturn ? 'R' : 'P', color: p.isReturn ? AppColors.red : AppColors.green),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${p.isReturn ? 'Return' : 'Purchase'} #${p.no} · ${inv.companyName(p.companyId)}',
                            style: const TextStyle(fontWeight: FontWeight.w600)),
                        Text('${dateTimeFmt(p.date)} · ${p.items.length} items · ${p.paymentLabel}',
                            style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                      ]),
                    ),
                    Text(money(p.net), style: const TextStyle(fontWeight: FontWeight.w700)),
                  ]),
                ).entrance(i);
              },
            ),
    );
  }

  PrintDoc _doc(InventoryController inv, Purchase p) => PrintDoc(
        title: p.isReturn ? 'PURCHASE RETURN' : 'PURCHASE',
        number: '#${p.no}',
        date: p.date,
        partyLines: [inv.companyName(p.companyId)],
        headers: ['Item', 'Qty', 'Bonus', 'Rate', 'Batch', 'Amount'],
        rows: [
          for (final i in p.items)
            [
              inv.productName(i.productId),
              inv.product(i.productId)?.packLabel(i.qty) ?? '${i.qty}',
              '${i.bonus}',
              num2(i.rate),
              i.batchNo,
              num0(i.amount),
            ]
        ],
        totals: [
          MapEntry('Gross', money(p.gross)),
          if (p.discount > 0) MapEntry('Discount', money(p.discount)),
          MapEntry('Net', money(p.net)),
        ],
        note: p.note,
      );

  void _show(BuildContext context, InventoryController inv, Purchase p) {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (c) => SizedBox(
        height: MediaQuery.of(c).size.height * 0.7,
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 24), children: [
          Row(children: [
            Expanded(
              child: Text('${p.isReturn ? 'Purchase Return' : 'Purchase'} #${p.no}',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            ),
            PrintMenu(
              onShare: () => PdfService.instance.share(_doc(inv, p), 'purchase_${p.no}.pdf'),
              onPrint: () => PdfService.instance.printDoc(_doc(inv, p)),
            ),
          ]),
          Text('${inv.companyName(p.companyId)} · ${dateTimeFmt(p.date)}', style: const TextStyle(color: AppColors.muted)),
          const Gap(),
          for (final i in p.items)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: ProductThumb(imageId: inv.product(i.productId)?.imageId ?? '', name: inv.productName(i.productId), size: 40),
              title: Text(inv.productName(i.productId)),
              subtitle: Text(
                  '${inv.product(i.productId)?.packLabel(i.qty) ?? i.qty}${i.bonus > 0 ? ' + ${i.bonus} bonus' : ''} @ ${num2(i.rate)}'
                  '${i.batchNo.isNotEmpty ? ' · Batch ${i.batchNo}' : ''}${i.expiry != null ? ' · Exp ${dateFmt(i.expiry!)}' : ''}'),
              trailing: Text(num0(i.amount)),
            ),
          const Divider(),
          KV('Gross', money(p.gross)),
          if (p.discount > 0) KV('Discount', money(p.discount)),
          KV('Net amount', money(p.net), bold: true),
          KV('Payment', p.paymentLabel),
          if (p.paid > 0) KV(p.isReturn ? 'Cash received' : 'Paid', money(p.paid)),
          KV(p.isReturn ? 'Less from khata' : 'On khata (credit)', money(p.credit)),
          if (!p.isReturn) ...[
            const Gap(8),
            Builder(builder: (context) {
              final due = context.watch<AccountsController>().companyPayable(p.companyId);
              final company = inv.companies.where((c) => c.id == p.companyId).firstOrNull;
              return AppCard(
                color: AppColors.red.withValues(alpha: 0.06),
                child: Row(children: [
                  Expanded(
                    child: Text('${inv.companyName(p.companyId)} – total to pay ${money(due)}',
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                  ),
                  if (company != null && due > 0.5 && context.read<AuthController>().can(Scr.supplierPayable, PermAction.add))
                    FilledButton(onPressed: () => showSupplierPaySheet(context, company), child: const Text('Pay')),
                ]),
              );
            }),
          ],
        ]),
      ),
    );
  }
}

class PurchaseForm extends StatefulWidget {
  const PurchaseForm({super.key});

  @override
  State<PurchaseForm> createState() => _PurchaseFormState();
}

class _PurchaseFormState extends State<PurchaseForm> {
  final Purchase p = Purchase(id: newId(), no: 0, companyId: '');
  final _disc = TextEditingController();
  final _note = TextEditingController();
  final _paid = TextEditingController();
  String _payMode = 'credit'; // credit / cash / partial
  bool _saving = false;

  Future<void> _addItem(InventoryController inv, [PurchaseItem? existing]) async {
    Product? prod = existing == null ? null : inv.product(existing.productId);
    if (prod == null) {
      final candidates = inv.activeProducts.where((x) => p.companyId.isEmpty || x.companyId == p.companyId).toList();
      prod = await pickFromList<Product>(
        context,
        title: 'Select product',
        items: candidates,
        label: (x) => x.name,
        subtitle: (x) => 'Stock ${x.packLabel(inv.warehouseQty(x.id))} · Cost ${num2(x.costPrice)}',
        leading: (x) => ProductThumb(imageId: x.imageId, name: x.name, size: 40),
      );
    }
    if (prod == null || !mounted) return;
    final it = existing ?? PurchaseItem(productId: prod.id, rate: prod.costPrice);
    final ctn = TextEditingController(text: existing == null ? '' : '${it.qty ~/ prod.piecesPerCarton}');
    final pcs = TextEditingController(text: existing == null ? '' : '${it.qty % prod.piecesPerCarton}');
    final bonus = TextEditingController(text: it.bonus == 0 ? '' : '${it.bonus}');
    final rate = TextEditingController(text: it.rate == 0 ? '' : '${it.rate}');
    final batch = TextEditingController(text: it.batchNo);
    DateTime? expiry = it.expiry;
    final product = prod;

    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, MediaQuery.of(c).viewInsets.bottom + 20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(product.name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            Text('1 carton = ${product.boxesPerCarton} box = ${product.piecesPerCarton} pcs',
                style: const TextStyle(color: AppColors.muted, fontSize: 12)),
            const Gap(),
            Row(children: [
              Expanded(child: NumField(ctn, 'Cartons', decimal: false)),
              const Gap(),
              Expanded(child: NumField(pcs, 'Loose pieces', decimal: false)),
            ]),
            const Gap(),
            Row(children: [
              Expanded(child: NumField(bonus, 'Bonus / free pcs', decimal: false)),
              const Gap(),
              Expanded(child: NumField(rate, 'Rate per piece')),
            ]),
            if (!p.isReturn) ...[
              const Gap(),
              Row(children: [
                Expanded(child: TextField(controller: batch, decoration: const InputDecoration(labelText: 'Batch no.'))),
                const Gap(),
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.event_rounded, size: 18),
                    label: Text(expiry == null ? 'Expiry' : dateFmt(expiry!)),
                    onPressed: () async {
                      final d = await showDatePicker(
                        context: c,
                        initialDate: expiry ?? DateTime.now().add(const Duration(days: 180)),
                        firstDate: DateTime.now().subtract(const Duration(days: 365)),
                        lastDate: DateTime.now().add(const Duration(days: 3650)),
                      );
                      if (d != null) set(() => expiry = d);
                    },
                  ),
                ),
              ]),
            ],
            const Gap(16),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Add to purchase')),
          ]),
        ),
      ),
    );
    if (ok != true) return;
    setState(() {
      it.qty = product.toPieces(cartons: int.tryParse(ctn.text) ?? 0, pieces: int.tryParse(pcs.text) ?? 0);
      it.bonus = int.tryParse(bonus.text) ?? 0;
      it.rate = double.tryParse(rate.text) ?? 0;
      it.batchNo = batch.text.trim();
      it.expiry = expiry;
      if (existing == null) p.items.add(it);
    });
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    p.discount = double.tryParse(_disc.text) ?? 0;
    p.note = _note.text.trim();
    p.paid = switch (_payMode) {
      'cash' => p.net,
      'partial' => double.tryParse(_paid.text) ?? 0,
      _ => 0,
    };
    if (_payMode == 'partial' && (p.paid <= 0 || p.paid >= p.net)) {
      setState(() => _saving = false);
      showSnack(context, 'Partial amount must be between 0 and ${num0(p.net)}', error: true);
      return;
    }
    if (p.paid > 0 && p.payAccountId.isEmpty) {
      final cash = context.read<AccountsController>().cashBankAccounts;
      if (cash.isNotEmpty) p.payAccountId = cash.first.id;
    }
    final err = await context.read<InventoryController>().savePurchase(p);
    if (!mounted) return;
    setState(() => _saving = false);
    if (handleResult(context, err, success: p.isReturn ? 'Purchase return saved' : 'Purchase saved – stock updated')) {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final inv = context.watch<InventoryController>();
    p.discount = double.tryParse(_disc.text) ?? 0;
    return Scaffold(
      appBar: AppBar(title: Text(p.isReturn ? 'Purchase Return' : 'New Purchase')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: false, label: Text('Purchase'), icon: Icon(Icons.download_rounded)),
            ButtonSegment(value: true, label: Text('Return to company'), icon: Icon(Icons.upload_rounded)),
          ],
          selected: {p.isReturn},
          onSelectionChanged: (s) => setState(() => p.isReturn = s.first),
        ),
        const Gap(),
        DropdownButtonFormField<String>(
          value: p.companyId.isEmpty ? null : p.companyId,
          decoration: const InputDecoration(labelText: 'Company / supplier'),
          items: [for (final c in inv.companies.where((c) => c.active)) DropdownMenuItem(value: c.id, child: Text(c.name))],
          onChanged: (v) => setState(() => p.companyId = v ?? ''),
        ),
        SectionTitle('Items (${p.items.length})',
            trailing: TextButton.icon(
                onPressed: () => _addItem(inv), icon: const Icon(Icons.add_rounded), label: const Text('Add item'))),
        if (p.items.isEmpty)
          const AppCard(child: Text('No items added yet', style: TextStyle(color: AppColors.muted))),
        for (var i = 0; i < p.items.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Dismissible(
              key: ValueKey(p.items[i]),
              direction: DismissDirection.endToStart,
              background: Container(
                alignment: Alignment.centerRight,
                padding: const EdgeInsets.only(right: 20),
                decoration: BoxDecoration(color: AppColors.red, borderRadius: BorderRadius.circular(18)),
                child: const Icon(Icons.delete_rounded, color: Colors.white),
              ),
              onDismissed: (_) => setState(() => p.items.removeAt(i)),
              child: AppCard(
                onTap: () => _addItem(inv, p.items[i]),
                child: Row(children: [
                  ProductThumb(imageId: inv.product(p.items[i].productId)?.imageId ?? '', name: inv.productName(p.items[i].productId), size: 40),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(inv.productName(p.items[i].productId), style: const TextStyle(fontWeight: FontWeight.w600)),
                      Text(
                        '${inv.product(p.items[i].productId)?.packLabel(p.items[i].qty)}'
                        '${p.items[i].bonus > 0 ? ' + ${p.items[i].bonus} bonus' : ''} @ ${num2(p.items[i].rate)}',
                        style: const TextStyle(fontSize: 12, color: AppColors.muted),
                      ),
                    ]),
                  ),
                  Text(num0(p.items[i].amount), style: const TextStyle(fontWeight: FontWeight.w700)),
                ]),
              ),
            ),
          ),
        const Gap(),
        NumField(_disc, 'Discount (${AppConfig.currency})', onChanged: (_) => setState(() {})),
        const Gap(),
        TextField(controller: _note, decoration: const InputDecoration(labelText: 'Note / company bill no.')),
        const Gap(),
        SectionTitle(p.isReturn ? 'Refund' : 'Payment'),
        SegmentedButton<String>(
          segments: [
            const ButtonSegment(value: 'credit', label: Text('Credit (khata)'), icon: Icon(Icons.menu_book_rounded)),
            ButtonSegment(value: 'cash', label: Text(p.isReturn ? 'Cash back' : 'Cash'), icon: const Icon(Icons.payments_rounded)),
            const ButtonSegment(value: 'partial', label: Text('Partial')),
          ],
          selected: {_payMode},
          onSelectionChanged: (v) => setState(() => _payMode = v.first),
        ),
        if (_payMode != 'credit') ...[
          const Gap(),
          Builder(builder: (context) {
            final accs = context.watch<AccountsController>().cashBankAccounts;
            if (p.payAccountId.isEmpty && accs.isNotEmpty) p.payAccountId = accs.first.id;
            return DropdownButtonFormField<String>(
              value: accs.any((a) => a.id == p.payAccountId) ? p.payAccountId : null,
              decoration: InputDecoration(labelText: p.isReturn ? 'Received in' : 'Paid from'),
              items: [for (final a in accs) DropdownMenuItem(value: a.id, child: Text(a.name))],
              onChanged: (v) => setState(() => p.payAccountId = v ?? ''),
            );
          }),
        ],
        if (_payMode == 'partial') ...[
          const Gap(),
          NumField(_paid, p.isReturn ? 'Cash received now' : 'Paid now (${AppConfig.currency})', onChanged: (_) => setState(() {})),
        ],
        const Gap(),
        Builder(builder: (_) {
          final paidNow = _payMode == 'cash' ? p.net : (_payMode == 'partial' ? (double.tryParse(_paid.text) ?? 0) : 0.0);
          final toKhata = (p.net - paidNow) < 0 ? 0.0 : p.net - paidNow;
          return AppCard(
            child: Column(children: [
              KV('Gross', money(p.gross)),
              KV('Discount', money(p.discount)),
              KV('Net amount', money(p.net), bold: true),
              KV(p.isReturn ? 'Cash received' : 'Paid now', money(paidNow), color: AppColors.green),
              KV(p.isReturn ? 'Less from company khata' : 'Goes to company khata', money(toKhata), color: AppColors.amber),
            ]),
          );
        }),
        const Gap(20),
        FilledButton.icon(
          onPressed: _saving ? null : _save,
          icon: const Icon(Icons.check_rounded),
          label: Text(p.isReturn ? 'Save return' : 'Save purchase'),
        ),
      ]),
    );
  }
}
