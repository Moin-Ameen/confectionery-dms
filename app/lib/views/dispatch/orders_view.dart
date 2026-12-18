import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/app_config.dart';
import '../../controllers/auth_controller.dart';
import '../../controllers/inventory_controller.dart';
import '../../controllers/order_controller.dart';
import '../../controllers/permissions.dart';
import '../../controllers/shop_controller.dart';
import '../../controllers/user_controller.dart';
import '../../models/order.dart';
import '../../models/user.dart';
import '../booking/book_order_view.dart';
import '../shell/shell_page.dart';
import '../widgets/common.dart';
import '../widgets/product_image.dart';
import 'invoice_sheet.dart';
import 'order_docs.dart';
import 'order_timeline.dart';

class OrdersView extends StatefulWidget {
  const OrdersView({super.key});

  @override
  State<OrdersView> createState() => _OrdersViewState();
}

class _OrdersViewState extends State<OrdersView> {
  static const _tabs = [
    (OrderStatus.pending, 'Pending'),
    (OrderStatus.approved, 'Approved'),
    (OrderStatus.invoiced, 'Invoiced'),
    (OrderStatus.dispatched, 'On van'),
    (OrderStatus.delivered, 'Delivered'),
    ('closed', 'Rejected / returned'),
  ];

  String? _booker; // admin filter: one booker's orders

  @override
  Widget build(BuildContext context) {
    final oc = context.watch<OrderController>();
    final auth = context.watch<AuthController>();
    final users = context.watch<UserController>();
    final all = oc.visibleOrders;
    final isAdmin = auth.user!.role.isAdminLevel;
    final bookerIds = <String>{for (final o in all) if (o.bookerId.isNotEmpty) o.bookerId}.toList()
      ..sort((a, b) => users.nameOf(a).compareTo(users.nameOf(b)));
    final orders = _booker == null ? all : all.where((o) => o.bookerId == _booker).toList();
    List<SaleOrder> of(String s) {
      if (s == 'closed') {
        return orders.where((o) => o.status == OrderStatus.rejected || o.status == OrderStatus.cancelled).toList();
      }
      if (s == OrderStatus.dispatched) {
        return orders.where((o) => o.status == OrderStatus.dispatched || o.status == OrderStatus.loaded).toList();
      }
      return orders.where((o) => o.status == s).toList();
    }

    final canApprove = auth.can(Scr.orders, PermAction.approve);
    final canInvoice = canApprove || auth.can(Scr.loadSheets, PermAction.add);
    final who = _booker == null ? '' : ' of ${users.nameOf(_booker!)}';

    Widget? header(String status, List<SaleOrder> list) {
      if (list.isEmpty) return null;
      if (status == OrderStatus.pending && canApprove) {
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (canInvoice)
            FilledButton.icon(
              icon: const Icon(Icons.bolt_rounded),
              label: Text('Approve + Invoice all (${list.length})'),
              onPressed: () async {
                final ok = await confirmDialog(context, 'Approve + Invoice',
                    'Approve all ${list.length} pending orders$who and make their invoices in one go? Orders over the credit limit are skipped.');
                if (!ok) return;
                final ids = list.map((o) => o.id).toSet();
                final (done, skipped) = await oc.approveAll(list);
                if (!context.mounted) return;
                if (skipped > 0) showSnack(context, '$skipped skipped (credit limit / stock / rate) – open them to see why');
                final approved = oc.byStatus(OrderStatus.approved).where((o) => ids.contains(o.id)).toList();
                if (done > 0 && approved.isNotEmpty) await showMakeInvoiceSheet(context, approved);
              },
            ),
          if (canInvoice) const Gap(8),
          OutlinedButton.icon(
            icon: const Icon(Icons.done_all_rounded),
            label: Text('Approve only (${list.length})'),
            onPressed: () async {
              final ok = await confirmDialog(context, 'Approve all',
                  'Approve all ${list.length} pending orders$who? Orders over the credit limit are skipped (approve them one by one).');
              if (!ok) return;
              final (done, skipped) = await oc.approveAll(list);
              if (context.mounted) {
                showSnack(context, '$done approved${skipped > 0 ? ' · $skipped skipped (credit limit / stock / rate)' : ''}');
              }
            },
          ),
        ]);
      }
      if (status == OrderStatus.approved && canInvoice) {
        return FilledButton.icon(
          icon: const Icon(Icons.receipt_long_rounded),
          label: Text('Make invoices for all (${list.length})'),
          onPressed: () => showMakeInvoiceSheet(context, list),
        );
      }
      return null;
    }

    final tabsView = TabBarView(children: [
      for (final t in _tabs) _OrderList(list: of(t.$1), header: header(t.$1, of(t.$1))),
    ]);

    return DefaultTabController(
      length: _tabs.length,
      child: ShellPage(
        title: 'Orders & Approval',
        bottom: TabBar(
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          tabs: [for (final t in _tabs) Tab(text: '${t.$2} (${of(t.$1).length})')],
        ),
        body: !isAdmin || bookerIds.length < 2
            ? tabsView
            : Column(children: [
                SizedBox(
                  height: 52,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                            label: const Text('All bookers'),
                            selected: _booker == null,
                            onSelected: (_) => setState(() => _booker = null)),
                      ),
                      for (final b in bookerIds)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            label: Text(
                                '${users.nameOf(b)} (${all.where((o) => o.bookerId == b && (o.status == OrderStatus.pending || o.status == OrderStatus.approved)).length})'),
                            selected: _booker == b,
                            onSelected: (_) => setState(() => _booker = b),
                          ),
                        ),
                    ],
                  ),
                ),
                Expanded(child: tabsView),
              ]),
      ),
    );
  }
}

class _OrderList extends StatelessWidget {
  final List<SaleOrder> list;
  final Widget? header;
  const _OrderList({required this.list, this.header});

  @override
  Widget build(BuildContext context) {
    if (list.isEmpty) return const EmptyState(icon: Icons.receipt_long_outlined, text: 'No orders here');
    final extra = header == null ? 0 : 1;
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      itemCount: list.length + extra,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (_, i) {
        if (header != null && i == 0) return header!;
        return OrderCard(order: list[i - extra]).entrance(i);
      },
    );
  }
}

class OrderCard extends StatelessWidget {
  final SaleOrder order;
  final VoidCallback? onTap;
  const OrderCard({super.key, required this.order, this.onTap});

  @override
  Widget build(BuildContext context) {
    final shops = context.watch<ShopController>();
    final users = context.watch<UserController>();
    final o = order;
    return AppCard(
      onTap: onTap ?? () => Navigator.push(context, MaterialPageRoute(builder: (_) => OrderDetailView(orderId: o.id))),
      child: Column(children: [
        Row(children: [
          Text('#${o.no}', style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy)),
          const SizedBox(width: 10),
          Expanded(child: Text(shops.shopName(o.shopId), style: const TextStyle(fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis)),
          StatusChip(o.status),
        ]),
        const Gap(6),
        Row(children: [
          Expanded(
            child: Text(
              '${dateTimeFmt(o.date)} · ${users.nameOf(o.bookerId)} · ${o.items.length} items',
              style: const TextStyle(fontSize: 12, color: AppColors.muted),
            ),
          ),
          Text(money(o.net), style: const TextStyle(fontWeight: FontWeight.w700)),
        ]),
        if (o.creditHold || o.creditOverridden || o.editLog.isNotEmpty || o.rateChanged) ...[
          const Gap(6),
          Align(
            alignment: Alignment.centerLeft,
            child: Wrap(spacing: 6, runSpacing: 4, children: [
              if (o.creditHold) const StatusChip('credit limit – override needed', color: AppColors.red),
              if (o.creditOverridden) const StatusChip('limit overridden', color: AppColors.purple),
              if (o.rateChanged) const StatusChip('rate changed', color: AppColors.purple),
              if (o.editLog.isNotEmpty) const StatusChip('returned at delivery', color: AppColors.amber),
            ]),
          ),
        ],
      ]),
    );
  }
}

class OrderDetailView extends StatelessWidget {
  final String orderId;
  const OrderDetailView({super.key, required this.orderId});

  @override
  Widget build(BuildContext context) {
    final oc = context.watch<OrderController>();
    final inv = context.watch<InventoryController>();
    final shops = context.watch<ShopController>();
    final users = context.watch<UserController>();
    final auth = context.watch<AuthController>();
    final o = oc.byId(orderId);
    if (o == null) return const Scaffold(body: EmptyState(text: 'Order not found'));
    final cc = shops.creditCheck(o.shopId, o.status == OrderStatus.pending ? o.net : 0);
    final ctnShop = shops.ctnRates(o.shopId); // wholesale shop → carton rates
    final canApprove = auth.can(Scr.orders, PermAction.approve) && o.status == OrderStatus.pending;
    final me = auth.user!;
    final canEdit = o.status == OrderStatus.pending &&
        auth.can(Scr.orders, PermAction.edit) &&
        (me.role != UserRole.booker || o.bookerId == me.id);

    return Scaffold(
      appBar: AppBar(title: Text('Order #${o.no}'), actions: [
        PrintMenu(
          onShare: () => shareOrder(context, o),
          onPrint: () => printOrder(context, o),
          onBluetooth: () => btPrintOrder(context, o),
        ),
      ]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        AppCard(
          gradient: AppColors.primaryGradient,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(
                child: Text(shops.shopName(o.shopId),
                    style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
              ),
              StatusChip(o.status, color: Colors.white),
            ]),
            const Gap(6),
            Text('Booked ${dateTimeFmt(o.date)} by ${users.nameOf(o.bookerId)}', style: const TextStyle(color: Colors.white70, fontSize: 12)),
            if (o.salesmanId.isNotEmpty)
              Text('Salesman: ${users.nameOf(o.salesmanId)}', style: const TextStyle(color: Colors.white70, fontSize: 12)),
            if (o.invoicedAt != null)
              Text('Invoice ${o.invoiceLabel} · ${dateTimeFmt(o.invoicedAt!)}', style: const TextStyle(color: Colors.white70, fontSize: 12)),
            if (o.lat != null)
              Text('GPS: ${o.lat!.toStringAsFixed(5)}, ${o.lng!.toStringAsFixed(5)}', style: const TextStyle(color: Colors.white70, fontSize: 12)),
            const Gap(12),
            Text(money(o.net), style: const TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w800)),
          ]),
        ).entrance(0),
        if (o.status == OrderStatus.pending) ...[
          const Gap(),
          AppCard(
            color: cc.exceeds ? AppColors.red.withValues(alpha: 0.08) : null,
            child: Column(children: [
              KV('Shop outstanding', money(cc.outstanding)),
              KV('Credit limit', cc.hasLimit ? money(cc.limit) : 'No limit'),
              KV('After this order', money(cc.afterOrder), bold: true, color: cc.exceeds ? AppColors.red : null),
              if (cc.exceeds)
                const Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: Text('Credit limit crossed – approving will be recorded as an admin override.',
                      style: TextStyle(color: AppColors.red, fontSize: 12)),
                ),
            ]),
          ).entrance(1),
        ],
        SectionTitle(o.invoiceNo > 0 ? 'Invoice tracking · ${o.invoiceLabel}' : 'Order tracking'),
        OrderTimeline(order: o),
        const SectionTitle('Items'),
        for (final i in o.items)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: AppCard(
              child: Row(children: [
                ProductThumb(imageId: inv.product(i.productId)?.imageId ?? '', name: inv.productName(i.productId), size: 42),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(inv.productName(i.productId), style: const TextStyle(fontWeight: FontWeight.w600)),
                    Text(
                      '${inv.product(i.productId)?.packLabel(i.qty) ?? i.qty}'
                      '${i.freeQty > 0 ? ' + ${i.freeQty} free' : ''} @ ${_rl(inv, ctnShop, i, i.rate)}'
                      '${i.discountPct > 0 ? ' · ${num2(i.discountPct)}% off' : ''}',
                      style: const TextStyle(fontSize: 12, color: AppColors.muted),
                    ),
                    if (i.rateChanged)
                      Text(
                        i.rate < i.listRate
                            ? 'Price ${_rl(inv, ctnShop, i, i.listRate)} − discount ${_rl(inv, ctnShop, i, i.listRate - i.rate)} = ${_rl(inv, ctnShop, i, i.rate)} '
                                '(saved ${num0((i.listRate - i.rate) * i.qty)})'
                            : 'Price ${_rl(inv, ctnShop, i, i.listRate)} + ${_rl(inv, ctnShop, i, i.rate - i.listRate)} = ${_rl(inv, ctnShop, i, i.rate)} (above price)',
                        style: const TextStyle(fontSize: 12, color: AppColors.purple, fontWeight: FontWeight.w600),
                      ),
                  ]),
                ),
                Text(num0(i.amount), style: const TextStyle(fontWeight: FontWeight.w700)),
              ]),
            ),
          ),
        AppCard(
          child: Column(children: [
            KV('Gross', money(o.gross)),
            if (o.itemDiscount > 0) KV('Scheme discount', '- ${money(o.itemDiscount)}'),
            if (o.extraDiscount > 0) KV('Extra discount', '- ${money(o.extraDiscount)}'),
            KV('Net amount', money(o.net), bold: true),
          ]),
        ),
        if (o.notes.isNotEmpty) ...[const SectionTitle('Notes'), AppCard(child: Text(o.notes))],
        if (o.editLog.isNotEmpty) ...[
          const SectionTitle('Returned at delivery (invoice edited)'),
          for (final e in o.editLog)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.edit_note_rounded, color: AppColors.amber),
              title: Text(e.text, style: const TextStyle(fontSize: 13)),
              subtitle: Text('${users.nameOf(e.userId)} · ${dateTimeFmt(e.time)}'),
            ),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('Originally booked items', style: TextStyle(fontSize: 14)),
            children: [
              for (final b in o.bookedItems)
                ListTile(
                  dense: true,
                  title: Text(inv.productName(b.productId)),
                  trailing: Text('${b.qty} pcs · ${num0(b.amount)}'),
                ),
            ],
          ),
        ],
        const Gap(20),
        if (auth.can(Scr.orders, PermAction.approve) &&
            o.status != OrderStatus.rejected &&
            o.status != OrderStatus.cancelled &&
            o.status != OrderStatus.pending) ...[
          OutlinedButton.icon(
            icon: const Icon(Icons.price_change_rounded),
            label: Text(o.isInvoiced ? 'Edit invoice rates' : 'Edit rates'),
            onPressed: () => _editRates(context, o),
          ),
          const Gap(8),
        ],
        if (o.status == OrderStatus.approved && (auth.can(Scr.orders, PermAction.approve) || auth.can(Scr.loadSheets, PermAction.add)))
          FilledButton.icon(
            icon: const Icon(Icons.receipt_long_rounded),
            label: const Text('Make invoice'),
            onPressed: () => showMakeInvoiceSheet(context, [o]),
          ),
        if (o.status == OrderStatus.invoiced)
          const AppCard(
            child: Text('Invoice ready – add it to a Load Sheet to dispatch on a van.', style: TextStyle(color: AppColors.muted)),
          ),
        if (canEdit)
          OutlinedButton.icon(
            icon: const Icon(Icons.edit_rounded),
            label: const Text('Edit order'),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => BookOrderView(editOrder: o))),
          ),
        if (canApprove) ...[
          const Gap(),
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(foregroundColor: AppColors.red),
                icon: const Icon(Icons.close_rounded),
                label: const Text('Reject'),
                onPressed: () async {
                  final r = await promptText(context, 'Reject order', hint: 'Reason');
                  if (r == null) return;
                  final err = await oc.reject(o, r);
                  if (context.mounted) handleResult(context, err, success: 'Order rejected');
                },
              ),
            ),
            const Gap(),
            Expanded(
              child: FilledButton.icon(
                icon: const Icon(Icons.check_rounded),
                label: Text(cc.exceeds ? 'Approve (override)' : 'Approve'),
                onPressed: () async {
                  var override = false;
                  if (cc.exceeds) {
                    override = await confirmDialog(context, 'Override credit limit?',
                        'This shop will cross its credit limit by ${money(cc.afterOrder - cc.limit)}. Approve anyway?',
                        ok: 'Override & approve', color: AppColors.amber);
                    if (!override) return;
                  }
                  final err = await oc.approve(o, override: override);
                  if (context.mounted) handleResult(context, err, success: 'Order #${o.no} approved');
                },
              ),
            ),
          ]),
        ],
        const Gap(20),
        Center(
          child: Text('${AppConfig.currency} values include scheme discounts',
              style: const TextStyle(fontSize: 11, color: AppColors.muted)),
        ),
      ]),
    );
  }
}


/// Admin: change rates up / down on an order or an invoice (invoice difference goes to the shop khata).
Future<void> _editRates(BuildContext context, SaleOrder o) async {
  final inv = context.read<InventoryController>();
  final oc = context.read<OrderController>();
  // wholesale shop: rates edited per CARTON; retail shop: per piece
  final ctnShop = context.read<ShopController>().ctnRates(o.shopId);
  double f(OrderItem i) {
    final p = inv.product(i.productId);
    return p != null && p.ctnPriced && ctnShop ? p.piecesPerCarton.toDouble() : 1.0;
  }

  final ctrls = {for (final i in o.items) i.productId: TextEditingController(text: num3(i.rate * f(i)).replaceAll(',', ''))};
  final factor = {for (final i in o.items) i.productId: f(i)};
  final reason = TextEditingController();
  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (c) => Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, MediaQuery.of(c).viewInsets.bottom + 20),
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(o.isInvoiced ? 'Edit rates · Invoice ${o.invoiceLabel}' : 'Edit rates · Order #${o.no}',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          if (o.isInvoiced)
            const Text('The difference is posted to the shop khata and shown in invoice tracking.',
                style: TextStyle(fontSize: 12, color: AppColors.muted)),
          const Gap(),
          for (final i in o.items)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(children: [
                ProductThumb(imageId: inv.product(i.productId)?.imageId ?? '', name: inv.productName(i.productId), size: 38),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(inv.productName(i.productId), style: const TextStyle(fontWeight: FontWeight.w600)),
                    Text('${inv.product(i.productId)?.packLabel(i.qty) ?? i.qty} · price ${_rl(inv, ctnShop, i, i.listRate)}',
                        style: const TextStyle(fontSize: 11, color: AppColors.muted)),
                  ]),
                ),
                SizedBox(
                  width: 100,
                  child: TextField(
                    controller: ctrls[i.productId],
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(labelText: factor[i.productId]! > 1 ? 'Rate / ctn' : 'Rate / pc', isDense: true),
                  ),
                ),
              ]),
            ),
          TextField(controller: reason, decoration: const InputDecoration(labelText: 'Reason (optional)')),
          const Gap(16),
          FilledButton.icon(
            icon: const Icon(Icons.check_rounded),
            label: const Text('Save rates'),
            onPressed: () async {
              final rates = <String, double>{};
              for (final e in ctrls.entries) {
                final v = double.tryParse(e.value.text.trim());
                if (v != null) rates[e.key] = v / factor[e.key]!; // stored per piece
              }
              final err = await oc.editRates(o, rates, reason.text);
              if (!c.mounted) return;
              if (handleResult(c, err, success: 'Rates updated')) Navigator.pop(c);
            },
          ),
        ]),
      ),
    ),
  );
}


/// Line rate text: wholesale per carton, retail per piece.
String _rl(InventoryController inv, bool ctnShop, OrderItem i, double perPiece) {
  final p = inv.product(i.productId);
  if (p == null) return num2(perPiece);
  return rateLabel(perPiece, ws: ctnShop, piecesPerCarton: p.piecesPerCarton);
}
