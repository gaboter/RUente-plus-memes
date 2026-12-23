import "package:flutter/services.dart";
import "package:flutter/widgets.dart";

/// Light Android navigation buttons for screens that are black on any theme.
class LightSystemButtons extends StatelessWidget {
  final bool enabled;
  final Widget child;

  const LightSystemButtons({
    this.enabled = true,
    required this.child,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        systemNavigationBarColor: Color(0x00010000),
        systemNavigationBarIconBrightness: Brightness.light,
      ),
      child: child,
    );
  }
}
