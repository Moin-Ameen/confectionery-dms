import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../config/app_config.dart';
import '../../controllers/order_controller.dart';
import '../../controllers/user_controller.dart';
import '../../models/order.dart';
import '../../models/user.dart';
import '../widgets/common.dart';

const _autoId = '__auto__';
const _lastKey = 'lastDeliverer';

/// Make invoice(s): choose who delivers (salesman / booker / admin), then
/// "Make invoice" (dispatch later) or "Invoice + Dispatch" (load sheet made now).
Future<void> showMakeInvoiceSheet(BuildContext context, List<SaleOrder> orders) async {
  if (orders.isEmpty) return;
  final users = context.read<UserController>();
  final list = users.deliverers;
  if (list.isEmpty) {
    showSnack(context, 'No active users to deliver', error: true);
    return;
  }
  final prefs = await SharedPreferences.getInstance();
  if (!context.mounted) return;

  String routeSalesman(SaleOrder o) {
    if (o.salesmanId.isNotEmpty && list.any((u) => u.id == o.salesmanId)) return o.salesmanId;
    final s = list.where((u) => u.role == UserRole.salesman && u.routeId.isNotEmpty && u.routeId == o.routeId);
    return s.isEmpty ? '' : s.first.id;
  }

  final bulk = orders.length > 1;
  var chosen = bulk ? _autoId : routeSalesman(orders.first);
  if (chosen.isEmpty) {
    final last = prefs.getString(_lastKey) ?? '';
    chosen = list.any((u) => u.id == last) ? last : list.first.id;
  }

  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (c) => StatefulBuilder(builder: (c, set) {
      var busy = false;
      Future<void> run(bool dispatch) async {
        if (busy) return;
        busy = true;
        final oc = c.read<OrderController>();
        String delivererFor(SaleOrder o) {
          if (chosen != _autoId) return chosen;
          final r = routeSalesman(o);
          return r.isNotEmpty ? r : (prefs.getString(_lastKey) ?? '');
        }

        if (chosen != _autoId) await prefs.setString(_lastKey, chosen);
        String? err;
        if (dispatch) {
          // group by deliverer: one load sheet each
          final groups = <String, List<SaleOrder>>{};
          for (final o in orders) {
            groups.putIfAbsent(delivererFor(o), () => []).add(o);
          }
          if (groups.containsKey('')) {
            err = 'Choose who delivers (some orders have no route salesman)';
          } else {
            for (final g in groups.entries) {
              final e = await oc.invoiceAndDispatch(g.value, g.key);
              if (e != null) err = e;
            }
          }
        } else {
          final n = await oc.invoiceAll(orders, delivererFor);
          if (n < orders.length) {
            err = n == 0
                ? (oc.lastSkipReason.isEmpty ? 'No invoice was made' : oc.lastSkipReason)
                : '$n invoices made, ${orders.length - n} skipped:\n${oc.lastSkipReason}';
          }
        }
        busy = false;
        if (!c.mounted) return;
        if (handleResult(c, err,
            success: dispatch ? 'Invoice${bulk ? 's' : ''} made & dispatched' : 'Invoice${bulk ? 's' : ''} made – ready for dispatch')) {
          Navigator.pop(c);
        }
      }

      final total = orders.fold(0.0, (s, o) => s + o.net);
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(bulk ? 'Make ${orders.length} invoices' : 'Make invoice · Order #${orders.first.no}',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          Text('${AppConfig.currency} ${num0(total)} · posts to shop khata', style: const TextStyle(color: AppColors.muted)),
          const SectionTitle('Who will deliver?'),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(c).size.height * 0.4),
            child: ListView(shrinkWrap: true, children: [
              if (bulk)
                RadioListTile<String>(
                  value: _autoId,
                  groupValue: chosen,
                  onChanged: (v) => set(() => chosen = v!),
                  title: const Text('Auto – salesman of each route'),
                  subtitle: const Text('Uses the route salesman (or the last chosen person)'),
                ),
              for (final u in list)
                RadioListTile<String>(
                  value: u.id,
                  groupValue: chosen,
                  onChanged: (v) => set(() => chosen = v!),
                  title: Text(u.name),
                  subtitle: Text('${u.role.label}${u.vanName.isEmpty ? '' : ' · ${u.vanName}'}'),
                ),
            ]),
          ),
          const Gap(12),
          FilledButton.icon(
            icon: const Icon(Icons.local_shipping_rounded),
            label: const Text('Invoice + Dispatch now'),
            onPressed: () => run(true),
          ),
          const Gap(8),
          OutlinedButton.icon(
            icon: const Icon(Icons.receipt_long_rounded),
            label: const Text('Only make invoice (dispatch later)'),
            onPressed: () => run(false),
          ),
          const Gap(6),
          const Text('The load sheet will already have this person – no need to choose again.',
              textAlign: TextAlign.center, style: TextStyle(fontSize: 11, color: AppColors.muted)),
        ]),
      );
    }),
  );
}
