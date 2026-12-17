import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/app_config.dart';
import '../../controllers/shop_controller.dart';
import '../widgets/common.dart';

/// Owner: early payment discount – "bill paid in full within N days → X off".
class EarlyPayView extends StatefulWidget {
  const EarlyPayView({super.key});

  @override
  State<EarlyPayView> createState() => _EarlyPayViewState();
}

class _EarlyPayViewState extends State<EarlyPayView> {
  late String _type;
  final List<(TextEditingController, TextEditingController)> _rows = [];

  @override
  void initState() {
    super.initState();
    final shops = context.read<ShopController>();
    _type = shops.earlyPayType;
    for (final s in shops.earlyPaySlabs) {
      _rows.add((TextEditingController(text: '${s.$1}'), TextEditingController(text: num2(s.$2).replaceAll(',', ''))));
    }
    if (_rows.isEmpty) _addRow();
  }

  void _addRow() => _rows.add((TextEditingController(), TextEditingController()));

  String get _unit => switch (_type) {
        'ctn' => 'Rs per carton',
        'pct' => '% of bill',
        _ => 'Rs per bill',
      };

  Future<void> _save() async {
    final slabs = <(int, double)>[];
    final seen = <int>{};
    for (final r in _rows) {
      final d = int.tryParse(r.$1.text.trim()) ?? 0;
      final v = double.tryParse(r.$2.text.trim()) ?? 0;
      if (r.$1.text.trim().isEmpty && r.$2.text.trim().isEmpty) continue;
      if (d <= 0 || v <= 0) {
        showSnack(context, 'Every line needs days and discount more than 0', error: true);
        return;
      }
      if (_type == 'pct' && v >= 100) {
        showSnack(context, 'Percent must be less than 100', error: true);
        return;
      }
      if (!seen.add(d)) {
        showSnack(context, '$d days is written twice', error: true);
        return;
      }
      slabs.add((d, v));
    }
    slabs.sort((a, b) => a.$1.compareTo(b.$1));
    await context.read<ShopController>().saveEarlyPay(_type, slabs);
    if (!mounted) return;
    showSnack(context, slabs.isEmpty ? 'Early payment discount is OFF' : 'Saved – ${slabs.length} rule(s)');
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Early Payment Discount')),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 100), children: [
        const Text(
          'When a shop pays its WHOLE bill within the days below (counted from the bill date), '
          'the booker collects less and the rest is given as discount. Shortest days = best discount. '
          'Leave empty to switch off.',
          style: TextStyle(color: AppColors.muted),
        ),
        const SectionTitle('Discount is'),
        SegmentedButton<String>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: 'bill', label: Text('Rs per bill')),
            ButtonSegment(value: 'ctn', label: Text('Rs per carton')),
            ButtonSegment(value: 'pct', label: Text('% of bill')),
          ],
          selected: {_type},
          onSelectionChanged: (v) => setState(() => _type = v.first),
        ),
        const SectionTitle('Rules'),
        for (var i = 0; i < _rows.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(children: [
              const Text('Paid within '),
              SizedBox(width: 70, child: NumField(_rows[i].$1, 'Days', decimal: false)),
              const Text('  days → '),
              Expanded(child: NumField(_rows[i].$2, _unit)),
              IconButton(
                icon: const Icon(Icons.delete_outline_rounded, color: AppColors.red),
                onPressed: () => setState(() => _rows.removeAt(i)),
              ),
            ]),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            icon: const Icon(Icons.add_rounded),
            label: const Text('Add rule'),
            onPressed: () => setState(_addRow),
          ),
        ),
        const Gap(),
        const AppCard(
          child: Text(
            'Example: 7 days → 100, 12 days → 90.  Bill of 5,000 paid on day 5 → booker collects 4,900.  '
            'Paid on day 10 → collects 4,910.  Day 13 or later → no discount.  '
            'Discount shows on the slip and goes to the shop khata only when the slip is approved.',
            style: TextStyle(fontSize: 12),
          ),
        ),
      ]),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: FilledButton.icon(onPressed: _save, icon: const Icon(Icons.check_rounded), label: const Text('Save')),
        ),
      ),
    );
  }
}
