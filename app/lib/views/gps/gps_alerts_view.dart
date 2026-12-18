import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';

import '../../config/app_config.dart';
import '../../controllers/tracking_controller.dart';
import '../../controllers/user_controller.dart';
import '../../models/tracking.dart';
import '../shell/shell_page.dart';
import '../widgets/common.dart';
import 'live_map_view.dart';
import 'route_history_view.dart';

/// Admin: booker / salesman stayed 20+ minutes within 20 m (away from any shop).
class GpsAlertsView extends StatelessWidget {
  const GpsAlertsView({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.watch<TrackingController>();
    final users = context.watch<UserController>();
    final list = t.alerts;
    final unseen = list.where((a) => !a.seen).length;
    return ShellPage(
      title: 'GPS Alerts',
      actions: [
        if (unseen > 0)
          TextButton(onPressed: () => t.markAllSeen(), child: const Text('Mark all seen')),
      ],
      body: list.isEmpty
          ? const EmptyState(
              icon: Icons.notifications_none_rounded,
              text: 'No GPS alerts',
              sub: 'An alert is made when a booker / salesman stays ${TrackingController.idleMinutes}+ min '
                  'within ${20} m, away from any shop.',
            )
          : ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: list.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (_, i) => _tile(context, list[i], users, t).entrance(i),
            ),
    );
  }

  Widget _tile(BuildContext context, GpsAlert a, UserController users, TrackingController t) {
    final u = users.byId(a.userId);
    return AppCard(
      color: a.seen ? null : AppColors.red.withValues(alpha: 0.06),
      onTap: () => _show(context, a, users, t),
      child: Row(children: [
        Container(
          width: 52,
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: (a.seen ? AppColors.muted : AppColors.red).withValues(alpha: 0.13),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(children: [
            Text('${a.minutes}',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: a.seen ? AppColors.muted : AppColors.red)),
            const Text('min', style: TextStyle(fontSize: 10)),
          ]),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(u?.name ?? 'Unknown', style: const TextStyle(fontWeight: FontWeight.w600)),
            Text('${dateFmt(a.from)} · ${timeFmt(a.from)} – ${timeFmt(a.to)}',
                style: const TextStyle(fontSize: 12, color: AppColors.muted)),
            Text('Stopped at one place, not a shop', style: TextStyle(fontSize: 11, color: a.seen ? AppColors.muted : AppColors.red)),
          ]),
        ),
        if (!a.seen) const StatusChip('new', color: AppColors.red),
      ]),
    );
  }

  void _show(BuildContext context, GpsAlert a, UserController users, TrackingController t) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => SizedBox(
        height: MediaQuery.of(c).size.height * 0.7,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${users.nameOf(a.userId)} – stopped ${a.minutes} min',
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              Text('${dateFmt(a.from)} · ${timeFmt(a.from)} – ${timeFmt(a.to)}', style: const TextStyle(color: AppColors.muted)),
            ]),
          ),
          Expanded(
            child: FlutterMap(
              options: MapOptions(initialCenter: LatLng(a.lat, a.lng), initialZoom: 17, maxZoom: 19),
              children: [
                osmTiles(),
                CircleLayer(circles: [
                  CircleMarker(
                    point: LatLng(a.lat, a.lng),
                    radius: 20,
                    useRadiusInMeter: true,
                    color: AppColors.red.withValues(alpha: 0.2),
                    borderColor: AppColors.red,
                    borderStrokeWidth: 2,
                  ),
                ]),
                MarkerLayer(markers: [
                  Marker(
                    point: LatLng(a.lat, a.lng),
                    width: 34,
                    height: 34,
                    child: const Icon(Icons.location_on_rounded, color: AppColors.red, size: 34),
                  ),
                ]),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.timeline_rounded),
                  label: const Text('Route of the day'),
                  onPressed: () {
                    Navigator.pop(c);
                    Navigator.push(context, MaterialPageRoute(builder: (_) => RouteHistoryView(userId: a.userId)));
                  },
                ),
              ),
              if (!a.seen) ...[
                const Gap(),
                Expanded(
                  child: FilledButton(
                    onPressed: () {
                      t.markSeen(a);
                      Navigator.pop(c);
                    },
                    child: const Text('Mark seen'),
                  ),
                ),
              ],
            ]),
          ),
          Text('Map © OpenStreetMap · ${AppConfig.poweredBy}', style: const TextStyle(fontSize: 10, color: AppColors.muted)),
          const Gap(8),
        ]),
      ),
    );
  }
}
