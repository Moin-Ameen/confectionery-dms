import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../config/app_config.dart';
import '../../controllers/accounts_controller.dart';
import '../../controllers/auth_controller.dart';
import '../../controllers/inventory_controller.dart';
import '../../controllers/permissions.dart';
import '../../controllers/report_controller.dart';
import '../../controllers/shop_controller.dart';
import '../../controllers/sync_controller.dart';
import '../../controllers/tracking_controller.dart';
import '../../models/accounts.dart';
import '../../models/user.dart';
import '../../services/settings_service.dart';
import '../shell/home_shell.dart';
import '../reports/intelligence_view.dart';
import '../shell/shell_page.dart';
import '../admin/announcements_view.dart';
import '../widgets/common.dart';

class DashboardView extends StatelessWidget {
  const DashboardView({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthController>();
    final rep = context.watch<ReportController>();
    final sync = context.watch<SyncController>();
    final shops = context.watch<ShopController>();
    final u = auth.user!;
    final d = rep.dashboard();
    final isField = u.role.isField;
    final seeMoney = auth.can(Scr.finReports) || u.role == UserRole.owner;

    final todayRoutes = shops.myRoutes.where((r) => r.isToday()).toList();
    final myRouteShops = shops.myActiveShops.length;

    final hour = DateTime.now().hour;
    final greet = hour < 12 ? 'Good morning' : (hour < 17 ? 'Good afternoon' : 'Good evening');

    return Scaffold(
      body: RefreshIndicator(
        onRefresh: () => sync.syncNow(),
        child: CustomScrollView(slivers: [
          SliverToBoxAdapter(
            child: Container(
              padding: EdgeInsets.fromLTRB(16, MediaQuery.of(context).padding.top + 8, 16, 26),
              decoration: const BoxDecoration(
                gradient: AppColors.primaryGradient,
                borderRadius: BorderRadius.vertical(bottom: Radius.circular(30)),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  IconButton(
                    icon: const Icon(Icons.menu_rounded, color: Colors.white),
                    onPressed: () => shellScaffoldKey.currentState?.openDrawer(),
                  ),
                  const Spacer(),
                  _SyncPill(sync: sync),
                ]),
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('$greet,', style: const TextStyle(color: Colors.white70)),
                    Text(u.name,
                        style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text('${SettingsService.instance.businessName} · ${DateFormat('EEEE, dd MMM').format(DateTime.now())}',
                        style: const TextStyle(color: Colors.white60, fontSize: 12)),
                  ]),
                ),
                const SizedBox(height: 18),
                Row(children: [
                  Expanded(
                    child: _HeroStat(
                      label: u.role == UserRole.booker ? 'My booking today' : (u.role == UserRole.salesman ? 'My sale today' : 'Today\'s sale'),
                      value: money(d.todaySale),
                      icon: Icons.trending_up_rounded,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: u.role == UserRole.booker
                        ? _HeroStat(label: 'My orders today', value: '${d.todayOrders}', icon: Icons.receipt_long_rounded)
                        : _HeroStat(
                            label: u.role == UserRole.salesman ? 'My recovery today' : 'Today\'s recovery',
                            value: money(d.todayRecovery),
                            icon: Icons.payments_rounded),
                  ),
                ]).animate().fadeIn(duration: 400.ms).slideY(begin: 0.15),
              ]),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            sliver: SliverList.list(children: [
              const AnnouncementBanner(),
              const _OverdueCard(),
              if (!isField) ...[
                const SectionTitle('Business overview'),
                CardGrid(
                  children: [
                    StatCard(
                        title: 'Stock value',
                        value: money(d.stockValue),
                        icon: Icons.warehouse_rounded,
                        color: AppColors.purple,
                        onTap: auth.can(Scr.stock) ? () => openScreen(Scr.stock) : null),
                    StatCard(
                        title: 'Market outstanding',
                        value: money(d.outstanding),
                        icon: Icons.account_balance_wallet_rounded,
                        color: AppColors.amber,
                        onTap: auth.can(Scr.outstanding) ? () => openScreen(Scr.outstanding) : null),
                    if (auth.can(Scr.supplierPayable))
                      StatCard(
                          title: 'Payable to companies',
                          value: money(context.watch<InventoryController>().companies.fold(
                              0.0, (s, c) => s + context.read<AccountsController>().companyPayable(c.id).clamp(0, double.infinity))),
                          icon: Icons.request_quote_rounded,
                          color: AppColors.red,
                          onTap: () => openScreen(Scr.supplierPayable)),
                    if (seeMoney || u.role == UserRole.cashier || u.role == UserRole.accountant)
                      StatCard(
                          title: 'Cash in hand',
                          value: money(context.watch<AccountsController>().balance(AccountsController.sysId(SysAcc.cash))),
                          icon: Icons.payments_rounded,
                          color: AppColors.green,
                          onTap: auth.can(Scr.cashbook) ? () => openScreen(Scr.cashbook) : null),
                    if (seeMoney)
                      StatCard(
                          title: 'Today\'s profit',
                          value: money(d.todayProfit),
                          icon: Icons.savings_rounded,
                          color: d.todayProfit >= 0 ? AppColors.green : AppColors.red),
                    if (seeMoney)
                      StatCard(
                          title: 'This month profit',
                          value: money(d.monthProfit),
                          icon: Icons.insights_rounded,
                          color: d.monthProfit >= 0 ? AppColors.teal : AppColors.red,
                          onTap: auth.can(Scr.finReports) ? () => openScreen(Scr.finReports) : null),
                  ].asMap().entries.map((e) => e.value.entrance(e.key)).toList(),
                ),
                if (auth.can(Scr.intelligence)) ...[
                  const Gap(),
                  IntelligenceCard(onOpen: () => openScreen(Scr.intelligence)),
                ],
              ],
              if (isField) ...[
                const SectionTitle('My day'),
                AppCard(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(child: _DayTile(icon: Icons.storefront_rounded, label: 'My shops', value: '$myRouteShops', color: AppColors.navy)),
                      if (u.vanName.isNotEmpty) ...[
                        const SizedBox(width: 10),
                        Expanded(child: _DayTile(icon: Icons.local_shipping_rounded, label: 'Van', value: u.vanName, color: AppColors.amber)),
                      ],
                    ]),
                    const Gap(14),
                    const Text('Today\'s route', style: TextStyle(fontSize: 12, color: AppColors.muted, fontWeight: FontWeight.w600)),
                    const Gap(6),
                    if (todayRoutes.isEmpty)
                      const Text('No route planned for today', style: TextStyle(fontWeight: FontWeight.w600))
                    else
                      Wrap(spacing: 6, runSpacing: 6, children: [
                        for (final r in todayRoutes)
                          Chip(
                            avatar: const Icon(Icons.today_rounded, size: 16, color: Colors.white),
                            label: Text(r.name, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                            backgroundColor: AppColors.green,
                            side: BorderSide.none,
                            visualDensity: VisualDensity.compact,
                          ),
                      ]),
                  ]),
                ).entrance(0),
                _MyMonth(user: u),
                _RouteCredit(user: u),
              ],
              _PendingTiles(d: d),
              SectionTitle(u.role == UserRole.booker ? 'My booking – last 7 days' : 'Sales – last 7 days'),
              AppCard(child: _BarChart(data: d.last7DaysSales)).entrance(3),
              const SectionTitle('Quick actions'),
              _QuickActions(role: u.role),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _HeroStat extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;
  const _HeroStat({required this.label, required this.value, required this.icon});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(18)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: Colors.white70, size: 20),
          const SizedBox(height: 10),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(value, style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700)),
          ),
          Text(label, style: const TextStyle(color: Colors.white70, fontSize: 12)),
        ]),
      );
}

class _SyncPill extends StatelessWidget {
  final SyncController sync;
  const _SyncPill({required this.sync});

  @override
  Widget build(BuildContext context) {
    final txt = !sync.configured
        ? 'Offline mode'
        : sync.syncing
            ? 'Syncing...'
            : sync.online
                ? (sync.pendingChanges == 0 ? 'Synced' : '${sync.pendingChanges} to sync')
                : 'Offline · ${sync.pendingChanges}';
    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: () => openScreen(Scr.settings),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(20)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (sync.syncing)
            const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
          else
            Icon(sync.online && sync.configured ? Icons.cloud_done_rounded : Icons.cloud_off_rounded,
                color: Colors.white, size: 15),
          const SizedBox(width: 6),
          Text(txt, style: const TextStyle(color: Colors.white, fontSize: 12)),
        ]),
      ),
    );
  }
}

class _PendingTiles extends StatelessWidget {
  final DashboardData d;
  const _PendingTiles({required this.d});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthController>();
    final tiles = <Widget>[];
    void add(String key, String label, int count, IconData icon, Color c) {
      if (count <= 0 || !auth.can(key)) return;
      tiles.add(AppCard(
        onTap: () => openScreen(key),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(color: c.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
            child: Icon(icon, color: c, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(child: Text(label, style: const TextStyle(fontWeight: FontWeight.w600))),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
            decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(12)),
            child: Text('$count', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
          ),
          const Icon(Icons.chevron_right_rounded, color: AppColors.muted),
        ]),
      ));
    }

    final canApproveOrders = auth.can(Scr.orders, 'approve');
    if (canApproveOrders) add(Scr.orders, 'Orders waiting approval', d.pendingOrders, Icons.receipt_long_rounded, AppColors.amber);
    if (auth.can(Scr.slips, 'approve')) add(Scr.slips, 'Recovery slips to approve', d.pendingSlips, Icons.fact_check_rounded, AppColors.teal);
    if (auth.can(Scr.returns, 'approve')) add(Scr.returns, 'Returns to approve', d.pendingReturns, Icons.assignment_return_rounded, AppColors.purple);
    add(Scr.gpsAlerts, 'GPS alerts (stopped 20+ min)', context.watch<TrackingController>().unseenAlerts,
        Icons.notifications_active_rounded, AppColors.red);
    add(Scr.alerts, 'Low stock items', d.lowStock, Icons.inventory_2_rounded, AppColors.red);
    add(Scr.alerts, 'Near expiry batches', d.nearExpiry, Icons.event_busy_rounded, AppColors.red);
    if (tiles.isEmpty) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SectionTitle('Needs attention'),
      for (var i = 0; i < tiles.length; i++) Padding(padding: const EdgeInsets.only(bottom: 10), child: tiles[i].entrance(i)),
    ]);
  }
}

class _BarChart extends StatelessWidget {
  final List<MapEntry<String, double>> data;
  const _BarChart({required this.data});

  @override
  Widget build(BuildContext context) {
    final max = data.fold<double>(0, (m, e) => e.value > m ? e.value : m);
    return SizedBox(
      height: 170,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (var i = 0; i < data.length; i++)
            Expanded(
              child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                if (data[i].value > 0)
                  FittedBox(
                    child: Text(_compact(data[i].value), style: const TextStyle(fontSize: 10, color: AppColors.muted)),
                  ),
                const SizedBox(height: 4),
                TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: max <= 0 ? 0.02 : (data[i].value / max).clamp(0.02, 1.0)),
                  duration: Duration(milliseconds: 600 + i * 60),
                  curve: Curves.easeOutCubic,
                  builder: (_, v, __) => Container(
                    height: 110 * v,
                    margin: const EdgeInsets.symmetric(horizontal: 6),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: i == data.length - 1
                            ? [AppColors.navy, AppColors.blue]
                            : [AppColors.blue.withValues(alpha: 0.55), AppColors.blue.withValues(alpha: 0.25)],
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                      ),
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(DateFormat('EEE').format(DateTime.parse(data[i].key)),
                    style: TextStyle(
                        fontSize: 11,
                        fontWeight: i == data.length - 1 ? FontWeight.w700 : FontWeight.w400,
                        color: i == data.length - 1 ? null : AppColors.muted)),
              ]),
            ),
        ],
      ),
    );
  }

  String _compact(double v) => v >= 100000
      ? '${(v / 100000).toStringAsFixed(1)}L'
      : v >= 1000
          ? '${(v / 1000).toStringAsFixed(1)}K'
          : v.toStringAsFixed(0);
}

class _QuickActions extends StatelessWidget {
  final UserRole role;
  const _QuickActions({required this.role});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthController>();
    final items = <(String, IconData, Color)>[
      (Scr.booking, Icons.add_shopping_cart_rounded, AppColors.navy),
      (Scr.orders, Icons.fact_check_rounded, AppColors.amber),
      (Scr.invoices, Icons.receipt_long_rounded, AppColors.blue),
      (Scr.recovery, Icons.payments_rounded, AppColors.green),
      (Scr.outstanding, Icons.account_balance_wallet_rounded, AppColors.red),
      (Scr.delivery, Icons.delivery_dining_rounded, AppColors.teal),
      (Scr.returns, Icons.assignment_return_rounded, AppColors.purple),
      (Scr.purchases, Icons.inventory_rounded, AppColors.amber),
      (Scr.loadSheets, Icons.local_shipping_rounded, AppColors.blue),
      (Scr.expenses, Icons.money_off_rounded, AppColors.red),
      (Scr.salesmanReport, Icons.assignment_ind_rounded, AppColors.teal),
      (Scr.liveMap, Icons.my_location_rounded, AppColors.green),
      (Scr.shops, Icons.storefront_rounded, AppColors.navy),
      (Scr.products, Icons.cookie_rounded, AppColors.amber),
      (Scr.cashbook, Icons.menu_book_rounded, AppColors.purple),
    ].where((e) => auth.can(e.$1)).take(8).toList();

    return CardGrid(
      columns: 4,
      spacing: 8,
      children: [
        for (var i = 0; i < items.length; i++)
          InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => openScreen(items[i].$1),
            child: Column(children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(gradient: AppColors.soft(items[i].$3), borderRadius: BorderRadius.circular(18)),
                child: Icon(items[i].$2, color: Colors.white),
              ),
              const SizedBox(height: 6),
              Text(Scr.titles[items[i].$1]!.split(' ').first,
                  textAlign: TextAlign.center, style: const TextStyle(fontSize: 11), maxLines: 1, overflow: TextOverflow.ellipsis),
            ]),
          ).entrance(i),
      ],
    );
  }
}


/// Booker / salesman: this month's target, achievement and commission.
class _MyMonth extends StatelessWidget {
  final AppUser user;
  const _MyMonth({required this.user});

  @override
  Widget build(BuildContext context) {
    final rep = context.watch<ReportController>();
    final now = DateTime.now();
    final month = DateTime(now.year, now.month, 1);
    final perf = rep.performance(month).where((r) => r.user.id == user.id);
    final com = rep.commission(month).where((r) => r.user.id == user.id);
    if (perf.isEmpty) return const SizedBox.shrink();
    final r = perf.first;
    final c = com.isEmpty ? null : com.first;
    final pct = r.target > 0 ? (r.achieved / r.target).clamp(0.0, 1.0) : 0.0;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionTitle('This month · ${DateFormat('MMMM').format(now)}'),
      AppCard(
        gradient: AppColors.primaryGradient,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(user.role == UserRole.booker ? 'Booked' : 'Sale',
                    style: const TextStyle(color: Colors.white70, fontSize: 12)),
                FittedBox(
                  child: Text(money(r.achieved),
                      style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w800)),
                ),
              ]),
            ),
            if (r.target > 0)
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text('${r.pct.toStringAsFixed(0)}%',
                    style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800)),
                Text('of ${num0(r.target)}', style: const TextStyle(color: Colors.white70, fontSize: 11)),
              ]),
          ]),
          if (r.target > 0) ...[
            const Gap(10),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: pct),
                duration: const Duration(milliseconds: 900),
                curve: Curves.easeOutCubic,
                builder: (_, v, __) => LinearProgressIndicator(
                  value: v,
                  minHeight: 8,
                  color: AppColors.green,
                  backgroundColor: Colors.white.withValues(alpha: 0.2),
                ),
              ),
            ),
            const Gap(4),
            Text(
              r.achieved >= r.target ? 'Target achieved 🎉' : 'Remaining ${money(r.target - r.achieved)}',
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
          ],
          const Gap(12),
          Row(children: [
            _mini('Orders', '${r.orders}'),
            _mini('Productive shops', '${r.productiveShops}/${r.totalShops}'),
            _mini('Recovery', num0(r.recovery)),
            if (c != null && c.total > 0) _mini('Commission', num0(c.total)),
          ]),
        ]),
      ).entrance(1),
    ]);
  }

  Widget _mini(String k, String v) => Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          FittedBox(child: Text(v, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700))),
          Text(k, style: const TextStyle(color: Colors.white60, fontSize: 10), maxLines: 1, overflow: TextOverflow.ellipsis),
        ]),
      );
}

/// Booker / salesman: total market credit of the shops on their route.
class _RouteCredit extends StatelessWidget {
  final AppUser user;
  const _RouteCredit({required this.user});

  @override
  Widget build(BuildContext context) {
    final shops = context.watch<ShopController>();
    final acc = context.watch<AccountsController>();
    final bal = shops.myShopBalances();
    var total = 0.0;
    var over = 0;
    var withBal = 0;
    for (final e in bal.entries) {
      if (e.value <= 0.5) continue;
      total += e.value;
      withBal++;
      final s = shops.shop(e.key);
      if (s != null && s.creditLimit > 0 && e.value > s.creditLimit) over++;
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SectionTitle('My credit (my bills)'),
      AppCard(
        onTap: () => openScreen(Scr.outstanding),
        child: Row(children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: AppColors.amber.withValues(alpha: 0.13), borderRadius: BorderRadius.circular(12)),
            child: const Icon(Icons.account_balance_wallet_rounded, color: AppColors.amber),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(money(total), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
              Text('$withBal shops owe · $over over limit',
                  style: TextStyle(fontSize: 12, color: over > 0 ? AppColors.red : AppColors.muted)),
              if (user.creditLimit > 0)
                Text('My credit limit ${money(user.creditLimit)} · left ${money((user.creditLimit - total).clamp(0, double.infinity))}',
                    style: TextStyle(fontSize: 12, color: total > user.creditLimit ? AppColors.red : AppColors.green)),
            ]),
          ),
          const Icon(Icons.chevron_right_rounded, color: AppColors.muted),
        ]),
      ).entrance(2),
    ]);
  }
}

class _DayTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final Color color;
  const _DayTile({required this.icon, required this.label, required this.value, required this.color});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(14)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: color)),
          ),
          Text(label, style: const TextStyle(fontSize: 12, color: AppColors.muted), maxLines: 1, overflow: TextOverflow.ellipsis),
        ]),
      );
}


/// Bills older than the alert days (default 20) and still not cleared.
class _OverdueCard extends StatelessWidget {
  const _OverdueCard();

  @override
  Widget build(BuildContext context) {
    final shops = context.watch<ShopController>();
    final bills = shops.overdueBills();
    if (bills.isEmpty) return const SizedBox.shrink();
    final total = bills.fold(0.0, (s, b) => s + b.pending);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: AppCard(
        gradient: AppColors.soft(AppColors.amber),
        onTap: () => showModalBottomSheet(
          context: context,
          showDragHandle: true,
          isScrollControlled: true,
          builder: (c) => SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.of(c).size.height * 0.8),
              child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: [
                Text('${bills.length} bills older than ${shops.alertDays} days', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                Text('Not cleared: ${money(total)}', style: const TextStyle(color: AppColors.muted)),
                const Gap(8),
                for (final b in bills)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text('${b.order.invoiceLabel} · ${shops.shopName(b.order.shopId)}', style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text('${b.ageDays} days · due ${dateFmt(shops.dueDate(b.order))}'),
                    trailing: Text(money(b.pending), style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.red)),
                  ),
              ]),
            ),
          ),
        ),
        child: Row(children: [
          const Icon(Icons.warning_amber_rounded, color: Colors.white),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${bills.length} bills over ${shops.alertDays} days not cleared',
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
              Text(money(total), style: const TextStyle(color: Colors.white70, fontSize: 12)),
            ]),
          ),
          const Icon(Icons.chevron_right_rounded, color: Colors.white),
        ]),
      ),
    );
  }
}
