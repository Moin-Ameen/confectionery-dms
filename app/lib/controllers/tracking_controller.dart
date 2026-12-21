import 'dart:async';

import 'package:geolocator/geolocator.dart';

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

  // ---------------- Duty schedule (admin: Settings → Business rules → Duty timings) ----------------
  Timer? _dutyTimer;
  bool? _lastShould;

  Map<String, dynamic> get dutyConfig => db.get(Col.appSettings, 'duty') ?? const {'id': 'duty'};
  bool get scheduleOn => dutyConfig['enabled'] == true;
  /// Staff cannot switch duty off themselves (during duty hours).
  bool get dutyLocked => dutyConfig['lock'] == true;

  /// (on, off) "HH:mm" for a user – own timing if admin set one, else the default.
  (String, String) dutyTimes(String userId) {
    final users = Map<String, dynamic>.from((dutyConfig['users'] as Map?) ?? const {});
    final own = users[userId];
    if (own is Map && toS(own['on']).isNotEmpty && toS(own['off']).isNotEmpty) return (toS(own['on']), toS(own['off']));
    final on = toS(dutyConfig['on']), off = toS(dutyConfig['off']);
    return (on.isEmpty ? '09:00' : on, off.isEmpty ? '18:00' : off);
  }

  bool hasOwnTimes(String userId) => ((dutyConfig['users'] as Map?) ?? const {})[userId] is Map;

  static int _min(String hm) {
    final p = hm.split(':');
    return (int.tryParse(p.first) ?? 0) * 60 + (p.length > 1 ? int.tryParse(p[1]) ?? 0 : 0);
  }

  /// Should this user be on duty right now by the schedule? null = no schedule.
  bool? shouldBeOn(String userId, [DateTime? at]) {
    if (!scheduleOn) return null;
    final off = (dutyConfig['offDays'] as List? ?? const []).map((e) => toI(e)).toSet();
    final t = at ?? DateTime.now();
    if (off.contains(t.weekday)) return false;
    final (a, b) = dutyTimes(userId);
    final now = t.hour * 60 + t.minute, s = _min(a), e = _min(b);
    return s <= e ? (now >= s && now < e) : (now >= s || now < e); // also night shifts
  }

  Future<void> saveDutyConfig(Map<String, dynamic> m) async {
    await db.put(Col.appSettings, {...m, 'id': 'duty'});
    await log('edited', 'Duty timings');
    _lastShould = null;
    changed();
  }

  /// Runs every minute: switches duty on / off by the schedule (only when the schedule changes state,
  /// so a booker can still start early / stay late).
  void _dutyTick() {
    final u = Session.user;
    if (u == null || !u.role.isField) {
      _lastShould = null;
      return;
    }
    final should = shouldBeOn(u.id);
    if (should == null) {
      _lastShould = null;
      return;
    }
    if (_lastShould == should) return;
    _lastShould = should;
    if (should && !onDuty) {
      setDuty(true, auto: true);
    } else if (!should && onDuty) {
      setDuty(false, auto: true);
    }
  }

  /// Start / stop duty tracking (bookers & salesmen).
  Future<String?> setDuty(bool on, {bool auto = false}) async {
    if (!on && !auto && dutyLocked && (shouldBeOn(Session.userId) ?? false)) {
      final (_, off) = dutyTimes(Session.userId);
      return 'Duty is set by admin – it goes off automatically at $off';
    }
    if (on) {
      final ok = await _gps.ensurePermission();
      if (!ok) return 'Please turn on location and allow permission';
      _s.onDuty = true;
      await log('duty-on', 'GPS', details: auto ? 'auto (duty timing)' : '');
      _start();
      await ping();
    } else {
      _s.onDuty = false;
      stop();
      await log('duty-off', 'GPS', details: auto ? 'auto (duty timing)' : '');
    }
    notifyListeners();
    return null;
  }

  /// Call on app start to resume tracking if duty was on.
  void resume() {
    if (_s.onDuty && Session.user != null && Session.isField) _start();
    _dutyTimer?.cancel();
    _dutyTimer = Timer.periodic(const Duration(minutes: 1), (_) => _dutyTick());
    Future.delayed(const Duration(seconds: 5), _dutyTick);
  }

  StreamSubscription<Position>? _stream;
  DateTime? _lastSaved;
  bool _saving = false;

  void _start() {
    _timer?.cancel();
    _stream?.cancel();
    // 1) location stream with a "Duty ON" notification: keeps recording with screen off / app in background
    try {
      _stream = Geolocator.getPositionStream(locationSettings: _gps.trackingSettings(AppConfig.gpsInterval)).listen(
        (pos) {
          if (!_s.onDuty || Session.user == null) return;
          final last = _lastSaved;
          if (last != null && DateTime.now().difference(last) < AppConfig.gpsInterval - const Duration(seconds: 5)) return;
          _save(pos.latitude, pos.longitude);
        },
        onError: (_) {},
        cancelOnError: false,
      );
    } catch (_) {}
    // 2) heartbeat: while standing still the stream is quiet (saves battery) → one reading every 4 minutes
    _timer = Timer.periodic(AppConfig.gpsInterval, (_) {
      final last = _lastSaved;
      if (last == null || DateTime.now().difference(last) >= const Duration(minutes: 4)) ping();
    });
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _stream?.cancel();
    _stream = null;
  }

  Future<void> ping() async {
    if (Session.user == null) return;
    final pos = await _gps.current();
    if (pos == null) return;
    await _save(pos.latitude, pos.longitude);
  }

  /// Saved on the phone first (works offline); sync sends it to the server when internet is back.
  Future<void> _save(double lat, double lng) async {
    if (_saving) return;
    _saving = true;
    try {
      final cur = LocationPing(id: newId(), userId: Session.userId, lat: lat, lng: lng);
      await db.put(Col.pings, cur.toMap());
      _lastSaved = DateTime.now();
      lastPingAt = _lastSaved;
      await _checkIdle(cur);
      notifyListeners();
    } finally {
      _saving = false;
    }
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

  static const noOrderReasons = ['Stock (maal) hai', 'Shop band hai', 'Paise nahi', 'Baad mein order dega', 'Owner nahi tha', 'Rate ka masla'];

  /// Booker visited the shop but got no order: reason + GPS saved (works offline).
  Future<String?> noOrder(String shopId, String shopName, String reason) async {
    if (reason.trim().isEmpty) return 'Choose a reason';
    final pos = await _gps.current();
    await db.put(
      Col.pings,
      LocationPing(
        id: newId(),
        userId: Session.userId,
        lat: pos?.latitude ?? 0,
        lng: pos?.longitude ?? 0,
        kind: PingKind.noOrder,
        refId: shopId,
        label: 'No order – $shopName: ${reason.trim()}',
      ).toMap(),
    );
    await log('no order', 'Visit', refId: shopId, details: '$shopName – ${reason.trim()}');
    changed();
    return null;
  }

  /// No-order visits (newest first); field users see their own.
  List<LocationPing> noOrderVisits() {
    final u = Session.user;
    final l = pings.where((p) => p.kind == PingKind.noOrder && (u == null || !u.role.isField || p.userId == u.id)).toList();
    l.sort((a, b) => b.time.compareTo(a.time));
    return l;
  }

  /// Metres from the phone to a point right now (null = no GPS).
  Future<double?> distanceTo(double lat, double lng) async {
    final pos = await _gps.current();
    if (pos == null) return null;
    return GpsService.distanceMeters(pos.latitude, pos.longitude, lat, lng);
  }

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
    stop();
    _dutyTimer?.cancel();
    super.dispose();
  }
}
