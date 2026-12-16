import "package:ente_components/ente_components.dart";
import "package:flutter/material.dart";

/// The "Collect" button of AI albums: a quiet pill with a thin, slowly
/// turning violet–blue rim and a gradient sparkle. Calm, but reads as the
/// on-device AI action.
class MagicCollectButton extends StatefulWidget {
  final String label;
  final VoidCallback onTap;

  const MagicCollectButton({
    required this.label,
    required this.onTap,
    super.key,
  });

  @override
  State<MagicCollectButton> createState() => _MagicCollectButtonState();
}

class _MagicCollectButtonState extends State<MagicCollectButton>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 6),
  )..repeat();

  static const _rim = [
    Color(0xFF8B7CF6),
    Color(0xFF6FA8F5),
    Color(0xFFB79CF2),
    Color(0xFF8B7CF6),
  ];

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.componentColors;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fill = Color.alphaBlend(
      const Color(0xFF8B7CF6).withValues(alpha: isDark ? 0.16 : 0.10),
      Theme.of(context).colorScheme.surface,
    );
    return Semantics(
      button: true,
      label: widget.label,
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, child) {
            final angle = reduceMotion ? 0.0 : _controller.value * 6.283185;
            return Container(
              padding: const EdgeInsets.all(1.2),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                gradient: SweepGradient(
                  colors: _rim,
                  transform: GradientRotation(angle),
                ),
              ),
              child: child,
            );
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(
              color: fill,
              borderRadius: BorderRadius.circular(19),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ShaderMask(
                  shaderCallback: (bounds) => const LinearGradient(
                    colors: [Color(0xFF8B7CF6), Color(0xFF6FA8F5)],
                  ).createShader(bounds),
                  child: const Icon(
                    Icons.auto_awesome_rounded,
                    size: 17,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  widget.label,
                  style: TextStyles.mini.copyWith(
                    color: colors.textBase,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
