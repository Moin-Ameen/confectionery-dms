import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/app_config.dart';
import '../../controllers/accounts_controller.dart';
import '../../controllers/auth_controller.dart';
import '../../controllers/inventory_controller.dart';
import '../../controllers/order_controller.dart';
import '../../controllers/shop_controller.dart';
import '../../models/base_model.dart';
import '../../models/order.dart';
import '../../models/product.dart';
import '../../models/shop.dart';
import '../../models/user.dart';
import '../shell/shell_page.dart';
import '../widgets/common.dart';
import '../widgets/product_image.dart';
import 'order_docs.dart';

/// Counter Sale / POS: walk-in (cash) or shop (cash / credit / partial).
/// One tap makes the invoice, takes stock out of the warehouse and posts cash + khata.
class CounterSaleView extends StatefulWidget {
  const CounterSaleView({super.key});

  @override
  State<CounterSaleView> createState() => _CounterSaleViewState();
}

class _Line {
  final Product p;
  int qty;
  double? rate; // null = default price
  _Line(this.p, this.qty);
}

class _CounterSaleViewState extends State<CounterSaleView> {
  final _name = TextEditingController();
  final _search = TextEditingController();
  final List<_Line> _cart = [];
  bool _walkIn = true;
  Shop? _shop;
  String _q = '';
  String? _cat;
  bool _busy = false;

  double _defaultRate(Product p) => _walkIn && p.rp > 0 ? p.rp : p.tp;

  List<OrderItem> _items(OrderController oc) => [
        for (final l in _cart)
          if (l.qty > 0) oc.buildItem(l.p, l.qty, rate: l.rate ?? _defaultRate(l.p))
      ];

  void _add(Product p) {
    setState(() {
      final i = _cart.indexWhere((l) => l.p.id == p.id);
      if (i >= 0) {
        _cart[i].qty++;
      } else {
        _cart.insert(0, _Line(p, 1));
      }
    });
  }

  Future<void> _pickShop() async {
    final shops = context.read<ShopController>();
    final list = shops.myActiveShops.where((s) => s.id != OrderController.walkInId).toList();
    var q = '';
    final picked = await showModalBottomSheet<Shop>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => StatefulBuilder(
        builder: (c, set) {
          final f = list
              .where((s) => q.isEmpty || s.name.toLowerCase().contains(q) || s.khataNo.toLowerCase().contains(q))
              .toList();
          return SizedBox(
            height: MediaQuery.of(c).size.height * 0.75,
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: SearchField(hint: 'Search shop / khata', onChanged: (v) => set(() => q = v.toLowerCase())),
              ),
              Expanded(
                child: ListView(children: [
                  for (final s in f)
                    ListTile(
                      title: Text(s.name),
                      subtitle: Text('${s.khataNo} · ${shops.routeName(s.routeId)}'),
                      trailing: Text(money(shops.outstanding(s.id)), style: const TextStyle(fontWeight: FontWeight.w600)),
                      onTap: () => Navigator.pop(c, s),
                    ),
                ]),
              ),
            ]),
          );
        },
      ),
    );
    if (picked != null) setState(() => _shop = picked);
  }

  Future<void> _editRate(_Line l) async {
    final v = await promptText(context, 'Rate for ${l.p.name} (TP ${num2(l.p.tp)}${l.p.rp > 0 ? ' · RP ${num2(l.p.rp)}' : ''})',
        initial: num2(l.rate ?? _defaultRate(l.p)).replaceAll(',', ''), number: true);
    if (v == null) return;
    final r = double.tryParse(v.trim());
    if (r == null || r <= 0) return;
    setState(() => l.rate = r);
  }

  @override
  Widget build(BuildContext context) {
    final inv = context.watch<InventoryController>();
    final oc = context.watch<OrderController>();
    final shops = context.watch<ShopController>();
    final items = _items(oc);
    final total = items.fold(0.0, (s, i) => s + i.amount);
    final all = inv.myProducts;
    final cats = <String>{for (final p in all) if (p.category.trim().isNotEmpty) p.category.trim()}.toList()..sort();
    final results = all
        .where((p) =>
            (_cat == null || p.category.trim() == _cat) &&
            (_q.isEmpty || p.name.toLowerCase().contains(_q) || p.category.toLowerCase().contains(_q)))
        .toList()
      ..sort((a, b) {
        final sa = inv.warehouseQty(a.id) > 0 ? 0 : 1, sb = inv.warehouseQty(b.id) > 0 ? 0 : 1;
        return sa != sb ? sa - sb : a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });

    return ShellPage(
      title: 'Counter Sale',
      actions: [
        IconButton(
          tooltip: 'Today\'s counter sales',
          icon: const Icon(Icons.history_rounded),
          onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CounterSalesHistoryView())),
        ),
      ],
      body: Column(children: [
        Expanded(
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 16), children: [
            AppCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: true, icon: Icon(Icons.person_rounded), label: Text('Walk-in (cash)')),
                    ButtonSegment(value: false, icon: Icon(Icons.storefront_rounded), label: Text('Shop khata')),
                  ],
                  selected: {_walkIn},
                  onSelectionChanged: (v) => setState(() => _walkIn = v.first),
                ),
                const Gap(10),
                if (_walkIn)
                  TextField(
                    controller: _name,
                    decoration: const InputDecoration(labelText: 'Customer name / phone (optional)', isDense: true),
                  )
                else
                  InkWell(
                    onTap: _pickShop,
                    borderRadius: BorderRadius.circular(12),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(children: [
                        const Icon(Icons.storefront_rounded, color: AppColors.navy),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _shop == null
                              ? const Text('Tap to choose shop', style: TextStyle(color: AppColors.muted))
                              : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Text(_shop!.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                                  Text(
                                      'Khata ${money(shops.outstanding(_shop!.id))}'
                                      '${_shop!.creditLimit > 0 ? ' · limit ${money(_shop!.creditLimit)}' : ''}',
                                      style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                                ]),
                        ),
                        const Icon(Icons.chevron_right_rounded),
                      ]),
                    ),
                  ),
              ]),
            ),
            const Gap(),
            TextField(
              controller: _search,
              onChanged: (v) => setState(() => _q = v.trim().toLowerCase()),
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search_rounded),
                hintText: 'Search product',
                suffixIcon: _q.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () => setState(() {
                          _search.clear();
                          _q = '';
                        }),
                      ),
              ),
            ),
            if (_cart.isNotEmpty) ...[
              SectionTitle('Cart (${_cart.length})',
                  trailing: TextButton(onPressed: () => setState(_cart.clear), child: const Text('Clear'))),
              for (final l in _cart)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: AppCard(
                    padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                    child: Row(children: [
                      ProductThumb(imageId: l.p.imageId, name: l.p.name, size: 44),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(l.p.name, style: const TextStyle(fontWeight: FontWeight.w600), maxLines: 2, overflow: TextOverflow.ellipsis),
                          InkWell(
                            onTap: () => _editRate(l),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 2),
                              child: Text(
                                '@ ${num2(l.rate ?? _defaultRate(l.p))} ✎ · ${money(oc.buildItem(l.p, l.qty, rate: l.rate ?? _defaultRate(l.p)).amount)}',
                                style: TextStyle(fontSize: 12, color: l.rate != null ? AppColors.amber : AppColors.muted),
                              ),
                            ),
                          ),
                        ]),
                      ),
                      QtyStepper(
                        value: l.qty,
                        onChanged: (v) => setState(() {
                          if (v <= 0) {
                            _cart.remove(l);
                          } else {
                            l.qty = v;
                          }
                        }),
                      ),
                    ]),
                  ),
                ),
            ],
            if (cats.length > 1) ...[
              const Gap(8),
              SizedBox(
                height: 42,
                child: ListView(scrollDirection: Axis.horizontal, children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(label: const Text('All'), selected: _cat == null, onSelected: (_) => setState(() => _cat = null)),
                  ),
                  for (final c in cats)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(label: Text(c), selected: _cat == c, onSelected: (_) => setState(() => _cat = c)),
                    ),
                ]),
              ),
            ],
            SectionTitle('Products (${results.length})'),
            if (all.isEmpty)
              const EmptyState(icon: Icons.inventory_2_outlined, text: 'No products yet – add them in Products')
            else if (results.isEmpty)
              const Padding(padding: EdgeInsets.all(12), child: Text('No product found', style: TextStyle(color: AppColors.muted)))
            else
              for (final p in results)
                Builder(builder: (_) {
                  final stock = inv.warehouseQty(p.id);
                  final inCart = _cart.where((l) => l.p.id == p.id).fold(0, (s, l) => s + l.qty);
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Opacity(
                      opacity: stock > 0 ? 1 : 0.45,
                      child: AppCard(
                        padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                        onTap: stock > 0 ? () => _add(p) : () => showSnack(context, '${p.name}: no stock in warehouse', error: true),
                        child: Row(children: [
                          ProductThumb(imageId: p.imageId, name: p.name, size: 44),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(p.name, style: const TextStyle(fontWeight: FontWeight.w600), maxLines: 2, overflow: TextOverflow.ellipsis),
                              Text(stock > 0 ? 'Stock ${p.packLabel(stock)}' : 'Out of stock',
                                  style: TextStyle(fontSize: 12, color: stock > 0 ? AppColors.muted : AppColors.red)),
                            ]),
                          ),
                          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                            Text(money(_defaultRate(p)), style: const TextStyle(fontWeight: FontWeight.w700)),
                            if (inCart > 0) StatusChip('$inCart in cart', color: AppColors.green),
                          ]),
                          const SizedBox(width: 6),
                          Icon(Icons.add_circle_rounded, color: stock > 0 ? AppColors.green : AppColors.muted),
                        ]),
                      ),
                    ),
                  );
                }),
          ]),
        ),
        SafeArea(
          top: false,
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            decoration: BoxDecoration(color: Colors.white, boxShadow: [
              BoxShadow(color: Colors.black.withValues(alpha: 0.06), blurRadius: 12, offset: const Offset(0, -2)),
            ]),
            child: Row(children: [
              Expanded(
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${items.length} items', style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                  FittedBox(child: Text(money(total), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: AppColors.navy))),
                ]),
              ),
              FilledButton.icon(
                style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14)),
                icon: const Icon(Icons.payments_rounded),
                label: const Text('Pay'),
                onPressed: items.isEmpty || _busy ? null : () => _checkout(total),
              ),
            ]),
          ),
        ),
      ]),
    );
  }

  Future<void> _checkout(double total) async {
    if (!_walkIn && _shop == null) {
      showSnack(context, 'Choose the shop first', error: true);
      return;
    }
    final acc = context.read<AccountsController>();
    final accounts = acc.cashBankAccounts;
    final disc = TextEditingController();
    final paidC = TextEditingController(text: total.toStringAsFixed(0));
    var mode = 'cash'; // cash | credit | partial
    var accountId = accounts.isEmpty ? '' : accounts.firstWhere((a) => a.isCash, orElse: () => accounts.first).id;

    final go = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => StatefulBuilder(builder: (c, set) {
        final d = double.tryParse(disc.text) ?? 0;
        final net = (total - d).clamp(0, double.infinity).toDouble();
        final paid = mode == 'cash' || _walkIn ? net : (mode == 'credit' ? 0.0 : (double.tryParse(paidC.text) ?? 0));
        return Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(c).viewInsets.bottom),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(_walkIn ? (_name.text.trim().isEmpty ? 'Walk-in customer' : _name.text.trim()) : _shop!.name,
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              const Gap(10),
              NumField(disc, 'Extra discount (${AppConfig.currency})', onChanged: (_) => set(() {})),
              const Gap(10),
              if (!_walkIn) ...[
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'cash', label: Text('Cash')),
                    ButtonSegment(value: 'partial', label: Text('Partial')),
                    ButtonSegment(value: 'credit', label: Text('Udhaar')),
                  ],
                  selected: {mode},
                  onSelectionChanged: (v) => set(() => mode = v.first),
                ),
                const Gap(10),
              ],
              if (mode == 'partial') NumField(paidC, 'Amount received now', onChanged: (_) => set(() {})),
              if (mode != 'credit' && accounts.length > 1) ...[
                const Gap(10),
                DropdownButtonFormField<String>(
                  initialValue: accountId,
                  decoration: const InputDecoration(labelText: 'Received in'),
                  items: [for (final a in accounts) DropdownMenuItem(value: a.id, child: Text(a.name))],
                  onChanged: (v) => set(() => accountId = v ?? accountId),
                ),
              ],
              const Gap(14),
              KV('Total', money(total)),
              if (d > 0) KV('Discount', money(d)),
              KV('Net', money(net)),
              KV('Received', money(paid.clamp(0, net))),
              if (net - paid > 0.5) KV('Udhaar to khata', money(net - paid)),
              const Gap(14),
              FilledButton.icon(
                style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
                icon: const Icon(Icons.check_circle_rounded),
                label: const Text('Complete sale & print'),
                onPressed: () => Navigator.pop(c, true),
              ),
            ]),
          ),
        );
      }),
    );
    if (go != true || !mounted) return;
    final d = double.tryParse(disc.text) ?? 0;
    final net = (total - d).clamp(0, double.infinity).toDouble();
    final paid = mode == 'cash' || _walkIn ? net : (mode == 'credit' ? 0.0 : (double.tryParse(paidC.text) ?? 0));
    await _complete(d, paid, accountId);
  }

  Future<void> _complete(double disc, double paid, String accountId, {bool override = false}) async {
    final oc = context.read<OrderController>();
    final isAdmin = context.read<AuthController>().user!.role.isAdminLevel;
    setState(() => _busy = true);
    final (err, order) = await oc.counterSale(
      shopId: _walkIn ? '' : _shop!.id,
      customerName: _walkIn ? _name.text : '',
      items: _items(oc),
      paid: paid,
      payAccountId: accountId,
      extraDiscount: disc,
      override: override,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (err == 'CREDIT_LIMIT') {
      if (!isAdmin) {
        showSnack(context, 'Shop credit limit crossed – take more cash or ask admin', error: true);
        return;
      }
      final ok = await confirmDialog(context, 'Credit limit crossed', 'This shop will cross its credit limit. Sell anyway?');
      if (ok && mounted) await _complete(disc, paid, accountId, override: true);
      return;
    }
    if (!handleResult(context, err) || order == null) return;
    setState(() {
      _cart.clear();
      _name.clear();
    });
    await _afterSale(order);
  }

  Future<void> _afterSale(SaleOrder o) async {
    await showDialog(
      context: context,
      builder: (c) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        icon: const Icon(Icons.check_circle_rounded, color: AppColors.green, size: 48),
        title: Text('${o.invoiceLabel} · ${money(o.net)}'),
        content: Text(o.net - o.paidNow > 0.5 ? 'Received ${money(o.paidNow)} · udhaar ${money(o.net - o.paidNow)}' : 'Paid in full'),
        actionsAlignment: MainAxisAlignment.center,
        actions: [
          OutlinedButton.icon(
              icon: const Icon(Icons.bluetooth_rounded), label: const Text('Thermal'), onPressed: () => btPrintOrder(context, o)),
          OutlinedButton.icon(icon: const Icon(Icons.print_rounded), label: const Text('A4'), onPressed: () => printOrder(context, o)),
          OutlinedButton.icon(icon: const Icon(Icons.share_rounded), label: const Text('Share'), onPressed: () => shareOrder(context, o)),
          FilledButton(onPressed: () => Navigator.pop(c), child: const Text('New sale')),
        ],
      ),
    );
  }
}

/// Counter sales of a day, with reprint.
class CounterSalesHistoryView extends StatefulWidget {
  const CounterSalesHistoryView({super.key});

  @override
  State<CounterSalesHistoryView> createState() => _CounterSalesHistoryViewState();
}

class _CounterSalesHistoryViewState extends State<CounterSalesHistoryView> {
  DateTime _day = DateTime.now();

  @override
  Widget build(BuildContext context) {
    final oc = context.watch<OrderController>();
    final shops = context.watch<ShopController>();
    final me = context.watch<AuthController>().user!;
    final k = dayKey(_day);
    final list = oc.counterSales
        .where((o) => dayKey(o.invoicedAt ?? o.date) == k && (me.role.isAdminLevel || o.bookerId == me.id))
        .toList();
    final total = list.fold(0.0, (s, o) => s + o.net);
    final cash = list.fold(0.0, (s, o) => s + o.paidNow);
    return Scaffold(
      appBar: AppBar(title: const Text('Counter sales')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        DayBar(day: _day, onChanged: (d) => setState(() => _day = d)),
        const Gap(),
        Row(children: [
          Expanded(child: StatCard(title: 'Sales', value: money(total), icon: Icons.point_of_sale_rounded, color: AppColors.navy)),
          const SizedBox(width: 10),
          Expanded(child: StatCard(title: 'Received', value: money(cash), icon: Icons.payments_rounded, color: AppColors.green)),
        ]),
        const Gap(),
        if (list.isEmpty) const EmptyState(icon: Icons.receipt_long_outlined, text: 'No counter sale on this day'),
        for (final o in list)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: AppCard(
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${o.invoiceLabel} · ${o.customerName.isNotEmpty ? o.customerName : shops.shopName(o.shopId)}',
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                    Text(
                        '${timeFmt(o.invoicedAt ?? o.date)} · ${o.items.length} items'
                        '${o.net - o.paidNow > 0.5 ? ' · udhaar ${num0(o.net - o.paidNow)}' : ''}',
                        style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                  ]),
                ),
                Text(money(o.net), style: const TextStyle(fontWeight: FontWeight.w800)),
                PrintMenu(
                  onShare: () => shareOrder(context, o),
                  onPrint: () => printOrder(context, o),
                  onBluetooth: () => btPrintOrder(context, o),
                ),
              ]),
            ),
          ),
      ]),
    );
  }
}
