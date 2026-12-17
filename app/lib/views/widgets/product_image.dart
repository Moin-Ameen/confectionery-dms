import 'dart:io';

import 'package:flutter/material.dart';

import '../../config/app_config.dart';
import '../../services/image_service.dart';

/// Product photo thumbnail: phone cache first, then server; placeholder when none.
class ProductThumb extends StatelessWidget {
  final String imageId;
  final String name;
  final double size;
  const ProductThumb({super.key, required this.imageId, required this.name, this.size = 48});

  Widget _placeholder() => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(gradient: AppColors.soft(AppColors.navy), borderRadius: BorderRadius.circular(size / 3.2)),
        child: Text(name.isEmpty ? '?' : name[0].toUpperCase(),
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: size * 0.38)),
      );

  @override
  Widget build(BuildContext context) {
    if (imageId.isEmpty) return _placeholder();
    return FutureBuilder<File?>(
      future: ImageService.instance.file(imageId),
      builder: (_, snap) {
        final f = snap.data;
        if (f == null) return _placeholder();
        return ClipRRect(
          borderRadius: BorderRadius.circular(size / 3.2),
          // whole photo, never cropped – every product looks the same size whatever the photo shape
          child: Container(
            width: size,
            height: size,
            color: Colors.white,
            padding: EdgeInsets.all(size * 0.04),
            child: Image.file(f, fit: BoxFit.contain, errorBuilder: (_, __, ___) => _placeholder()),
          ),
        );
      },
    );
  }
}

/// Product photo that fills its parent (catalog cards); soft placeholder when none.
class ProductPhoto extends StatelessWidget {
  final String imageId;
  final String name;
  const ProductPhoto({super.key, required this.imageId, required this.name});

  Widget _placeholder() => Container(
        alignment: Alignment.center,
        decoration: BoxDecoration(gradient: AppColors.soft(AppColors.navy)),
        child: Text(name.isEmpty ? '?' : name.trim()[0].toUpperCase(),
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 40)),
      );

  @override
  Widget build(BuildContext context) {
    if (imageId.isEmpty) return _placeholder();
    return FutureBuilder<File?>(
      future: ImageService.instance.file(imageId),
      builder: (_, snap) {
        final f = snap.data;
        if (f == null) {
          return snap.connectionState == ConnectionState.done
              ? _placeholder()
              : Container(color: AppColors.navy.withValues(alpha: 0.06), child: const Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))));
        }
        return Container(
          color: Colors.white,
          padding: const EdgeInsets.all(6),
          alignment: Alignment.center,
          child: Image.file(f, fit: BoxFit.contain, cacheWidth: 500, errorBuilder: (_, __, ___) => _placeholder()),
        );
      },
    );
  }
}
