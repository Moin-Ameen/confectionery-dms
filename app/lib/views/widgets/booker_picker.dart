import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/app_config.dart';
import '../../controllers/user_controller.dart';
import '../../models/user.dart';

/// "All bookers ▾" button – opens a list of bookers (and other field users) to filter a report.
/// Hidden for field users themselves (they only see their own data anyway).
class BookerFilterButton extends StatelessWidget {
  final String? value; // null = all
  final ValueChanged<String?> onChanged;
  final String allLabel;
  const BookerFilterButton({super.key, required this.value, required this.onChanged, this.allLabel = 'All bookers'});

  @override
  Widget build(BuildContext context) {
    final users = context.watch<UserController>();
    final name = value == null ? allLabel : (value!.isEmpty ? 'Unassigned' : users.nameOf(value!));
    return OutlinedButton.icon(
      icon: Icon(Icons.badge_rounded, size: 18, color: value == null ? null : AppColors.blue),
      label: Text(name, overflow: TextOverflow.ellipsis),
      onPressed: () async {
        final list = users.fieldUsers..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
        final r = await showModalBottomSheet<String>(
          context: context,
          showDragHandle: true,
          isScrollControlled: true,
          builder: (c) => SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.of(c).size.height * 0.7),
              child: ListView(shrinkWrap: true, children: [
                ListTile(
                  leading: const Icon(Icons.groups_rounded),
                  title: Text(allLabel),
                  trailing: value == null ? const Icon(Icons.check_rounded) : null,
                  onTap: () => Navigator.pop(c, '*'),
                ),
                for (final u in list)
                  ListTile(
                    leading: CircleAvatar(child: Text(u.name.isEmpty ? '?' : u.name[0].toUpperCase())),
                    title: Text(u.name),
                    subtitle: Text(u.role.label),
                    trailing: value == u.id ? const Icon(Icons.check_rounded) : null,
                    onTap: () => Navigator.pop(c, u.id),
                  ),
              ]),
            ),
          ),
        );
        if (r == null) return;
        onChanged(r == '*' ? null : r);
      },
    );
  }
}

/// Date range presets (All time / Today / 7 days / This month / 30 days / Custom). Returns null when cancelled.
/// Result: (range or null for all time, label).
Future<(DateTimeRange?, String)?> pickDateRangePreset(BuildContext context, String current) async {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final choice = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (c) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        for (final o in const ['All time', 'Today', 'Yesterday', 'Last 7 days', 'This month', 'Last 30 days', 'Custom…'])
          ListTile(title: Text(o), trailing: o == current ? const Icon(Icons.check_rounded) : null, onTap: () => Navigator.pop(c, o)),
      ]),
    ),
  );
  if (choice == null || !context.mounted) return null;
  switch (choice) {
    case 'Today':
      return (DateTimeRange(start: today, end: today), choice);
    case 'Yesterday':
      final y = today.subtract(const Duration(days: 1));
      return (DateTimeRange(start: y, end: y), choice);
    case 'Last 7 days':
      return (DateTimeRange(start: today.subtract(const Duration(days: 6)), end: today), choice);
    case 'This month':
      return (DateTimeRange(start: DateTime(now.year, now.month, 1), end: today), choice);
    case 'Last 30 days':
      return (DateTimeRange(start: today.subtract(const Duration(days: 29)), end: today), choice);
    case 'Custom…':
      final r = await showDateRangePicker(
        context: context,
        firstDate: DateTime(2020),
        lastDate: today,
        initialDateRange: DateTimeRange(start: DateTime(now.year, now.month, 1), end: today),
      );
      if (r == null) return null;
      String f(DateTime d) => '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
      return (r, '${f(r.start)} – ${f(r.end)}');
    default:
      return (null, 'All time');
  }
}

bool inDateRange(DateTime d, DateTimeRange? r) {
  if (r == null) return true;
  final from = DateTime(r.start.year, r.start.month, r.start.day);
  final to = DateTime(r.end.year, r.end.month, r.end.day).add(const Duration(days: 1));
  return !d.isBefore(from) && d.isBefore(to);
}
