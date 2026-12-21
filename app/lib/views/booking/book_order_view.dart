import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:provider/provider.dart';

import '../../config/app_config.dart';
import '../../controllers/auth_controller.dart';
import '../../controllers/inventory_controller.dart';
import '../../controllers/order_controller.dart';
import '../../controllers/shop_controller.dart';
import '../../controllers/tracking_controller.dart';
import '../../models/order.dart';
import '../../models/price_list.dart';
import '../../models/product.dart';
import '../../models/shop.dart';
import '../../models/user.dart';
import '../shell/shell_page.dart';
import '../widgets/booker_picker.dart';
import '../widgets/common.dart';
import '../widgets/product_filter.dart';
import '../widgets/product_image.dart';
import 'credit_history_sheet.dart';

/// Booker order booking (also used to edit a pending order).
class BookOrderView extends StatefulWidget {
  final String? shopId;
  final SaleOrder? editOrder;
  const BookOrderView({super.key, this.shopId, this.editOrder});

  @override
  State<BookOrderView> createState() => _BookOrderViewState();
}

enum _Unit { pcs, box, ctn }

class _BookOrderViewState extends State<BookOrderView> {
  String _shopId = '';
  final Map<String, int> _cart = {}; // productId -> pieces
  final Map<String, double> _rates = {}; // productId -> adjusted rate (only when changed)
  String _q = '';
  ProductFilter _filter = ProductFilter();
  String _forBooker = ''; // office only: book in this booker's name
  String? _pm; // price list chosen on the screen (null = the customer's own list)

  double _base(OrderController oc, Product p) => oc.channelPrice(p, channel: 'booking', shopId: _shopId, override: _pm);
  _Unit _unit = _Unit.box;
  final _notes = TextEditingController();
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _shopId = widget.editOrder?.shopId ?? widget.shopId ?? '';
    if (widget.editOrder != null) {
      for (final i in widget.editOrder!.items) {
        _cart[i.productId] = i.qty;
        if (i.rateChanged) _rates[i.productId] = i.rate;
      }
      _notes.text = widget.editOrder!.notes;
    }
  }

  int _step(Product p) => switch (_unit) { _Unit.pcs => 1, _Unit.box => p.piecesPerBox, _Unit.ctn => p.piecesPerCarton };

  List<OrderItem> _items(OrderController oc, InventoryController inv) {
    final out = <OrderItem>[];
    _cart.forEach((pid, q) {
      final p = inv.product(pid);
      if (p != null && q > 0) out.add(oc.buildItem(p, q, rate: _rates[pid], base: _base(oc, p)));
    });
    return out;
  }

  Future<void> _pickShop(ShopController shops) async {
    final me = context.read<AuthController>().user!;
    var list = shops.myActiveShops;
    if (me.role.isField && me.routeId.isNotEmpty) {
      // own route first
      list = [...list.where((s) => s.routeId == me.routeId), ...list.where((s) => s.routeId != me.routeId)];
    }
    if (list.isEmpty) {
      showSnack(context, 'No shops for you – ask admin to assign your route', error: true);
      return;
    }
    final s = await pickFromList<Shop>(
      context,
      title: 'Select shop',
      items: list,
      label: (s) => s.name,
      subtitle: (s) => '${s.khataNo} · ${s.area} · ${shops.routeName(s.routeId)}',
      leading: (s) => Avatar(s.name.isEmpty ? '?' : s.name[0].toUpperCase(), size: 36),
    );
    if (s != null) setState(() => _shopId = s.id);
  }

  /// Visited the shop, no order: pick the reason (saved with GPS, works offline).
  Future<void> _noOrder(ShopController shops) async {
    final shop = shops.shop(_shopId);
    if (shop == null) return;
    final other = TextEditingController();
    String? pick;
    final reason = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(c).viewInsets.bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('No order from ${shop.name}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            const Gap(4),
            const Text('Why?', style: TextStyle(color: AppColors.muted)),
            const Gap(8),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final r in TrackingController.noOrderReasons)
                ChoiceChip(label: Text(r), selected: pick == r, onSelected: (_) => set(() => pick = r)),
            ]),
            const Gap(8),
            TextField(controller: other, decoration: const InputDecoration(labelText: 'Other reason / note (optional)')),
            const Gap(12),
            FilledButton(
              onPressed: () {
                final t = [if (pick != null) pick!, if (other.text.trim().isNotEmpty) other.text.trim()].join(' – ');
                Navigator.pop(c, t);
              },
              child: const Text('Save visit'),
            ),
          ]),
        ),
      ),
    );
    if (reason == null || !mounted) return;
    final err = await context.read<TrackingController>().noOrder(shop.id, shop.name, reason);
    if (!mounted) return;
    if (handleResult(context, err, success: 'Visit saved – no order (${reason.isEmpty ? '' : reason})')) {
      setState(() => _shopId = '');
    }
  }

  Future<void> _submit(OrderController oc, InventoryController inv, ShopController shops) async {
    if (_saving) return; // double tap must not book twice
    final items = _items(oc, inv);
    if (_shopId.isEmpty) {
      showSnack(context, 'Select a shop first', error: true);
      return;
    }
    if (items.isEmpty) {
      showSnack(context, 'Add at least one item', error: true);
      return;
    }
    // booker far from the saved shop location → warn before booking
    final me = context.read<AuthController>().user!;
    final shop = shops.shop(_shopId);
    if (widget.editOrder == null && me.role.isField && shop?.lat != null) {
      setState(() => _saving = true);
      final d = await context.read<TrackingController>().distanceTo(shop!.lat!, shop.lng!);
      if (!mounted) return;
      setState(() => _saving = false);
      if (d != null && d > 200) {
        final go = await confirmDialog(
          context,
          'You are away from the shop',
          'You are about ${d.toStringAsFixed(0)} m away from ${shop.name}.\n'
              'Orders should be booked at the shop. Book anyway? (Admin will see the distance.)',
          ok: 'Book anyway',
          color: AppColors.amber,
        );
        if (!go || !mounted) return;
      }
    }
    setState(() => _saving = true);
    String? err;
    if (widget.editOrder != null) {
      err = await oc.updatePending(widget.editOrder!, items, notes: _notes.text.trim());
    } else {
      err = await oc.book(shopId: _shopId, items: items, notes: _notes.text.trim(), forBookerId: _forBooker);
      if (err != null && err.startsWith('DUPLICATE:') && mounted) {
        final again = await confirmDialog(
          context,
          'Same order already booked',
          'Order #${err.substring(10)} for this shop with the same items was booked a few minutes ago.\n\n'
              'To change it, open it from Orders and tap "Edit order". Book a second order anyway?',
          ok: 'Book again',
          color: AppColors.amber,
        );
        if (!again) {
          setState(() => _saving = false);
          return;
        }
        err = await oc.book(shopId: _shopId, items: items, notes: _notes.text.trim(), allowDuplicate: true, forBookerId: _forBooker);
      }
      if (err == 'CREDIT_LIMIT' && mounted) {
        final cc = shops.creditCheck(_shopId, items.fold(0.0, (s, i) => s + i.amount));
        final send = await confirmDialog(
          context,
          'Credit limit crossed',
          'Outstanding ${money(cc.outstanding)} + this order ${money(cc.orderAmount)} = ${money(cc.afterOrder)}\n'
              'Limit: ${money(cc.limit)}\n\nThe order is blocked. Send it to admin for credit limit override?',
          ok: 'Send for override',
          color: AppColors.amber,
        );
        if (!send) {
          setState(() => _saving = false);
          return;
        }
        err = await oc.book(shopId: _shopId, items: items, notes: _notes.text.trim(), requestOverride: true, allowDuplicate: true, forBookerId: _forBooker);
      }
      if (err == 'BOOKER_LIMIT' && mounted) {
        final me = context.read<AuthController>().user!;
        final used = shops.userExposure(me);
        final amt = items.fold(0.0, (s, i) => s + i.amount);
        final send = await confirmDialog(
          context,
          'Your credit limit crossed',
          'Udhaar of all your shops ${money(used)} + this order ${money(amt)} = ${money(used + amt)}\n'
              'Your limit: ${money(me.creditLimit)}\n\nSend this order to admin for approval?',
          ok: 'Send to admin',
          color: AppColors.amber,
        );
        if (!send) {
          setState(() => _saving = false);
          return;
        }
        err = await oc.book(shopId: _shopId, items: items, notes: _notes.text.trim(), requestOverride: true, allowDuplicate: true, forBookerId: _forBooker);
      }
    }
    if (!mounted) return;
    setState(() => _saving = false);
    if (handleResult(context, err, success: widget.editOrder != null ? 'Order updated' : 'Order booked – sent for approval')) {
      if (Navigator.of(context).canPop()) {
        Navigator.pop(context);
      } else {
        setState(() {
          _cart.clear();
          _rates.clear();
          _notes.clear();
          _shopId = '';
        });
      }
    }
  }


  /// Caps [v] to the bookable stock (qty + scheme free must fit). Returns the allowed qty.
  int _cap(Product p, int v) {
    final oc = context.read<OrderController>();
    if (v <= 0 || !oc.stockRuleOn) return v;
    final avail = oc.bookableStock(exceptOrderId: widget.editOrder?.id)[p.id] ?? 0;
    int pieces(int q) {
      final i = oc.buildItem(p, q, base: _base(oc, p));
      return i.qty + i.freeQty;
    }

    if (pieces(v) <= avail) return v;
    var q = v;
    while (q > 0 && pieces(q) > avail) {
      q--;
    }
    showSnack(context, q <= 0 ? '${p.name}: no stock available' : '${p.name}: only ${p.packLabel(avail)} available', error: true);
    return q;
  }

  void _setQty(Product p, int v) => setState(() {
        v = _cap(p, v);
        if (v <= 0) {
          _cart.remove(p.id);
          _rates.remove(p.id);
        } else {
          _cart[p.id] = v;
        }
      });

  /// Order list sheet: items, rate edit, remove, notes.
  void _showCart(OrderController oc, InventoryController inv, ShopController shops) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => StatefulBuilder(builder: (c, set) {
        final items = _items(oc, inv);
        final total = items.fold(0.0, (s, i) => s + i.amount);
        void upd(VoidCallback f) {
          setState(f);
          set(() {});
        }

        return Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(c).viewInsets.bottom),
          child: SizedBox(
            height: MediaQuery.of(c).size.height * 0.8,
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 8, 4),
                child: Row(children: [
                  Expanded(
                    child: Text('Order List · ${items.length} items', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                  ),
                  if (items.isNotEmpty)
                    TextButton.icon(
                      icon: const Icon(Icons.delete_sweep_rounded, color: AppColors.red),
                      label: const Text('Clear', style: TextStyle(color: AppColors.red)),
                      onPressed: () async {
                        final ok = await confirmDialog(c, 'Clear order', 'Remove all items?');
                        if (ok) {
                          upd(() {
                            _cart.clear();
                            _rates.clear();
                          });
                        }
                      },
                    ),
                ]),
              ),
              Expanded(
                child: items.isEmpty
                    ? const EmptyState(icon: Icons.shopping_cart_outlined, text: 'No items yet')
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                        itemCount: items.length,
                        separatorBuilder: (_, __) => const Divider(height: 16),
                        itemBuilder: (_, idx) {
                          final i = items[idx];
                          final p = inv.product(i.productId)!;
                          return Row(children: [
                            ProductThumb(imageId: p.imageId, name: p.name, size: 52),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Text(p.name, style: const TextStyle(fontWeight: FontWeight.w600), maxLines: 2, overflow: TextOverflow.ellipsis),
                                const SizedBox(height: 2),
                                InkWell(
                                  onTap: () async {
                                    await _editRate(p, oc);
                                    set(() {});
                                  },
                                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                                    Text('${p.packLabel(i.qty)}${i.freeQty > 0 ? ' + ${i.freeQty} free' : ''} @ ${rateLabel(i.rate, ws: context.read<ShopController>().priceList(context.read<OrderController>().listFor(channel: 'booking', shopId: _shopId, override: _pm)).perCarton, piecesPerCarton: p.piecesPerCarton)}',
                                        style: TextStyle(fontSize: 12, color: i.rateChanged ? AppColors.purple : AppColors.muted)),
                                    const SizedBox(width: 4),
                                    const Icon(Icons.edit_rounded, size: 13, color: AppColors.muted),
                                  ]),
                                ),
                                Text(money(i.amount), style: const TextStyle(fontWeight: FontWeight.w700)),
                              ]),
                            ),
                            QtyStepper(value: _cart[p.id] ?? 0, step: _step(p), onChanged: (v) => upd(() => _setQtyRaw(p, v))),
                          ]);
                        },
                      ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                child: TextField(
                  controller: _notes,
                  decoration: const InputDecoration(hintText: 'Notes (optional)', isDense: true, prefixIcon: Icon(Icons.notes_rounded)),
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
                        FittedBox(child: Text(money(total), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: AppColors.navy))),
                      ]),
                    ),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14)),
                      icon: const Icon(Icons.send_rounded),
                      label: Text(widget.editOrder != null ? 'Update' : 'Book order'),
                      onPressed: items.isEmpty || _saving
                          ? null
                          : () {
                              Navigator.pop(c);
                              _submit(oc, inv, shops);
                            },
                    ),
                  ]),
                ),
              ),
            ]),
          ),
        );
      }),
    );
  }

  /// e.g. "24+1 Free (1 box)" / "5% off 12+" / "3% off" – what the scheme actually gives.
  String _schemeText(Product p, ShopController shops) {
    final list = shops.schemes.where((s) => s.active && (s.productId == p.id || s.productId.isEmpty)).toList()
      ..sort((a, b) => (a.productId.isEmpty ? 1 : 0) - (b.productId.isEmpty ? 1 : 0));
    if (list.isEmpty) return '';
    final s = list.first;
    switch (s.type) {
      case SchemeType.free:
        final pack = s.minQty >= p.piecesPerBox && p.piecesPerBox > 1 ? ' (${p.packLabel(s.minQty)})' : '';
        return '${s.minQty}+${s.freeQty} Free$pack';
      case SchemeType.slab:
        return '${num2(s.percent)}% off ${s.minQty}+ pcs';
      case SchemeType.discount:
        return '${num2(s.percent)}% off';
    }
  }

  void _setQtyRaw(Product p, int v) {
    v = _cap(p, v);
    if (v <= 0) {
      _cart.remove(p.id);
      _rates.remove(p.id);
    } else {
      _cart[p.id] = v;
    }
  }

  @override
  Widget build(BuildContext context) {
    final inv = context.watch<InventoryController>();
    final shops = context.watch<ShopController>();
    final oc = context.watch<OrderController>();
    final shop = _shopId.isEmpty ? null : shops.shop(_shopId);
    final items = _items(oc, inv);
    final total = items.fold(0.0, (s, i) => s + i.amount);
    final cc = shop == null ? null : shops.creditCheck(shop.id, total);
    final all = inv.myProducts;
    final pieces = items.fold(0, (s, i) => s + i.qty + i.freeQty);
    final avail = oc.bookableStock(exceptOrderId: widget.editOrder?.id);
    int stockOf(Product p) => oc.stockRuleOn ? (avail[p.id] ?? 0) : inv.warehouseQty(p.id);
    final products = _filter.apply(context, all, q: _q, stockOf: stockOf, priceOf: (p) => _base(oc, p));
    final listNow = oc.listFor(channel: 'booking', shopId: _shopId, override: _pm);
    final listObj = shops.priceList(listNow);
    final retailNow = listNow == PriceList.retail;

    return ShellPage(
      title: widget.editOrder != null ? 'Edit Order #${widget.editOrder!.no}' : 'Book Order',
      actions: [
        if (widget.editOrder == null && _shopId.isNotEmpty && context.read<AuthController>().user!.role.isField)
          TextButton.icon(
            icon: const Icon(Icons.do_not_disturb_on_rounded, color: AppColors.red),
            label: const Text('No order', style: TextStyle(color: AppColors.red)),
            onPressed: () => _noOrder(shops),
          ),
      ],
      body: Column(children: [
        // ---------- fixed top: shop, search + unit, categories ----------
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
          child: Column(children: [
            // office can book in a booker's name – order & bill go to that booker as if he booked it
            if (widget.editOrder == null && !context.read<AuthController>().user!.role.isField)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(children: [
                  const Text('Book for:', style: TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: BookerFilterButton(
                      value: _forBooker.isEmpty ? null : _forBooker,
                      allLabel: 'Myself (office)',
                      onChanged: (v) => setState(() => _forBooker = v ?? ''),
                    ),
                  ),
                ]),
              ),
            AppCard(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
              onTap: widget.editOrder != null ? null : () => _pickShop(shops),
              gradient: shop == null ? null : AppColors.primaryGradient,
              child: (shop == null || cc == null)
                  ? const Row(children: [
                      Icon(Icons.storefront_rounded, color: AppColors.blue),
                      SizedBox(width: 12),
                      Expanded(child: Text('Tap to select shop', style: TextStyle(fontWeight: FontWeight.w600))),
                      Icon(Icons.expand_more_rounded),
                    ])
                  : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        const Icon(Icons.storefront_rounded, color: Colors.white, size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(shop.name,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 15)),
                        ),
                        InkWell(
                          borderRadius: BorderRadius.circular(10),
                          onTap: () => showShopCreditHistory(context, shop.id),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(10)),
                            child: const Row(mainAxisSize: MainAxisSize.min, children: [
                              Icon(Icons.history_rounded, color: Colors.white, size: 14),
                              SizedBox(width: 4),
                              Text('History', style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600)),
                            ]),
                          ),
                        ),
                        if (widget.editOrder == null) ...[
                          const SizedBox(width: 6),
                          const Icon(Icons.swap_horiz_rounded, color: Colors.white70, size: 20),
                        ],
                      ]),
                      const Gap(8),
                      Row(children: [
                        _mini('Outstanding', money(cc.outstanding)),
                        _mini('Limit', cc.hasLimit ? money(cc.limit) : 'None'),
                        _mini('After order', money(cc.afterOrder)),
                      ]),
                      if (cc.exceeds || cc.nearLimit) ...[
                        const Gap(8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(color: cc.exceeds ? AppColors.red : AppColors.amber, borderRadius: BorderRadius.circular(10)),
                          child: Text(
                            cc.exceeds ? 'Credit limit will be crossed – needs admin override' : 'Near credit limit',
                            style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
                          ),
                        ).animate().shake(hz: 3, duration: 400.ms),
                      ],
                    ]),
            ),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: SearchField(hint: 'Search product', onChanged: (v) => setState(() => _q = v.toLowerCase()))),
              const SizedBox(width: 6),
              FilterButton(filter: _filter, onChanged: (f) => setState(() => _filter = f)),
              const SizedBox(width: 6),
              SegmentedButton<_Unit>(
                showSelectedIcon: false,
                style: const ButtonStyle(visualDensity: VisualDensity.compact),
                segments: const [
                  ButtonSegment(value: _Unit.pcs, label: Text('Pc')),
                  ButtonSegment(value: _Unit.box, label: Text('Box')),
                  ButtonSegment(value: _Unit.ctn, label: Text('Ctn')),
                ],
                selected: {_unit},
                onSelectionChanged: (s) => setState(() => _unit = s.first),
              ),
            ]),
            if (oc.canSwitchPrice || _filter.activeCount > 0)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(children: [
                  if (oc.canSwitchPrice)
                    PriceListPicker(value: listNow, onChanged: (v) => setState(() => _pm = v)),
                  const SizedBox(width: 8),
                  Expanded(child: FilterChipsRow(filter: _filter, onChanged: (f) => setState(() => _filter = f))),
                ]),
              ),
            const SizedBox(height: 6),
          ]),
        ),
        // ---------- product cards ----------
        Expanded(
          child: products.isEmpty
              ? EmptyState(icon: Icons.inventory_2_outlined, text: all.isEmpty ? 'No products assigned to you – ask admin' : 'No product found')
              : GridView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 210,
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                    childAspectRatio: 0.57,
                  ),
                  itemCount: products.length,
                  itemBuilder: (_, i) {
                    final p = products[i];
                    final q = _cart[p.id] ?? 0;
                    return _BookCard(
                      product: p,
                      stock: stockOf(p),
                      stockLabel: oc.stockRuleOn ? 'Avail' : 'Stock',
                      qty: q,
                      step: _step(p),
                      rate: _rates[p.id] ?? _base(oc, p),
                      priceLabel: listObj.builtIn ? (retailNow && p.rp > 0 ? 'Retail' : 'WS') : listObj.name,
                      ctnRate: listObj.perCarton,
                      rateChanged: _rates.containsKey(p.id),
                      amount: q > 0 ? oc.buildItem(p, q, rate: _rates[p.id], base: _base(oc, p)).amount : 0,
                      schemeText: _schemeText(p, shops),
                      onQty: (v) => _setQty(p, v),
                      onRate: () => _editRate(p, oc),
                    );
                  },
                ),
        ),
        // ---------- bottom bar ----------
        Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          decoration: BoxDecoration(
            color: Theme.of(context).cardTheme.color,
            boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 18, offset: const Offset(0, -4))],
          ),
          child: SafeArea(
            top: false,
            child: Row(children: [
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: items.isEmpty ? null : () => _showCart(oc, inv, shops),
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Row(children: [
                      Badge(
                        isLabelVisible: items.isNotEmpty,
                        label: Text('${items.length}'),
                        child: const Icon(Icons.shopping_cart_rounded, color: AppColors.navy, size: 28),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                          Text(items.isEmpty ? 'Tap a product to add' : '${items.length} items · $pieces pcs · view list',
                              style: const TextStyle(color: AppColors.muted, fontSize: 12), overflow: TextOverflow.ellipsis),
                          TweenAnimationBuilder<double>(
                            tween: Tween(end: total),
                            duration: const Duration(milliseconds: 350),
                            builder: (_, v, __) => FittedBox(
                              child: Text(money(v), style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800, color: AppColors.navy)),
                            ),
                          ),
                        ]),
                      ),
                    ]),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14)),
                onPressed: _saving || items.isEmpty ? null : () => _submit(oc, inv, shops),
                icon: _saving
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.send_rounded),
                label: Text(widget.editOrder != null ? 'Update' : 'Book'),
              ),
            ]),
          ),
        ),
      ]),
    );
  }

  Widget _mini(String k, String v) => Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(k, style: const TextStyle(color: Colors.white60, fontSize: 11)),
          FittedBox(child: Text(v, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700))),
        ]),
      );


  Future<void> _editRate(Product p, OrderController oc) async {
    final base = _base(oc, p);
    final min = oc.minRate(p, base: base);
    final max = oc.maxRate(p, base: base);
    final current = _rates[p.id] ?? base;
    // wholesale is typed per CARTON, retail per piece
    final list = context.read<ShopController>().priceList(oc.listFor(channel: 'booking', shopId: _shopId, override: _pm));
    // carton lists type the rate per carton, retail per piece
    final f = list.perCarton && p.ctnPriced ? p.piecesPerCarton.toDouble() : 1.0;
    final unit = f > 1 ? ' per carton' : ' per piece';
    final v = await promptText(
      context,
      'Rate for ${p.name}$unit',
      hint: '${list.name} ${num3(base * f)} · allowed ${num3(min * f)} – ${max.isInfinite ? 'any' : num3(max * f)}',
      initial: num3(current * f).replaceAll(',', ''),
      number: true,
    );
    if (v == null || !mounted) return;
    final entered = double.tryParse(v.trim());
    if (entered == null || entered <= 0) {
      showSnack(context, 'Enter a valid rate', error: true);
      return;
    }
    final r = entered / f; // stored per piece
    if (r + 0.0005 / f < min) {
      showSnack(context, 'Lowest rate you can give is ${num3(min * f)}$unit (price ${num3(base * f)})', error: true);
      return;
    }
    if (r - 0.0005 / f > max) {
      showSnack(context, 'Highest rate you can give is ${num3(max * f)}$unit (price ${num3(base * f)})', error: true);
      return;
    }
    setState(() {
      if ((r - base).abs() < 0.0001) {
        _rates.remove(p.id);
      } else {
        _rates[p.id] = r;
      }
    });
  }
}

/// Booking catalog card: photo, stock & scheme tags, name, editable rate, qty stepper.
class _BookCard extends StatelessWidget {
  final Product product;
  final int stock;
  final String stockLabel;
  final int qty;
  final int step;
  final double rate;
  final bool rateChanged;
  final String priceLabel;
  final bool ctnRate; // wholesale shop → show rate per carton
  final double amount;
  final String schemeText; // '' = no scheme
  final ValueChanged<int> onQty;
  final VoidCallback onRate;
  const _BookCard({
    required this.product,
    required this.stock,
    this.stockLabel = 'Stock',
    required this.qty,
    required this.step,
    required this.rate,
    required this.rateChanged,
    this.priceLabel = 'WS',
    this.ctnRate = false,
    required this.amount,
    required this.schemeText,
    required this.onQty,
    required this.onRate,
  });

  @override
  Widget build(BuildContext context) {
    final p = product;
    final inCart = qty > 0;
    return Material(
      color: Theme.of(context).cardTheme.color ?? Colors.white,
      elevation: inCart ? 3 : 0.6,
      shadowColor: Colors.black26,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: inCart ? AppColors.green : Colors.transparent, width: 1.6),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => onQty(qty + step),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(
            child: Stack(fit: StackFit.expand, children: [
              ProductPhoto(imageId: p.imageId, name: p.name),
              Positioned(
                left: 6,
                top: 6,
                child: _pill(stock > 0 ? '$stockLabel ${p.packLabel(stock)}' : 'Out of stock', stock > 0 ? Colors.black54 : AppColors.red),
              ),
              if (schemeText.isNotEmpty)
                Positioned(left: 6, right: 6, bottom: 6, child: Align(alignment: Alignment.centerLeft, child: _pill(schemeText, AppColors.green))),
              if (inCart)
                Positioned(
                  right: 6,
                  top: 6,
                  child: _pill(p.packLabel(qty), AppColors.green),
                ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 7, 10, 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(
                height: 38,
                child: Text(p.name,
                    maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13, height: 1.25)),
              ),
              const SizedBox(height: 3),
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: onRate,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                  decoration: BoxDecoration(
                    color: (rateChanged ? AppColors.purple : AppColors.blue).withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Flexible(
                      child: Text(
                          rateChanged
                              ? 'Rate ${rateLabel(rate, ws: ctnRate, piecesPerCarton: product.piecesPerCarton)}'
                              : '$priceLabel ${rateLabel(rate, ws: ctnRate, piecesPerCarton: product.piecesPerCarton)}',
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 12, fontWeight: FontWeight.w700, color: rateChanged ? AppColors.purple : AppColors.navy)),
                    ),
                    const SizedBox(width: 3),
                    Icon(Icons.edit_rounded, size: 12, color: rateChanged ? AppColors.purple : AppColors.navy),
                  ]),
                ),
              ),
              const SizedBox(height: 5),
              SizedBox(
                height: 34,
                child: inCart
                    ? Row(children: [
                        _round(Icons.remove_rounded, () => onQty(qty - step)),
                        Expanded(
                          child: InkWell(
                            onTap: () async {
                              final v = await promptText(context, 'Quantity in pieces – ${p.name}', initial: '$qty', number: true);
                              if (v != null) onQty(int.tryParse(v.trim()) ?? qty);
                            },
                            child: Center(
                              child: FittedBox(
                                child: Text(num0(amount), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: AppColors.navy)),
                              ),
                            ),
                          ),
                        ),
                        _round(Icons.add_rounded, () => onQty(qty + step)),
                      ])
                    : Row(children: [
                        const Expanded(child: Text('Tap to add', style: TextStyle(fontSize: 12, color: AppColors.muted))),
                        const Icon(Icons.add_circle_rounded, color: AppColors.green, size: 28),
                      ]),
              ),
            ]),
          ),
        ]),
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
