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
          child: Image.file(f, width: size, height: size, fit: BoxFit.cover, errorBuilder: (_, __, ___) => _placeholder()),
        );
      },
    );
  }
}
