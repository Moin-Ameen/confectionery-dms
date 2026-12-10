import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/app_config.dart';
import '../../controllers/inventory_controller.dart';
import '../../controllers/report_controller.dart';
import '../../controllers/shop_controller.dart';
import '../../controllers/user_controller.dart';
import '../../models/product.dart';
import '../../services/pdf_service.dart';
import '../shell/shell_page.dart';
import '../widgets/common.dart';
import '../widgets/product_image.dart';

/// Owner: which product sells most, to which shop, by which booker / salesman, and stock health.
class IntelligenceView extends StatefulWidget {
  const IntelligenceView({super.key});

  @override
  State<IntelligenceView> createState() => _IntelligenceViewState();
}

class _Agg {
  int pieces = 0;
  double amount = 0;
  void add(SaleFact f) {
    pieces += f.pieces;
    amount += f.amount;
  }
}

Map<String, _Agg> _group(Iterable<SaleFact> facts, String Function(SaleFact) key) {
  final m = <String, _Agg>{};
  for (final f in facts) {
    m.putIfAbsent(key(f), _Agg.new).add(f);
  }
  return m;
}

List<MapEntry<String, _Agg>> _sorted(Map<String, _Agg> m) => m.entries.toList()..sort((a, b) => b.value.amount.compareTo(a.value.amount));

class _IntelligenceViewState extends State<IntelligenceView> {
  String _period = 'month';
  DateTimeRange? _custom;

  (DateTime, DateTime) get _range {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    return switch (_period) {
      'today' => (today, today),
      '7d' => (today.subtract(const Duration(days: 6)), today),
      'custom' => (_custom?.start ?? today, _custom?.end ?? today),
      _ => (DateTime(now.year, now.month, 1), today),
    };
  }

  String get _label => switch (_period) {
        'today' => 'Today',
        '7d' => 'Last 7 days',
        'custom' => _custom == null ? 'Custom' : '${dateFmt(_custom!.start)} – ${dateFmt(_custom!.end)}',
        _ => 'This month',
      };

  @override
  Widget build(BuildContext context) {
    final rep = context.watch<ReportController>();
    final inv = context.watch<InventoryController>();
    final shops = context.watch<ShopController>();
    final users = context.watch<UserController>();
    final (from, to) = _range;
    final facts = rep.saleFacts(from: from, to: to);
    final total = facts.fold(0.0, (s, f) => s + f.amount);
    final byProduct = _sorted(_group(facts, (f) => f.productId));
    final byShop = _sorted(_group(facts, (f) => f.shopId));
    final byBooker = _sorted(_group(facts, (f) => f.bookerId));
    final byCategory = _sorted(_group(facts, (f) {
      final p = inv.product(f.productId);
      final c = p?.category.trim() ?? '';
      return c.isNotEmpty ? c : (p == null ? 'Other' : inv.companyName(p.companyId));
    }));
    final health = rep.stockHealth();

    PrintDoc doc() => PrintDoc(
          title: 'SALES INTELLIGENCE',
          number: _label,
          headers: ['Product', 'Sold', 'Amount', '% of sale'],
          rows: [
            for (final e in byProduct)
              [
                inv.productName(e.key),
                inv.product(e.key)?.packLabel(e.value.pieces) ?? '${e.value.pieces}',
                num0(e.value.amount),
                total == 0 ? '0' : '${(e.value.amount / total * 100).toStringAsFixed(1)}%',
              ]
          ],
          totals: [MapEntry('Total sale', money(total))],
        );

    Widget periodBar() => SizedBox(
          height: 44,
          child: ListView(scrollDirection: Axis.horizontal, children: [
            for (final p in const [('today', 'Today'), ('7d', '7 days'), ('month', 'This month'), ('custom', 'Custom')])
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(
                  label: Text(p.$1 == 'custom' && _custom != null ? _label : p.$2),
                  selected: _period == p.$1,
                  onSelected: (_) async {
                    if (p.$1 == 'custom') {
                      final now = DateTime.now();
                      final r = await showDateRangePicker(
                        context: context,
                        firstDate: DateTime(2020),
                        lastDate: now,
                        initialDateRange: _custom ?? DateTimeRange(start: DateTime(now.year, now.month, 1), end: now),
                      );
                      if (r == null) return;
                      setState(() {
                        _custom = r;
                        _period = 'custom';
                      });
                    } else {
                      setState(() => _period = p.$1);
                    }
                  },
                ),
              ),
          ]),
        );

    Widget header() => Column(children: [
          periodBar(),
          const Gap(8),
          AppCard(
            gradient: AppColors.primaryGradient,
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Sale · $_label', style: const TextStyle(color: Colors.white70)),
                  Text(money(total), style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w800)),
                ]),
              ),
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text('${byProduct.length} products', style: const TextStyle(color: Colors.white70, fontSize: 12)),
                Text('${byShop.length} shops', style: const TextStyle(color: Colors.white70, fontSize: 12)),
              ]),
            ]),
          ),
          const Gap(),
        ]);

    Widget bar(String title, double value, double of, {String? trailing, Color color = AppColors.blue, VoidCallback? onTap, Widget? leading}) {
      final pct = of <= 0 ? 0.0 : (value / of).clamp(0, 1).toDouble();
      return InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 7),
          child: Row(children: [
            if (leading != null) ...[leading, const SizedBox(width: 10)],
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text(title, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13))),
                  Text(trailing ?? '${(pct * 100).toStringAsFixed(0)}%', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
                ]),
                const SizedBox(height: 5),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: LinearProgressIndicator(
                    value: pct,
                    minHeight: 7,
                    color: color,
                    backgroundColor: AppColors.navy.withValues(alpha: 0.07),
                  ),
                ),
              ]),
            ),
            if (onTap != null) const Icon(Icons.chevron_right_rounded, color: AppColors.muted),
          ]),
        ),
      );
    }

    final top = byProduct.isEmpty ? 1.0 : byProduct.first.value.amount;

    return DefaultTabController(
      length: 4,
      child: ShellPage(
        title: 'Sales Intelligence',
        actions: [
          PrintMenu(
            onShare: () => PdfService.instance.share(doc(), 'sales_intelligence.pdf'),
            onPrint: () => PdfService.instance.printDoc(doc()),
          ),
        ],
        bottom: const TabBar(
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          tabs: [Tab(text: 'Products'), Tab(text: 'Shops'), Tab(text: 'Bookers'), Tab(text: 'Stock health')],
        ),
        body: TabBarView(children: [
          // ---------- products ----------
          ListView(padding: const EdgeInsets.fromLTRB(16, 10, 16, 24), children: [
            header(),
            if (byCategory.length > 1) ...[
              const SectionTitle('Sale by category / company'),
              AppCard(
                child: Column(children: [
                  for (final e in byCategory) bar(e.key, e.value.amount, total, trailing: '${(total == 0 ? 0 : e.value.amount / total * 100).toStringAsFixed(0)}%'),
                ]),
              ),
            ],
            const SectionTitle('Top selling products'),
            if (byProduct.isEmpty) const EmptyState(icon: Icons.insights_rounded, text: 'No sale in this period'),
            if (byProduct.isNotEmpty)
              AppCard(
                child: Column(children: [
                  for (var i = 0; i < byProduct.length; i++)
                    bar(
                      '${i + 1}. ${inv.productName(byProduct[i].key)}',
                      byProduct[i].value.amount,
                      top,
                      trailing: '${inv.product(byProduct[i].key)?.packLabel(byProduct[i].value.pieces) ?? byProduct[i].value.pieces} · ${num0(byProduct[i].value.amount)}',
                      color: i < 3 ? AppColors.green : AppColors.blue,
                      leading: ProductThumb(imageId: inv.product(byProduct[i].key)?.imageId ?? '', name: inv.productName(byProduct[i].key), size: 36),
                      onTap: () => _productDetail(context, byProduct[i].key, facts),
                    ),
                ]),
              ),
          ]),
          // ---------- shops ----------
          ListView(padding: const EdgeInsets.fromLTRB(16, 10, 16, 24), children: [
            header(),
            const SectionTitle('Shops that bought most'),
            if (byShop.isEmpty) const EmptyState(icon: Icons.storefront_outlined, text: 'No sale in this period'),
            if (byShop.isNotEmpty)
              AppCard(
                child: Column(children: [
                  for (var i = 0; i < byShop.length; i++)
                    bar(
                      '${i + 1}. ${shops.shopName(byShop[i].key)}',
                      byShop[i].value.amount,
                      byShop.first.value.amount,
                      trailing: num0(byShop[i].value.amount),
                      color: AppColors.teal,
                      onTap: () => _shopDetail(context, byShop[i].key, facts),
                    ),
                ]),
              ),
          ]),
          // ---------- bookers ----------
          ListView(padding: const EdgeInsets.fromLTRB(16, 10, 16, 24), children: [
            header(),
            const SectionTitle('Who sells most'),
            if (byBooker.isEmpty) const EmptyState(icon: Icons.person_search_rounded, text: 'No sale in this period'),
            if (byBooker.isNotEmpty)
              AppCard(
                child: Column(children: [
                  for (var i = 0; i < byBooker.length; i++)
                    bar(
                      '${i + 1}. ${byBooker[i].key.isEmpty ? 'Counter / office' : users.nameOf(byBooker[i].key)}',
                      byBooker[i].value.amount,
                      byBooker.first.value.amount,
                      trailing: '${num0(byBooker[i].value.amount)} · ${total == 0 ? 0 : (byBooker[i].value.amount / total * 100).toStringAsFixed(0)}%',
                      color: AppColors.purple,
                      onTap: () => _bookerDetail(context, byBooker[i].key, facts),
                    ),
                ]),
              ),
          ]),
          // ---------- stock health ----------
          _HealthTab(health: health),
        ]),
      ),
    );
  }

  void _sheet(BuildContext context, String title, List<Widget> children) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(c).size.height * 0.8),
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: [
            Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const Gap(10),
            ...children,
          ]),
        ),
      ),
    );
  }

  Widget _row(String a, String b, {String? sub}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(a, style: const TextStyle(fontWeight: FontWeight.w600)),
              if (sub != null) Text(sub, style: const TextStyle(fontSize: 12, color: AppColors.muted)),
            ]),
          ),
          Text(b, style: const TextStyle(fontWeight: FontWeight.w700)),
        ]),
      );

  void _productDetail(BuildContext context, String pid, List<SaleFact> facts) {
    final inv = context.read<InventoryController>();
    final shops = context.read<ShopController>();
    final users = context.read<UserController>();
    final p = inv.product(pid);
    final mine = facts.where((f) => f.productId == pid);
    String q(int n) => p?.packLabel(n) ?? '$n';
    _sheet(context, inv.productName(pid), [
      const SectionTitle('By booker / salesman'),
      for (final e in _sorted(_group(mine, (f) => f.bookerId)))
        _row(e.key.isEmpty ? 'Counter / office' : users.nameOf(e.key), num0(e.value.amount), sub: q(e.value.pieces)),
      const SectionTitle('By shop'),
      for (final e in _sorted(_group(mine, (f) => f.shopId))) _row(shops.shopName(e.key), num0(e.value.amount), sub: q(e.value.pieces)),
    ]);
  }

  void _shopDetail(BuildContext context, String shopId, List<SaleFact> facts) {
    final inv = context.read<InventoryController>();
    final shops = context.read<ShopController>();
    final mine = facts.where((f) => f.shopId == shopId);
    _sheet(context, shops.shopName(shopId), [
      for (final e in _sorted(_group(mine, (f) => f.productId)))
        _row(inv.productName(e.key), num0(e.value.amount), sub: inv.product(e.key)?.packLabel(e.value.pieces) ?? '${e.value.pieces}'),
    ]);
  }

  void _bookerDetail(BuildContext context, String userId, List<SaleFact> facts) {
    final inv = context.read<InventoryController>();
    final users = context.read<UserController>();
    final mine = facts.where((f) => f.bookerId == userId);
    _sheet(context, userId.isEmpty ? 'Counter / office' : users.nameOf(userId), [
      Text('${mine.map((f) => f.shopId).toSet().length} shops bought', style: const TextStyle(color: AppColors.muted)),
      const SectionTitle('Products he sells'),
      for (final e in _sorted(_group(mine, (f) => f.productId)))
        _row(inv.productName(e.key), num0(e.value.amount), sub: inv.product(e.key)?.packLabel(e.value.pieces) ?? '${e.value.pieces}'),
    ]);
  }
}

class _HealthTab extends StatefulWidget {
  final List<StockHealth> health;
  const _HealthTab({required this.health});

  @override
  State<_HealthTab> createState() => _HealthTabState();
}

class _HealthTabState extends State<_HealthTab> {
  String? _filter;

  static const _meta = {
    'healthy': ('Healthy', AppColors.green, 'Selling well'),
    'slow': ('Slow-moving', AppColors.amber, 'No sale in 30+ days'),
    'dead': ('Dead stock', AppColors.red, 'No sale in 60+ days'),
    'low': ('Low stock', AppColors.purple, 'Below low-stock level'),
    'out': ('Out of stock', AppColors.muted, 'Nothing left'),
  };

  @override
  Widget build(BuildContext context) {
    final inv = context.watch<InventoryController>();
    final all = widget.health;
    final n = all.length;
    final list = all.where((h) => _filter == null || h.status == _filter).toList()
      ..sort((a, b) => (a.daysLeft ?? 99999).compareTo(b.daysLeft ?? 99999));
    return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), children: [
      AppCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Stock health', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
          const Gap(8),
          for (final e in _meta.entries)
            InkWell(
              onTap: () => setState(() => _filter = _filter == e.key ? null : e.key),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(
                      child: Text('${e.value.$1} (${all.where((h) => h.status == e.key).length})',
                          style: TextStyle(fontWeight: _filter == e.key ? FontWeight.w800 : FontWeight.w600)),
                    ),
                    Text(n == 0 ? '0%' : '${(all.where((h) => h.status == e.key).length / n * 100).toStringAsFixed(0)}%'),
                  ]),
                  const SizedBox(height: 4),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(
                      minHeight: 7,
                      value: n == 0 ? 0 : all.where((h) => h.status == e.key).length / n,
                      color: e.value.$2,
                      backgroundColor: AppColors.navy.withValues(alpha: 0.07),
                    ),
                  ),
                ]),
              ),
            ),
          const Text('Tap a line to see those products', style: TextStyle(fontSize: 11, color: AppColors.muted)),
        ]),
      ),
      const Gap(),
      for (final h in list)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: AppCard(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            child: Row(children: [
              ProductThumb(imageId: inv.product(h.productId)?.imageId ?? '', name: inv.productName(h.productId), size: 40),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(inv.productName(h.productId), style: const TextStyle(fontWeight: FontWeight.w600)),
                  Text(
                    'Stock ${_pack(inv.product(h.productId), h.stock)} · sold 30d ${_pack(inv.product(h.productId), h.sold30)}'
                    '${h.lastSale == null ? ' · never sold' : ' · last ${dateFmt(h.lastSale!)}'}',
                    style: const TextStyle(fontSize: 12, color: AppColors.muted),
                  ),
                ]),
              ),
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                StatusChip(_meta[h.status]!.$1, color: _meta[h.status]!.$2),
                if (h.daysLeft != null)
                  Text('~${h.daysLeft!.round()} days left', style: const TextStyle(fontSize: 11, color: AppColors.muted)),
              ]),
            ]),
          ),
        ),
      Center(child: Text('Amounts in ${AppConfig.currency}', style: const TextStyle(fontSize: 11, color: AppColors.muted))),
    ]);
  }

  String _pack(Product? p, int n) => p?.packLabel(n) ?? '$n';
}

/// Dashboard card (owner): top 5 products this month + stock health bars.
class IntelligenceCard extends StatelessWidget {
  final VoidCallback onOpen;
  const IntelligenceCard({super.key, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    final rep = context.watch<ReportController>();
    final inv = context.watch<InventoryController>();
    final now = DateTime.now();
    final facts = rep.saleFacts(from: DateTime(now.year, now.month, 1), to: now);
    final top = _sorted(_group(facts, (f) => f.productId)).take(5).toList();
    final health = rep.stockHealth();
    final n = health.isEmpty ? 1 : health.length;
    int c(String s) => health.where((h) => h.status == s).length;
    final best = top.isEmpty ? 1.0 : top.first.value.amount;
    return AppCard(
      onTap: onOpen,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.insights_rounded, color: AppColors.teal),
          const SizedBox(width: 8),
          const Expanded(child: Text('Sales Intelligence', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
          TextButton(onPressed: onOpen, child: const Text('View more')),
        ]),
        const Text('Top products this month', style: TextStyle(fontSize: 12, color: AppColors.muted)),
        const Gap(6),
        if (top.isEmpty) const Text('No sale yet this month', style: TextStyle(color: AppColors.muted)),
        for (var i = 0; i < top.length; i++)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(
                  child: Text('${i + 1}. ${inv.productName(top[i].key)}',
                      overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                ),
                Text(num0(top[i].value.amount), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
              ]),
              const SizedBox(height: 4),
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(
                  minHeight: 6,
                  value: (top[i].value.amount / best).clamp(0, 1).toDouble(),
                  color: AppColors.blue,
                  backgroundColor: AppColors.navy.withValues(alpha: 0.07),
                ),
              ),
            ]),
          ),
        const Gap(10),
        const Text('Stock health', style: TextStyle(fontSize: 12, color: AppColors.muted)),
        const Gap(6),
        for (final e in const [('healthy', 'Healthy', AppColors.green), ('slow', 'Slow-moving', AppColors.amber), ('dead', 'Dead stock', AppColors.red)])
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(children: [
              SizedBox(width: 120, child: Text('${e.$2} (${c(e.$1)})', style: const TextStyle(fontSize: 12.5))),
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: LinearProgressIndicator(
                    minHeight: 6,
                    value: c(e.$1) / n,
                    color: e.$3,
                    backgroundColor: AppColors.navy.withValues(alpha: 0.07),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text('${(c(e.$1) / n * 100).toStringAsFixed(0)}%', style: const TextStyle(fontSize: 12)),
            ]),
          ),
      ]),
    );
  }
}
