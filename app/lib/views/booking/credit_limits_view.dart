import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/app_config.dart';
import '../../controllers/accounts_controller.dart';
import '../../controllers/shop_controller.dart';
import '../../controllers/user_controller.dart';
import '../../models/user.dart';
import '../shell/shell_page.dart';
import '../widgets/common.dart';

/// Admin: credit limit of every shop (bulk) + total credit limit of every booker / salesman.
class CreditLimitsView extends StatefulWidget {
  const CreditLimitsView({super.key});

  @override
  State<CreditLimitsView> createState() => _CreditLimitsViewState();
}

class _CreditLimitsViewState extends State<CreditLimitsView> {
  final Map<String, TextEditingController> _shopCtrl = {};
  final Map<String, TextEditingController> _userCtrl = {};
  final _default = TextEditingController();
  final _bulk = TextEditingController();
  String? _route;
  String _q = '';
  bool _init = false;

  TextEditingController _c(Map<String, TextEditingController> m, String id, double v) =>
      m.putIfAbsent(id, () => TextEditingController(text: v > 0 ? v.toStringAsFixed(0) : ''));

  @override
  Widget build(BuildContext context) {
    final shops = context.watch<ShopController>();
    final users = context.watch<UserController>();
    final acc = context.watch<AccountsController>();
    if (!_init) {
      _init = true;
      final d = shops.defaultCreditLimit;
      _default.text = d > 0 ? d.toStringAsFixed(0) : '';
    }
    final bal = acc.allShopBalances();
    final list = shops.shops
        .where((s) =>
            (_route == null || s.routeId == _route) &&
            (_q.isEmpty || s.name.toLowerCase().contains(_q) || s.khataNo.toLowerCase().contains(_q)))
        .toList();
    final staff = users.fieldUsers;

    return DefaultTabController(
      length: 2,
      child: ShellPage(
        title: 'Credit Limits',
        bottom: const TabBar(tabs: [Tab(text: 'Shops'), Tab(text: 'Bookers / salesmen')]),
        body: TabBarView(children: [
          // ---------------- Shops ----------------
          Column(children: [
            Expanded(
              child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 16), children: [
                AppCard(
                  child: Row(children: [
                    Expanded(child: NumField(_default, 'Default limit for new shops (${AppConfig.currency})', decimal: false)),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: () async {
                        await shops.setDefaultCreditLimit(double.tryParse(_default.text) ?? 0);
                        if (context.mounted) showSnack(context, 'Default limit saved');
                      },
                      child: const Text('Save'),
                    ),
                  ]),
                ),
                const Gap(),
                SearchField(hint: 'Search shop / khata', onChanged: (v) => setState(() => _q = v.toLowerCase())),
                const Gap(8),
                SizedBox(
                  height: 40,
                  child: ListView(scrollDirection: Axis.horizontal, children: [
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(label: const Text('All'), selected: _route == null, onSelected: (_) => setState(() => _route = null)),
                    ),
                    for (final r in shops.routes)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(label: Text(r.name), selected: _route == r.id, onSelected: (_) => setState(() => _route = r.id)),
                      ),
                  ]),
                ),
                const Gap(8),
                Row(children: [
                  Expanded(child: NumField(_bulk, 'Same limit for all shown (${list.length})', decimal: false)),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: () => setState(() {
                      for (final s in list) {
                        _c(_shopCtrl, s.id, s.creditLimit).text = _bulk.text.trim();
                      }
                    }),
                    child: const Text('Apply'),
                  ),
                ]),
                const Gap(),
                for (final s in list)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: AppCard(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      child: Row(children: [
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(s.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                            Text('${shops.routeName(s.routeId)} · owes ${num0(bal[s.id] ?? 0)}',
                                style: TextStyle(
                                    fontSize: 12,
                                    color: s.creditLimit > 0 && (bal[s.id] ?? 0) > s.creditLimit ? AppColors.red : AppColors.muted)),
                          ]),
                        ),
                        SizedBox(
                          width: 110,
                          child: TextField(
                            controller: _c(_shopCtrl, s.id, s.creditLimit),
                            keyboardType: TextInputType.number,
                            textAlign: TextAlign.right,
                            decoration: const InputDecoration(isDense: true, hintText: 'No limit'),
                          ),
                        ),
                      ]),
                    ),
                  ),
              ]),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    icon: const Icon(Icons.save_rounded),
                    label: const Text('Save shop limits'),
                    onPressed: () async {
                      final m = <String, double>{};
                      _shopCtrl.forEach((id, c) => m[id] = double.tryParse(c.text.trim()) ?? 0);
                      await shops.setLimits(m);
                      if (context.mounted) showSnack(context, 'Credit limits saved');
                    },
                  ),
                ),
              ),
            ),
          ]),
          // ---------------- Bookers ----------------
          ListView(padding: const EdgeInsets.all(16), children: [
            const Text(
              'Total udhaar a booker / salesman may give across all his shops. Orders above it go to admin for approval. Empty = no limit.',
              style: TextStyle(fontSize: 12, color: AppColors.muted),
            ),
            const Gap(),
            if (staff.isEmpty) const EmptyState(text: 'No bookers / salesmen'),
            for (final u in staff)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: AppCard(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  child: Row(children: [
                    Avatar(u.initials, size: 36, color: u.role == UserRole.booker ? AppColors.navy : AppColors.teal),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(u.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                        Text('${u.role.label} · shops owe ${num0(shops.userExposure(u))}',
                            style: TextStyle(
                                fontSize: 12,
                                color: u.creditLimit > 0 && shops.userExposure(u) > u.creditLimit ? AppColors.red : AppColors.muted)),
                      ]),
                    ),
                    SizedBox(
                      width: 110,
                      child: TextField(
                        controller: _c(_userCtrl, u.id, u.creditLimit),
                        keyboardType: TextInputType.number,
                        textAlign: TextAlign.right,
                        decoration: const InputDecoration(isDense: true, hintText: 'No limit'),
                      ),
                    ),
                  ]),
                ),
              ),
            const Gap(),
            FilledButton.icon(
              icon: const Icon(Icons.save_rounded),
              label: const Text('Save booker limits'),
              onPressed: () async {
                for (final u in staff) {
                  final c = _userCtrl[u.id];
                  if (c == null) continue;
                  final v = double.tryParse(c.text.trim()) ?? 0;
                  if ((v - u.creditLimit).abs() < 0.5) continue;
                  u.creditLimit = v;
                  await users.save(u);
                }
                if (context.mounted) showSnack(context, 'Booker limits saved');
              },
            ),
          ]),
        ]),
      ),
    );
  }
}
