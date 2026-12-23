import 'language.dart';

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'brand.dart';

class Aurora extends StatelessWidget {
  const Aurora({super.key, required this.child, this.night = false});
  final Widget child;
  final bool night;
  @override
  Widget build(BuildContext context) {
    final dark = night || Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: dark ? const Color(0xff080e24) : const Color(0xffeef3ff),
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: const Alignment(-1, -.56),
            radius: 1.08,
            colors: [
              dark ? const Color(0x904b43b8) : const Color(0x909e9aff),
              dark ? const Color(0x004b43b8) : const Color(0x009e9aff),
            ],
          ),
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: const Alignment(1, .48),
              radius: 1.05,
              colors: [
                dark ? const Color(0x80009d8c) : const Color(0x8857e5c8),
                dark ? const Color(0x00009d8c) : const Color(0x0057e5c8),
              ],
            ),
          ),
          child: Material(type: MaterialType.transparency, child: child),
        ),
      ),
    );
  }
}

class GlassPanel extends StatelessWidget {
  const GlassPanel({
    super.key,
    required this.child,
    this.deep = false,
    this.padding = EdgeInsets.zero,
  });
  final Widget child;
  final bool deep;
  final EdgeInsetsGeometry padding;
  @override
  Widget build(BuildContext context) {
    final dark = deep || Theme.of(context).brightness == Brightness.dark;
    final solid = MediaQuery.highContrastOf(context);
    final radius = BorderRadius.circular(26);
    final base = dark ? const Color(0xff101936) : Colors.white;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 5),
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: const [
          BoxShadow(
            color: Color(0x100c1740),
            blurRadius: 18,
            offset: Offset(0, 7),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(
          enabled: !solid,
          filter: ui.ImageFilter.blur(sigmaX: 14, sigmaY: 14),
          child: Container(
            padding: padding,
            foregroundDecoration: BoxDecoration(
              borderRadius: radius,
              border: Border.all(
                color: dark ? Colors.white24 : Colors.white,
                width: 1.4,
              ),
            ),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: solid
                    ? [base, base]
                    : deep
                    ? const [
                        Color(0xf4101936),
                        Color(0xdf292d68),
                        Color(0xe008464d),
                      ]
                    : [
                        Color.lerp(
                          base,
                          Colors.white,
                          dark ? .10 : 0,
                        )!.withValues(alpha: .87),
                        base.withValues(alpha: .56),
                        base.withValues(alpha: .75),
                      ],
              ),
            ),
            child: Material(
              type: MaterialType.transparency,
              child: ListTileTheme(
                data: ListTileTheme.of(context)
                    .copyWith(tileColor: Colors.transparent),
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A single ticker drives both the launch artwork and compact activity rings.
class Orbit extends StatefulWidget {
  const Orbit({
    super.key,
    this.size = 24,
    this.label = 'Loading',
    this.launch = false,
  });
  final double size;
  final String label;
  final bool launch;
  @override
  State<Orbit> createState() => _OrbitState();
}

class _OrbitState extends State<Orbit> with SingleTickerProviderStateMixin {
  late final controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      controller.stop();
    } else if (!controller.isAnimating) {
      controller.repeat();
    }
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: widget.label,
    liveRegion: true,
    child: RepaintBoundary(
      child: SizedBox.square(
        dimension: widget.size,
        child: CustomPaint(
          painter: _Rings(
            controller,
            widget.launch,
            Theme.of(context).colorScheme.primary,
          ),
          child: widget.launch
              ? Center(child: ExcludeSemantics(child: Brand(size: 90)))
              : null,
        ),
      ),
    ),
  );
}

class _Rings extends CustomPainter {
  _Rings(this.clock, this.launch, this.color) : super(repaint: clock);
  final Animation<double> clock;
  final bool launch;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final r = size.width / 2;
    canvas.translate(r, r);
    final t = clock.value * math.pi * 2;
    final brush = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    if (launch) {
      for (int j = 0; j < 24; j++) {
        final path = Path();
        for (int i = 0; i <= 144; i++) {
          final a = i * math.pi / 72;
          final radius =
              r *
              (.62 +
                  j * .011 +
                  .055 * math.sin(3 * a + t + j * .13) +
                  .035 * math.cos(2 * a - t));
          final x = math.cos(a) * radius, y = math.sin(a) * radius;
          if (i == 0) {
            path.moveTo(x, y);
          } else {
            path.lineTo(x, y);
          }
        }
        canvas.drawPath(
          path..close(),
          brush
            ..strokeWidth = 1
            ..color = Color.lerp(
              const Color(0xaa42f0c1),
              const Color(0x449397ff),
              j / 23,
            )!,
        );
      }
    }
    canvas.rotate(t);
    final rect = Rect.fromCircle(
      center: Offset.zero,
      radius: r * (launch ? .57 : .84),
    );
    brush
      ..strokeWidth = launch ? 2 : r * .23
      ..shader = SweepGradient(
        colors: [
          Colors.transparent,
          launch ? const Color(0xff9397ff) : color.withValues(alpha: .5),
          launch ? const Color(0xff42f0c1) : color,
        ],
      ).createShader(rect);
    canvas.drawArc(rect, 0, math.pi * 1.94, false, brush);
  }

  @override
  bool shouldRepaint(_Rings old) =>
      old.clock != clock || old.launch != launch || old.color != color;
}

class LoadingScreen extends StatelessWidget {
  const LoadingScreen({super.key, this.label = 'Opening DuitSense'});
  final String label;
  @override
  Widget build(BuildContext context) => Scaffold(
    body: Aurora(
      night: true,
      child: SafeArea(
        child: Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Orbit(size: 240, launch: true, label: label),
                const SizedBox(height: 16),
                Text(
                  tr('DuitSense'),
                  style: TextStyle(
                    fontSize: 36,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                    letterSpacing: -1.6,
                  ),
                ),
                const SizedBox(height: 12),
                ExcludeSemantics(
                  child: Text(
                    tr(label),
                    style: const TextStyle(
                      color: Color(0xffb9cedf),
                      fontSize: 15,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
