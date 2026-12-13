import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/app_config.dart';
import '../../controllers/tracking_controller.dart';
import '../../controllers/user_controller.dart';
import '../../models/user.dart';
import '../widgets/common.dart';

/// Admin: duty timings – default on / off time + own timing per booker / salesman.
/// Duty (and GPS) goes on and off by itself on the staff phone.
class DutyScheduleView extends StatelessWidget {
  const DutyScheduleView({super.key});

  static String _fmt(String hm) {
    final p = hm.split(':');
    final h = int.tryParse(p.first) ?? 0, m = p.length > 1 ? p[1] : '00';
    return '${h % 12 == 0 ? 12 : h % 12}:$m ${h < 12 ? 'AM' : 'PM'}';
  }

  static Future<String?> _pick(BuildContext context, String current) async {
    final p = current.split(':');
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: int.tryParse(p.first) ?? 9, minute: p.length > 1 ? int.tryParse(p[1]) ?? 0 : 0),
    );
    if (t == null) return null;
    return '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final t = context.watch<TrackingController>();
    final users = context.watch<UserController>();
    final cfg = Map<String, dynamic>.from(t.dutyConfig);
    final on = (cfg['on'] ?? '09:00').toString(), off = (cfg['off'] ?? '18:00').toString();
    final offDays = ((cfg['offDays'] as List?) ?? const []).map((e) => '$e').toSet();
    final own = Map<String, dynamic>.from((cfg['users'] as Map?) ?? const {});
    final staff = users.fieldUsers..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

    Future<void> save(void Function(Map<String, dynamic>) change) async {
      final m = Map<String, dynamic>.from(t.dutyConfig);
      change(m);
      await t.saveDutyConfig(m);
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Duty Timings')),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 40), children: [
        AppCard(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(children: [
            SwitchListTile(
              value: t.scheduleOn,
              onChanged: (v) => save((m) => m['enabled'] = v),
              title: const Text('Automatic duty on / off', style: TextStyle(fontWeight: FontWeight.w700)),
              subtitle: const Text('Duty & GPS start and stop by itself at these times (app must be installed & logged in)',
                  style: TextStyle(fontSize: 12)),
            ),
            if (t.scheduleOn) ...[
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.login_rounded, color: AppColors.green),
                title: const Text('Duty on at'),
                trailing: Text(_fmt(on), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                onTap: () async {
                  final v = await _pick(context, on);
                  if (v != null) await save((m) => m['on'] = v);
                },
              ),
              ListTile(
                leading: const Icon(Icons.logout_rounded, color: AppColors.red),
                title: const Text('Duty off at'),
                trailing: Text(_fmt(off), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                onTap: () async {
                  final v = await _pick(context, off);
                  if (v != null) await save((m) => m['off'] = v);
                },
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Off days', style: TextStyle(fontSize: 12, color: AppColors.muted)),
                  const SizedBox(height: 4),
                  Wrap(spacing: 6, children: [
                    for (final d in const [(1, 'Mon'), (2, 'Tue'), (3, 'Wed'), (4, 'Thu'), (5, 'Fri'), (6, 'Sat'), (7, 'Sun')])
                      FilterChip(
                        label: Text(d.$2),
                        selected: offDays.contains('${d.$1}'),
                        onSelected: (v) => save((m) {
                          final s = {...offDays};
                          v ? s.add('${d.$1}') : s.remove('${d.$1}');
                          m['offDays'] = s.map(int.parse).toList();
                        }),
                      ),
                  ]),
                ]),
              ),
              const Divider(height: 1),
              SwitchListTile(
                value: t.dutyLocked,
                onChanged: (v) => save((m) => m['lock'] = v),
                title: const Text('Staff cannot switch duty off'),
                subtitle: const Text('During duty time only admin timing decides. Off = staff may also switch off themselves.',
                    style: TextStyle(fontSize: 12)),
              ),
            ],
          ]),
        ),
        if (t.scheduleOn) ...[
          const SectionTitle('Own timing per person'),
          if (staff.isEmpty) const EmptyState(icon: Icons.people_outline, text: 'No bookers / salesmen yet'),
          for (final u in staff)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: AppCard(
                padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
                child: Row(children: [
                  Avatar(u.initials, color: AppColors.teal, size: 36),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(u.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                      Builder(builder: (_) {
                        final (a, b) = t.dutyTimes(u.id);
                        return Text('${u.role.label} · ${_fmt(a)} – ${_fmt(b)}${t.hasOwnTimes(u.id) ? '' : ' (default)'}',
                            style: const TextStyle(fontSize: 12, color: AppColors.muted));
                      }),
                    ]),
                  ),
                  TextButton(
                    onPressed: () async {
                      final (a0, b0) = t.dutyTimes(u.id);
                      final a = await _pick(context, a0);
                      if (a == null || !context.mounted) return;
                      showSnack(context, 'Now pick duty OFF time for ${u.name}');
                      final b = await _pick(context, b0);
                      if (b == null) return;
                      await save((m) {
                        final us = Map<String, dynamic>.from((m['users'] as Map?) ?? const {});
                        us[u.id] = {'on': a, 'off': b};
                        m['users'] = us;
                      });
                    },
                    child: const Text('Set'),
                  ),
                  if (own.containsKey(u.id))
                    IconButton(
                      tooltip: 'Use default',
                      icon: const Icon(Icons.undo_rounded),
                      onPressed: () => save((m) {
                        final us = Map<String, dynamic>.from((m['users'] as Map?) ?? const {});
                        us.remove(u.id);
                        m['users'] = us;
                      }),
                    ),
                ]),
              ),
            ),
        ],
      ]),
    );
  }
}
