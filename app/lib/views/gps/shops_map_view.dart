import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';

import '../../config/app_config.dart';
import '../../controllers/shop_controller.dart';
import '../../models/shop.dart';
import '../booking/shops_view.dart';
import '../shell/shell_page.dart';
import '../widgets/common.dart';
import 'live_map_view.dart';

/// Every shop whose location was saved, on the map with its name and route.
/// Only users the owner allows (Users → permissions → Shops Map → View) see this screen.
class ShopsMapView extends StatefulWidget {
  const ShopsMapView({super.key});

  @override
  State<ShopsMapView> createState() => _ShopsMapViewState();
}

class _ShopsMapViewState extends State<ShopsMapView> {
  final _map = MapController();
  String? _route; // null = all routes
  bool _satellite = false;
  String _q = '';

  static const _palette = [
    AppColors.navy, AppColors.green, AppColors.purple, AppColors.amber, AppColors.teal, AppColors.red, AppColors.blue,
  ];

  @override
  Widget build(BuildContext context) {
    final shops = context.watch<ShopController>();
    final routes = shops.routes;
    Color colorOf(String routeId) {
      final i = routes.indexWhere((r) => r.id == routeId);
      return i < 0 ? AppColors.muted : _palette[i % _palette.length];
    }

    final q = _q.trim().toLowerCase();
    final all = shops.activeShops.where((s) => _route == null || s.routeId == _route).toList();
    final located = all
        .where((s) => s.lat != null && s.lng != null)
        .where((s) => q.isEmpty || s.name.toLowerCase().contains(q) || s.khataNo.toLowerCase().contains(q))
        .toList();
    final missing = all.where((s) => s.lat == null).length;
    final points = [for (final s in located) LatLng(s.lat!, s.lng!)];

    return ShellPage(
      title: 'Shops Map',
      actions: [
        IconButton(
          tooltip: _satellite ? 'Map' : 'Satellite',
          icon: Icon(_satellite ? Icons.map_rounded : Icons.satellite_alt_rounded),
          onPressed: () => setState(() => _satellite = !_satellite),
        ),
      ],
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
          child: Row(children: [
            Expanded(
              child: DropdownButtonFormField<String?>(
                initialValue: _route,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Route', isDense: true),
                items: [
                  const DropdownMenuItem(value: null, child: Text('All routes')),
                  for (final r in routes) DropdownMenuItem(value: r.id, child: Text(r.name, overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (v) => setState(() => _route = v),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(child: SearchField(hint: 'Shop / khata', onChanged: (v) => setState(() => _q = v))),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(children: [
            Text('${located.length} shops on map', style: const TextStyle(fontWeight: FontWeight.w700)),
            const Spacer(),
            if (missing > 0)
              Text('$missing without location', style: const TextStyle(fontSize: 12, color: AppColors.red)),
          ]),
        ),
        const SizedBox(height: 6),
        Expanded(
          child: FlutterMap(
            key: ValueKey('$_route$q'),
            mapController: _map,
            options: MapOptions(
              initialCenter: points.isEmpty ? defaultCenter : points.first,
              initialZoom: points.isEmpty ? 11 : 14,
              maxZoom: 19,
              initialCameraFit: points.length > 1
                  ? CameraFit.coordinates(coordinates: points, padding: const EdgeInsets.all(40), maxZoom: 17)
                  : null,
            ),
            children: [
              ...mapTiles(_satellite),
              MarkerLayer(markers: [
                for (final s in located)
                  Marker(
                    point: LatLng(s.lat!, s.lng!),
                    width: 120,
                    height: 50,
                    alignment: Alignment.topCenter,
                    child: GestureDetector(
                      onTap: () => _details(context, s, shops),
                      child: _ShopMarker(name: s.name, color: colorOf(s.routeId)),
                    ),
                  ),
              ]),
            ],
          ),
        ),
        if (routes.isNotEmpty && _route == null)
          SizedBox(
            height: 34,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              children: [
                for (final r in routes)
                  Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: Row(children: [
                      Icon(Icons.circle, size: 10, color: colorOf(r.id)),
                      const SizedBox(width: 4),
                      Text(r.name, style: const TextStyle(fontSize: 11)),
                    ]),
                  ),
              ],
            ),
          ),
      ]),
    );
  }

  void _details(BuildContext context, Shop s, ShopController shops) => showModalBottomSheet(
        context: context,
        showDragHandle: true,
        builder: (c) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(s.name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              const Gap(6),
              KV('Route', shops.routeName(s.routeId)),
              if (s.khataNo.isNotEmpty) KV('Khata no.', s.khataNo),
              if (s.owner.isNotEmpty) KV('Owner', s.owner),
              if (s.phone.isNotEmpty) KV('Phone', s.phone),
              if (s.area.isNotEmpty) KV('Area', s.area),
              const Gap(10),
              FilledButton.icon(
                icon: const Icon(Icons.storefront_rounded),
                label: const Text('Open shop'),
                onPressed: () {
                  Navigator.pop(c);
                  Navigator.push(context, MaterialPageRoute(builder: (_) => ShopDetailView(shopId: s.id)));
                },
              ),
            ]),
          ),
        ),
      );
}

class _ShopMarker extends StatelessWidget {
  final String name;
  final Color color;
  const _ShopMarker({required this.name, required this.color});

  @override
  Widget build(BuildContext context) => Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          constraints: const BoxConstraints(maxWidth: 118),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: color, width: 1.2),
            boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 4)],
          ),
          child: Text(name, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: color), overflow: TextOverflow.ellipsis),
        ),
        Icon(Icons.storefront_rounded, color: color, size: 24),
      ]);
}
