import 'package:shared_preferences/shared_preferences.dart';

import '../models/announcement.dart';
import '../models/base_model.dart';
import '../models/user.dart';
import '../services/local_db.dart';
import '../services/notification_service.dart';
import 'base_controller.dart';
import 'shop_controller.dart';
import 'sync_controller.dart';

/// Office → bookers messages. New ones pop up as a phone notification after sync.
class AnnouncementController extends BaseController {
  final SyncController sync;
  final ShopController shops;
  bool _wasSyncing = false;

  AnnouncementController(this.sync, this.shops) {
    sync.addListener(() {
      if (_wasSyncing && !sync.syncing) checkNew();
      _wasSyncing = sync.syncing;
    });
  }

  List<Announcement> get all {
    final l = db.all(Col.announcements).map(Announcement.fromMap).toList();
    l.sort((a, b) => b.at.compareTo(a.at));
    return l;
  }

  /// Field staff: messages for them. Office: everything.
  List<Announcement> get visible {
    final u = Session.user;
    if (u == null) return [];
    return u.role.isField ? all.where((a) => a.isFor(u.id)).toList() : all;
  }

  List<Announcement> get unreadForMe {
    final u = Session.user;
    if (u == null || !u.role.isField) return [];
    return visible.where((a) => !a.readBy.containsKey(u.id)).toList();
  }

  Future<String?> send(String title, String body, List<String> to) async {
    if (title.trim().isEmpty && body.trim().isEmpty) return 'Write a message';
    final a = Announcement(id: newId(), title: title.trim(), body: body.trim(), to: to, by: Session.userId);
    await db.put(Col.announcements, a.toMap());
    await log('sent', 'Announcement', refId: a.id, details: a.title.isEmpty ? a.body : a.title);
    changed();
    return null;
  }

  Future<void> markRead(Announcement a) async {
    final u = Session.user;
    if (u == null || a.readBy.containsKey(u.id)) return;
    final m = db.get(Col.announcements, a.id);
    if (m == null) return;
    final cur = Announcement.fromMap(m);
    cur.readBy[u.id] = DateTime.now().toIso8601String();
    await db.put(Col.announcements, cur.toMap());
    changed();
  }

  Future<void> remove(Announcement a) async {
    await db.delete(Col.announcements, a.id);
    await log('deleted', 'Announcement', refId: a.id, details: a.title);
    changed();
  }

  /// Phone notification for each new unread message (once), and once a day for bills over the alert days.
  Future<void> checkNew() async {
    if (Session.user == null) return;
    final p = await SharedPreferences.getInstance();
    final today = DateTime.now().toIso8601String().substring(0, 10);
    if (p.getString('overdue:day') != today) {
      final od = shops.overdueBills();
      if (od.isNotEmpty) {
        final total = od.fold(0.0, (s, b) => s + b.pending);
        await NotificationService.instance.show(
            7001, '${od.length} bills over ${shops.alertDays} days not cleared', 'Pending Rs ${total.toStringAsFixed(0)} – open the app to see them');
      }
      await p.setString('overdue:day', today);
    }
    final list = unreadForMe;
    if (list.isEmpty) return;
    final shown = (p.getStringList('ann:shown') ?? const []).toSet();
    for (final a in list.where((a) => !shown.contains(a.id))) {
      await NotificationService.instance.show(a.id.hashCode & 0x7fffffff, a.title.isEmpty ? 'Message from office' : a.title, a.body);
      shown.add(a.id);
    }
    await p.setStringList('ann:shown', shown.toList());
  }
}
