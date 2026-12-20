import 'package:flutter/material.dart';
import '../../app/theme/tgram_typography.dart';

class TGramBrandLogo extends StatelessWidget {
  const TGramBrandLogo({super.key, this.size = 36});

  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _OriginalLogoPainter(),
      ),
    );
  }
}

class _OriginalLogoPainter extends CustomPainter {
  static const Color _bgColor = Color(0xFF368BF9);

  @override
  void paint(Canvas canvas, Size size) {
    final double sx = size.width / 100.0;
    final double sy = size.height / 100.0;
    canvas.save();
    canvas.scale(sx, sy);

    final bgPaint = Paint()..color = _bgColor;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(0, 0, 100, 100),
        const Radius.circular(20),
      ),
      bgPaint,
    );

    final cloud = Path()
      ..moveTo(70, 42.5)
      ..cubicTo(70, 34.2157, 63.2843, 27.5, 55, 27.5)
      ..cubicTo(48.067, 27.5, 42.2703, 32.2033, 40.526, 38.6493)
      ..cubicTo(39.6953, 38.3807, 38.822, 38.25, 37.9167, 38.25)
      ..cubicTo(30.7813, 38.25, 25, 44.0313, 25, 51.1667)
      ..cubicTo(25, 58.302, 30.7813, 64.0833, 37.9167, 64.0833)
      ..lineTo(70, 64.0833)
      ..cubicTo(75.2957, 64.0833, 79.5833, 59.7957, 79.5833, 54.5)
      ..cubicTo(79.5833, 49.3853, 75.5493, 45.228, 70.479, 44.975)
      ..cubicTo(70.5, 44.15, 70, 43.325, 70, 42.5)
      ..close();

    final cloudPaint = Paint()..color = Colors.white;
    canvas.drawPath(cloud, cloudPaint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class TGramBrandHeader extends StatelessWidget {
  const TGramBrandHeader({
    super.key,
    this.leading,
    this.trailing,
    this.center,
    this.centeredBrand = false,
  });

  final Widget? leading;
  final Widget? trailing;
  final Widget? center;
  final bool centeredBrand;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final brandRow = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const TGramBrandLogo(size: 28),
        const SizedBox(width: 10),
        Flexible(
          child: Text(
            'TGramDrive',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.3,
                ),
          ),
        ),
      ],
    );

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: Theme.of(context).scaffoldBackgroundColor,
        border: Border(
          bottom: BorderSide(color: p.outlineVariant.withValues(alpha: 0.4)),
        ),
      ),
      child: centeredBrand
          ? Row(
              children: [
                leading ?? const SizedBox(width: 40),
                Expanded(child: Center(child: brandRow)),
                trailing ?? const SizedBox(width: 40),
              ],
            )
          : Row(
              children: [
                if (leading != null) ...[
                  leading!,
                  const SizedBox(width: 8),
                ],
                brandRow,
                if (center != null) ...[
                  const SizedBox(width: 24),
                  Expanded(child: center!),
                ] else
                  const Spacer(),
                ?trailing,
              ],
            ),
    );
  }
}

class MonoBadge extends StatelessWidget {
  const MonoBadge({
    super.key,
    required this.text,
    this.backgroundColor,
    this.textColor,
    this.icon,
  });

  final String text;
  final Color? backgroundColor;
  final Color? textColor;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final bg = backgroundColor ?? p.surfaceContainerHigh;
    final fg = textColor ?? p.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: fg),
            const SizedBox(width: 4),
          ],
          Text(
            text,
            style: TGramTypography.mono(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}
