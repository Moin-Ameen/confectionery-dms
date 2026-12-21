import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/app_config.dart';
import '../../controllers/accounts_controller.dart';
import '../../controllers/auth_controller.dart';
import '../../controllers/base_controller.dart';
import '../../controllers/inventory_controller.dart';
import '../../controllers/order_controller.dart';
import '../../controllers/shop_controller.dart';
import '../../models/base_model.dart';
import '../../models/order.dart';
import '../../models/product.dart';
import '../../models/shop.dart';
import '../../models/user.dart';
import '../../controllers/permissions.dart';
import '../../services/image_service.dart';
import '../shell/shell_page.dart';
import '../widgets/booker_picker.dart';
import '../widgets/common.dart';
import 'orders_view.dart';
import '../widgets/product_filter.dart';
import '../widgets/product_image.dart';
import 'order_docs.dart';

/// Counter Sale / POS: walk-in (cash) or shop (cash / credit / partial).
/// One tap makes the invoice, takes stock out of the warehouse and posts cash + khata.
class CounterSaleView extends StatefulWidget {
  /// Set = Van Sale: sell from this van trip's stock (cash stays with the salesman till closing).
  final String vanTripId;
  const CounterSaleView({super.key, this.vanTripId = ''});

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
  final _phone = TextEditingController();
  final _addr = TextEditingController();
  final _search = TextEditingController();
  final List<_Line> _cart = [];
  bool _walkIn = true;
  Shop? _shop;
  String _q = '';
  ProductFilter _filter = ProductFilter();
  String? _pm; // price list chosen on the screen (null = channel rule / customer's list)
  bool _busy = false;

  bool get _van => widget.vanTripId.isNotEmpty;

  String get _listNow =>
      context.read<OrderController>().listFor(channel: _channel, shopId: _shop?.id, walkIn: _walkIn, override: _pm);

  /// Carton lists (wholesale style) show carton rates; retail lists per piece.
  bool get _ctnShop => context.read<ShopController>().priceList(_listNow).perCarton;
  String get _channel => _van ? 'van' : 'counter';

  /// Stock this screen sells from: the van, or the warehouse.
  int _stockOf(Product p) {
    final inv = context.read<InventoryController>();
    return _van ? inv.qty(p.id, StockLoc.van(Session.userId)) : inv.warehouseQty(p.id);
  }

  double _defaultRate(Product p) =>
      context.read<OrderController>().channelPrice(p, channel: _channel, shopId: _shop?.id, walkIn: _walkIn, override: _pm);

  List<OrderItem> _items(OrderController oc) => [
        for (final l in _cart)
          if (l.qty > 0) oc.buildItem(l.p, l.qty, rate: l.rate ?? _defaultRate(l.p), base: _defaultRate(l.p))
      ];

  int _qtyOf(Product p) {
    for (final l in _cart) {
      if (l.p.id == p.id) return l.qty;
    }
    return 0;
  }

  void _setQty(Product p, int v) {
    final stock = _stockOf(p);
    if (v > stock) {
      showSnack(context, '${p.name}: only ${p.packLabel(stock)} in ${_van ? 'your van' : 'warehouse'}', error: true);
      v = stock;
    }
    setState(() {
      final i = _cart.indexWhere((l) => l.p.id == p.id);
      if (v <= 0) {
        if (i >= 0) _cart.removeAt(i);
      } else if (i >= 0) {
        _cart[i].qty = v;
      } else {
        _cart.add(_Line(p, v));
      }
    });
  }

  void _add(Product p) => _setQty(p, _qtyOf(p) + 1);

  /// Customer: walk-in (cash) or a shop khata.
  Future<void> _pickCustomer() async {
    final shops = context.read<ShopController>();
    final list = shops.myActiveShops.where((s) => s.id != OrderController.walkInId).toList();
    var q = '';
    final picked = await showModalBottomSheet<Object>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => StatefulBuilder(
        builder: (c, set) {
          final f = list
              .where((s) => q.isEmpty || s.name.toLowerCase().contains(q) || s.khataNo.toLowerCase().contains(q))
              .toList();
          return SizedBox(
            height: MediaQuery.of(c).size.height * 0.8,
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: TextField(
                  controller: _name,
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.person_rounded),
                    labelText: 'Walk-in customer name (optional)',
                    suffixIcon: IconButton(
                      icon: const Icon(Icons.check_circle_rounded, color: AppColors.green),
                      onPressed: () => Navigator.pop(c, 'walk-in'),
                    ),
                  ),
                  onSubmitted: (_) => Navigator.pop(c, 'walk-in'),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Row(children: [
                  Expanded(
                    child: TextField(
                      controller: _phone,
                      keyboardType: TextInputType.phone,
                      decoration: const InputDecoration(isDense: true, prefixIcon: Icon(Icons.phone_rounded), labelText: 'Phone'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _addr,
                      decoration: const InputDecoration(isDense: true, prefixIcon: Icon(Icons.place_rounded), labelText: 'Address'),
                    ),
                  ),
                ]),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 4),
                child: Text('Name, phone & address are printed on the invoice', style: TextStyle(fontSize: 11, color: AppColors.muted)),
              ),
              ListTile(
                leading: const CircleAvatar(child: Icon(Icons.payments_rounded)),
                title: const Text('Walk-in customer (cash)', style: TextStyle(fontWeight: FontWeight.w600)),
                trailing: _walkIn ? const Icon(Icons.check_rounded, color: AppColors.green) : null,
                onTap: () => Navigator.pop(c, 'walk-in'),
              ),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
                child: SearchField(hint: 'Or choose a shop khata', onChanged: (v) => set(() => q = v.toLowerCase())),
              ),
              Expanded(
                child: ListView(children: [
                  for (final sh in f)
                    ListTile(
                      leading: const CircleAvatar(child: Icon(Icons.storefront_rounded)),
                      title: Text(sh.name),
                      subtitle: Text('${sh.khataNo} · ${shops.routeName(sh.routeId)}'),
                      trailing: Text(money(shops.outstanding(sh.id)), style: const TextStyle(fontWeight: FontWeight.w600)),
                      onTap: () => Navigator.pop(c, sh),
                    ),
                ]),
              ),
            ]),
          );
        },
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (picked is Shop) {
        _walkIn = false;
        _shop = picked;
      } else {
        _walkIn = true;
        _shop = null;
      }
    });
  }

  Future<void> _editRate(_Line l) async {
    final p = l.p;
    final def = _defaultRate(p);
    // wholesale is typed per CARTON, retail per piece
    // wholesale shop types the rate per carton; retail shop / walk-in per piece
    final f = _ctnShop && p.ctnPriced ? p.piecesPerCarton.toDouble() : 1.0;
    final v = await promptText(
        context,
        'Rate for ${p.name} ${f > 1 ? 'per carton' : 'per piece'} '
        '(Wholesale ${num3(p.wsCtn)}/ctn${p.rp > 0 ? ' · Retail ${num2(p.rp)}/pc' : ''})',
        initial: num3((l.rate ?? def) * f).replaceAll(',', ''),
        number: true);
    if (v == null) return;
    final r = double.tryParse(v.trim());
    if (r == null || r <= 0) return;
    setState(() => l.rate = (r / f - def).abs() < 0.00001 ? null : r / f);
  }

  /// Admin: add a product photo right from the catalog (syncs to all phones).
  Future<void> _addPhoto(Product p) async {
    final camera = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(title: Text('Photo for ${p.name}', style: const TextStyle(fontWeight: FontWeight.w700))),
          ListTile(leading: const Icon(Icons.photo_camera_rounded), title: const Text('Camera'), onTap: () => Navigator.pop(c, true)),
          ListTile(leading: const Icon(Icons.photo_library_rounded), title: const Text('Gallery'), onTap: () => Navigator.pop(c, false)),
        ]),
      ),
    );
    if (camera == null || !mounted) return;
    try {
      final id = await ImageService.instance.pick(camera: camera);
      if (id == null || !mounted) return;
      p.imageId = id;
      final err = await context.read<InventoryController>().saveProduct(p);
      if (mounted) handleResult(context, err, success: 'Photo saved');
    } catch (_) {
      if (mounted) showSnack(context, 'Could not get the picture', error: true);
    }
  }

  void _showCart() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => StatefulBuilder(builder: (c, set) {
        final oc = context.read<OrderController>();
        final items = _items(oc);
        final total = items.fold(0.0, (s, i) => s + i.amount);
        void upd(VoidCallback f) {
          f();
          set(() {});
          setState(() {});
        }

        return SizedBox(
          height: MediaQuery.of(c).size.height * 0.8,
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 8, 4),
              child: Row(children: [
                Expanded(child: Text('Cart (${_cart.length})', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
                if (_cart.isNotEmpty)
                  TextButton.icon(
                    icon: const Icon(Icons.delete_sweep_rounded, color: AppColors.red),
                    label: const Text('Clear', style: TextStyle(color: AppColors.red)),
                    onPressed: () async {
                      final ok = await confirmDialog(c, 'Clear cart', 'Remove all items?');
                      if (ok) upd(_cart.clear);
                    },
                  ),
              ]),
            ),
            Expanded(
              child: _cart.isEmpty
                  ? const EmptyState(icon: Icons.shopping_cart_outlined, text: 'Cart is empty')
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                      itemCount: _cart.length,
                      separatorBuilder: (_, __) => const Divider(height: 16),
                      itemBuilder: (_, i) {
                        final l = _cart[i];
                        final rate = l.rate ?? _defaultRate(l.p);
                        final amt = oc.buildItem(l.p, l.qty, rate: rate, base: _defaultRate(l.p)).amount;
                        return Row(children: [
                          ProductThumb(imageId: l.p.imageId, name: l.p.name, size: 52),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(l.p.name, style: const TextStyle(fontWeight: FontWeight.w600), maxLines: 2, overflow: TextOverflow.ellipsis),
                              const SizedBox(height: 2),
                              InkWell(
                                onTap: () async {
                                  await _editRate(l);
                                  set(() {});
                                },
                                child: Row(mainAxisSize: MainAxisSize.min, children: [
                                  Text('@ ${rateLabel(rate, ws: _ctnShop, piecesPerCarton: l.p.piecesPerCarton)}',
                                      style: TextStyle(fontSize: 13, color: l.rate != null ? AppColors.amber : AppColors.muted)),
                                  const SizedBox(width: 4),
                                  const Icon(Icons.edit_rounded, size: 14, color: AppColors.muted),
                                ]),
                              ),
                              Text(money(amt), style: const TextStyle(fontWeight: FontWeight.w700)),
                            ]),
                          ),
                          QtyStepper(value: l.qty, onChanged: (v) => upd(() => _setQty(l.p, v))),
                        ]);
                      },
                    ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
                child: Row(children: [
                  Expanded(
                    child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Text('Total', style: TextStyle(fontSize: 12, color: AppColors.muted)),
                      FittedBox(
                          child: Text(money(total), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: AppColors.navy))),
                    ]),
                  ),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 14)),
                    icon: const Icon(Icons.payments_rounded),
                    label: const Text('Pay'),
                    onPressed: items.isEmpty
                        ? null
                        : () {
                            Navigator.pop(c);
                            _checkout(total);
                          },
                  ),
                ]),
              ),
            ),
          ]),
        );
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final inv = context.watch<InventoryController>();
    final oc = context.watch<OrderController>();
    final shops = context.watch<ShopController>();
    final canPhoto = context.watch<AuthController>().can(Scr.products, PermAction.edit);
    final items = _items(oc);
    final total = items.fold(0.0, (s, i) => s + i.amount);
    final pieces = _cart.fold(0, (s, l) => s + l.qty);
    final all = inv.myProducts;
    final results = _filter.apply(context, _van ? all.where((p) => _stockOf(p) > 0).toList() : all,
        q: _q, stockOf: _stockOf, priceOf: _defaultRate);
    final listNow = _listNow;

    final customer = _walkIn
        ? (_name.text.trim().isEmpty ? 'Walk-in customer' : _name.text.trim())
        : (_shop?.name ?? 'Choose shop');
    final customerSub = _walkIn
        ? (_phone.text.trim().isNotEmpty ? '${_phone.text.trim()} · cash sale' : 'Cash sale · tap to add name / phone for invoice')
        : 'Khata ${money(shops.outstanding(_shop!.id))}${_shop!.creditLimit > 0 ? ' · limit ${money(_shop!.creditLimit)}' : ''}';

    return ShellPage(
      title: _van ? 'Van Sale' : 'Counter Sale',
      actions: [
        if (!_van)
          IconButton(
          tooltip: 'Counter sales history',
          icon: const Icon(Icons.history_rounded),
          onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CounterSalesHistoryView())),
        ),
      ],
      body: Column(children: [
        // ---------- fixed top: customer, search, categories ----------
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
          child: Column(children: [
            Material(
              color: Theme.of(context).cardTheme.color ?? Colors.white,
              borderRadius: BorderRadius.circular(14),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: _pickCustomer,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  child: Row(children: [
                    CircleAvatar(
                      radius: 18,
                      backgroundColor: (_walkIn ? AppColors.green : AppColors.navy).withValues(alpha: 0.12),
                      child: Icon(_walkIn ? Icons.person_rounded : Icons.storefront_rounded,
                          color: _walkIn ? AppColors.green : AppColors.navy, size: 20),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(customer, style: const TextStyle(fontWeight: FontWeight.w700), overflow: TextOverflow.ellipsis),
                        Text(customerSub, style: const TextStyle(fontSize: 12, color: AppColors.muted), overflow: TextOverflow.ellipsis),
                      ]),
                    ),
                    const Icon(Icons.swap_horiz_rounded, color: AppColors.muted),
                  ]),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: TextField(
                  controller: _search,
                  onChanged: (v) => setState(() => _q = v.trim().toLowerCase()),
                  decoration: InputDecoration(
                    isDense: true,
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
              ),
              const SizedBox(width: 6),
              FilterButton(filter: _filter, onChanged: (f) => setState(() => _filter = f)),
            ]),
            if (oc.canSwitchPrice || _filter.activeCount > 0)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(children: [
                  if (oc.canSwitchPrice)
                    PriceListPicker(
                      value: listNow,
                      onChanged: (v) => setState(() => _pm = v),
                    ),
                  const SizedBox(width: 8),
                  Expanded(child: FilterChipsRow(filter: _filter, onChanged: (f) => setState(() => _filter = f))),
                ]),
              ),
            const SizedBox(height: 6),
          ]),
        ),
        // ---------- product cards ----------
        Expanded(
          child: all.isEmpty
              ? const EmptyState(icon: Icons.inventory_2_outlined, text: 'No products yet – add them in Products')
              : results.isEmpty
                  ? const EmptyState(icon: Icons.search_off_rounded, text: 'No product found')
                  : GridView.builder(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
                      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                        maxCrossAxisExtent: 210,
                        mainAxisSpacing: 10,
                        crossAxisSpacing: 10,
                        childAspectRatio: 0.63,
                      ),
                      itemCount: results.length,
                      itemBuilder: (_, i) {
                        final p = results[i];
                        return _ProductCard(
                          product: p,
                          stock: _stockOf(p),
                          qty: _qtyOf(p),
                          rate: _cart.where((l) => l.p.id == p.id).map((l) => l.rate).firstOrNull ?? _defaultRate(p),
                          ctnShop: _ctnShop,
                          onAdd: () => _add(p),
                          onQty: (v) => _setQty(p, v),
                          onPhoto: canPhoto && p.imageId.isEmpty ? () => _addPhoto(p) : null,
                        );
                      },
                    ),
        ),
        // ---------- bottom bar ----------
        SafeArea(
          top: false,
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            decoration: BoxDecoration(color: Theme.of(context).cardTheme.color ?? Colors.white, boxShadow: [
              BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 12, offset: const Offset(0, -2)),
            ]),
            child: Row(children: [
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: _cart.isEmpty ? null : _showCart,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
                    child: Row(children: [
                      Badge(
                        isLabelVisible: _cart.isNotEmpty,
                        label: Text('${_cart.length}'),
                        child: const Icon(Icons.shopping_cart_rounded, color: AppColors.navy, size: 28),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(_cart.isEmpty ? 'Tap a product to add' : '${_cart.length} items · $pieces pcs · view cart',
                              style: const TextStyle(fontSize: 12, color: AppColors.muted), overflow: TextOverflow.ellipsis),
                          FittedBox(
                            child: Text(money(total),
                                style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800, color: AppColors.navy)),
                          ),
                        ]),
                      ),
                    ]),
                  ),
                ),
              ),
              const SizedBox(width: 8),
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
    // van: cash stays with the salesman (''), or straight to a bank account
    final accounts = _van ? acc.cashBankAccounts.where((a) => a.isBank).toList() : acc.cashBankAccounts;
    final disc = TextEditingController();
    final paidC = TextEditingController(text: total.toStringAsFixed(0));
    var mode = 'cash'; // cash | credit | partial
    var accountId = _van ? '' : (accounts.isEmpty ? '' : accounts.firstWhere((a) => a.isCash, orElse: () => accounts.first).id);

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
              if (mode != 'credit' && _van) ...[
                const Gap(10),
                DropdownButtonFormField<String>(
                  initialValue: accountId,
                  decoration: const InputDecoration(labelText: 'Received in'),
                  items: [
                    const DropdownMenuItem(value: '', child: Text('Cash (with me – give at closing)')),
                    for (final a in accounts) DropdownMenuItem(value: a.id, child: Text('Bank: ${a.name}')),
                  ],
                  onChanged: (v) => set(() => accountId = v ?? ''),
                ),
              ] else if (mode != 'credit' && accounts.length > 1) ...[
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
      customerPhone: _walkIn ? _phone.text : '',
      customerAddress: _walkIn ? _addr.text : '',
      items: _items(oc),
      paid: paid,
      payAccountId: accountId,
      extraDiscount: disc,
      override: override,
      vanTripId: widget.vanTripId,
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
      _phone.clear();
      _addr.clear();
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

/// Catalog card: big photo, stock badge, name, rate, add / qty stepper.
class _ProductCard extends StatelessWidget {
  final Product product;
  final int stock;
  final int qty;
  final double rate;
  final bool ctnShop; // wholesale shop → rate per carton
  final VoidCallback onAdd;
  final ValueChanged<int> onQty;
  final VoidCallback? onPhoto;
  const _ProductCard({
    required this.product,
    required this.stock,
    required this.qty,
    required this.rate,
    this.ctnShop = false,
    required this.onAdd,
    required this.onQty,
    this.onPhoto,
  });

  @override
  Widget build(BuildContext context) {
    final p = product;
    final out = stock <= 0;
    final inCart = qty > 0;
    final card = Theme.of(context).cardTheme.color ?? Colors.white;
    return Opacity(
      opacity: out ? 0.5 : 1,
      child: Material(
        color: card,
        elevation: inCart ? 3 : 0.6,
        shadowColor: Colors.black26,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: inCart ? AppColors.green : Colors.transparent, width: 1.6),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: out ? () => showSnack(context, '${p.name}: no stock', error: true) : onAdd,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(
              child: Stack(fit: StackFit.expand, children: [
                ProductPhoto(imageId: p.imageId, name: p.name),
                Positioned(
                  left: 6,
                  top: 6,
                  child: _pill(out ? 'Out of stock' : p.packLabel(stock), out ? AppColors.red : Colors.black54),
                ),
                if (inCart)
                  Positioned(
                    right: 6,
                    top: 6,
                    child: CircleAvatar(
                      radius: 14,
                      backgroundColor: AppColors.green,
                      child: Text('$qty', style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800)),
                    ),
                  ),
                if (onPhoto != null)
                  Positioned(
                    right: 4,
                    bottom: 4,
                    child: Material(
                      color: Colors.white,
                      shape: const CircleBorder(),
                      elevation: 2,
                      child: IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: 'Add photo',
                        icon: const Icon(Icons.add_a_photo_rounded, size: 18, color: AppColors.navy),
                        onPressed: onPhoto,
                      ),
                    ),
                  ),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(
                  height: 38,
                  child: Text(p.name,
                      maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13, height: 1.25)),
                ),
                const SizedBox(height: 4),
                SizedBox(
                  height: 34,
                  child: inCart
                      ? Row(children: [
                          _round(Icons.remove_rounded, () => onQty(qty - 1)),
                          Expanded(
                            child: InkWell(
                              onTap: () async {
                                final v = await promptText(context, 'Quantity (pieces) – ${p.name}', initial: '$qty', number: true);
                                if (v != null) onQty(int.tryParse(v.trim()) ?? qty);
                              },
                              child: Center(child: Text('$qty', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15))),
                            ),
                          ),
                          _round(Icons.add_rounded, () => onQty(qty + 1)),
                        ])
                      : Row(children: [
                          Expanded(
                            child: FittedBox(
                              alignment: Alignment.centerLeft,
                              fit: BoxFit.scaleDown,
                              child: Text('${AppConfig.currency} ${rateLabel(rate, ws: ctnShop, piecesPerCarton: p.piecesPerCarton)}',
                                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: AppColors.navy)),
                            ),
                          ),
                          Icon(Icons.add_circle_rounded, color: out ? AppColors.muted : AppColors.green, size: 28),
                        ]),
                ),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _pill(String t, Color c) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(20)),
        child: Text(t, style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w600)),
      );

  Widget _round(IconData i, VoidCallback f) => Material(
        color: AppColors.blue.withValues(alpha: 0.12),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: f,
          child: Padding(padding: const EdgeInsets.all(6), child: Icon(i, size: 20, color: AppColors.blue)),
        ),
      );
}

/// Counter sales of a day, with reprint.
class CounterSalesHistoryView extends StatefulWidget {
  const CounterSalesHistoryView({super.key});

  @override
  State<CounterSalesHistoryView> createState() => _CounterSalesHistoryViewState();
}

class _CounterSalesHistoryViewState extends State<CounterSalesHistoryView> {
  late DateTimeRange _range;
  String _label = 'Today';
  String _q = '';

  @override
  void initState() {
    super.initState();
    final n = DateTime.now();
    final t = DateTime(n.year, n.month, n.day);
    _range = DateTimeRange(start: t, end: t);
  }

  @override
  Widget build(BuildContext context) {
    final oc = context.watch<OrderController>();
    final shops = context.watch<ShopController>();
    final me = context.watch<AuthController>().user!;
    final q = _q.trim().toLowerCase();
    final digits = q.replaceAll(RegExp(r'[^0-9]'), '').replaceFirst(RegExp(r'^0+'), '');
    final list = oc.counterSales.where((o) {
      if (!inDateRange(o.invoicedAt ?? o.date, _range)) return false;
      if (!(me.role.isAdminLevel || o.bookerId == me.id)) return false;
      if (q.isEmpty) return true;
      final who = o.customerName.isNotEmpty ? o.customerName : shops.shopName(o.shopId);
      return who.toLowerCase().contains(q) || o.customerPhone.contains(q) || (digits.isNotEmpty && '${o.invoiceNo}'.startsWith(digits));
    }).toList()
      ..sort((a, b) => (b.invoicedAt ?? b.date).compareTo(a.invoicedAt ?? a.date));
    final total = list.fold(0.0, (s, o) => s + o.net);
    final cash = list.fold(0.0, (s, o) => s + o.paidNow);
    final udhaar = list.fold(0.0, (s, o) => s + (o.net - o.paidNow).clamp(0, double.infinity).toDouble());
    final items = list.fold(0, (s, o) => s + o.items.length);
    return Scaffold(
      appBar: AppBar(title: const Text('Counter sale entries')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Row(children: [
          Expanded(
            child: OutlinedButton.icon(
              icon: const Icon(Icons.date_range_rounded, size: 18),
              label: Text(_label, overflow: TextOverflow.ellipsis),
              onPressed: () async {
                final r = await pickDateRangePreset(context, _label);
                if (r == null) return;
                final n = DateTime.now();
                setState(() {
                  _range = r.$1 ?? DateTimeRange(start: DateTime(2020), end: n);
                  _label = r.$2;
                });
              },
            ),
          ),
          const SizedBox(width: 8),
          Expanded(child: SearchField(hint: 'Bill no / customer', onChanged: (v) => setState(() => _q = v))),
        ]),
        const Gap(),
        CardGrid(children: [
          StatCard(title: 'Sales (${list.length} bills)', value: money(total), icon: Icons.point_of_sale_rounded, color: AppColors.navy),
          StatCard(title: 'Received', value: money(cash), icon: Icons.payments_rounded, color: AppColors.green),
          StatCard(title: 'Udhaar', value: money(udhaar), icon: Icons.account_balance_wallet_rounded, color: AppColors.amber),
          StatCard(title: 'Lines sold', value: '$items', icon: Icons.inventory_2_rounded, color: AppColors.purple),
        ]),
        const Gap(),
        if (list.isEmpty) const EmptyState(icon: Icons.receipt_long_outlined, text: 'No counter sale in these days'),
        for (final o in list)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: AppCard(
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => OrderDetailView(orderId: o.id))),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${o.invoiceLabel} · ${o.customerName.isNotEmpty ? o.customerName : shops.shopName(o.shopId)}',
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                    Text(
                        '${dateTimeFmt(o.invoicedAt ?? o.date)} · ${o.items.length} items'
                        '${o.net - o.paidNow > 0.5 ? ' · udhaar ${num0(o.net - o.paidNow)}' : ' · paid'}',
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
