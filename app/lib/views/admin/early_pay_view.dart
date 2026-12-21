import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/app_config.dart';
import '../../controllers/inventory_controller.dart';
import '../../controllers/shop_controller.dart';
import '../widgets/common.dart';

/// Owner: company-wise payment scheme, per carton.
/// e.g. Deer – bill fully cleared within 20 days → Rs 120 per carton, later → Rs 90 per carton. Hilal – Rs 50 per carton.
class EarlyPayView extends StatelessWidget {
  const EarlyPayView({super.key});

  static String summary(ShopController shops, String companyId) {
    final sc = shops.companyScheme(companyId);
    if (sc == null) return 'No scheme';
    final parts = [for (final s in sc.$1) 'within ${s.$1} days → ${num2(s.$2)}/ctn'];
    if (sc.$2 > 0) parts.add(sc.$1.isEmpty ? '${num2(sc.$2)}/ctn any day' : 'later → ${num2(sc.$2)}/ctn');
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final shops = context.watch<ShopController>();
    final inv = context.watch<InventoryController>();
    final companies = inv.companies.where((c) => c.active).toList()..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return Scaffold(
      appBar: AppBar(title: const Text('Payment Scheme (company-wise)')),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 40), children: [
        const Text(
          'Scheme is per carton and each company has its own rule. Days count from the invoice date. '
          'The scheme is given only on the day the bill is cleared IN FULL – part payments do not get it until the last payment. '
          'The booker then collects the bill minus the scheme.',
          style: TextStyle(color: AppColors.muted, fontSize: 12),
        ),
        const Gap(10),
        if (companies.isEmpty) const EmptyState(icon: Icons.business_outlined, text: 'Add companies first (Products → Companies)'),
        for (final c in companies)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: AppCard(
              onTap: () => showDialog(context: context, builder: (_) => _SchemeDialog(companyId: c.id, name: c.name)),
              child: Row(children: [
                Icon(Icons.local_offer_rounded, color: shops.companyScheme(c.id) == null ? AppColors.muted : AppColors.green),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(c.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                    Text(summary(shops, c.id), style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                  ]),
                ),
                const Icon(Icons.edit_rounded, size: 18, color: AppColors.muted),
              ]),
            ),
          ),
        const Gap(),
        const AppCard(
          child: Text(
            'Example – Deer: within 20 days → 120, later → 90. Bill of 10 cartons made on 1st:\n'
            '• cleared in full on 15th → scheme 1,200\n'
            '• paid 5,000 on 10th and the rest on 25th → scheme 900 (cleared on day 24)\n'
            'Scheme shows on the slip and reaches the shop khata when the slip is approved.',
            style: TextStyle(fontSize: 12),
          ),
        ),
      ]),
    );
  }
}

class _SchemeDialog extends StatefulWidget {
  final String companyId, name;
  const _SchemeDialog({required this.companyId, required this.name});

  @override
  State<_SchemeDialog> createState() => _SchemeDialogState();
}

class _SchemeDialogState extends State<_SchemeDialog> {
  final List<(TextEditingController, TextEditingController)> _rows = [];
  final _after = TextEditingController();

  @override
  void initState() {
    super.initState();
    final sc = context.read<ShopController>().companyScheme(widget.companyId);
    for (final s in sc?.$1 ?? const <(int, double)>[]) {
      _rows.add((TextEditingController(text: '${s.$1}'), TextEditingController(text: num2(s.$2).replaceAll(',', ''))));
    }
    if (_rows.isEmpty) _rows.add((TextEditingController(), TextEditingController()));
    final a = sc?.$2 ?? 0;
    _after.text = a > 0 ? num2(a).replaceAll(',', '') : '';
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('${widget.name} scheme'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Rs per carton', style: TextStyle(fontSize: 12, color: AppColors.muted)),
          const Gap(6),
          for (var i = 0; i < _rows.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(children: [
                const Text('Within '),
                SizedBox(width: 56, child: NumField(_rows[i].$1, 'Days', decimal: false)),
                const Text(' days '),
                Expanded(child: NumField(_rows[i].$2, 'Rs/ctn')),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close_rounded, size: 18),
                  onPressed: () => setState(() => _rows.removeAt(i)),
                ),
              ]),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              icon: const Icon(Icons.add_rounded),
              label: const Text('Add days rule'),
              onPressed: () => setState(() => _rows.add((TextEditingController(), TextEditingController()))),
            ),
          ),
          NumField(_after, 'After that (or any day) – Rs/ctn, empty = nothing'),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: () async {
            final slabs = <(int, double)>[];
            final seen = <int>{};
            for (final r in _rows) {
              if (r.$1.text.trim().isEmpty && r.$2.text.trim().isEmpty) continue;
              final d = int.tryParse(r.$1.text.trim()) ?? 0;
              final v = double.tryParse(r.$2.text.trim()) ?? 0;
              if (d <= 0 || v <= 0 || !seen.add(d)) {
                showSnack(context, 'Check the days and Rs (no 0, no same days twice)', error: true);
                return;
              }
              slabs.add((d, v));
            }
            final after = double.tryParse(_after.text.trim()) ?? 0;
            await context.read<ShopController>().saveCompanyScheme(widget.companyId, slabs, after < 0 ? 0 : after);
            if (context.mounted) Navigator.pop(context);
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}
