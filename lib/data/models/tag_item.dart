import 'package:flutter/material.dart';

class TagItem {
  const TagItem({
    required this.id,
    required this.name,
    required this.colorHex,
  });

  final String id;
  final String name;
  final String colorHex;

  Color get color {
    final normalized = colorHex.replaceFirst('#', '');
    final value = int.tryParse(
      normalized.length == 6 ? 'FF$normalized' : normalized,
      radix: 16,
    );
    return Color(value ?? 0xFF4D8EFF);
  }
}
