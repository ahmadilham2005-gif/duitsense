import 'package:material_ui/material_ui.dart';

class Brand extends StatelessWidget {
  const Brand({super.key, this.size = 40});
  final double size;
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(size * .28),
    child: Image.asset(
      'brand/icon.png',
      width: size,
      height: size,
      semanticLabel: 'DuitSense',
    ),
  );
}

class BrandWaves extends CustomPainter {
  const BrandWaves();
  @override
  void paint(Canvas canvas, Size size) {
    final brush = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    for (int i = 0; i < 20; i++) {
      brush.color = Color.lerp(
        const Color(0x999397ff),
        const Color(0x6642f0c1),
        i / 19,
      )!;
      final x = size.width;
      canvas.drawPath(
        Path()
          ..moveTo(x * .37, -30)
          ..cubicTo(x * .88, i * 9, x * .57, 150 - i * 5, x + 20, 70 + i * 4),
        brush,
      );
    }
  }

  @override
  bool shouldRepaint(BrandWaves oldDelegate) => false;
}
