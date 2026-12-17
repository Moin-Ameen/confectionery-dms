import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:provider/provider.dart';

import '../../config/app_config.dart';
import '../../controllers/auth_controller.dart';
import '../../controllers/inventory_controller.dart';
import '../../controllers/order_controller.dart';
import '../../controllers/shop_controller.dart';
import '../../controllers/user_controller.dart';
import '../../models/base_model.dart';
import '../../models/order.dart';
import '../../models/user.dart';
import '../shell/shell_page.dart';
import '../widgets/common.dart';
import '../widgets/product_image.dart';
import 'order_docs.dart';
import 'orders_view.dart';

class DeliveryView extends StatefulWidget {
  const DeliveryView({super.key});

  @override
  State<DeliveryView> createState() => _DeliveryViewState();
}

class _DeliveryViewState extends State<DeliveryView> {
  String _salesman = '';

  @override
  Widget build(BuildContext context) {
    final oc = context.watch<OrderController>();
    final users = context.watch<UserController>();
    final auth = context.watch<AuthController>();
    final me = auth.user!;
    final isSalesman = me.role.isField; // salesman / booker see their own deliveries
    if (isSalesman) _salesman = me.id;
    if (_salesman.isEmpty) {
      // admin: first person with something to deliver, else myself
      final withWork = users.deliverers.where((u) => oc.deliveriesFor(u.id).isNotEmpty);
      _salesman = withWork.isNotEmpty ? withWork.first.id : me.id;
    }
    final pending = _salesman.isEmpty ? <SaleOrder>[] : oc.deliveriesFor(_salesman);
    final todayKey = dayKey(DateTime.now());
    final today = _salesman.isEmpty
        ? <SaleOrder>[]
        : oc.orders
            .where((o) =>
                o.salesmanId == _salesman &&
                (o.status == OrderStatus.delivered || o.status == OrderStatus.cancelled) &&
                o.deliveredAt != null &&
                dayKey(o.deliveredAt!) == todayKey)
            .toList();

    return ShellPage(
      title: 'Delivery',
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
        if (!isSalesman)
          DropdownButtonFormField<String>(
            value: users.deliverers.any((u) => u.id == _salesman) ? _salesman : null,
            decoration: const InputDecoration(labelText: 'Deliveries of'),
            items: [
              for (final s in users.deliverers)
                DropdownMenuItem(
                  value: s.id,
                  child: Text('${s.name} · ${s.role.label} (${oc.deliveriesFor(s.id).length})'),
                ),
            ],
            onChanged: (v) => setState(() => _salesman = v ?? ''),
          ),
        const Gap(),
        Row(children: [
          Expanded(
            child: StatCard(
                title: 'To deliver', value: '${pending.length}', icon: Icons.delivery_dining_rounded, color: AppColors.teal),
          ),
          const Gap(),
          Expanded(
            child: StatCard(
                title: 'Delivered today',
                value: money(today.where((o) => o.status == OrderStatus.delivered).fold(0.0, (s, o) => s + o.net)),
                icon: Icons.check_circle_rounded,
                color: AppColors.green),
          ),
        ]).entrance(0),
        SectionTitle('Invoices on van (${pending.length})'),
        if (pending.isEmpty)
          const EmptyState(icon: Icons.local_shipping_outlined, text: 'Nothing to deliver', sub: 'Invoices appear here after dispatch'),
        for (var i = 0; i < pending.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: OrderCard(
              order: pending[i],
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => DeliveryEditView(orderId: pending[i].id))),
            ).entrance(i + 1),
          ),
        if (today.isNotEmpty) ...[
          SectionTitle('Done today (${today.length})'),
          for (final o in today) Padding(padding: const EdgeInsets.only(bottom: 10), child: OrderCard(order: o)),
        ],
      ]),
    );
  }
}

/// At the shop: mark the invoice delivered, or edit it for items the shop returned.
class DeliveryEditView extends StatefulWidget {
  final String orderId;
  const DeliveryEditView({super.key, required this.orderId});

  @override
  State<DeliveryEditView> createState() => _DeliveryEditViewState();
}

class _DeliveryEditViewState extends State<DeliveryEditView> {
  final Map<String, int> _qty = {};
  final _reason = TextEditingController();
  bool _returnMode = false;
  bool _busy = false;
  bool _loaded = false;

  void _init(SaleOrder o) {
    if (_loaded) return;
    _loaded = true;
    for (final i in o.items) {
      _qty[i.productId] = i.qty;
    }
  }

  bool _changed(SaleOrder o) => o.items.any((i) => (_qty[i.productId] ?? i.qty) != i.qty);

  double _newNet(SaleOrder o) {
    var t = 0.0;
    for (final i in o.items) {
      final q = _qty[i.productId] ?? i.qty;
      t += q * i.rate * (1 - i.discountPct / 100);
    }
    return t - (o.items.every((i) => (_qty[i.productId] ?? 0) == 0) ? 0 : o.extraDiscount);
  }

  Future<void> _done(SaleOrder o) async {
    if (!mounted) return;
    final fresh = context.read<OrderController>().byId(o.id)!;
    await showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (c) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(fresh.status == OrderStatus.cancelled ? Icons.assignment_return_rounded : Icons.check_circle_rounded,
                  color: fresh.status == OrderStatus.cancelled ? AppColors.amber : AppColors.green, size: 64)
              .animate()
              .scale(curve: Curves.easeOutBack),
          const Gap(),
          Text(
            fresh.status == OrderStatus.cancelled ? 'Invoice ${fresh.invoiceLabel} fully returned' : 'Invoice ${fresh.invoiceLabel} delivered',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          Text(money(fresh.net), style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
          const Text('Shop khata updated', style: TextStyle(color: AppColors.muted)),
          const Gap(18),
          if (fresh.status == OrderStatus.delivered)
            Row(children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.bluetooth_rounded),
                  label: const Text('Print'),
                  onPressed: () => btPrintOrder(context, fresh),
                ),
              ),
              const Gap(),
              Expanded(
                child: FilledButton.icon(
                  icon: const Icon(Icons.share_rounded),
                  label: const Text('WhatsApp'),
                  onPressed: () => shareOrder(context, fresh),
                ),
              ),
            ]),
          const Gap(8),
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Done')),
        ]),
      ),
    );
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final oc = context.watch<OrderController>();
    final inv = context.watch<InventoryController>();
    final shops = context.watch<ShopController>();
    final o = oc.byId(widget.orderId);
    if (o == null) return const Scaffold(body: EmptyState(text: 'Order not found'));
    if (o.status != OrderStatus.dispatched && o.status != OrderStatus.loaded) {
      return Scaffold(appBar: AppBar(), body: EmptyState(text: 'Invoice is ${o.status}'));
    }
    _init(o);
    final changed = _changed(o);
    final newNet = _newNet(o);

    return Scaffold(
      appBar: AppBar(title: Text(o.invoiceNo == 0 ? 'Order #${o.no}' : 'Invoice ${o.invoiceLabel}'), actions: [
        PrintMenu(
          onShare: () => shareOrder(context, o),
          onPrint: () => printOrder(context, o),
          onBluetooth: () => btPrintOrder(context, o),
        ),
      ]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        AppCard(
          gradient: AppColors.primaryGradient,
          child: Row(children: [
            const Icon(Icons.storefront_rounded, color: Colors.white),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(shops.shopName(o.shopId), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 16)),
                Text('${shops.isScoped ? 'My bills' : 'Khata balance'} ${money(shops.myOutstanding(o.shopId))}', style: const TextStyle(color: Colors.white70, fontSize: 12)),
              ]),
            ),
            Text(money(o.net), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 18)),
          ]),
        ).entrance(0),
        SectionTitle(_returnMode ? 'Set quantity the shop keeps' : 'Invoice items'),
        for (final i in o.items)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: AppCard(
              color: (_qty[i.productId] ?? i.qty) != i.qty ? AppColors.amber.withValues(alpha: 0.10) : null,
              child: Row(children: [
                ProductThumb(imageId: inv.product(i.productId)?.imageId ?? '', name: inv.productName(i.productId), size: 42),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(inv.productName(i.productId),
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          decoration: (_qty[i.productId] ?? i.qty) == 0 ? TextDecoration.lineThrough : null,
                        )),
                    Text(
                      'Invoiced ${inv.product(i.productId)?.packLabel(i.qty) ?? i.qty}'
                      '${i.freeQty > 0 ? ' + ${i.freeQty} free' : ''} @ ${rateLabel(i.rate, ws: inv.product(i.productId)?.isWsRate(i.listRate) ?? false, piecesPerCarton: inv.product(i.productId)?.piecesPerCarton ?? 1)}',
                      style: const TextStyle(fontSize: 12, color: AppColors.muted),
                    ),
                    if ((_qty[i.productId] ?? i.qty) != i.qty)
                      Text('Returned: ${i.qty - (_qty[i.productId] ?? i.qty)} pcs',
                          style: const TextStyle(fontSize: 12, color: AppColors.amber, fontWeight: FontWeight.w700)),
                  ]),
                ),
                if (_returnMode)
                  QtyStepper(
                    value: _qty[i.productId] ?? i.qty,
                    step: 1,
                    onChanged: (v) => setState(() => _qty[i.productId] = v.clamp(0, i.qty)),
                  )
                else
                  Text(num0(i.amount), style: const TextStyle(fontWeight: FontWeight.w700)),
              ]),
            ),
          ),
        if (_returnMode) ...[
          const Gap(),
          TextField(controller: _reason, decoration: const InputDecoration(labelText: 'Reason (e.g. shop refused, expired, damaged)')),
          const Gap(),
          AppCard(
            child: Column(children: [
              KV('Invoice amount', money(o.net)),
              KV('Returned value', money(o.net - newNet), color: AppColors.amber),
              KV('Final invoice', money(newNet), bold: true),
            ]),
          ),
          const Gap(20),
          FilledButton.icon(
            icon: _busy
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Icon(Icons.save_rounded),
            label: Text(newNet <= 0 ? 'Shop returned everything – save' : 'Save return & mark delivered'),
            onPressed: _busy || !changed
                ? null
                : () async {
                    setState(() => _busy = true);
                    final err = await oc.deliverWithReturn(o, Map.of(_qty), _reason.text);
                    if (!mounted) return;
                    setState(() => _busy = false);
                    if (handleResult(context, err)) await _done(o);
                  },
          ),
          const Gap(8),
          TextButton(
            onPressed: () => setState(() {
              _returnMode = false;
              for (final i in o.items) {
                _qty[i.productId] = i.qty;
              }
            }),
            child: const Text('Cancel return'),
          ),
          const Text('Returned items stay on the van and go back to the warehouse when the load sheet is closed.',
              textAlign: TextAlign.center, style: TextStyle(fontSize: 11, color: AppColors.muted)),
        ] else ...[
          const Gap(20),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: AppColors.green),
            icon: _busy
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Icon(Icons.check_circle_rounded),
            label: const Text('Delivered – no return'),
            onPressed: _busy
                ? null
                : () async {
                    setState(() => _busy = true);
                    final err = await oc.markDelivered(o);
                    if (!mounted) return;
                    setState(() => _busy = false);
                    if (handleResult(context, err)) await _done(o);
                  },
          ),
          const Gap(),
          OutlinedButton.icon(
            icon: const Icon(Icons.assignment_return_rounded),
            label: const Text('Shop returned something – edit invoice'),
            onPressed: () => setState(() => _returnMode = true),
          ),
          const Gap(8),
          Text('Amounts in ${AppConfig.currency}', textAlign: TextAlign.center, style: const TextStyle(fontSize: 11, color: AppColors.muted)),
        ],
      ]),
    );
  }
}
