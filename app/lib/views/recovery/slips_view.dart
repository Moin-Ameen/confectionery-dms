import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/app_config.dart';
import '../../controllers/auth_controller.dart';
import '../../controllers/permissions.dart';
import '../../controllers/recovery_controller.dart';
import '../../controllers/shop_controller.dart';
import '../../controllers/user_controller.dart';
import '../../models/order.dart';
import '../../models/recovery.dart';
import '../../models/user.dart';
import '../../services/bt_printer_service.dart';
import '../../services/pdf_service.dart';
import '../shell/shell_page.dart';
import '../widgets/booker_picker.dart';
import '../widgets/common.dart';

class SlipsView extends StatefulWidget {
  const SlipsView({super.key});

  @override
  State<SlipsView> createState() => _SlipsViewState();
}

class _SlipsViewState extends State<SlipsView> {
  String? _booker;
  DateTimeRange? _range;
  String _rangeLabel = 'All time';

  @override
  Widget build(BuildContext context) {
    final rc = context.watch<RecoveryController>();
    final auth = context.watch<AuthController>();
    final me = auth.user!;
    var slips = rc.slips;
    if (me.role.isField) slips = slips.where((s) => s.salesmanId == me.id).toList();
    if (_booker != null) slips = slips.where((s) => s.salesmanId == _booker).toList();
    if (_range != null) slips = slips.where((s) => inDateRange(DateTime.tryParse(s.day) ?? DateTime(2000), _range)).toList();
    final tabs = [
      (SlipStatus.submitted, 'To approve'),
      (SlipStatus.open, 'Open'),
      (SlipStatus.approved, 'Approved'),
    ];
    return DefaultTabController(
      length: tabs.length,
      child: ShellPage(
        title: 'Daily Recovery Slips',
        bottom: TabBar(tabs: [for (final t in tabs) Tab(text: '${t.$2} (${slips.where((s) => s.status == t.$1).length})')]),
        body: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: Row(children: [
              if (!me.role.isField) ...[
                Expanded(child: BookerFilterButton(value: _booker, allLabel: 'All staff', onChanged: (v) => setState(() => _booker = v))),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.date_range_rounded, size: 18),
                  label: Text(_rangeLabel, overflow: TextOverflow.ellipsis),
                  onPressed: () async {
                    final r = await pickDateRangePreset(context, _rangeLabel);
                    if (r != null) {
                      setState(() {
                        _range = r.$1;
                        _rangeLabel = r.$2;
                      });
                    }
                  },
                ),
              ),
            ]),
          ),
          Expanded(
            child: TabBarView(children: [
              for (final t in tabs) _list(context, rc, slips.where((s) => s.status == t.$1).toList()),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _list(BuildContext context, RecoveryController rc, List<RecoverySlip> list) {
    final users = context.watch<UserController>();
    if (list.isEmpty) return const EmptyState(icon: Icons.fact_check_outlined, text: 'No slips');
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      itemCount: list.length,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (_, i) {
        final s = list[i];
        final sum = rc.summary(s);
        final diff = sum.shortExcess;
        return AppCard(
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => SlipDetailView(slipId: s.id))),
          child: Column(children: [
            Row(children: [
              Avatar(users.byId(s.salesmanId)?.initials ?? '?', color: AppColors.teal, size: 38),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(users.nameOf(s.salesmanId), style: const TextStyle(fontWeight: FontWeight.w600)),
                  Text('${dateFmt(DateTime.parse(s.day))} · ${sum.bills} bills', style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                ]),
              ),
              StatusChip(s.status),
            ]),
            const Gap(10),
            Row(children: [
              _cell('Bill amount', num0(sum.totalBill)),
              _cell('Recovered', num0(sum.totalRecovered)),
              _cell('Cash', s.status == SlipStatus.open ? '-' : num0(sum.cash)),
              _cell(
                diff >= 0 ? 'Short' : 'Excess',
                s.status == SlipStatus.open ? '-' : num0(diff.abs()),
                color: s.status != SlipStatus.open && diff.abs() > 0.5 ? AppColors.red : AppColors.green,
              ),
            ]),
          ]),
        ).entrance(i);
      },
    );
  }

  Widget _cell(String k, String v, {Color? color}) => Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(v, style: TextStyle(fontWeight: FontWeight.w700, color: color)),
          Text(k, style: const TextStyle(fontSize: 11, color: AppColors.muted)),
        ]),
      );
}

class SlipDetailView extends StatelessWidget {
  final String slipId;
  const SlipDetailView({super.key, required this.slipId});

  PrintDoc _doc(SlipSummary sum, UserController users, ShopController shops) {
    final s = sum.slip;
    return PrintDoc(
      title: 'BAZAR WASOOLI SLIP',
      number: s.day,
      date: s.submittedAt ?? DateTime.now(),
      partyLines: [
        'Salesman: ${users.nameOf(s.salesmanId)}',
        'Route: ${shops.routeName(users.byId(s.salesmanId)?.routeId ?? '')}',
        'Status: ${s.status.toUpperCase()}',
      ],
      headers: ['Shop', 'Bill No.', 'Khata No.', 'Bill Amount', 'Recovered', 'Status'],
      rows: [
        for (final r in sum.lines)
          [shops.shopName(r.shopId), r.label, r.khataNo, num0(r.billAmount), r.discount > 0 ? '${num0(r.amount)} (+${num0(r.discount)} disc)' : num0(r.amount), r.status],
      ],
      totals: [
        MapEntry('Total (${sum.bills} bills)', money(sum.totalBill)),
        MapEntry('Recovered', money(sum.totalRecovered)),
        if (sum.totalDiscount > 0) MapEntry('Early payment discount', money(sum.totalDiscount)),
        MapEntry('Baqi on these bills', money(sum.pending)),
        MapEntry('Total pending (all bills)', money(shops.pendingOfUser(s.salesmanId))),
        if (s.status != SlipStatus.open) MapEntry('Cash handed', money(s.cashHanded)),
        if (s.status == SlipStatus.approved) MapEntry('Cash received', money(s.cashReceived)),
        if (s.status != SlipStatus.open)
          MapEntry(sum.shortExcess >= 0 ? 'Short' : 'Excess', money(sum.shortExcess.abs())),
        if (s.status == SlipStatus.approved) MapEntry('Approved by', users.nameOf(s.approvedBy)),
      ],
      note: s.note,
    );
  }

  @override
  Widget build(BuildContext context) {
    final rc = context.watch<RecoveryController>();
    final users = context.watch<UserController>();
    final shops = context.watch<ShopController>();
    final auth = context.watch<AuthController>();
    final s = rc.slip(slipId);
    if (s == null) return const Scaffold(body: EmptyState(text: 'Slip not found'));
    final sum = rc.summary(s);
    final totalPending = shops.pendingOfUser(s.salesmanId);
    final canApprove = auth.can(Scr.slips, PermAction.approve) && s.status == SlipStatus.submitted;

    return Scaffold(
      appBar: AppBar(title: const Text('Wasooli Slip'), actions: [
        PrintMenu(
          onShare: () => PdfService.instance.share(_doc(sum, users, shops), 'wasooli_${s.day}.pdf'),
          onPrint: () => PdfService.instance.printDoc(_doc(sum, users, shops)),
          onBluetooth: () async {
            final err = await BtPrinterService.instance.printDoc(_doc(sum, users, shops));
            if (context.mounted) handleResult(context, err, success: 'Sent to printer');
          },
        ),
      ]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        AppCard(
          gradient: AppColors.primaryGradient,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(users.nameOf(s.salesmanId), style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
            Text('Date ${dateFmt(DateTime.parse(s.day))}', style: const TextStyle(color: Colors.white70)),
            const Gap(8),
            StatusChip(s.status, color: Colors.white),
          ]),
        ).entrance(0),
        const Gap(),
        // Slip bills – one card per bill (no side scrolling)
        for (var i = 0; i < sum.lines.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: AppCard(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(
                    child: Text(shops.shopName(sum.lines[i].shopId),
                        style: const TextStyle(fontWeight: FontWeight.w700), overflow: TextOverflow.ellipsis),
                  ),
                  StatusChip(sum.lines[i].status),
                ]),
                Text('${sum.lines[i].label}${sum.lines[i].khataNo.isNotEmpty ? ' · Khata ${sum.lines[i].khataNo}' : ''}',
                    style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                const Gap(8),
                Row(children: [
                  _cell('Bill', num0(sum.lines[i].billAmount)),
                  _cell('Recovered', num0(sum.lines[i].amount), color: AppColors.green),
                  if (sum.lines[i].discount > 0) _cell('Disc', num0(sum.lines[i].discount), color: AppColors.purple),
                  _cell('Baqi', num0(sum.lines[i].pending), color: sum.lines[i].pending > 0.5 ? AppColors.amber : AppColors.muted),
                ]),
              ]),
            ),
          ),
        AppCard(
          gradient: AppColors.soft(AppColors.navy),
          child: Column(children: [
            _totalRow('Bills on this slip (${sum.bills})', money(sum.totalBill)),
            _totalRow('Recovered', money(sum.totalRecovered)),
            if (sum.totalDiscount > 0) _totalRow('Early payment discount', money(sum.totalDiscount)),
            _totalRow('Baqi on these bills', money(sum.pending)),
            const Divider(color: Colors.white24, height: 18),
            _totalRow('${users.nameOf(s.salesmanId)} – total pending (all bills)', money(totalPending), big: true),
          ]),
        ),
        const Gap(),
        AppCard(
          child: Column(children: [
            KV('Total recovered', money(sum.totalRecovered)),
            KV('Cash handed by salesman', s.status == SlipStatus.open ? '-' : money(s.cashHanded)),
            if (s.status == SlipStatus.approved) KV('Cash received (counted)', money(s.cashReceived)),
            if (s.status != SlipStatus.open)
              KV(sum.shortExcess >= 0 ? 'Short' : 'Excess', money(sum.shortExcess.abs()),
                  bold: true, color: sum.shortExcess.abs() < 0.5 ? AppColors.green : AppColors.red),
            if (s.status == SlipStatus.approved)
              KV('Approved by', '${users.nameOf(s.approvedBy)} · ${s.approvedAt == null ? '' : dateTimeFmt(s.approvedAt!)}'),
          ]),
        ),
        if (canApprove) ...[
          const Gap(20),
          FilledButton.icon(
            icon: const Icon(Icons.verified_rounded),
            label: const Text('Count cash & approve'),
            onPressed: () async {
              final v = await promptText(context, 'Cash counted (${AppConfig.currency})',
                  initial: s.cashHanded.toStringAsFixed(0), number: true, required: true);
              if (v == null || !context.mounted) return;
              final received = double.tryParse(v) ?? 0;
              final diff = sum.totalRecovered - received;
              if (diff.abs() > 0.5) {
                final ok = await confirmDialog(context, diff > 0 ? 'Cash short' : 'Cash excess',
                    '${diff > 0 ? 'Short' : 'Excess'} of ${money(diff.abs())} will be recorded${diff > 0 ? ' against the salesman' : ''}. Approve?',
                    ok: 'Approve', color: AppColors.amber);
                if (!ok) return;
              }
              final err = await rc.approve(s, received);
              if (context.mounted) handleResult(context, err, success: 'Slip approved – khata updated');
            },
          ),
          const Gap(8),
          OutlinedButton(
            onPressed: () async {
              final err = await rc.reopen(s);
              if (context.mounted) handleResult(context, err, success: 'Slip sent back to salesman');
            },
            child: const Text('Send back for correction'),
          ),
        ],
      ]),
    );
  }
}

Widget _cell(String k, String v, {Color? color}) => Expanded(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(k, style: const TextStyle(fontSize: 11, color: AppColors.muted)),
        Text(v, style: TextStyle(fontWeight: FontWeight.w700, color: color)),
      ]),
    );

Widget _totalRow(String k, String v, {bool big = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: Text(k, style: TextStyle(color: Colors.white.withValues(alpha: big ? 1 : 0.8), fontWeight: big ? FontWeight.w700 : null))),
        const SizedBox(width: 10),
        Text(v, style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: big ? 18 : 14)),
      ]),
    );
