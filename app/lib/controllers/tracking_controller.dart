import 'dart:async';

import '../config/app_config.dart';
import '../models/base_model.dart';
import '../models/tracking.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/user.dart';
import '../services/gps_service.dart';
import '../services/local_db.dart';
import '../services/notification_service.dart';
import '../services/settings_service.dart';
import 'base_controller.dart';

class TrackingController extends BaseController {
  Timer? _timer;
  final _gps = GpsService.instance;
  final _s = SettingsService.instance;

  bool get onDuty => _s.onDuty;
  DateTime? lastPingAt;

  /// Start / stop duty tracking (bookers & salesmen).
  Future<String?> setDuty(bool on) async {
    if (on) {
      final ok = await _gps.ensurePermission();
      if (!ok) return 'Please turn on location and allow permission';
      _s.onDuty = true;
      await log('duty-on', 'GPS');
      _start();
      await ping();
    } else {
      _s.onDuty = false;
      _timer?.cancel();
      _timer = null;
      await log('duty-off', 'GPS');
    }
    notifyListeners();
    return null;
  }

  /// Call on app start to resume tracking if duty was on.
  void resume() {
    if (_s.onDuty && Session.user != null && Session.isField) _start();
  }

  void _start() {
    _timer?.cancel();
    _timer = Timer.periodic(AppConfig.gpsInterval, (_) => ping());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> ping() async {
    if (Session.user == null) return;
    final pos = await _gps.current();
    if (pos == null) return;
    final cur = LocationPing(id: newId(), userId: Session.userId, lat: pos.latitude, lng: pos.longitude);
    await db.put(Col.pings, cur.toMap());
    lastPingAt = DateTime.now();
    await _checkIdle(cur);
    notifyListeners();
  }

  // ---------------- Idle alert (20 m / 20 min, not at a shop) ----------------
  static const idleRadiusMeters = 20.0;
  static const idleMinutes = 20;
  static const shopRadiusMeters = 50.0;
  DateTime? _alertStopStart;
  String _alertId = '';

  Future<void> _checkIdle(LocationPing cur) async {
    final today = history(Session.userId, cur.time);
    var start = cur.time;
    for (final p in today.reversed) {
      if (GpsService.distanceMeters(p.lat, p.lng, cur.lat, cur.lng) > idleRadiusMeters) break;
      start = p.time;
    }
    final mins = cur.time.difference(start).inMinutes;
    if (mins < idleMinutes) return;

    // standing at a shop is normal work – no alert
    for (final m in db.all(Col.shops)) {
      final lat = m['lat'], lng = m['lng'];
      if (lat is! num || lng is! num) continue;
      if (GpsService.distanceMeters(lat.toDouble(), lng.toDouble(), cur.lat, cur.lng) <= shopRadiusMeters) return;
    }

    if (_alertStopStart == start && _alertId.isNotEmpty) {
      // same stop: keep the alert's duration up to date
      final m = db.get(Col.alerts, _alertId);
      if (m != null) {
        final a = GpsAlert.fromMap(m)
          ..to = cur.time
          ..minutes = mins;
        await db.put(Col.alerts, a.toMap());
      }
      return;
    }
    final a = GpsAlert(
      id: newId(),
      userId: Session.userId,
      lat: cur.lat,
      lng: cur.lng,
      from: start,
      to: cur.time,
      minutes: mins,
    );
    await db.put(Col.alerts, a.toMap());
    _alertStopStart = start;
    _alertId = a.id;
    await log('alert', 'GPS', refId: a.id, details: 'Stopped $mins min at one place (not a shop)');
  }

  List<GpsAlert> get alerts {
    final l = db.all(Col.alerts).map(GpsAlert.fromMap).toList();
    l.sort((a, b) => b.from.compareTo(a.from));
    return l;
  }

  int get unseenAlerts => alerts.where((a) => !a.seen).length;

  Future<void> markSeen(GpsAlert a) async {
    a.seen = true;
    a.seenBy = Session.userId;
    await db.put(Col.alerts, a.toMap());
    changed();
  }

  Future<void> markAllSeen() async {
    for (final a in alerts.where((a) => !a.seen)) {
      a.seen = true;
      a.seenBy = Session.userId;
      await db.put(Col.alerts, a.toMap());
    }
    changed();
  }

  /// Admin phone: show a phone notification for new alerts that arrived by sync.
  Future<void> notifyNewAlerts(String Function(String userId) nameOf) async {
    final u = Session.user;
    if (u == null || !u.role.isAdminLevel) return;
    final p = await SharedPreferences.getInstance();
    final done = (p.getStringList('notifiedAlerts') ?? []).toSet();
    final fresh = alerts.where((a) => !a.seen && !done.contains(a.id) && a.userId != u.id).toList();
    for (final a in fresh) {
      await NotificationService.instance.show(
        a.id.hashCode & 0x7fffffff,
        'GPS alert: ${nameOf(a.userId)}',
        'Stopped ${a.minutes}+ min at one place (not a shop) since ${_hm(a.from)}',
      );
      done.add(a.id);
    }
    if (fresh.isNotEmpty) await p.setStringList('notifiedAlerts', done.toList());
  }

  String _hm(DateTime t) =>
      '${(t.hour % 12 == 0 ? 12 : t.hour % 12)}:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';

  /// GPS check-in on order / recovery / visit. Returns (lat, lng) or null.
  Future<(double, double)?> checkIn(String kind, String refId, String label) async {
    final pos = await _gps.current();
    if (pos == null) return null;
    await db.put(
      Col.pings,
      LocationPing(
        id: newId(),
        userId: Session.userId,
        lat: pos.latitude,
        lng: pos.longitude,
        kind: kind,
        refId: refId,
        label: label,
      ).toMap(),
    );
    return (pos.latitude, pos.longitude);
  }

  List<LocationPing> get pings => db.all(Col.pings).map(LocationPing.fromMap).toList();

  /// Latest known position of each user (for the live map).
  Map<String, LocationPing> latestByUser() {
    final out = <String, LocationPing>{};
    for (final p in pings) {
      final cur = out[p.userId];
      if (cur == null || p.time.isAfter(cur.time)) out[p.userId] = p;
    }
    return out;
  }

  List<LocationPing> history(String userId, DateTime day) {
    final k = dayKey(day);
    final l = pings.where((p) => p.userId == userId && dayKey(p.time) == k).toList();
    l.sort((a, b) => a.time.compareTo(b.time));
    return l;
  }

  double distanceKm(List<LocationPing> path) {
    var d = 0.0;
    for (var i = 1; i < path.length; i++) {
      d += GpsService.distanceMeters(path[i - 1].lat, path[i - 1].lng, path[i].lat, path[i].lng);
    }
    return d / 1000;
  }

  // ---------------- Activity log ----------------
  List<ActivityLog> logs({String? userId, DateTime? day}) {
    var l = db.all(Col.logs).map(ActivityLog.fromMap);
    if (userId != null && userId.isNotEmpty) l = l.where((x) => x.userId == userId);
    if (day != null) {
      final k = dayKey(day);
      l = l.where((x) => dayKey(x.time) == k);
    }
    final list = l.toList();
    list.sort((a, b) => b.time.compareTo(a.time));
    return list;
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
