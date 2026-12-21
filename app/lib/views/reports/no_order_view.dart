import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/app_config.dart';
import '../../controllers/auth_controller.dart';
import '../../controllers/tracking_controller.dart';
import '../../controllers/user_controller.dart';
import '../../models/user.dart';
import '../shell/shell_page.dart';
import '../widgets/booker_picker.dart';
import '../widgets/common.dart';

/// Visits where the booker got no order, with the reason (booker-wise, by date).
class NoOrderView extends StatefulWidget {
  const NoOrderView({super.key});

  @override
  State<NoOrderView> createState() => _NoOrderViewState();
}

class _NoOrderViewState extends State<NoOrderView> {
  String? _booker;
  DateTimeRange? _range;
  String _label = 'All time';

  @override
  Widget build(BuildContext context) {
    final tracking = context.watch<TrackingController>();
    final users = context.watch<UserController>();
    final me = context.watch<AuthController>().user!;
    final list = tracking
        .noOrderVisits()
        .where((p) => (_booker == null || p.userId == _booker) && inDateRange(p.time, _range))
        .toList();
    // reason counts
    final counts = <String, int>{};
    for (final p in list) {
      final i = p.label.indexOf(': ');
      final r = i < 0 ? p.label : p.label.substring(i + 2);
      final key = r.split(' – ').first;
      counts[key] = (counts[key] ?? 0) + 1;
    }
    final top = counts.entries.toList()..sort((a, b) => b.value.compareTo(a.value));

    return ShellPage(
      title: 'No-order visits',
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
        Row(children: [
          if (!me.role.isField) ...[
            Expanded(child: BookerFilterButton(value: _booker, allLabel: 'All staff', onChanged: (v) => setState(() => _booker = v))),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: OutlinedButton.icon(
              icon: const Icon(Icons.date_range_rounded, size: 18),
              label: Text(_label, overflow: TextOverflow.ellipsis),
              onPressed: () async {
                final r = await pickDateRangePreset(context, _label);
                if (r != null) {
                  setState(() {
                    _range = r.$1;
                    _label = r.$2;
                  });
                }
              },
            ),
          ),
        ]),
        const Gap(),
        AppCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${list.length} visits without order', style: const TextStyle(fontWeight: FontWeight.w800)),
            const Gap(6),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final e in top.take(6)) Chip(label: Text('${e.key}: ${e.value}'), visualDensity: VisualDensity.compact),
            ]),
          ]),
        ),
        const Gap(),
        if (list.isEmpty) const EmptyState(icon: Icons.storefront_outlined, text: 'No such visits'),
        for (final p in list)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: AppCard(
              child: Row(children: [
                const Icon(Icons.do_not_disturb_on_rounded, color: AppColors.red),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(p.label.replaceFirst('No order – ', ''), style: const TextStyle(fontWeight: FontWeight.w600)),
                    Text('${users.nameOf(p.userId)} · ${dateTimeFmt(p.time)}',
                        style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                  ]),
                ),
              ]),
            ),
          ),
      ]),
    );
  }
}
