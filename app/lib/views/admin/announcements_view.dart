import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/app_config.dart';
import '../../controllers/announcement_controller.dart';
import '../../controllers/auth_controller.dart';
import '../../controllers/user_controller.dart';
import '../../models/announcement.dart';
import '../../models/user.dart';
import '../shell/shell_page.dart';
import '../widgets/common.dart';

/// Office sends messages to bookers / salesmen; they see them in the app (+ phone notification).
class AnnouncementsView extends StatelessWidget {
  const AnnouncementsView({super.key});

  @override
  Widget build(BuildContext context) {
    final ac = context.watch<AnnouncementController>();
    final users = context.watch<UserController>();
    final me = context.watch<AuthController>().user!;
    final office = !me.role.isField;
    final list = ac.visible;
    final staff = users.fieldUsers;

    return ShellPage(
      title: 'Announcements',
      fab: office
          ? FloatingActionButton.extended(
              onPressed: () => _compose(context),
              icon: const Icon(Icons.campaign_rounded),
              label: const Text('New message'),
            )
          : null,
      body: list.isEmpty
          ? EmptyState(icon: Icons.campaign_outlined, text: office ? 'No message sent yet' : 'No message from office yet')
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
              itemCount: list.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (_, i) {
                final a = list[i];
                final unread = !office && !a.readBy.containsKey(me.id);
                final targets = a.to.isEmpty ? staff : staff.where((u) => a.to.contains(u.id)).toList();
                final read = targets.where((u) => a.readBy.containsKey(u.id)).length;
                return AppCard(
                  onTap: () {
                    if (!office) ac.markRead(a);
                    _open(context, a, office);
                  },
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Icon(Icons.campaign_rounded, color: unread ? AppColors.red : AppColors.blue),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(a.title.isEmpty ? 'Message' : a.title,
                            style: TextStyle(fontWeight: unread ? FontWeight.w800 : FontWeight.w600)),
                        const SizedBox(height: 2),
                        Text(a.body, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
                        const SizedBox(height: 4),
                        Text(
                          '${dateTimeFmt(a.at)} · ${users.nameOf(a.by)}'
                          '${office ? ' · to ${a.to.isEmpty ? 'everyone' : '${a.to.length} people'} · read $read/${targets.length}' : ''}',
                          style: const TextStyle(fontSize: 11, color: AppColors.muted),
                        ),
                      ]),
                    ),
                    if (unread) const StatusChip('new', color: AppColors.red),
                  ]),
                );
              },
            ),
    );
  }

  void _open(BuildContext context, Announcement a, bool office) {
    final users = context.read<UserController>();
    final staff = users.fieldUsers;
    final targets = a.to.isEmpty ? staff : staff.where((u) => a.to.contains(u.id)).toList();
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(c).size.height * 0.8),
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: [
            Text(a.title.isEmpty ? 'Message' : a.title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            Text('${dateTimeFmt(a.at)} · ${users.nameOf(a.by)}', style: const TextStyle(fontSize: 12, color: AppColors.muted)),
            const Gap(10),
            SelectableText(a.body, style: const TextStyle(fontSize: 15)),
            if (office) ...[
              const SectionTitle('Who read it'),
              for (final u in targets)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(a.readBy.containsKey(u.id) ? Icons.done_all_rounded : Icons.schedule_rounded,
                      color: a.readBy.containsKey(u.id) ? AppColors.green : AppColors.muted),
                  title: Text(u.name),
                  trailing: Text(
                      a.readBy.containsKey(u.id) ? dateTimeFmt(DateTime.tryParse(a.readBy[u.id]!) ?? a.at) : 'not yet',
                      style: const TextStyle(fontSize: 12)),
                ),
              const Gap(8),
              OutlinedButton.icon(
                icon: const Icon(Icons.delete_outline_rounded, color: AppColors.red),
                label: const Text('Delete message'),
                onPressed: () async {
                  final ok = await confirmDialog(c, 'Delete message?', 'It is removed from every phone.', ok: 'Delete', color: AppColors.red);
                  if (!ok || !c.mounted) return;
                  await c.read<AnnouncementController>().remove(a);
                  if (c.mounted) Navigator.pop(c);
                },
              ),
            ],
          ]),
        ),
      ),
    );
  }

  Future<void> _compose(BuildContext context) async {
    final title = TextEditingController();
    final body = TextEditingController();
    final staff = context.read<UserController>().fieldUsers;
    final picked = <String>{};
    var everyone = true;
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(c).viewInsets.bottom),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('New message', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              const Gap(10),
              TextField(controller: title, decoration: const InputDecoration(labelText: 'Title (e.g. New scheme on Deer)')),
              const Gap(8),
              TextField(controller: body, minLines: 3, maxLines: 6, decoration: const InputDecoration(labelText: 'Message')),
              const Gap(8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: everyone,
                onChanged: (v) => set(() => everyone = v),
                title: const Text('Send to all bookers & salesmen'),
              ),
              if (!everyone)
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final u in staff)
                    FilterChip(
                      label: Text(u.name),
                      selected: picked.contains(u.id),
                      onSelected: (v) => set(() => v ? picked.add(u.id) : picked.remove(u.id)),
                    ),
                ]),
              const Gap(14),
              FilledButton.icon(
                icon: const Icon(Icons.send_rounded),
                label: const Text('Send'),
                onPressed: () => Navigator.pop(c, true),
              ),
            ]),
          ),
        ),
      ),
    );
    if (ok != true || !context.mounted) return;
    if (!everyone && picked.isEmpty) {
      showSnack(context, 'Pick at least one person', error: true);
      return;
    }
    final err = await context.read<AnnouncementController>().send(title.text, body.text, everyone ? [] : picked.toList());
    if (context.mounted) handleResult(context, err, success: 'Message sent – it reaches phones on their next sync');
  }
}

/// Dashboard banner for new messages from the office (field staff).
class AnnouncementBanner extends StatelessWidget {
  const AnnouncementBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final ac = context.watch<AnnouncementController>();
    final unread = ac.unreadForMe;
    if (unread.isEmpty) return const SizedBox.shrink();
    final a = unread.first;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: AppCard(
        gradient: AppColors.soft(AppColors.red),
        onTap: () {
          ac.markRead(a);
          const AnnouncementsView()._open(context, a, false);
        },
        child: Row(children: [
          const Icon(Icons.campaign_rounded, color: Colors.white),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(unread.length > 1 ? '${unread.length} new messages from office' : 'Message from office',
                  style: const TextStyle(color: Colors.white70, fontSize: 12)),
              Text(a.title.isEmpty ? a.body : a.title,
                  maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
            ]),
          ),
          const Icon(Icons.chevron_right_rounded, color: Colors.white),
        ]),
      ),
    );
  }
}
