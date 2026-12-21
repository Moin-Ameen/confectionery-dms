import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';

import '../../config/app_config.dart';
import '../../controllers/auth_controller.dart';
import '../../controllers/shop_controller.dart';
import '../../controllers/tracking_controller.dart';
import '../../controllers/user_controller.dart';
import '../../models/base_model.dart';
import '../../models/shop.dart';
import '../../models/tracking.dart';
import '../../models/user.dart';
import '../../services/gps_service.dart';
import '../../services/local_db.dart';
import '../shell/shell_page.dart';
import '../widgets/booker_picker.dart';
import '../widgets/common.dart';
import 'live_map_view.dart';

/// A place where the booker stayed (GPS points close together).
class ActivityStop {
  final int n;
  final double lat, lng;
  final DateTime from, to;
  final int readings;
  final String shopName; // '' = no shop known here
  final String work; // "Order #12", "Recovery …" done here
  ActivityStop(this.n, this.lat, this.lng, this.from, this.to, this.readings, this.shopName, this.work);
  Duration get stay => to.difference(from);
  bool get long => stay.inMinutes >= 5;
}

/// Warehouse / office the riders leave from and come back to (set by admin).
(double, double, String)? depotOf(ShopController shops) {
  final d = shops.generalRule('depot');
  if (d is! Map) return null;
  final lat = d['lat'], lng = d['lng'];
  if (lat is! num || lng is! num) return null;
  return (lat.toDouble(), lng.toDouble(), toS(d['name']).isEmpty ? 'Warehouse' : toS(d['name']));
}

/// "Booker Activity": start point → route on roads → back; numbered stops with shop names, stop list.
class RouteHistoryView extends StatefulWidget {
  final String? userId;
  const RouteHistoryView({super.key, this.userId});

  @override
  State<RouteHistoryView> createState() => _RouteHistoryViewState();
}

class _RouteHistoryViewState extends State<RouteHistoryView> {
  String _user = '';
  late DateTimeRange _days;
  String _daysLabel = 'Today';
  TimeOfDay _from = const TimeOfDay(hour: 0, minute: 0);
  TimeOfDay _to = const TimeOfDay(hour: 23, minute: 59);
  bool _satellite = false;
  bool _road = true;
  bool _depotTrip = true; // draw warehouse → first point and last point → warehouse
  bool _filters = true;
  final _map = MapController();
  List<LatLng> _fitPoints = const [];

  final Map<String, List<LatLng>> _roadCache = {};
  final Set<String> _roadLoading = {};
  final Set<String> _roadFailed = {}; // router not reachable → GPS line only, no spinner

  static const stopRadius = 60.0; // m – readings closer than this are one stop
  static const shopRadius = 100.0; // m – a saved shop within this is named at the stop

  @override
  void initState() {
    super.initState();
    _user = widget.userId ?? '';
    final now = DateTime.now();
    final t = DateTime(now.year, now.month, now.day);
    _days = DateTimeRange(start: t, end: t);
  }

  List<LocationPing> _path(TrackingController tracking, [String? userId]) {
    final who = userId ?? _user;
    final from = DateTime(_days.start.year, _days.start.month, _days.start.day);
    final to = DateTime(_days.end.year, _days.end.month, _days.end.day).add(const Duration(days: 1));
    final fm = _from.hour * 60 + _from.minute, tm = _to.hour * 60 + _to.minute;
    return tracking.pings.where((p) {
      if (p.userId != who || p.time.isBefore(from) || !p.time.isBefore(to)) return false;
      final m = p.time.hour * 60 + p.time.minute;
      return m >= fm && m <= tm;
    }).toList()
      ..sort((a, b) => a.time.compareTo(b.time));
  }

  /// Shop of an order / recovery check-in ('' if unknown).
  String _shopOfRef(ShopController shops, String refId) {
    if (refId.isEmpty) return '';
    final db = LocalDb.instance;
    final m = db.get(Col.orders, refId) ?? db.get(Col.recoveries, refId);
    final sid = m == null ? (db.get(Col.shops, refId) != null ? refId : '') : toS(m['shopId']); // no-order visit: refId = shop
    return sid.isEmpty ? '' : (shops.shop(sid)?.name ?? '');
  }

  List<ActivityStop> _stops(List<LocationPing> path, List<Shop> located, ShopController shops) {
    final out = <ActivityStop>[];
    var i = 0;
    while (i < path.length) {
      var j = i;
      while (j + 1 < path.length &&
          GpsService.distanceMeters(path[i].lat, path[i].lng, path[j + 1].lat, path[j + 1].lng) <= stopRadius &&
          path[j + 1].time.difference(path[j].time).inMinutes < 30) {
        j++;
      }
      final group = path.sublist(i, j + 1);
      final dur = path[j].time.difference(path[i].time);
      final checkIns = group.where((p) => p.kind != PingKind.track).toList();
      if (dur.inMinutes >= 2 || checkIns.isNotEmpty) {
        var lat = 0.0, lng = 0.0;
        for (final p in group) {
          lat += p.lat;
          lng += p.lng;
        }
        lat /= group.length;
        lng /= group.length;
        // 1) shop from the work done here (order / recovery), 2) nearest saved shop
        var name = '';
        for (final c in checkIns) {
          name = _shopOfRef(shops, c.refId);
          if (name.isNotEmpty) break;
        }
        if (name.isEmpty) {
          var best = shopRadius;
          for (final s in located) {
            final d = GpsService.distanceMeters(lat, lng, s.lat!, s.lng!);
            if (d <= best) {
              best = d;
              name = s.name;
            }
          }
        }
        final work = checkIns.map((c) => c.label.split(' – ').first).where((e) => e.isNotEmpty).toSet().join(', ');
        out.add(ActivityStop(out.length + 1, lat, lng, path[i].time, path[j].time, group.length, name, work));
      }
      i = j + 1;
    }
    return out;
  }

  /// Road-following line from the free OSRM router (straight lines when offline).
  void _loadRoad(String key, List<LatLng> pts) {
    if (_roadCache.containsKey(key) || _roadLoading.contains(key) || _roadFailed.contains(key) || pts.length < 2) return;
    _roadLoading.add(key);
    final step = (pts.length / 90).ceil().clamp(1, 1 << 20);
    final sample = <LatLng>[for (var k = 0; k < pts.length; k += step) pts[k]];
    if (sample.last != pts.last) sample.add(pts.last);
    final coords = sample.map((p) => '${p.longitude.toStringAsFixed(6)},${p.latitude.toStringAsFixed(6)}').join(';');
    http
        .get(Uri.parse('https://router.project-osrm.org/route/v1/driving/$coords?overview=full&geometries=geojson'))
        .timeout(const Duration(seconds: 20))
        .then((res) {
      if (res.statusCode != 200) throw 'router ${res.statusCode}';
      final b = jsonDecode(res.body) as Map<String, dynamic>;
      final routes = b['routes'] as List?;
      if (routes == null || routes.isEmpty) throw 'no route';
      final c = ((routes.first as Map)['geometry'] as Map)['coordinates'] as List;
      final line = [for (final e in c) LatLng((e[1] as num).toDouble(), (e[0] as num).toDouble())];
      if (mounted && line.length > 1) setState(() => _roadCache[key] = line);
    }).catchError((_) {
      if (mounted) setState(() => _roadFailed.add(key));
    }).whenComplete(() => _roadLoading.remove(key));
  }

  String _dur(Duration d) => d.inHours > 0 ? '${d.inHours}h ${d.inMinutes % 60}m' : '${d.inMinutes} min';
  String _t(TimeOfDay t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  void _zoom(double by) {
    final c = _map.camera;
    _map.move(c.center, (c.zoom + by).clamp(3, 19).toDouble());
  }

  void _fit() {
    if (_fitPoints.isEmpty) return;
    if (_fitPoints.length == 1) {
      _map.move(_fitPoints.first, 16);
      return;
    }
    _map.fitCamera(CameraFit.coordinates(coordinates: _fitPoints, padding: const EdgeInsets.fromLTRB(40, 60, 40, 220), maxZoom: 17));
  }

  Future<void> _setDepot(BuildContext context) async {
    final shops = context.read<ShopController>();
    final cur = depotOf(shops);
    final name = TextEditingController(text: cur?.$3 ?? 'Warehouse');
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (c) => Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(c).viewInsets.bottom),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Starting point', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          const Text('Riders leave from here and come back here. Shown as the warehouse pin on every route.',
              style: TextStyle(color: AppColors.muted, fontSize: 12)),
          const Gap(10),
          TextField(controller: name, decoration: const InputDecoration(labelText: 'Name (e.g. MS Traders warehouse)')),
          const Gap(10),
          FilledButton.icon(
            icon: const Icon(Icons.my_location_rounded),
            label: const Text('Use my current location (I am there)'),
            onPressed: () => Navigator.pop(c, 'gps'),
          ),
          const Gap(8),
          OutlinedButton.icon(
            icon: const Icon(Icons.center_focus_strong_rounded),
            label: const Text('Use the centre of the map'),
            onPressed: () => Navigator.pop(c, 'center'),
          ),
          if (cur != null) ...[
            const Gap(8),
            TextButton(onPressed: () => Navigator.pop(c, 'remove'), child: const Text('Remove starting point')),
          ],
        ]),
      ),
    );
    if (choice == null || !context.mounted) return;
    if (choice == 'remove') {
      await shops.setRule('depot', <String, dynamic>{});
      return;
    }
    double lat, lng;
    if (choice == 'gps') {
      final p = await GpsService.instance.current();
      if (!context.mounted) return;
      if (p == null) {
        showSnack(context, 'Could not get location – turn on GPS', error: true);
        return;
      }
      lat = p.latitude;
      lng = p.longitude;
    } else {
      lat = _map.camera.center.latitude;
      lng = _map.camera.center.longitude;
    }
    await shops.setRule('depot', {'lat': lat, 'lng': lng, 'name': name.text.trim().isEmpty ? 'Warehouse' : name.text.trim()});
    if (context.mounted) showSnack(context, 'Starting point saved');
  }

  @override
  Widget build(BuildContext context) {
    final tracking = context.watch<TrackingController>();
    final users = context.watch<UserController>();
    final shops = context.watch<ShopController>();
    final me = context.watch<AuthController>().user!;
    final staff = me.role.isField ? [me] : users.fieldUsers;
    if (_user.isEmpty && staff.isNotEmpty) _user = staff.first.id;
    final u = users.byId(_user);
    final path = _user.isEmpty ? <LocationPing>[] : _path(tracking);
    final located = shops.activeShops.where((s) => s.lat != null && s.lng != null).toList();
    final stops = _stops(path, located, shops);
    final points = path.map((p) => LatLng(p.lat, p.lng)).toList();
    final km = tracking.distanceKm(path);
    final named = stops.where((s) => s.shopName.isNotEmpty).map((s) => s.shopName).toSet();
    final depot = depotOf(shops);
    final depotLL = depot == null ? null : LatLng(depot.$1, depot.$2);
    // shops to show on the map: this booker's route + any visited
    final routeShops =
        located.where((s) => (u != null && u.routeId.isNotEmpty && s.routeId == u.routeId) || named.contains(s.name)).toList();

    final key = '$_user|${_days.start}|${_days.end}|${_t(_from)}|${_t(_to)}|${path.length}';
    if (_road) _loadRoad(key, points);
    final line = _road ? (_roadCache[key] ?? points) : points;
    final withDepot = _depotTrip && depotLL != null && points.isNotEmpty;
    _fitPoints = [...points, if (depotLL != null) depotLL];

    return ShellPage(
      title: 'Booker Activity',
      actions: [
          IconButton(
            tooltip: _filters ? 'Hide filters' : 'Show filters',
            icon: Icon(_filters ? Icons.filter_alt_off_rounded : Icons.filter_alt_rounded),
            onPressed: () => setState(() => _filters = !_filters),
          ),
          if (!me.role.isField)
            IconButton(tooltip: 'All bookers summary', icon: const Icon(Icons.leaderboard_rounded), onPressed: () => _summary(context)),
          if (me.role.isAdminLevel)
            IconButton(tooltip: 'Starting point', icon: const Icon(Icons.warehouse_rounded), onPressed: () => _setDepot(context)),
          IconButton(tooltip: 'Legend & details', icon: const Icon(Icons.info_outline_rounded), onPressed: () => _legend(context)),
      ],
      body: Column(children: [
        if (_filters)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
            child: Column(children: [
              Row(children: [
                if (staff.length > 1)
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _user.isEmpty ? null : _user,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Booker / salesman', isDense: true),
                      items: [for (final x in staff) DropdownMenuItem(value: x.id, child: Text(x.name, overflow: TextOverflow.ellipsis))],
                      onChanged: (v) => setState(() => _user = v ?? ''),
                    ),
                  ),
                if (staff.length > 1) const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.date_range_rounded, size: 18),
                    label: Text(_daysLabel, overflow: TextOverflow.ellipsis),
                    onPressed: () async {
                      final r = await pickDateRangePreset(context, _daysLabel);
                      if (r == null) return;
                      final now = DateTime.now();
                      setState(() {
                        _days = r.$1 ?? DateTimeRange(start: now.subtract(const Duration(days: 30)), end: now);
                        _daysLabel = r.$1 == null ? 'Last 30 days' : r.$2;
                      });
                    },
                  ),
                ),
              ]),
              const SizedBox(height: 6),
              Row(children: [
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.schedule_rounded, size: 18),
                    label: Text('${_t(_from)} – ${_t(_to)}'),
                    onPressed: () async {
                      final a = await showTimePicker(context: context, initialTime: _from, helpText: 'FROM TIME');
                      if (a == null || !context.mounted) return;
                      final b = await showTimePicker(context: context, initialTime: _to, helpText: 'TO TIME');
                      if (b == null) return;
                      setState(() {
                        _from = a;
                        _to = b;
                      });
                    },
                  ),
                ),
                const SizedBox(width: 8),
                SegmentedButton<bool>(
                  showSelectedIcon: false,
                  style: const ButtonStyle(visualDensity: VisualDensity.compact),
                  segments: const [
                    ButtonSegment(value: false, label: Text('Map')),
                    ButtonSegment(value: true, label: Text('Satellite')),
                  ],
                  selected: {_satellite},
                  onSelectionChanged: (s) => setState(() => _satellite = s.first),
                ),
              ]),
            ]),
          ),
        Expanded(
          child: Stack(children: [
            // ---------- map (full area) ----------
            FlutterMap(
              key: ValueKey('$_user${_days.start}${_days.end}${_t(_from)}${_t(_to)}'),
              mapController: _map,
              options: MapOptions(
                initialCenter: points.isEmpty ? (depotLL ?? defaultCenter) : points.first,
                initialZoom: points.isEmpty ? 13 : 15,
                minZoom: 3,
                maxZoom: 19,
                interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
                initialCameraFit: _fitPoints.length > 1
                    ? CameraFit.coordinates(
                        coordinates: _fitPoints, padding: const EdgeInsets.fromLTRB(40, 60, 40, 220), maxZoom: 17)
                    : null,
              ),
              children: [
                ...mapTiles(_satellite),
                PolylineLayer(polylines: [
                  if (withDepot) ...[
                    Polyline(
                        points: [depotLL!, points.first],
                        strokeWidth: 3,
                        color: AppColors.green,
                        pattern: StrokePattern.dashed(segments: const [10, 8])),
                    Polyline(
                        points: [points.last, depotLL!],
                        strokeWidth: 3,
                        color: AppColors.red,
                        pattern: StrokePattern.dashed(segments: const [10, 8])),
                  ],
                  if (line.length > 1) ...[
                    Polyline(points: line, strokeWidth: 7, color: Colors.white.withValues(alpha: 0.85)),
                    Polyline(points: line, strokeWidth: 4, color: AppColors.blue),
                  ],
                ]),
                MarkerLayer(markers: [
                  for (final s in routeShops)
                    Marker(
                      point: LatLng(s.lat!, s.lng!),
                      width: 120,
                      height: 46,
                      alignment: Alignment.topCenter,
                      child: _ShopPin(name: s.name, visited: named.contains(s.name)),
                    ),
                  if (depotLL != null)
                    Marker(
                      point: depotLL,
                      width: 130,
                      height: 54,
                      alignment: Alignment.topCenter,
                      child: _DepotPin(name: depot!.$3),
                    ),
                  for (final s in stops)
                    Marker(
                      point: LatLng(s.lat, s.lng),
                      width: 130,
                      height: 48,
                      alignment: Alignment.center,
                      child: GestureDetector(onTap: () => _showStop(context, s), child: _StopPin(stop: s)),
                    ),
                  if (points.isNotEmpty)
                    Marker(point: points.first, width: 30, height: 30, child: const _Letter('A', AppColors.green)),
                  if (points.length > 1)
                    Marker(point: points.last, width: 30, height: 30, child: const _Letter('B', AppColors.red)),
                ]),
              ],
            ),
            // ---------- map buttons ----------
            Positioned(
              right: 10,
              top: 10,
              child: Column(children: [
                _mapBtn(_road ? Icons.alt_route_rounded : Icons.timeline_rounded, _road ? 'Road route' : 'Straight lines',
                    () => setState(() => _road = !_road),
                    active: _road),
                const SizedBox(height: 8),
                if (depotLL != null) ...[
                  _mapBtn(Icons.warehouse_rounded, 'Warehouse trip', () => setState(() => _depotTrip = !_depotTrip), active: _depotTrip),
                  const SizedBox(height: 8),
                ],
                _mapBtn(Icons.add_rounded, 'Zoom in', () => _zoom(1)),
                const SizedBox(height: 8),
                _mapBtn(Icons.remove_rounded, 'Zoom out', () => _zoom(-1)),
                const SizedBox(height: 8),
                _mapBtn(Icons.fit_screen_rounded, 'Whole route', _fit),
              ]),
            ),
            if (_road && points.length > 1 && !_roadCache.containsKey(key) && !_roadFailed.contains(key))
              const Positioned(
                left: 10,
                top: 10,
                child: Chip(label: Text('Loading road route…', style: TextStyle(fontSize: 11)), visualDensity: VisualDensity.compact),
              ),
            // ---------- summary + stops (drag up) ----------
            DraggableScrollableSheet(
              initialChildSize: 0.28,
              minChildSize: 0.12,
              maxChildSize: 0.85,
              snap: true,
              builder: (c, scroll) => Container(
                decoration: BoxDecoration(
                  color: Theme.of(context).scaffoldBackgroundColor,
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
                  boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 10)],
                ),
                child: ListView(controller: scroll, padding: const EdgeInsets.fromLTRB(12, 8, 12, 24), children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      margin: const EdgeInsets.only(bottom: 10),
                      decoration: BoxDecoration(color: AppColors.muted.withValues(alpha: 0.4), borderRadius: BorderRadius.circular(4)),
                    ),
                  ),
                  Row(children: [
                    _stat('GPS readings', '${path.length}', Icons.gps_fixed_rounded, AppColors.blue),
                    _stat('Stops', '${stops.length}', Icons.place_rounded, AppColors.amber),
                    _stat('Shops', '${named.length}', Icons.storefront_rounded, AppColors.purple),
                    _stat('Distance', '${km.toStringAsFixed(1)} km', Icons.route_rounded, AppColors.green),
                  ]),
                  if (path.isNotEmpty) ...[
                    const Gap(6),
                    Text('Left ${dateTimeFmt(path.first.time)}  →  last seen ${dateTimeFmt(path.last.time)}',
                        textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                  ],
                  const SectionTitle('Stops'),
                  if (path.isEmpty)
                    const Text('No GPS readings in this time. Duty must be ON for tracking.', style: TextStyle(color: AppColors.muted)),
                  if (path.isNotEmpty && stops.isEmpty)
                    const Text('Kept moving – no stop of 2+ minutes', style: TextStyle(color: AppColors.muted)),
                  for (final s in stops)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: AppCard(
                        padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                        onTap: () => _map.move(LatLng(s.lat, s.lng), 17.5),
                        child: Row(children: [
                          _NumDot(n: s.n, long: s.long),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(s.shopName.isEmpty ? 'No saved shop here' : s.shopName,
                                  style: TextStyle(fontWeight: FontWeight.w600, color: s.shopName.isEmpty ? AppColors.muted : null)),
                              Text('${timeFmt(s.from)} – ${timeFmt(s.to)}${s.work.isEmpty ? '' : ' · ${s.work}'}',
                                  style: const TextStyle(fontSize: 12, color: AppColors.muted), maxLines: 2, overflow: TextOverflow.ellipsis),
                            ]),
                          ),
                          Text(_dur(s.stay), style: TextStyle(fontWeight: FontWeight.w700, color: s.long ? AppColors.red : AppColors.text)),
                        ]),
                      ),
                    ),
                  const Gap(4),
                  Center(
                    child: Text('$mapCredit · ${AppConfig.poweredBy}',
                        style: const TextStyle(fontSize: 10, color: AppColors.muted)),
                  ),
                ]),
              ),
            ),
          ]),
        ),
      ]),
    );
  }

  /// Every booker / salesman for the chosen days: distance, readings, stops, shops visited, time out.
  void _summary(BuildContext context) {
    final tracking = context.read<TrackingController>();
    final users = context.read<UserController>();
    final shops = context.read<ShopController>();
    final located = shops.activeShops.where((s) => s.lat != null && s.lng != null).toList();
    final rows = [
      for (final u in users.fieldUsers)
        () {
          final p = _path(tracking, u.id);
          final st = _stops(p, located, shops);
          return (
            u,
            tracking.distanceKm(p),
            p.length,
            st.length,
            st.where((x) => x.shopName.isNotEmpty).map((x) => x.shopName).toSet().length,
            p.isEmpty ? null : p.first.time,
            p.isEmpty ? null : p.last.time,
            st.fold(Duration.zero, (a, x) => a + x.stay),
          );
        }(),
    ]..sort((a, b) => b.$2.compareTo(a.$2));
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(c).size.height * 0.8),
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: [
            Text('Bookers · $_daysLabel · ${_t(_from)}–${_t(_to)}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
            const Gap(8),
            if (rows.isEmpty) const Text('No bookers / salesmen yet'),
            for (final r in rows)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: AppCard(
                  onTap: () {
                    Navigator.pop(c);
                    setState(() => _user = r.$1.id);
                  },
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(child: Text(r.$1.name, style: const TextStyle(fontWeight: FontWeight.w700))),
                      Text('${r.$2.toStringAsFixed(1)} km', style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.green)),
                    ]),
                    const SizedBox(height: 4),
                    Text(
                        r.$3 == 0
                            ? 'No GPS readings (duty off / app not updated)'
                            : '${r.$5} shops · ${r.$4} stops (${_dur(r.$8)} stopped) · ${r.$3} readings\n'
                                'Out ${timeFmt(r.$6!)} → last ${timeFmt(r.$7!)}',
                        style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                  ]),
                ),
              ),
          ]),
        ),
      ),
    );
  }

  Widget _mapBtn(IconData i, String tip, VoidCallback onTap, {bool active = false}) => Material(
        color: active ? AppColors.blue : Colors.white,
        shape: const CircleBorder(),
        elevation: 3,
        child: IconButton(
          tooltip: tip,
          icon: Icon(i, color: active ? Colors.white : Colors.black87),
          onPressed: onTap,
        ),
      );

  void _showStop(BuildContext context, ActivityStop s) => showModalBottomSheet(
        context: context,
        showDragHandle: true,
        builder: (c) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('Stop ${s.n} · ${s.shopName.isEmpty ? 'No saved shop here' : s.shopName}',
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
              const Gap(6),
              KV('Arrived', timeFmt(s.from)),
              KV('Left', timeFmt(s.to)),
              KV('Stayed', _dur(s.stay), color: s.long ? AppColors.red : null),
              if (s.work.isNotEmpty) KV('Work done', s.work),
              KV('GPS readings', '${s.readings}'),
            ]),
          ),
        ),
      );

  Widget _stat(String k, String v, IconData i, Color c) => Expanded(
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 3),
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
          decoration: BoxDecoration(color: c.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(12)),
          child: Column(children: [
            Icon(i, size: 18, color: c),
            const SizedBox(height: 2),
            FittedBox(child: Text(v, style: const TextStyle(fontWeight: FontWeight.w800))),
            Text(k, style: const TextStyle(fontSize: 10, color: AppColors.muted), textAlign: TextAlign.center),
          ]),
        ),
      );

  void _legend(BuildContext context) => showModalBottomSheet(
        context: context,
        showDragHandle: true,
        builder: (c) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Details', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              const Gap(10),
              _row(const Icon(Icons.warehouse_rounded, color: AppColors.navy), 'Starting point (warehouse) – riders leave and come back here'),
              _row(const _Letter('A', AppColors.green), 'First GPS reading of the day'),
              _row(const _Letter('B', AppColors.red), 'Last GPS reading'),
              _row(const _NumDot(n: 1, long: false), 'Stop (2+ minutes) with time and shop name'),
              _row(const _NumDot(n: 1, long: true), 'Long stop – 5 minutes or more'),
              _row(const Icon(Icons.storefront_rounded, color: AppColors.purple), 'Shop – green = visited'),
              _row(Container(width: 26, height: 4, color: AppColors.blue), 'Route on the roads'),
              _row(Container(width: 26, height: 3, color: AppColors.green), 'Dashed: warehouse → first point / last point → warehouse'),
              const Gap(8),
              const Text(
                  'A reading is saved every minute while duty is ON – also with the phone locked and without internet. '
                  'Readings made offline reach here when the phone gets internet again.',
                  style: TextStyle(fontSize: 12, color: AppColors.muted)),
            ]),
          ),
        ),
      );

  Widget _row(Widget icon, String text) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(children: [SizedBox(width: 34, child: Center(child: icon)), const SizedBox(width: 10), Expanded(child: Text(text))]),
      );
}

class _Letter extends StatelessWidget {
  final String text;
  final Color color;
  const _Letter(this.text, this.color);

  @override
  Widget build(BuildContext context) => Container(
        width: 28,
        height: 28,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: 2),
          boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 4)],
        ),
        child: Text(text, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900)),
      );
}

class _NumDot extends StatelessWidget {
  final int n;
  final bool long;
  const _NumDot({required this.n, required this.long});

  @override
  Widget build(BuildContext context) => Container(
        width: 24,
        height: 24,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: long ? AppColors.red : AppColors.amber,
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: 2),
        ),
        child: FittedBox(
          child: Padding(
            padding: const EdgeInsets.all(2),
            child: Text('$n', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 11)),
          ),
        ),
      );
}

/// Numbered stop with its time and shop name under it.
class _StopPin extends StatelessWidget {
  final ActivityStop stop;
  const _StopPin({required this.stop});

  @override
  Widget build(BuildContext context) => Column(mainAxisSize: MainAxisSize.min, children: [
        _NumDot(n: stop.n, long: stop.long),
        Container(
          constraints: const BoxConstraints(maxWidth: 128),
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
          decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.92), borderRadius: BorderRadius.circular(5)),
          child: Text(
            '${timeFmt(stop.from)}${stop.shopName.isEmpty ? '' : ' ${stop.shopName}'}',
            style: TextStyle(fontSize: 9, fontWeight: FontWeight.w700, color: stop.long ? AppColors.red : Colors.black87),
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ]);
}

class _DepotPin extends StatelessWidget {
  final String name;
  const _DepotPin({required this.name});

  @override
  Widget build(BuildContext context) => Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          constraints: const BoxConstraints(maxWidth: 128),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(color: AppColors.navy, borderRadius: BorderRadius.circular(6)),
          child: Text(name,
              style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Colors.white), overflow: TextOverflow.ellipsis),
        ),
        const Icon(Icons.warehouse_rounded, color: AppColors.navy, size: 26),
      ]);
}

class _ShopPin extends StatelessWidget {
  final String name;
  final bool visited;
  const _ShopPin({required this.name, required this.visited});

  @override
  Widget build(BuildContext context) {
    final c = visited ? AppColors.green : AppColors.purple;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Container(
        constraints: const BoxConstraints(maxWidth: 118),
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.92), borderRadius: BorderRadius.circular(6)),
        child: Text(name, style: TextStyle(fontSize: 9, fontWeight: FontWeight.w700, color: c), overflow: TextOverflow.ellipsis),
      ),
      Icon(Icons.storefront_rounded, color: c, size: 20),
    ]);
  }
}
