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
import '../../models/shop.dart';
import '../../models/tracking.dart';
import '../../models/user.dart';
import '../../services/gps_service.dart';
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
  final Shop? shop; // shop at this place (≤ 60 m), if any
  ActivityStop(this.n, this.lat, this.lng, this.from, this.to, this.readings, this.shop);
  Duration get stay => to.difference(from);
  bool get long => stay.inMinutes >= 5;
}

/// "Order Booker Activity": route on the map (road or straight), A / B, numbered stops, shops, stop list.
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
  final _map = MapController();

  // road route cache (OSRM)
  final Map<String, List<LatLng>> _roadCache = {};
  final Set<String> _roadLoading = {};

  static const stopRadius = 60.0; // m
  static const shopRadius = 60.0; // m

  @override
  void initState() {
    super.initState();
    _user = widget.userId ?? '';
    final now = DateTime.now();
    final t = DateTime(now.year, now.month, now.day);
    _days = DateTimeRange(start: t, end: t);
  }

  List<LocationPing> _path(TrackingController tracking) {
    final from = DateTime(_days.start.year, _days.start.month, _days.start.day);
    final to = DateTime(_days.end.year, _days.end.month, _days.end.day).add(const Duration(days: 1));
    final fm = _from.hour * 60 + _from.minute, tm = _to.hour * 60 + _to.minute;
    final l = tracking.pings.where((p) {
      if (p.userId != _user || p.time.isBefore(from) || !p.time.isBefore(to)) return false;
      final m = p.time.hour * 60 + p.time.minute;
      return m >= fm && m <= tm;
    }).toList()
      ..sort((a, b) => a.time.compareTo(b.time));
    return l;
  }

  List<ActivityStop> _stops(List<LocationPing> path, List<Shop> shops) {
    final out = <ActivityStop>[];
    var i = 0;
    while (i < path.length) {
      var j = i;
      var sLat = path[i].lat, sLng = path[i].lng;
      while (j + 1 < path.length &&
          GpsService.distanceMeters(sLat, sLng, path[j + 1].lat, path[j + 1].lng) <= stopRadius &&
          path[j + 1].time.difference(path[j].time).inMinutes < 30) {
        j++;
      }
      final n = j - i + 1;
      final dur = path[j].time.difference(path[i].time);
      // a stop = stayed ≥ 2 min, or a check-in (order / recovery) happened here
      final checkIn = path.sublist(i, j + 1).any((p) => p.kind != PingKind.track);
      if (dur.inMinutes >= 2 || checkIn) {
        var lat = 0.0, lng = 0.0;
        for (var k = i; k <= j; k++) {
          lat += path[k].lat;
          lng += path[k].lng;
        }
        lat /= n;
        lng /= n;
        Shop? near;
        var best = shopRadius;
        for (final s in shops) {
          final d = GpsService.distanceMeters(lat, lng, s.lat!, s.lng!);
          if (d <= best) {
            best = d;
            near = s;
          }
        }
        out.add(ActivityStop(out.length + 1, lat, lng, path[i].time, path[j].time, n, near));
      }
      i = j + 1;
    }
    return out;
  }

  /// Road-following line from the free OSRM router (falls back to straight lines when offline).
  void _loadRoad(String key, List<LatLng> pts) {
    if (_roadCache.containsKey(key) || _roadLoading.contains(key) || pts.length < 2) return;
    _roadLoading.add(key);
    // OSRM takes up to ~100 points: keep evenly spaced ones (always first & last)
    final step = (pts.length / 90).ceil().clamp(1, 1 << 20);
    final sample = <LatLng>[for (var k = 0; k < pts.length; k += step) pts[k]];
    if (sample.last != pts.last) sample.add(pts.last);
    final coords = sample.map((p) => '${p.longitude.toStringAsFixed(6)},${p.latitude.toStringAsFixed(6)}').join(';');
    http
        .get(Uri.parse('https://router.project-osrm.org/route/v1/driving/$coords?overview=full&geometries=geojson'))
        .timeout(const Duration(seconds: 20))
        .then((res) {
      if (res.statusCode != 200) return;
      final b = jsonDecode(res.body) as Map<String, dynamic>;
      final routes = b['routes'] as List?;
      if (routes == null || routes.isEmpty) return;
      final c = ((routes.first as Map)['geometry'] as Map)['coordinates'] as List;
      final line = [for (final e in c) LatLng((e[1] as num).toDouble(), (e[0] as num).toDouble())];
      if (mounted && line.length > 1) setState(() => _roadCache[key] = line);
    }).catchError((_) {}).whenComplete(() => _roadLoading.remove(key));
  }

  String _dur(Duration d) => d.inHours > 0 ? '${d.inHours}h ${d.inMinutes % 60}m' : '${d.inMinutes} min';
  String _t(TimeOfDay t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final tracking = context.watch<TrackingController>();
    final users = context.watch<UserController>();
    final shopsC = context.watch<ShopController>();
    final me = context.watch<AuthController>().user!;
    final staff = me.role.isField ? [me] : users.fieldUsers;
    if (_user.isEmpty && staff.isNotEmpty) _user = staff.first.id;
    final u = users.byId(_user);
    final path = _user.isEmpty ? <LocationPing>[] : _path(tracking);
    final withLoc = shopsC.activeShops.where((s) => s.lat != null && s.lng != null).toList();
    final stops = _stops(path, withLoc);
    final points = path.map((p) => LatLng(p.lat, p.lng)).toList();
    final km = tracking.distanceKm(path);
    final visited = {for (final s in stops) if (s.shop != null) s.shop!.id};
    // shops to show: this booker's route + any visited
    final routeShops = withLoc.where((s) => (u != null && u.routeId.isNotEmpty && s.routeId == u.routeId) || visited.contains(s.id)).toList();

    final key = '$_user|${_days.start}|${_days.end}|${_t(_from)}|${_t(_to)}|${path.length}';
    if (_road) _loadRoad(key, points);
    final line = _road ? (_roadCache[key] ?? points) : points;

    return ShellPage(
      title: 'Booker Activity',
      actions: [
        IconButton(
          tooltip: 'Legend & details',
          icon: const Icon(Icons.info_outline_rounded),
          onPressed: () => _legend(context),
        ),
      ],
      body: Column(children: [
        // ---------- filters ----------
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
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
        // ---------- map ----------
        Expanded(
          flex: 5,
          child: Stack(children: [
            FlutterMap(
              key: ValueKey('$_user${_days.start}${_days.end}'),
              mapController: _map,
              options: MapOptions(
                initialCenter: points.isEmpty ? defaultCenter : points.first,
                initialZoom: points.isEmpty ? 11 : 14,
                maxZoom: 19,
              maxZoom: 19,
                initialCameraFit: points.length > 1
                    ? CameraFit.coordinates(coordinates: points, padding: const EdgeInsets.all(40), maxZoom: 17)
                    : null,
              ),
              children: [
                ...mapTiles(_satellite),
                if (line.length > 1)
                  PolylineLayer(polylines: [
                    Polyline(points: line, strokeWidth: 6, color: Colors.white.withValues(alpha: 0.8)),
                    Polyline(points: line, strokeWidth: 3.5, color: AppColors.blue),
                  ]),
                MarkerLayer(markers: [
                  for (final s in routeShops)
                    Marker(
                      point: LatLng(s.lat!, s.lng!),
                      width: 110,
                      height: 44,
                      alignment: Alignment.topCenter,
                      child: _ShopPin(name: s.name, visited: visited.contains(s.id)),
                    ),
                  for (final s in stops)
                    Marker(
                      point: LatLng(s.lat, s.lng),
                      width: 26,
                      height: 26,
                      child: _StopDot(n: s.n, long: s.long),
                    ),
                  if (points.isNotEmpty)
                    Marker(point: points.first, width: 30, height: 30, child: const _Letter('A', AppColors.green)),
                  if (points.length > 1)
                    Marker(point: points.last, width: 30, height: 30, child: const _Letter('B', AppColors.red)),
                ]),
              ],
            ),
            Positioned(
              right: 8,
              top: 8,
              child: Material(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                elevation: 2,
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => setState(() => _road = !_road),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(_road ? Icons.alt_route_rounded : Icons.timeline_rounded, size: 16, color: AppColors.blue),
                      const SizedBox(width: 4),
                      Text(_road ? (_roadCache.containsKey(key) ? 'Road route' : 'Road route…') : 'Straight lines',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.black87)),
                    ]),
                  ),
                ),
              ),
            ),
          ]),
        ),
        // ---------- summary + stops ----------
        Expanded(
          flex: 4,
          child: ListView(padding: const EdgeInsets.fromLTRB(12, 10, 12, 16), children: [
            Row(children: [
              _stat('GPS readings', '${path.length}', Icons.gps_fixed_rounded, AppColors.blue),
              _stat('Unique stops', '${stops.length}', Icons.place_rounded, AppColors.amber),
              _stat('Customers', '${visited.length}', Icons.storefront_rounded, AppColors.purple),
              _stat('Distance', '${km.toStringAsFixed(1)} km', Icons.route_rounded, AppColors.green),
            ]),
            if (path.isNotEmpty) ...[
              const Gap(6),
              Text('${dateTimeFmt(path.first.time)}  →  ${dateTimeFmt(path.last.time)}',
                  textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, color: AppColors.muted)),
            ],
            const SectionTitle('Stops'),
            if (path.isEmpty)
              const Text('No GPS readings in this time. Duty must be ON for tracking.', style: TextStyle(color: AppColors.muted)),
            if (path.isNotEmpty && stops.isEmpty) const Text('Kept moving – no stop of 2+ minutes', style: TextStyle(color: AppColors.muted)),
            for (final s in stops)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: AppCard(
                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                  onTap: () => _map.move(LatLng(s.lat, s.lng), 17),
                  child: Row(children: [
                    _StopDot(n: s.n, long: s.long),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(s.shop?.name ?? 'Unknown place (no shop here)',
                            style: TextStyle(fontWeight: FontWeight.w600, color: s.shop == null ? AppColors.muted : null)),
                        Text('${timeFmt(s.from)} – ${timeFmt(s.to)} · ${s.readings} readings',
                            style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                      ]),
                    ),
                    Text(_dur(s.stay),
                        style: TextStyle(fontWeight: FontWeight.w700, color: s.long ? AppColors.red : AppColors.text)),
                  ]),
                ),
              ),
            const Gap(4),
            Center(
              child: Text('Map © OpenStreetMap / Esri · route © OSRM · ${AppConfig.poweredBy}',
                  style: const TextStyle(fontSize: 10, color: AppColors.muted)),
            ),
          ]),
        ),
      ]),
    );
  }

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
              _row(const _Letter('A', AppColors.green), 'Start – first GPS reading'),
              _row(const _Letter('B', AppColors.red), 'End – last GPS reading'),
              _row(const _StopDot(n: 1, long: false), 'Stop (stayed 2+ minutes), numbered in order'),
              _row(const _StopDot(n: 1, long: true), 'Long stop – 5 minutes or more'),
              _row(const Icon(Icons.storefront_rounded, color: AppColors.purple), 'Customer (shop) – green = visited'),
              _row(Container(width: 26, height: 4, color: AppColors.blue), 'Route travelled (road or straight)'),
              const Gap(8),
              const Text('A GPS reading is taken every minute while duty is ON. "Customers" = shops where the booker stopped (within 60 m).',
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

class _StopDot extends StatelessWidget {
  final int n;
  final bool long;
  const _StopDot({required this.n, required this.long});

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

class _ShopPin extends StatelessWidget {
  final String name;
  final bool visited;
  const _ShopPin({required this.name, required this.visited});

  @override
  Widget build(BuildContext context) {
    final c = visited ? AppColors.green : AppColors.purple;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Container(
        constraints: const BoxConstraints(maxWidth: 108),
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.92), borderRadius: BorderRadius.circular(6)),
        child: Text(name, style: TextStyle(fontSize: 9, fontWeight: FontWeight.w700, color: c), overflow: TextOverflow.ellipsis),
      ),
      Icon(Icons.storefront_rounded, color: c, size: 20),
    ]);
  }
}
