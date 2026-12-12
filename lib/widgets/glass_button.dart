import 'dart:ui';
import 'package:material_ui/material_ui.dart';

class GlassButton extends StatelessWidget {
  final VoidCallback? onPressed;
  final IconData icon;
  final String label;
  final Color color;

  const GlassButton({
    super.key,
    required this.onPressed,
    required this.icon,
    required this.label,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final gradient = LinearGradient(
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
      colors: [
        color.withAlpha(150),
        color.withAlpha(40),
      ],
    );

    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: Container(
          decoration: BoxDecoration(
            gradient: gradient,
            borderRadius: BorderRadius.circular(16),
            boxShadow: [
              BoxShadow(
                color: colorScheme.surface.withAlpha(180),
                blurRadius: 12,
                offset: const Offset(-4, -4),
              ),
              BoxShadow(
                color: colorScheme.shadow.withAlpha(60),
                blurRadius: 12,
                offset: const Offset(6, 6),
              ),
              BoxShadow(
                color: colorScheme.surface.withAlpha(60),
                blurRadius: 8,
                offset: const Offset(-2, 2),
              ),
            ],
          ),
          child: ElevatedButton.icon(
            onPressed: onPressed,
            icon: Icon(icon, size: 20, color: colorScheme.onSurface),
            label: Text(
              label,
              style: TextStyle(color: colorScheme.onSurface),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.transparent,
              foregroundColor: colorScheme.onSurface,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(
                  color: colorScheme.outlineVariant,
                  width: 1.5,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}