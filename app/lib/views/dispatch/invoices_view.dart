import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:provider/provider.dart';

import '../../config/app_config.dart';
import '../../controllers/cleanup_controller.dart';
import '../../controllers/order_controller.dart';
import '../../controllers/recovery_controller.dart';
import '../../controllers/shop_controller.dart';
import '../../models/order.dart';
import '../admin/data_cleanup_view.dart';
import '../shell/shell_page.dart';
import '../widgets/booker_picker.dart';
import '../widgets/common.dart';
import 'orders_view.dart';

/// QR text printed on every invoice. Readable by any scanner; the app opens the invoice from the ref.
String invoiceQrData(SaleOrder o, String shopName) =>
    'CDMS|${o.id}|${o.invoiceLabel}|$shopName|${AppConfig.currency} ${o.net.toStringAsFixed(0)}|'
    '${o.invoicedAt == null ? '' : dateFmt(o.invoicedAt!)}';

String? orderIdFromQr(String raw) {
  final parts = raw.split('|');
  if (parts.length >= 2 && parts.first == 'CDMS') return parts[1];
  return null;
}

/// All invoices with search by invoice no. / shop, status filter and QR scan.
class InvoicesView extends StatefulWidget {
  const InvoicesView({super.key});

  @override
  State<InvoicesView> createState() => _InvoicesViewState();
}

class _InvoicesViewState extends State<InvoicesView> {
  String _q = '';
  String _filter = 'all';
  String? _booker;

  static const _filters = [
    ('all', 'All'),
    ('waiting', 'Not dispatched'),
    ('van', 'On van'),
    ('delivered', 'Delivered'),
    ('returned', 'Returned'),
    ('unpaid', 'Unpaid'),
  ];

  bool _match(SaleOrder o, double pending) {
    switch (_filter) {
      case 'waiting':
        return o.status == OrderStatus.invoiced;
      case 'van':
        return o.status == OrderStatus.dispatched || o.status == OrderStatus.loaded;
      case 'delivered':
        return o.status == OrderStatus.delivered;
      case 'returned':
        return o.status == OrderStatus.cancelled || o.editLog.isNotEmpty;
      case 'unpaid':
        return o.isInvoiced && pending > 0.5;
      default:
        return true;
    }
  }

  Future<void> _scan() async {
    final id = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => const _QrScanPage()));
    if (id == null || !mounted) return;
    final o = context.read<OrderController>().byId(id);
    if (o == null) {
      showSnack(context, 'Invoice not found on this phone – sync and try again', error: true);
      return;
    }
    Navigator.push(context, MaterialPageRoute(builder: (_) => OrderDetailView(orderId: id)));
  }

  @override
  Widget build(BuildContext context) {
    final oc = context.watch<OrderController>();
    final shops = context.watch<ShopController>();
    final rc = context.watch<RecoveryController>();
    final recovered = <String, double>{};
    for (final r in rc.recoveries) {
      if (r.orderId.isNotEmpty) recovered[r.orderId] = (recovered[r.orderId] ?? 0) + r.amount;
    }
    final q = _q.toLowerCase();
    final list = oc.visibleOrders.where((o) => o.invoiceNo > 0).where((o) {
      final pending = o.isInvoiced ? o.net - (recovered[o.id] ?? 0) : 0.0;
      if (!_match(o, pending)) return false;
      if (_booker != null && o.bookerId != _booker && o.salesmanId != _booker) return false;
      if (q.isEmpty) return true;
      // "12", "0012", "INV-0012" all find invoice 12
      final digits = q.replaceAll(RegExp(r'[^0-9]'), '').replaceFirst(RegExp(r'^0+'), '');
      return o.invoiceLabel.toLowerCase().contains(q) ||
          (digits.isNotEmpty && '${o.invoiceNo}'.startsWith(digits)) ||
          shops.shopName(o.shopId).toLowerCase().contains(q);
    }).toList()
      ..sort((a, b) => b.invoiceNo.compareTo(a.invoiceNo));

    return ShellPage(
      title: 'Invoices',
      actions: [
        IconButton(tooltip: 'Scan invoice QR', icon: const Icon(Icons.qr_code_scanner_rounded), onPressed: _scan),
      ],
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Row(children: [
            Expanded(child: SearchField(hint: 'Invoice no. (e.g. 12) or shop', onChanged: (v) => setState(() => _q = v))),
            if (!shops.isScoped) ...[
              const SizedBox(width: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 150),
                child: BookerFilterButton(value: _booker, allLabel: 'All staff', onChanged: (v) => setState(() => _booker = v)),
              ),
            ],
          ]),
        ),
        SizedBox(
          height: 42,
          child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
            for (final f in _filters)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: ChoiceChip(label: Text(f.$2), selected: _filter == f.$1, onSelected: (_) => setState(() => _filter = f.$1)),
              ),
          ]),
        ),
        Expanded(
          child: list.isEmpty
              ? Builder(builder: (context) {
                  // searched number was deleted? say so instead of "No invoices"
                  final del = _q.trim().isEmpty ? const <DeletedRecord>[] : context.read<CleanupController>().deletedRecords(q: _q);
                  if (del.isEmpty) return const EmptyState(icon: Icons.receipt_long_outlined, text: 'No invoices');
                  return ListView(padding: const EdgeInsets.all(16), children: [
                    const Text('This record was deleted:', style: TextStyle(fontWeight: FontWeight.w600)),
                    const Gap(8),
                    for (final r in del.take(20)) Padding(padding: const EdgeInsets.only(bottom: 8), child: DeletedRecordCard(r)),
                  ]);
                })
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  itemCount: list.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (_, i) {
                    final o = list[i];
                    final paid = recovered[o.id] ?? 0;
                    final pending = o.isInvoiced ? (o.net - paid).clamp(0, double.infinity).toDouble() : 0.0;
                    return AppCard(
                      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => OrderDetailView(orderId: o.id))),
                      child: Column(children: [
                        Row(children: [
                          Text(o.invoiceLabel, style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy)),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(shops.shopName(o.shopId),
                                style: const TextStyle(fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis),
                          ),
                          StatusChip(o.status == OrderStatus.loaded ? OrderStatus.dispatched : o.status),
                        ]),
                        const Gap(6),
                        Row(children: [
                          Expanded(
                            child: Text(
                              '${o.invoicedAt == null ? '' : dateTimeFmt(o.invoicedAt!)} · Order #${o.no}',
                              style: const TextStyle(fontSize: 12, color: AppColors.muted),
                            ),
                          ),
                          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                            Text(money(o.net), style: const TextStyle(fontWeight: FontWeight.w700)),
                            if (o.isInvoiced)
                              Text(pending < 0.5 ? 'Paid' : 'Pending ${num0(pending)}',
                                  style: TextStyle(fontSize: 11, color: pending < 0.5 ? AppColors.green : AppColors.red)),
                          ]),
                        ]),
                      ]),
                    ).entrance(i);
                  },
                ),
        ),
      ]),
    );
  }
}

class _QrScanPage extends StatefulWidget {
  const _QrScanPage();

  @override
  State<_QrScanPage> createState() => _QrScanPageState();
}

class _QrScanPageState extends State<_QrScanPage> {
  bool _done = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Scan invoice QR')),
      body: Stack(children: [
        MobileScanner(
          onDetect: (capture) {
            if (_done) return;
            for (final b in capture.barcodes) {
              final raw = b.rawValue;
              if (raw == null) continue;
              final id = orderIdFromQr(raw);
              if (id != null) {
                _done = true;
                Navigator.pop(context, id);
                return;
              }
            }
          },
        ),
        Center(
          child: Container(
            width: 240,
            height: 240,
            decoration: BoxDecoration(border: Border.all(color: Colors.white, width: 3), borderRadius: BorderRadius.circular(24)),
          ),
        ),
        const Positioned(
          left: 0,
          right: 0,
          bottom: 40,
          child: Text('Point the camera at the QR on the invoice',
              textAlign: TextAlign.center, style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
        ),
      ]),
    );
  }
}
