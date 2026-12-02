import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/app_config.dart';
import '../../controllers/recovery_controller.dart';
import '../../controllers/user_controller.dart';
import '../../models/order.dart';
import '../../models/recovery.dart';
import '../widgets/common.dart';

class _Step {
  final String status;
  final DateTime time;
  final String who;
  final String note;
  _Step(this.status, this.time, this.who, this.note);
}

/// Invoice tracking: booked → approved → invoiced → dispatched → delivered / returned → recovery.
class OrderTimeline extends StatelessWidget {
  final SaleOrder order;
  const OrderTimeline({super.key, required this.order});

  static const _meta = {
    'booked': ('Booked', Icons.add_shopping_cart_rounded, AppColors.blue),
    'edited': ('Edited', Icons.edit_rounded, AppColors.amber),
    'approved': ('Approved', Icons.verified_rounded, AppColors.teal),
    'rejected': ('Rejected', Icons.cancel_rounded, AppColors.red),
    'invoiced': ('Invoice made', Icons.receipt_long_rounded, AppColors.navy),
    'dispatched': ('Dispatched (on van)', Icons.local_shipping_rounded, AppColors.purple),
    'delivered': ('Delivered', Icons.check_circle_rounded, AppColors.green),
    'returned': ('Delivered with return', Icons.assignment_return_rounded, AppColors.amber),
    'cancelled': ('Fully returned', Icons.block_rounded, AppColors.red),
    'recovery': ('Recovery', Icons.payments_rounded, AppColors.green),
    'rate': ('Rate changed', Icons.price_change_rounded, AppColors.purple),
  };

  @override
  Widget build(BuildContext context) {
    final users = context.watch<UserController>();
    final rc = context.watch<RecoveryController>();
    final o = order;
    final steps = <_Step>[];

    if (o.history.isNotEmpty) {
      for (final e in o.history) {
        steps.add(_Step(e.status, e.time, users.nameOf(e.userId), e.note));
      }
    } else {
      // orders made before tracking existed
      steps.add(_Step('booked', o.date, users.nameOf(o.bookerId), ''));
      if (o.approvedBy.isNotEmpty) steps.add(_Step('approved', o.date, users.nameOf(o.approvedBy), ''));
      if (o.invoicedAt != null) steps.add(_Step('invoiced', o.invoicedAt!, '', o.invoiceLabel));
      if (o.loadSheetId.isNotEmpty) steps.add(_Step('dispatched', o.invoicedAt ?? o.date, users.nameOf(o.salesmanId), ''));
      if (o.deliveredAt != null) {
        steps.add(_Step(o.status == OrderStatus.cancelled ? 'cancelled' : 'delivered', o.deliveredAt!, users.nameOf(o.salesmanId), ''));
      }
    }
    // recoveries against this invoice
    for (final r in rc.recoveries.where((r) => r.orderId == o.id && r.amount > 0)) {
      final slip = rc.slip(r.slipId);
      final ok = slip?.status == SlipStatus.approved;
      steps.add(_Step('recovery', r.date, users.nameOf(r.salesmanId),
          '${AppConfig.currency} ${num0(r.amount)} · ${ok ? 'approved' : 'waiting cashier approval'}'));
    }
    steps.sort((a, b) => a.time.compareTo(b.time));

    // next expected step
    String? next;
    switch (o.status) {
      case OrderStatus.pending:
        next = 'Waiting approval';
        break;
      case OrderStatus.approved:
        next = 'Waiting invoice';
        break;
      case OrderStatus.invoiced:
        next = 'Waiting dispatch – ${o.salesmanId.isEmpty ? 'no deliverer yet' : 'deliver by ${users.nameOf(o.salesmanId)}'}';
        break;
      case OrderStatus.dispatched:
      case OrderStatus.loaded:
        next = 'On van with ${users.nameOf(o.salesmanId)} – waiting delivery';
        break;
    }

    return AppCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (var i = 0; i < steps.length; i++) _row(steps[i], last: i == steps.length - 1 && next == null),
        if (next != null)
          Row(children: [
            const SizedBox(
              width: 28,
              child: Icon(Icons.radio_button_unchecked_rounded, size: 18, color: AppColors.muted),
            ),
            const SizedBox(width: 8),
            Expanded(child: Text(next, style: const TextStyle(color: AppColors.muted, fontStyle: FontStyle.italic))),
          ]),
      ]),
    );
  }

  Widget _row(_Step s, {required bool last}) {
    final m = _meta[s.status] ?? (s.status, Icons.circle, AppColors.muted);
    return IntrinsicHeight(
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(
          width: 28,
          child: Column(children: [
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(color: m.$3.withValues(alpha: 0.15), shape: BoxShape.circle),
              child: Icon(m.$2, size: 14, color: m.$3),
            ),
            if (!last) Expanded(child: Container(width: 2, color: AppColors.muted.withValues(alpha: 0.25))),
          ]),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(m.$1, style: TextStyle(fontWeight: FontWeight.w700, color: m.$3)),
              Text('${dateTimeFmt(s.time)}${s.who.isEmpty || s.who == '-' ? '' : ' · ${s.who}'}',
                  style: const TextStyle(fontSize: 11, color: AppColors.muted)),
              if (s.note.isNotEmpty) Text(s.note, style: const TextStyle(fontSize: 12)),
            ]),
          ),
        ),
      ]),
    );
  }
}
