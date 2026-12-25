import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:http/retry.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';

import '../../config/app_config.dart';
import '../../services/google_tiles.dart';
import '../../controllers/shop_controller.dart';
import '../../controllers/sync_controller.dart';
import '../../controllers/tracking_controller.dart';
import '../../controllers/user_controller.dart';
import '../../models/tracking.dart';
import '../../models/user.dart';
import '../shell/shell_page.dart';
import '../widgets/common.dart';
import 'route_history_view.dart';

final defaultCenter = LatLng(24.8607, 67.0011); // Karachi

const _ua = 'com.cashlifypos.confectionery_distribution';

/// OpenStreetMap blocks apps that do not identify themselves properly (grey / blocked tiles).
/// Every map request therefore carries an app User-Agent with a contact and a Referer, as the
/// OSM tile usage policy asks. flutter_map 8 also keeps downloaded tiles in a disk cache, so
/// areas already seen open fast and work with a weak signal.
const mapHeaders = {
  'User-Agent': 'CashlifyDistribution/1.0 (+https://cashlifypos.com; info@cashlifypos.com) $_ua',
  'Referer': 'https://cashlifypos.com/',
};

/// One shared HTTP client for all map layers (not closed when a map screen is left).
final http.Client _mapClient = RetryClient(http.Client());

NetworkTileProvider mapTileProvider([Map<String, String> extra = const {}]) =>
    NetworkTileProvider(headers: {...mapHeaders, ...extra}, httpClient: _mapClient, silenceExceptions: true);

/// Street map: OpenStreetMap (full detail down to street level everywhere, incl. small towns).
/// If OpenStreetMap refuses a tile, Esri World Street Map is used for that tile instead.
TileLayer osmTiles() => TileLayer(
      urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
      maxZoom: 20,
      maxNativeZoom: 19,
      fallbackUrl: 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Street_Map/MapServer/tile/{z}/{y}/{x}',
      userAgentPackageName: _ua,
      tileProvider: mapTileProvider(),
    );

/// Satellite with road and place names on top (Esri World Imagery + reference layers).
/// Esri has no close-up photos / labels for every town, so deeper zooms re-use (enlarge) the
/// last level that exists instead of showing "Map data not yet available".
List<Widget> satelliteLayers() => [
      TileLayer(
        urlTemplate: 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}',
        maxZoom: 20,
        maxNativeZoom: 17,
        userAgentPackageName: _ua,
        tileProvider: mapTileProvider(),
      ),
      TileLayer(
        urlTemplate: 'https://server.arcgisonline.com/ArcGIS/rest/services/Reference/World_Transportation/MapServer/tile/{z}/{y}/{x}',
        maxZoom: 20,
        maxNativeZoom: 16,
        userAgentPackageName: _ua,
        tileProvider: mapTileProvider(),
      ),
      TileLayer(
        urlTemplate:
            'https://server.arcgisonline.com/ArcGIS/rest/services/Reference/World_Boundaries_and_Places/MapServer/tile/{z}/{y}/{x}',
        maxZoom: 20,
        maxNativeZoom: 16,
        userAgentPackageName: _ua,
        tileProvider: mapTileProvider(),
      ),
    ];

/// Map tiles for a screen: Google Maps when the app has a Google key (best roads & names everywhere),
/// otherwise OpenStreetMap street map / Esri satellite. Switches to Google by itself once its session is ready.
List<Widget> mapTiles(bool satellite) => [
      ValueListenableBuilder<int>(
        valueListenable: GoogleTiles.instance.ready,
        builder: (_, __, ___) {
          final g = satellite ? GoogleTiles.instance.satellite() : GoogleTiles.instance.road();
          if (g != null) return g;
          return satellite ? Stack(fit: StackFit.expand, children: satelliteLayers()) : osmTiles();
        },
      ),
    ];

/// Small credit line required by the map providers.
String get mapCredit => GoogleTiles.instance.roadReady ? 'Map data ©Google' : 'Map © OpenStreetMap / Esri';

String agoText(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  return dateTimeFmt(t);
}

class LiveMapView extends StatefulWidget {
  const LiveMapView({super.key});

  @override
  State<LiveMapView> createState() => _LiveMapViewState();
}

class _LiveMapViewState extends State<LiveMapView> {
  final _map = MapController();
  bool _showShops = false;
  bool _satellite = false;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    // pull new positions every 30 s and refresh the "x min ago" labels
    _tick = Timer.periodic(const Duration(seconds: 30), (_) {
      context.read<SyncController>().syncNow();
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tracking = context.watch<TrackingController>();
    final users = context.watch<UserController>();
    final shops = context.watch<ShopController>();
    final sync = context.watch<SyncController>();
    final latest = tracking.latestByUser();
    final staff = users.fieldUsers.where((u) => latest.containsKey(u.id)).toList()
      ..sort((a, b) => latest[b.id]!.time.compareTo(latest[a.id]!.time));
    final center = staff.isEmpty ? defaultCenter : LatLng(latest[staff.first.id]!.lat, latest[staff.first.id]!.lng);

    return ShellPage(
      title: 'Live Location',
      actions: [
        IconButton(
          tooltip: _satellite ? 'Map' : 'Satellite',
          icon: Icon(_satellite ? Icons.map_rounded : Icons.satellite_alt_rounded),
          onPressed: () => setState(() => _satellite = !_satellite),
        ),
        IconButton(
          tooltip: 'Show shops',
          icon: Icon(_showShops ? Icons.store_rounded : Icons.store_outlined),
          onPressed: () => setState(() => _showShops = !_showShops),
        ),
        IconButton(icon: const Icon(Icons.refresh_rounded), onPressed: () => sync.syncNow()),
      ],
      body: Column(children: [
        Expanded(
          flex: 3,
          child: FlutterMap(
            mapController: _map,
            options: MapOptions(initialCenter: center, initialZoom: 12, maxZoom: 19),
            children: [
              ...mapTiles(_satellite),
              if (_showShops)
                MarkerLayer(markers: [
                  for (final s in shops.activeShops.where((s) => s.lat != null))
                    Marker(
                      point: LatLng(s.lat!, s.lng!),
                      width: 26,
                      height: 26,
                      child: const Icon(Icons.store_rounded, color: AppColors.purple, size: 22),
                    ),
                ]),
              MarkerLayer(markers: [
                for (final u in staff)
                  Marker(
                    point: LatLng(latest[u.id]!.lat, latest[u.id]!.lng),
                    width: 140,
                    height: 66,
                    alignment: Alignment.topCenter,
                    child: _Pin(user: u, ping: latest[u.id]!),
                  ),
              ]),
            ],
          ),
        ),
        Expanded(
          flex: 2,
          child: staff.isEmpty
              ? const EmptyState(
                  icon: Icons.location_off_outlined,
                  text: 'No live locations yet',
                  sub: 'Bookers & salesmen must turn "On duty" ON (drawer). With a server, all phones show here.')
              : ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: staff.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (_, i) {
                    final u = staff[i];
                    final p = latest[u.id]!;
                    final fresh = DateTime.now().difference(p.time).inMinutes < 15;
                    return AppCard(
                      onTap: () => _map.move(LatLng(p.lat, p.lng), 15),
                      child: Row(children: [
                        Stack(children: [
                          Avatar(u.initials, color: u.role == UserRole.booker ? AppColors.navy : AppColors.teal, size: 40),
                          Positioned(
                            right: 0,
                            bottom: 0,
                            child: Container(
                              width: 12,
                              height: 12,
                              decoration: BoxDecoration(
                                color: fresh ? AppColors.green : AppColors.muted,
                                shape: BoxShape.circle,
                                border: Border.all(color: Colors.white, width: 2),
                              ),
                            ),
                          ),
                        ]),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(u.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                            Text('${u.role.label} · ${agoText(p.time)}${p.label.isEmpty ? '' : ' · ${p.label}'}',
                                style: const TextStyle(fontSize: 12, color: AppColors.muted),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis),
                          ]),
                        ),
                        IconButton(
                          icon: const Icon(Icons.timeline_rounded),
                          onPressed: () => Navigator.push(
                              context, MaterialPageRoute(builder: (_) => RouteHistoryView(userId: u.id))),
                        ),
                      ]),
                    ).entrance(i);
                  },
                ),
        ),
      ]),
    );
  }
}

class _Pin extends StatelessWidget {
  final AppUser user;
  final LocationPing ping;
  const _Pin({required this.user, required this.ping});

  @override
  Widget build(BuildContext context) {
    final stale = DateTime.now().difference(ping.time).inMinutes >= 15;
    final c = stale ? AppColors.muted : (user.role == UserRole.booker ? AppColors.navy : AppColors.teal);
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: c,
          borderRadius: BorderRadius.circular(10),
          boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 6)],
        ),
        child: Text('${user.name.split(' ').first} · ${agoText(ping.time)}',
            style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700), overflow: TextOverflow.ellipsis),
      ),
      Icon(Icons.location_on_rounded, color: c, size: 32),
    ]);
  }
}
