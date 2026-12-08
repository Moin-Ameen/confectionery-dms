import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/app_config.dart';
import '../../controllers/recovery_controller.dart';
import '../../controllers/shop_controller.dart';
import '../../controllers/user_controller.dart';
import '../../services/pdf_service.dart';
import '../booking/shops_view.dart';
import '../shell/shell_page.dart';
import '../widgets/common.dart';

/// Outstanding & aging – by shop and by booker, with a date filter on invoice date.
class OutstandingView extends StatefulWidget {
  const OutstandingView({super.key});

  @override
  State<OutstandingView> createState() => _OutstandingViewState();
}

class _Group {
  final String id;
  double total = 0, d0 = 0, d8 = 0, d16 = 0, d30 = 0;
  int bills = 0;
  final Map<String, double> perShop = {};
  _Group(this.id);

  void add(PendingBill b) {
    final v = b.pending;
    total += v;
    bills++;
    perShop[b.order.shopId] = (perShop[b.order.shopId] ?? 0) + v;
    final a = b.ageDays;
    if (a <= 7) {
      d0 += v;
    } else if (a <= 15) {
      d8 += v;
    } else if (a <= 30) {
      d16 += v;
    } else {
      d30 += v;
    }
  }
}

class _OutstandingViewState extends State<OutstandingView> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this)..addListener(() => setState(() {}));
  String? _route;
  DateTimeRange? _range;
  String _rangeLabel = 'All time';

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  bool _inRange(PendingBill b) {
    if (_range == null) return true;
    final d = b.order.invoicedAt ?? b.order.date;
    final from = DateTime(_range!.start.year, _range!.start.month, _range!.start.day);
    final to = DateTime(_range!.end.year, _range!.end.month, _range!.end.day).add(const Duration(days: 1));
    return !d.isBefore(from) && d.isBefore(to);
  }

  Future<void> _pickRange() async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final o in const ['All time', 'Today', 'Last 7 days', 'This month', 'Last 30 days', 'Custom…'])
            ListTile(title: Text(o), trailing: o == _rangeLabel ? const Icon(Icons.check_rounded) : null, onTap: () => Navigator.pop(c, o)),
        ]),
      ),
    );
    if (choice == null || !mounted) return;
    DateTimeRange? r;
    switch (choice) {
      case 'Today':
        r = DateTimeRange(start: today, end: today);
      case 'Last 7 days':
        r = DateTimeRange(start: today.subtract(const Duration(days: 6)), end: today);
      case 'This month':
        r = DateTimeRange(start: DateTime(now.year, now.month, 1), end: today);
      case 'Last 30 days':
        r = DateTimeRange(start: today.subtract(const Duration(days: 29)), end: today);
      case 'Custom…':
        r = await showDateRangePicker(
          context: context,
          firstDate: DateTime(2020),
          lastDate: today,
          initialDateRange: _range ?? DateTimeRange(start: DateTime(now.year, now.month, 1), end: today),
        );
        if (r == null) return;
      default:
        r = null;
    }
    setState(() {
      _range = r;
      _rangeLabel = choice == 'Custom…' && r != null ? '${dateFmt(r.start)} – ${dateFmt(r.end)}' : choice;
    });
  }

  @override
  Widget build(BuildContext context) {
    final rc = context.watch<RecoveryController>();
    final shops = context.watch<ShopController>();
    final users = context.watch<UserController>();

    bool shopOk(String shopId) => shops.canSeeShop(shopId) && (_route == null || shops.shop(shopId)?.routeId == _route);

    final bills = shops.allPendingBills().where((b) => shopOk(b.order.shopId) && _inRange(b)).toList();

    // ---- by shop ----
    final List<AgingRow> shopRows;
    if (_range == null && !shops.isScoped) {
      shopRows = rc.aging().where((r) => shopOk(r.shopId)).toList();
    } else {
      final g = <String, _Group>{};
      for (final b in bills) {
        g.putIfAbsent(b.order.shopId, () => _Group(b.order.shopId)).add(b);
      }
      shopRows = [for (final x in g.values) AgingRow(x.id, x.total, x.d0, x.d8, x.d16, x.d30, x.bills)]
        ..sort((a, b) => b.balance.compareTo(a.balance));
    }

    // ---- by booker ----
    final bg = <String, _Group>{};
    for (final b in bills) {
      bg.putIfAbsent(b.order.bookerId, () => _Group(b.order.bookerId)).add(b);
    }
    final bookerRows = bg.values.toList()..sort((a, b) => b.total.compareTo(a.total));
    final billsTotal = bookerRows.fold(0.0, (s, g) => s + g.total);

    final total = _tabs.index == 0 ? shopRows.fold(0.0, (s, r) => s + r.balance) : billsTotal;
    final opening = _range == null ? shopRows.fold(0.0, (s, r) => s + r.balance) - billsTotal : 0.0;
    double ageSum(int k) => _tabs.index == 0
        ? shopRows.fold(0.0, (s, r) => s + [r.d0to7, r.d8to15, r.d16to30, r.d30plus][k])
        : bookerRows.fold(0.0, (s, g) => s + [g.d0, g.d8, g.d16, g.d30][k]);

    final filterLine = '${_route == null ? 'All routes' : 'Route: ${shops.routeName(_route!)}'} · $_rangeLabel';
    PrintDoc doc() => _tabs.index == 0
        ? PrintDoc(
            title: 'OUTSTANDING – BY SHOP',
            partyLines: [filterLine],
            headers: ['Shop', 'Khata', 'Bills', '0-7', '8-15', '16-30', '30+', 'Balance'],
            rows: [
              for (final r in shopRows)
                [
                  shops.shopName(r.shopId),
                  shops.shop(r.shopId)?.khataNo ?? '',
                  '${r.bills}',
                  num0(r.d0to7),
                  num0(r.d8to15),
                  num0(r.d16to30),
                  num0(r.d30plus),
                  num0(r.balance),
                ]
            ],
            totals: [MapEntry('Total outstanding', money(total))],
          )
        : PrintDoc(
            title: 'OUTSTANDING – BY BOOKER',
            partyLines: [filterLine],
            headers: ['Booker', 'Shops', 'Bills', '0-7', '8-15', '16-30', '30+', 'Outstanding'],
            rows: [
              for (final g in bookerRows)
                [
                  g.id.isEmpty ? 'Unassigned' : users.nameOf(g.id),
                  '${g.perShop.length}',
                  '${g.bills}',
                  num0(g.d0),
                  num0(g.d8),
                  num0(g.d16),
                  num0(g.d30),
                  num0(g.total),
                ]
            ],
            totals: [MapEntry('Total', money(total))],
          );

    Widget filters() => Column(children: [
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                icon: const Icon(Icons.date_range_rounded, size: 18),
                label: Text(_rangeLabel, overflow: TextOverflow.ellipsis),
                onPressed: _pickRange,
              ),
            ),
            if (_range != null)
              IconButton(
                tooltip: 'Clear date filter',
                icon: const Icon(Icons.close_rounded),
                onPressed: () => setState(() {
                  _range = null;
                  _rangeLabel = 'All time';
                }),
              ),
          ]),
          const Gap(6),
          SizedBox(
            height: 42,
            child: ListView(scrollDirection: Axis.horizontal, children: [
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(label: const Text('All routes'), selected: _route == null, onSelected: (_) => setState(() => _route = null)),
              ),
              for (final r in shops.myRoutes)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(label: Text(r.name), selected: _route == r.id, onSelected: (_) => setState(() => _route = r.id)),
                ),
            ]),
          ),
          const Gap(),
          AppCard(
            gradient: AppColors.soft(AppColors.amber),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_range == null ? 'Total market outstanding' : 'Outstanding of bills made in: $_rangeLabel',
                  style: const TextStyle(color: Colors.white70)),
              Text(money(total), style: const TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w800)),
              const Gap(10),
              Row(children: [
                _age('0-7 days', ageSum(0)),
                _age('8-15', ageSum(1)),
                _age('16-30', ageSum(2)),
                _age('30+', ageSum(3)),
              ]),
            ]),
          ),
          const Gap(),
        ]);

    final byShop = ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), children: [
      filters(),
      if (shopRows.isEmpty) const EmptyState(icon: Icons.celebration_outlined, text: 'No outstanding – all recovered!'),
      for (var i = 0; i < shopRows.length; i++)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: AppCard(
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ShopDetailView(shopId: shopRows[i].shopId))),
            child: Column(children: [
              Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(shops.shopName(shopRows[i].shopId), style: const TextStyle(fontWeight: FontWeight.w600)),
                    Text('${shops.shop(shopRows[i].shopId)?.khataNo ?? ''} · ${shopRows[i].bills} pending bills',
                        style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                  ]),
                ),
                Text(money(shopRows[i].balance), style: const TextStyle(fontWeight: FontWeight.w800)),
              ]),
              if (shopRows[i].d30plus > 0 || shopRows[i].d16to30 > 0) ...[
                const Gap(6),
                Row(children: [
                  if (shopRows[i].d16to30 > 0) StatusChip('16-30d: ${num0(shopRows[i].d16to30)}', color: AppColors.amber),
                  const SizedBox(width: 6),
                  if (shopRows[i].d30plus > 0) StatusChip('30+d: ${num0(shopRows[i].d30plus)}', color: AppColors.red),
                ]),
              ],
            ]),
          ).entrance(i),
        ),
    ]);

    final byBooker = ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), children: [
      filters(),
      if (bookerRows.isEmpty) const EmptyState(icon: Icons.celebration_outlined, text: 'No unpaid bills'),
      for (var i = 0; i < bookerRows.length; i++)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: AppCard(
            onTap: () => _showBookerShops(context, bookerRows[i], users, shops),
            child: Column(children: [
              Row(children: [
                Avatar(_initial(bookerRows[i].id.isEmpty ? '' : users.nameOf(bookerRows[i].id)),
                    size: 38, color: AppColors.navy),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(bookerRows[i].id.isEmpty ? 'Unassigned' : users.nameOf(bookerRows[i].id),
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                    Text('${bookerRows[i].perShop.length} shops · ${bookerRows[i].bills} unpaid bills',
                        style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                  ]),
                ),
                Text(money(bookerRows[i].total), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
              ]),
              const Gap(8),
              Row(children: [
                _chip('0-7', bookerRows[i].d0, AppColors.green),
                _chip('8-15', bookerRows[i].d8, AppColors.teal),
                _chip('16-30', bookerRows[i].d16, AppColors.amber),
                _chip('30+', bookerRows[i].d30, AppColors.red),
              ]),
            ]),
          ).entrance(i),
        ),
      if (opening.abs() > 0.5)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text('Opening / old balances without invoice: ${money(opening)} (shown in "By shop")',
              style: const TextStyle(fontSize: 12, color: AppColors.muted)),
        ),
    ]);

    return ShellPage(
      title: 'Outstanding & Aging',
      actions: [
        PrintMenu(
          onShare: () => PdfService.instance.share(doc(), _tabs.index == 0 ? 'outstanding-shops.pdf' : 'outstanding-bookers.pdf', landscape: true),
          onPrint: () => PdfService.instance.printDoc(doc(), landscape: true),
        ),
      ],
      bottom: TabBar(controller: _tabs, tabs: const [Tab(text: 'By shop'), Tab(text: 'By booker')]),
      body: TabBarView(controller: _tabs, children: [byShop, byBooker]),
    );
  }

  void _showBookerShops(BuildContext context, _Group g, UserController users, ShopController shops) {
    final list = g.perShop.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(c).size.height * 0.75),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Row(children: [
                Expanded(
                  child: Text(g.id.isEmpty ? 'Unassigned' : users.nameOf(g.id),
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                ),
                Text(money(g.total), style: const TextStyle(fontWeight: FontWeight.w800)),
              ]),
            ),
            Flexible(
              child: ListView(shrinkWrap: true, children: [
                for (final e in list)
                  ListTile(
                    dense: true,
                    title: Text(shops.shopName(e.key)),
                    subtitle: Text('${shops.shop(e.key)?.khataNo ?? ''} · ${shops.routeName(shops.shop(e.key)?.routeId ?? '')}'),
                    trailing: Text(money(e.value), style: const TextStyle(fontWeight: FontWeight.w700)),
                    onTap: () {
                      Navigator.pop(c);
                      Navigator.push(context, MaterialPageRoute(builder: (_) => ShopDetailView(shopId: e.key)));
                    },
                  ),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  String _initial(String n) => n.trim().isEmpty ? '?' : n.trim()[0].toUpperCase();

  Widget _chip(String k, double v, Color c) => Expanded(
        child: Column(children: [
          FittedBox(child: Text(num0(v), style: TextStyle(fontWeight: FontWeight.w700, color: v > 0 ? c : AppColors.muted))),
          Text(k, style: const TextStyle(fontSize: 11, color: AppColors.muted)),
        ]),
      );

  Widget _age(String k, double v) => Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          FittedBox(child: Text(num0(v), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700))),
          Text(k, style: const TextStyle(color: Colors.white70, fontSize: 11)),
        ]),
      );
}
