import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/app_config.dart';
import '../../controllers/report_controller.dart';
import '../../controllers/shop_controller.dart';
import '../../controllers/user_controller.dart';
import '../../models/user.dart';
import '../../services/pdf_service.dart';
import '../shell/shell_page.dart';
import '../widgets/common.dart';

/// Admin: every booker's udhaar in the market, limit, aging – tap for his full history.
class BookerCreditView extends StatelessWidget {
  const BookerCreditView({super.key});

  @override
  Widget build(BuildContext context) {
    final users = context.watch<UserController>();
    final shops = context.watch<ShopController>();
    final staff = users.fieldUsers;

    final rows = [
      for (final u in staff)
        () {
          final bills = shops
              .allPendingBills()
              .where((b) => b.order.bookerId == u.id || b.order.salesmanId == u.id)
              .toList();
          double age(int lo, int hi) =>
              bills.where((b) => b.ageDays >= lo && b.ageDays <= hi).fold(0.0, (s, b) => s + b.pending);
          return (
            user: u,
            pending: shops.pendingOfUser(u.id),
            shops: bills.map((b) => b.order.shopId).toSet().length,
            a0: age(0, 7),
            a8: age(8, 15),
            a16: age(16, 30),
            a30: age(31, 100000),
          );
        }()
    ]..sort((a, b) => b.pending.compareTo(a.pending));
    final total = rows.fold(0.0, (s, r) => s + r.pending);

    PrintDoc doc() => PrintDoc(
          title: 'BOOKER CREDIT',
          headers: ['Booker', 'Shops', '0-7', '8-15', '16-30', '30+', 'Pending', 'Limit'],
          rows: [
            for (final r in rows)
              [
                r.user.name,
                '${r.shops}',
                num0(r.a0),
                num0(r.a8),
                num0(r.a16),
                num0(r.a30),
                num0(r.pending),
                r.user.creditLimit > 0 ? num0(r.user.creditLimit) : '-',
              ]
          ],
          totals: [MapEntry('Total market pending', money(total))],
        );

    return ShellPage(
      title: 'Booker Credit',
      actions: [
        PrintMenu(
          onShare: () => PdfService.instance.share(doc(), 'booker_credit.pdf', landscape: true),
          onPrint: () => PdfService.instance.printDoc(doc(), landscape: true),
        ),
      ],
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), children: [
        AppCard(
          gradient: AppColors.soft(AppColors.amber),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Market udhaar of all bookers', style: TextStyle(color: Colors.white70)),
            Text(money(total), style: const TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w800)),
          ]),
        ),
        const Gap(),
        if (rows.isEmpty) const EmptyState(text: 'No bookers / salesmen'),
        for (var i = 0; i < rows.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: AppCard(
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => BookerHistoryView(user: rows[i].user))),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Avatar(rows[i].user.initials, size: 38, color: rows[i].user.role == UserRole.booker ? AppColors.navy : AppColors.teal),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(rows[i].user.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                      Text('${rows[i].user.role.label} · ${rows[i].shops} shops owe',
                          style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                    ]),
                  ),
                  Text(money(rows[i].pending), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                  const Icon(Icons.chevron_right_rounded),
                ]),
                if (rows[i].user.creditLimit > 0) ...[
                  const Gap(8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(
                      minHeight: 6,
                      value: (rows[i].pending / rows[i].user.creditLimit).clamp(0, 1).toDouble(),
                      color: rows[i].pending > rows[i].user.creditLimit ? AppColors.red : AppColors.green,
                      backgroundColor: AppColors.navy.withValues(alpha: 0.08),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Limit ${money(rows[i].user.creditLimit)} · '
                    '${rows[i].pending > rows[i].user.creditLimit ? 'over by ${money(rows[i].pending - rows[i].user.creditLimit)}' : 'left ${money(rows[i].user.creditLimit - rows[i].pending)}'}',
                    style: TextStyle(
                        fontSize: 12, color: rows[i].pending > rows[i].user.creditLimit ? AppColors.red : AppColors.muted),
                  ),
                ],
                const Gap(8),
                Row(children: [
                  _age('0-7', rows[i].a0, AppColors.green),
                  _age('8-15', rows[i].a8, AppColors.teal),
                  _age('16-30', rows[i].a16, AppColors.amber),
                  _age('30+', rows[i].a30, AppColors.red),
                ]),
              ]),
            ).entrance(i),
          ),
        Center(child: Text('Amounts in ${AppConfig.currency}', style: const TextStyle(fontSize: 11, color: AppColors.muted))),
      ]),
    );
  }

  Widget _age(String k, double v, Color c) => Expanded(
        child: Column(children: [
          FittedBox(child: Text(num0(v), style: TextStyle(fontWeight: FontWeight.w700, color: v > 0 ? c : AppColors.muted))),
          Text(k, style: const TextStyle(fontSize: 11, color: AppColors.muted)),
        ]),
      );
}

/// One booker's full credit history: bills, recoveries, returns with running balance; and by shop.
class BookerHistoryView extends StatefulWidget {
  final AppUser user;
  const BookerHistoryView({super.key, required this.user});

  @override
  State<BookerHistoryView> createState() => _BookerHistoryViewState();
}

class _BookerHistoryViewState extends State<BookerHistoryView> {
  DateTimeRange? _range;

  @override
  Widget build(BuildContext context) {
    final rep = context.watch<ReportController>();
    final shops = context.watch<ShopController>();
    final u = widget.user;
    final rows = rep.bookerHistory(u.id, from: _range?.start, to: _range?.end);
    final all = rep.bookerHistory(u.id);
    final closing = all.isEmpty ? 0.0 : all.last.balance;
    final billsIn = rows.where((r) => r.amount > 0).fold(0.0, (s, r) => s + r.amount);
    final recIn = rows.where((r) => r.amount < 0).fold(0.0, (s, r) => s - r.amount);

    // by shop (current pending)
    final byShop = <String, double>{};
    for (final b in shops.allPendingBills()) {
      if (b.order.bookerId == u.id || b.order.salesmanId == u.id) {
        byShop[b.order.shopId] = (byShop[b.order.shopId] ?? 0) + b.pending;
      }
    }
    final shopList = byShop.entries.toList()..sort((a, b) => b.value.compareTo(a.value));

    PrintDoc doc() => PrintDoc(
          title: 'BOOKER HISTORY',
          number: u.name,
          partyLines: [
            u.name,
            _range == null ? 'All dates' : '${dateFmt(_range!.start)} – ${dateFmt(_range!.end)}',
          ],
          headers: ['Date', 'Entry', 'Shop', 'Bill +', 'Recovery −', 'Balance'],
          rows: [
            for (final r in rows)
              [
                dateFmt(r.date),
                r.label,
                shops.shopName(r.shopId),
                r.amount > 0 ? num0(r.amount) : (r.kind == 'return' ? '(${num0(r.info)})' : ''),
                r.amount < 0 ? num0(-r.amount) : '',
                num0(r.balance),
              ]
          ],
          totals: [
            MapEntry('Bills', money(billsIn)),
            MapEntry('Recovered', money(recIn)),
            MapEntry('Pending now', money(closing)),
          ],
        );

    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Text(u.name),
          actions: [
            IconButton(
              tooltip: 'Dates',
              icon: Icon(_range == null ? Icons.date_range_rounded : Icons.event_available_rounded),
              onPressed: () async {
                final now = DateTime.now();
                final r = await showDateRangePicker(
                  context: context,
                  firstDate: DateTime(2020),
                  lastDate: now,
                  initialDateRange: _range ?? DateTimeRange(start: DateTime(now.year, now.month, 1), end: now),
                );
                setState(() => _range = r);
              },
            ),
            PrintMenu(
              onShare: () => PdfService.instance.share(doc(), 'history_${u.name}.pdf', landscape: true),
              onPrint: () => PdfService.instance.printDoc(doc(), landscape: true),
            ),
          ],
          bottom: const TabBar(tabs: [Tab(text: 'History'), Tab(text: 'By shop')]),
        ),
        body: TabBarView(children: [
          ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), children: [
            AppCard(
              gradient: AppColors.primaryGradient,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Pending in market now', style: TextStyle(color: Colors.white70)),
                Text(money(closing), style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w800)),
                const Gap(8),
                Text(
                  '${_range == null ? 'All time' : '${dateFmt(_range!.start)} – ${dateFmt(_range!.end)}'}: '
                  'bills ${money(billsIn)} · recovered ${money(recIn)}',
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
                if (_range != null)
                  TextButton(
                    onPressed: () => setState(() => _range = null),
                    child: const Text('Show all dates', style: TextStyle(color: Colors.white)),
                  ),
              ]),
            ),
            const Gap(),
            if (rows.isEmpty) const EmptyState(icon: Icons.history_rounded, text: 'No entries'),
            for (final r in rows.reversed)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: AppCard(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                  child: Row(children: [
                    Icon(
                      switch (r.kind) {
                        'recovery' => Icons.payments_rounded,
                        'return' => Icons.assignment_return_rounded,
                        'old' => Icons.history_edu_rounded,
                        _ => Icons.receipt_long_rounded,
                      },
                      color: r.amount < 0 ? AppColors.green : (r.kind == 'return' ? AppColors.purple : AppColors.navy),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(r.label, style: const TextStyle(fontWeight: FontWeight.w600)),
                        Text('${dateFmt(r.date)} · ${shops.shopName(r.shopId)}',
                            style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                      ]),
                    ),
                    Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                      Text(
                        r.kind == 'return'
                            ? '(${num0(r.info)})'
                            : '${r.amount > 0 ? '+' : '−'}${num0(r.amount.abs())}',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: r.amount < 0 ? AppColors.green : (r.kind == 'return' ? AppColors.purple : AppColors.navy),
                        ),
                      ),
                      if (r.kind != 'return')
                        Text('Baqi ${num0(r.balance)}', style: const TextStyle(fontSize: 11, color: AppColors.muted)),
                    ]),
                  ]),
                ),
              ),
            const Text('Returns are shown for information – they reduce the shop khata, not a bill.',
                style: TextStyle(fontSize: 11, color: AppColors.muted)),
          ]),
          ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), children: [
            if (shopList.isEmpty) const EmptyState(icon: Icons.celebration_outlined, text: 'Nothing pending'),
            for (final e in shopList)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: AppCard(
                  child: Row(children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(shops.shopName(e.key), style: const TextStyle(fontWeight: FontWeight.w600)),
                        Text('${shops.shop(e.key)?.khataNo ?? ''} · ${shops.routeName(shops.shop(e.key)?.routeId ?? '')}',
                            style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                      ]),
                    ),
                    Text(money(e.value), style: const TextStyle(fontWeight: FontWeight.w800)),
                  ]),
                ),
              ),
          ]),
        ]),
      ),
    );
  }
}
