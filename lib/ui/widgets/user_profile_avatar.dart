import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../app/theme/tgram_theme.dart';

/// Renders the logged-in Telegram user's circular profile picture when
/// available, falling back cleanly to initials or a person icon.
class UserProfileAvatar extends StatelessWidget {
  const UserProfileAvatar({
    super.key,
    required this.photoBytes,
    required this.initials,
    this.size = 38,
    this.backgroundColor,
    this.textColor,
    this.textStyle,
    this.fallbackIcon,
  });

  final Uint8List? photoBytes;
  final String? initials;
  final double size;
  final Color? backgroundColor;
  final Color? textColor;
  final TextStyle? textStyle;
  final IconData? fallbackIcon;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final bg = backgroundColor ?? p.primaryContainer.withValues(alpha: 0.22);
    final fg = textColor ?? p.primary;

    Widget buildFallback() {
      final text = initials?.trim();
      if (text != null && text.isNotEmpty) {
        return Text(
          text,
          style: textStyle ??
              Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: fg,
                    fontWeight: FontWeight.w700,
                  ),
        );
      }
      return Icon(
        fallbackIcon ?? Icons.person_rounded,
        size: size * 0.52,
        color: fg,
      );
    }

    final bytes = photoBytes;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: bg,
        shape: BoxShape.circle,
      ),
      clipBehavior: Clip.antiAlias,
      child: bytes != null && bytes.isNotEmpty
          ? Image.memory(
              bytes,
              width: size,
              height: size,
              fit: BoxFit.cover,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => Center(child: buildFallback()),
            )
          : Center(child: buildFallback()),
    );
  }
}
