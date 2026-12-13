import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/app_config.dart';
import '../../controllers/auth_controller.dart';
import '../../controllers/base_controller.dart';
import '../../controllers/inventory_controller.dart';
import '../../controllers/order_controller.dart';
import '../../controllers/permissions.dart';
import '../../controllers/shop_controller.dart';
import '../../controllers/user_controller.dart';
import '../../controllers/van_controller.dart';
import '../../models/base_model.dart';
import '../../models/order.dart';
import '../../models/product.dart';
import '../../models/user.dart';
import '../../models/van.dart';
import '../../services/bt_printer_service.dart';
import '../../services/pdf_service.dart';
import '../shell/shell_page.dart';
import '../widgets/common.dart';
import '../widgets/product_filter.dart';
import '../widgets/product_image.dart';
import 'counter_sale_view.dart';
import 'orders_view.dart';

Color _statusColor(String s) => switch (s) {
      VanStatus.open => AppColors.green,
      VanStatus.closing => AppColors.amber,
      _ => AppColors.teal,
    };

String _statusLabel(String s) => switch (s) {
      VanStatus.open => 'On road',
      VanStatus.closing => 'Closing submitted',
      _ => 'Closed',
    };

/// Van Sale: van salesman sees his van; office loads vans and approves closings.
class VanSaleView extends StatelessWidget {
  const VanSaleView({super.key});

  @override
  Widget build(BuildContext context) {
    final me = context.watch<AuthController>().user!;
    return me.role.isField ? const _MyVan() : const _VanOffice();
  }
}

// ======================================================================
// Van salesman
// ======================================================================
class _MyVan extends StatelessWidget {
  const _MyVan();

  @override
  Widget build(BuildContext context) {
    final vc = context.watch<VanController>();
    context.watch<OrderController>();
    final me = Session.userId;
    final open = vc.openTrip(me);
    final past = vc.visibleTrips.where((t) => t.status != VanStatus.open).take(15).toList();

    return ShellPage(
      title: 'My Van',
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
        if (open == null)
          AppCard(
            child: Column(children: const [
              Icon(Icons.local_shipping_outlined, size: 48, color: AppColors.muted),
              Gap(8),
              Text('Van not loaded yet', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              Text('Ask admin / store keeper to load your van', style: TextStyle(color: AppColors.muted)),
            ]),
          )
        else
          _TripCard(trip: open, salesmanView: true),
        if (past.isNotEmpty) ...[
          const SectionTitle('Previous days'),
          for (final t in past) Padding(padding: const EdgeInsets.only(bottom: 8), child: _TripTile(trip: t)),
        ],
      ]),
    );
  }
}

/// Big card for an open trip: numbers + Sell / Close day.
class _TripCard extends StatelessWidget {
  final VanTrip trip;
  final bool salesmanView;
  const _TripCard({required this.trip, this.salesmanView = false});

  @override
  Widget build(BuildContext context) {
    final vc = context.watch<VanController>();
    final sum = vc.summary(trip);
    final left = sum.lines.fold(0, (s, l) => s + l.shouldRemain);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      AppCard(
        gradient: AppColors.soft(_statusColor(trip.status)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Icon(Icons.local_shipping_rounded, color: Colors.white),
            const SizedBox(width: 8),
            Expanded(
              child: Text('${trip.label} · ${dateFmt(DateTime.tryParse(trip.day) ?? trip.createdAt)}',
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
            ),
            StatusChip(_statusLabel(trip.status), color: Colors.white),
          ]),
          const Gap(8),
          Text(money(sum.saleTotal), style: const TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w800)),
          Text('${sum.sales.length} bills today', style: const TextStyle(color: Colors.white70)),
          const Gap(10),
          Row(children: [
            _mini('Cash with me', money(sum.cash)),
            _mini('Bank', money(sum.bank)),
            _mini('Udhaar', money(sum.credit)),
          ]),
        ]),
      ),
      if (salesmanView && trip.status == VanStatus.open) ...[
        const Gap(),
        Row(children: [
          Expanded(
            child: FilledButton.icon(
              style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 16)),
              icon: const Icon(Icons.point_of_sale_rounded),
              label: const Text('Sell'),
              onPressed: left <= 0
                  ? null
                  : () => Navigator.push(context, MaterialPageRoute(builder: (_) => CounterSaleView(vanTripId: trip.id))),
            ),
          ),
          const Gap(),
          Expanded(
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 16)),
              icon: const Icon(Icons.assignment_turned_in_rounded),
              label: const Text('Close day'),
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => _ClosingView(tripId: trip.id))),
            ),
          ),
        ]),
      ],
      const SectionTitle('Stock in van'),
      _StockTable(sum: sum),
      if (sum.sales.isNotEmpty) ...[
        const SectionTitle('Bills'),
        for (final o in sum.sales.take(50)) _SaleTile(o: o),
      ],
    ]);
  }

  Widget _mini(String k, String v) => Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(v, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
          Text(k, style: const TextStyle(color: Colors.white70, fontSize: 11)),
        ]),
      );
}

class _StockTable extends StatelessWidget {
  final VanSummary sum;
  const _StockTable({required this.sum});

  @override
  Widget build(BuildContext context) {
    if (sum.lines.isEmpty) return const AppCard(child: Text('Nothing loaded'));
    final counted = sum.trip.status != VanStatus.open;
    return AppCard(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Column(children: [
        Row(children: [
          const Expanded(flex: 3, child: Text('Product', style: TextStyle(fontSize: 11, color: AppColors.muted))),
          _h('Loaded'),
          _h('Sold'),
          _h(counted ? 'Back' : 'Left'),
          if (counted) _h('Short'),
        ]),
        const Divider(),
        for (final l in sum.lines)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(children: [
              Expanded(
                flex: 3,
                child: Text(l.product.name, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13), overflow: TextOverflow.ellipsis),
              ),
              _c(l.product.packLabel(l.loaded)),
              _c(l.product.packLabel(l.sold)),
              _c(l.product.packLabel(counted ? (l.returned ?? 0) : l.shouldRemain)),
              if (counted)
                _c(l.short == 0 ? '-' : (l.short > 0 ? l.product.packLabel(l.short) : '+${l.product.packLabel(-l.short)}'),
                    color: l.short > 0 ? AppColors.red : (l.short < 0 ? AppColors.green : null)),
            ]),
          ),
      ]),
    );
  }

  Widget _h(String t) => Expanded(flex: 2, child: Text(t, textAlign: TextAlign.right, style: const TextStyle(fontSize: 11, color: AppColors.muted)));
  Widget _c(String t, {Color? color}) =>
      Expanded(flex: 2, child: Text(t, textAlign: TextAlign.right, style: TextStyle(fontSize: 12, color: color)));
}

class _SaleTile extends StatelessWidget {
  final SaleOrder o;
  const _SaleTile({required this.o});

  @override
  Widget build(BuildContext context) {
    final shops = context.watch<ShopController>();
    final name = o.customerName.isNotEmpty ? o.customerName : shops.shopName(o.shopId);
    final udhaar = o.net - o.paidNow;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: AppCard(
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => OrderDetailView(orderId: o.id))),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${o.invoiceLabel} · $name', style: const TextStyle(fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis),
              Text(
                  udhaar > 0.5
                      ? 'Paid ${money(o.paidNow)} · udhaar ${money(udhaar)}'
                      : (o.vanCash ? 'Cash' : 'Bank'),
                  style: const TextStyle(fontSize: 12, color: AppColors.muted)),
            ]),
          ),
          Text(money(o.net), style: const TextStyle(fontWeight: FontWeight.w700)),
        ]),
      ),
    );
  }
}

class _TripTile extends StatelessWidget {
  final VanTrip trip;
  final bool showName;
  const _TripTile({required this.trip, this.showName = false});

  @override
  Widget build(BuildContext context) {
    final vc = context.watch<VanController>();
    final users = context.watch<UserController>();
    final sum = vc.summary(trip);
    return AppCard(
      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => VanTripDetailView(tripId: trip.id))),
      child: Row(children: [
        Avatar(showName ? (users.byId(trip.userId)?.initials ?? '?') : 'V', color: _statusColor(trip.status), size: 38),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(showName ? users.nameOf(trip.userId) : trip.label, style: const TextStyle(fontWeight: FontWeight.w700)),
            Text('${showName ? '${trip.label} · ' : ''}${dateFmt(DateTime.tryParse(trip.day) ?? trip.createdAt)} · ${sum.sales.length} bills',
                style: const TextStyle(fontSize: 12, color: AppColors.muted)),
          ]),
        ),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(money(sum.saleTotal), style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          StatusChip(_statusLabel(trip.status), color: _statusColor(trip.status)),
        ]),
      ]),
    );
  }
}

// ======================================================================
// Evening closing (van salesman)
// ======================================================================
class _ClosingView extends StatefulWidget {
  final String tripId;
  const _ClosingView({required this.tripId});

  @override
  State<_ClosingView> createState() => _ClosingViewState();
}

class _ClosingViewState extends State<_ClosingView> {
  final Map<String, int> _back = {};
  final _cash = TextEditingController();
  bool _init = false;
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final vc = context.watch<VanController>();
    final t = vc.trip(widget.tripId);
    if (t == null) return const Scaffold(body: EmptyState(icon: Icons.error_outline, text: 'Trip not found'));
    final sum = vc.summary(t);
    if (!_init) {
      for (final l in sum.lines) {
        _back[l.product.id] = l.shouldRemain < 0 ? 0 : l.shouldRemain;
      }
      _cash.text = sum.cash.toStringAsFixed(0);
      _init = true;
    }
    final shortVal = sum.lines.fold(0.0, (s, l) {
      final d = l.shouldRemain - (_back[l.product.id] ?? 0);
      return s + (d > 0 ? d * l.product.tp : 0);
    });
    final cashDiff = sum.cash - (double.tryParse(_cash.text) ?? 0);

    return Scaffold(
      appBar: AppBar(title: Text('Close day · ${t.label}')),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 100), children: [
        const Text('Count what is left in the van. Change only if it is different.', style: TextStyle(color: AppColors.muted)),
        const Gap(8),
        for (final l in sum.lines)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: AppCard(
              padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
              child: Row(children: [
                ProductThumb(imageId: l.product.imageId, name: l.product.name, size: 40),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(l.product.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                    Text('Loaded ${l.product.packLabel(l.loaded)} · sold ${l.product.packLabel(l.sold)} · should be ${l.product.packLabel(l.shouldRemain)}',
                        style: const TextStyle(fontSize: 11, color: AppColors.muted)),
                  ]),
                ),
                InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () async {
                    final v = await askPieces(context, l.product, initial: _back[l.product.id] ?? 0, title: 'Left in van');
                    if (v != null) setState(() => _back[l.product.id] = v);
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      border: Border.all(
                          color: (_back[l.product.id] ?? 0) == l.shouldRemain ? AppColors.green : AppColors.red),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(l.product.packLabel(_back[l.product.id] ?? 0), style: const TextStyle(fontWeight: FontWeight.w700)),
                  ),
                ),
              ]),
            ),
          ),
        const SectionTitle('Money'),
        AppCard(
          child: Column(children: [
            KV('Total sale', money(sum.saleTotal)),
            KV('Bank (already in bank)', money(sum.bank)),
            KV('Udhaar (on shop khata)', money(sum.credit)),
            KV('Cash you should have', money(sum.cash), bold: true),
            const Gap(8),
            NumField(_cash, 'Cash you are handing over', onChanged: (_) => setState(() {})),
            if (cashDiff.abs() > 0.5)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(cashDiff > 0 ? 'Cash short ${money(cashDiff)}' : 'Cash excess ${money(-cashDiff)}',
                    style: TextStyle(color: cashDiff > 0 ? AppColors.red : AppColors.green, fontWeight: FontWeight.w600)),
              ),
            if (shortVal > 0.5)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('Stock short worth about ${money(shortVal)}',
                    style: const TextStyle(color: AppColors.red, fontWeight: FontWeight.w600)),
              ),
          ]),
        ),
      ]),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: FilledButton.icon(
            style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
            icon: const Icon(Icons.send_rounded),
            label: const Text('Submit closing for approval'),
            onPressed: _busy
                ? null
                : () async {
                    final ok = await confirmDialog(context, 'Submit closing?',
                        'After this you cannot sell from this van until admin approves or reopens it.');
                    if (!ok || !context.mounted) return;
                    setState(() => _busy = true);
                    final err = await vc.submitClosing(t, Map.of(_back), double.tryParse(_cash.text) ?? 0);
                    if (!context.mounted) return;
                    setState(() => _busy = false);
                    if (handleResult(context, err, success: 'Closing submitted – hand over cash & stock')) Navigator.pop(context);
                  },
          ),
        ),
      ),
    );
  }
}

/// Carton / box / piece entry → pieces.
Future<int?> askPieces(BuildContext context, Product p, {int initial = 0, String title = 'Quantity'}) async {
  var left = initial < 0 ? 0 : initial;
  final ctn = TextEditingController(), box = TextEditingController(), pcs = TextEditingController();
  if (p.piecesPerCarton > 1) {
    ctn.text = '${left ~/ p.piecesPerCarton}';
    left %= p.piecesPerCarton;
  }
  if (p.piecesPerBox > 1) {
    box.text = '${left ~/ p.piecesPerBox}';
    left %= p.piecesPerBox;
  }
  pcs.text = '$left';
  int total() => p.toPieces(
      cartons: p.piecesPerCarton > 1 ? int.tryParse(ctn.text) ?? 0 : 0,
      boxes: p.piecesPerBox > 1 ? int.tryParse(box.text) ?? 0 : 0,
      pieces: int.tryParse(pcs.text) ?? 0);
  return showDialog<int>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => AlertDialog(
        title: Text('$title · ${p.name}'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            if (p.piecesPerCarton > 1) ...[
              Expanded(child: NumField(ctn, 'Ctn', decimal: false, onChanged: (_) => set(() {}))),
              const SizedBox(width: 8),
            ],
            if (p.piecesPerBox > 1) ...[
              Expanded(child: NumField(box, 'Box', decimal: false, onChanged: (_) => set(() {}))),
              const SizedBox(width: 8),
            ],
            Expanded(child: NumField(pcs, 'Pcs', decimal: false, onChanged: (_) => set(() {}))),
          ]),
          const Gap(8),
          Text('= ${total()} pieces', style: const TextStyle(color: AppColors.muted)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, total()), child: const Text('OK')),
        ],
      ),
    ),
  );
}

// ======================================================================
// Office: load vans, approve closings
// ======================================================================
class _VanOffice extends StatelessWidget {
  const _VanOffice();

  @override
  Widget build(BuildContext context) {
    final vc = context.watch<VanController>();
    final auth = context.watch<AuthController>();
    final trips = vc.visibleTrips;
    final tabs = [
      (VanStatus.closing, 'To approve'),
      (VanStatus.open, 'On road'),
      (VanStatus.closed, 'Closed'),
    ];
    return DefaultTabController(
      length: tabs.length,
      child: ShellPage(
        title: 'Van Sale',
        fab: auth.can(Scr.vanSale, PermAction.add)
            ? FloatingActionButton.extended(
                onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const VanLoadView())),
                icon: const Icon(Icons.upload_rounded),
                label: const Text('Load van'),
              )
            : null,
        bottom: TabBar(tabs: [for (final t in tabs) Tab(text: '${t.$2} (${trips.where((x) => x.status == t.$1).length})')]),
        body: TabBarView(children: [
          for (final t in tabs)
            Builder(builder: (context) {
              final list = trips.where((x) => x.status == t.$1).toList();
              if (list.isEmpty) {
                return EmptyState(
                  icon: Icons.local_shipping_outlined,
                  text: t.$1 == VanStatus.open ? 'No van on road' : 'Nothing here',
                  sub: t.$1 == VanStatus.open ? 'Tap "Load van" to load a van salesman' : null,
                );
              }
              return ListView.separated(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
                itemCount: list.length,
                separatorBuilder: (_, __) => const SizedBox(height: 10),
                itemBuilder: (_, i) => _TripTile(trip: list[i], showName: true),
              );
            }),
        ]),
      ),
    );
  }
}

/// Morning load: pick van salesman, pick products & quantity.
class VanLoadView extends StatefulWidget {
  final String? userId;
  const VanLoadView({super.key, this.userId});

  @override
  State<VanLoadView> createState() => _VanLoadViewState();
}

class _VanLoadViewState extends State<VanLoadView> {
  String? _user;
  final Map<String, int> _qty = {};
  String _q = '';
  ProductFilter _filter = ProductFilter(inStock: true);
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _user = widget.userId;
  }

  @override
  Widget build(BuildContext context) {
    final inv = context.watch<InventoryController>();
    final users = context.watch<UserController>();
    final vc = context.watch<VanController>();
    final vans = users.users.where((u) => u.active && u.role == UserRole.vanSalesman).toList();
    final products = _filter.apply(context, inv.activeProducts, q: _q, stockOf: (p) => inv.warehouseQty(p.id));
    final lines = _qty.entries.where((e) => e.value > 0).length;
    final open = _user == null ? null : vc.openTrip(_user!);

    return Scaffold(
      appBar: AppBar(title: const Text('Load Van')),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Column(children: [
            DropdownButtonFormField<String>(
              initialValue: _user,
              decoration: const InputDecoration(labelText: 'Van salesman', prefixIcon: Icon(Icons.local_shipping_rounded)),
              items: [for (final u in vans) DropdownMenuItem(value: u.id, child: Text(u.name))],
              onChanged: (v) => setState(() => _user = v),
            ),
            if (vans.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text('No van salesman yet – add a user with role "Van Salesman" in Users',
                    style: TextStyle(color: AppColors.red, fontSize: 12)),
              ),
            if (open != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('${open.label} is on road – this load is added to it',
                    style: const TextStyle(color: AppColors.blue, fontSize: 12)),
              ),
            const Gap(8),
            Row(children: [
              Expanded(child: SearchField(hint: 'Search product', onChanged: (v) => setState(() => _q = v))),
              const SizedBox(width: 6),
              FilterButton(filter: _filter, onChanged: (f) => setState(() => _filter = f)),
            ]),
            FilterChipsRow(filter: _filter, onChanged: (f) => setState(() => _filter = f)),
          ]),
        ),
        Expanded(
          child: products.isEmpty
              ? const EmptyState(icon: Icons.inventory_2_outlined, text: 'No product found')
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  itemCount: products.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (_, i) {
                    final p = products[i];
                    final q = _qty[p.id] ?? 0;
                    return AppCard(
                      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
                      onTap: () async {
                        final v = await askPieces(context, p, initial: q, title: 'Load');
                        if (v != null) setState(() => _qty[p.id] = v);
                      },
                      child: Row(children: [
                        ProductThumb(imageId: p.imageId, name: p.name, size: 40),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(p.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                            Text('${inv.companyName(p.companyId)} · warehouse ${p.packLabel(inv.warehouseQty(p.id))}',
                                style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                          ]),
                        ),
                        q > 0
                            ? Chip(label: Text(p.packLabel(q)), backgroundColor: AppColors.green.withValues(alpha: 0.15))
                            : const Icon(Icons.add_circle_outline_rounded, color: AppColors.blue),
                      ]),
                    );
                  },
                ),
        ),
      ]),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: FilledButton.icon(
            style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
            icon: const Icon(Icons.upload_rounded),
            label: Text(lines == 0 ? 'Pick products to load' : 'Load $lines product${lines == 1 ? '' : 's'} on van'),
            onPressed: _busy || lines == 0 || _user == null
                ? null
                : () async {
                    setState(() => _busy = true);
                    final err = await vc.load(_user!, Map.of(_qty));
                    if (!context.mounted) return;
                    setState(() => _busy = false);
                    if (handleResult(context, err, success: 'Van loaded')) Navigator.pop(context);
                  },
          ),
        ),
      ),
    );
  }
}

/// One trip: stock table, bills, money, print, and office actions (add load / approve / reopen).
class VanTripDetailView extends StatelessWidget {
  final String tripId;
  const VanTripDetailView({super.key, required this.tripId});

  PrintDoc _doc(VanSummary sum, UserController users) {
    final t = sum.trip;
    final counted = t.status != VanStatus.open;
    return PrintDoc(
      title: 'VAN CLOSING',
      number: t.label,
      date: t.submittedAt ?? DateTime.now(),
      partyLines: [
        'Van salesman: ${users.nameOf(t.userId)}',
        'Day: ${t.day}',
        'Status: ${_statusLabel(t.status)}',
      ],
      headers: ['Product', 'Loaded', 'Sold', counted ? 'Returned' : 'Left', 'Short'],
      rows: [
        for (final l in sum.lines)
          [
            l.product.name,
            l.product.packLabel(l.loaded),
            l.product.packLabel(l.sold),
            l.product.packLabel(counted ? (l.returned ?? 0) : l.shouldRemain),
            l.short == 0 ? '-' : (l.short > 0 ? l.product.packLabel(l.short) : '+${l.product.packLabel(-l.short)}'),
          ],
      ],
      totals: [
        MapEntry('Bills', '${sum.sales.length}'),
        MapEntry('Total sale', money(sum.saleTotal)),
        MapEntry('Bank', money(sum.bank)),
        MapEntry('Udhaar', money(sum.credit)),
        MapEntry('Cash expected', money(sum.cash)),
        if (counted) MapEntry('Cash handed', money(t.cashHanded)),
        if (t.status == VanStatus.closed) MapEntry('Cash received', money(t.cashReceived)),
        if (t.status == VanStatus.closed && (sum.cash - t.cashReceived).abs() > 0.5)
          MapEntry(sum.cash > t.cashReceived ? 'Cash short' : 'Cash excess', money((sum.cash - t.cashReceived).abs())),
        if (sum.shortPieces > 0) MapEntry('Stock short (cost)', money(sum.shortValue)),
      ],
      serial: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    final vc = context.watch<VanController>();
    final users = context.watch<UserController>();
    final auth = context.watch<AuthController>();
    context.watch<OrderController>();
    final t = vc.trip(tripId);
    if (t == null) return const Scaffold(body: EmptyState(icon: Icons.error_outline, text: 'Trip not found'));
    final sum = vc.summary(t);
    final office = !auth.user!.role.isField;
    final canApprove = office && auth.can(Scr.vanSale, PermAction.approve) && t.status == VanStatus.closing;

    return Scaffold(
      appBar: AppBar(title: Text('${t.label} · ${users.nameOf(t.userId)}'), actions: [
        PrintMenu(
          onShare: () => PdfService.instance.share(_doc(sum, users), 'van_${t.label}.pdf'),
          onPrint: () => PdfService.instance.printDoc(_doc(sum, users)),
          onBluetooth: () async {
            final err = await BtPrinterService.instance.printDoc(_doc(sum, users));
            if (context.mounted) handleResult(context, err, success: 'Sent to printer');
          },
        ),
      ]),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 100), children: [
        _TripCard(trip: t, salesmanView: !office),
        if (t.status != VanStatus.open) ...[
          const SectionTitle('Closing'),
          AppCard(
            child: Column(children: [
              KV('Cash expected', money(sum.cash), bold: true),
              KV('Cash handed by salesman', money(t.cashHanded)),
              if (t.status == VanStatus.closed) KV('Cash received (counted)', money(t.cashReceived)),
              if (sum.shortPieces > 0) KV('Stock short (cost value)', money(sum.shortValue), color: AppColors.red),
              if (t.note.isNotEmpty) KV('Note', t.note),
            ]),
          ),
        ],
        if (office && t.status == VanStatus.open && auth.can(Scr.vanSale, PermAction.add)) ...[
          const Gap(),
          OutlinedButton.icon(
            icon: const Icon(Icons.add_rounded),
            label: const Text('Add more stock to this van'),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => VanLoadView(userId: t.userId))),
          ),
        ],
      ]),
      bottomNavigationBar: !canApprove
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () async {
                        final err = await vc.reopen(t);
                        if (context.mounted) handleResult(context, err, success: 'Sent back to salesman');
                      },
                      child: const Text('Send back'),
                    ),
                  ),
                  const Gap(),
                  Expanded(
                    flex: 2,
                    child: FilledButton.icon(
                      icon: const Icon(Icons.verified_rounded),
                      label: const Text('Approve closing'),
                      onPressed: () => _approve(context, vc, t, sum),
                    ),
                  ),
                ]),
              ),
            ),
    );
  }

  Future<void> _approve(BuildContext context, VanController vc, VanTrip t, VanSummary sum) async {
    final cash = TextEditingController(text: t.cashHanded.toStringAsFixed(0));
    final note = TextEditingController();
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => StatefulBuilder(builder: (c, set) {
        final diff = sum.cash - (double.tryParse(cash.text) ?? 0);
        return Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(c).viewInsets.bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Approve ${t.label}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const Gap(8),
            KV('Cash expected', money(sum.cash), bold: true),
            const Gap(8),
            NumField(cash, 'Cash counted (${AppConfig.currency})', onChanged: (_) => set(() {})),
            if (diff.abs() > 0.5)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(diff > 0 ? 'Short ${money(diff)} – stays on salesman account' : 'Excess ${money(-diff)}',
                    style: TextStyle(color: diff > 0 ? AppColors.red : AppColors.green, fontWeight: FontWeight.w600)),
              ),
            const Gap(8),
            TextField(controller: note, decoration: const InputDecoration(labelText: 'Note (optional)')),
            const Gap(8),
            const Text('Returned stock goes back to the warehouse. Stock short / excess is booked as adjustment.',
                style: TextStyle(fontSize: 12, color: AppColors.muted)),
            const Gap(14),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Approve')),
          ]),
        );
      }),
    );
    if (ok != true || !context.mounted) return;
    final err = await vc.approveClosing(t, double.tryParse(cash.text) ?? 0, note: note.text.trim());
    if (context.mounted) handleResult(context, err, success: 'Van closed – stock back in warehouse');
  }
}
