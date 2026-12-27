import 'package:material_ui/material_ui.dart';

class AntigravityLogo extends StatefulWidget {
  const AntigravityLogo({
    super.key,
    this.size = 20,
    this.isWorking = false,
  });

  final double size;
  final bool isWorking;

  @override
  State<AntigravityLogo> createState() => _AntigravityLogoState();
}

class _AntigravityLogoState extends State<AntigravityLogo>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    );
    if (widget.isWorking) {
      _controller.repeat(reverse: true);
    }
  }

  @override
  void didUpdateWidget(covariant AntigravityLogo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isWorking && !_controller.isAnimating) {
      _controller.repeat(reverse: true);
    } else if (!widget.isWorking && _controller.isAnimating) {
      _controller.stop();
      _controller.animateTo(0, duration: const Duration(milliseconds: 200));
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final offset = widget.isWorking
            ? -2.5 * Curves.easeInOut.transform(_controller.value)
            : 0.0;
        return Transform.translate(
          offset: Offset(0, offset),
          child: child,
        );
      },
      child: SizedBox(
        width: widget.size,
        height: widget.size * (19 / 20),
        child: CustomPaint(
          painter: _AntigravityLogoPainter(),
        ),
      ),
    );
  }
}

class _AntigravityLogoPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 16.0;
    final sy = size.height / 15.0;

    final path = Path()
      ..moveTo(14.0777 * sx, 13.984 * sy)
      ..cubicTo(
        14.945 * sx,
        14.6345 * sy,
        16.2458 * sx,
        14.2008 * sy,
        15.0533 * sx,
        13.0084 * sy,
      )
      ..cubicTo(
        11.476 * sx,
        9.53949 * sy,
        12.2349 * sx,
        0,
        7.79033 * sx,
        0,
      )
      ..cubicTo(
        3.34579 * sx,
        0,
        4.10461 * sx,
        9.53949 * sy,
        0.527295 * sx,
        13.0084 * sy,
      )
      ..cubicTo(
        -0.773543 * sx,
        14.3092 * sy,
        0.635692 * sx,
        14.6345 * sy,
        1.50293 * sx,
        13.984 * sy,
      )
      ..cubicTo(
        4.86344 * sx,
        11.7076 * sy,
        4.64663 * sx,
        7.69664 * sy,
        7.79033 * sx,
        7.69664 * sy,
      )
      ..cubicTo(
        10.934 * sx,
        7.69664 * sy,
        10.7172 * sx,
        11.7076 * sy,
        14.0777 * sx,
        13.984 * sy,
      )
      ..close();

    final paint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Color(0xFF4285F4),
          Color(0xFF34A853),
          Color(0xFFFBBC05),
          Color(0xFFEA4335),
        ],
        stops: [0.0, 0.38, 0.72, 1.0],
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class GeminiSparkleIcon extends StatelessWidget {
  const GeminiSparkleIcon({
    super.key,
    this.size = 14,
    this.solidColor,
  });

  final double size;
  final Color? solidColor;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _GeminiSparklePainter(solidColor: solidColor),
      ),
    );
  }
}

class _GeminiSparklePainter extends CustomPainter {
  const _GeminiSparklePainter({this.solidColor});

  final Color? solidColor;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24.0;
    final path = Path()
      ..moveTo(12 * s, 2 * s)
      ..cubicTo(12.3 * s, 7.2 * s, 16.8 * s, 11.7 * s, 22 * s, 12 * s)
      ..cubicTo(16.8 * s, 12.3 * s, 12.3 * s, 16.8 * s, 12 * s, 22 * s)
      ..cubicTo(11.7 * s, 16.8 * s, 7.2 * s, 12.3 * s, 2 * s, 12 * s)
      ..cubicTo(7.2 * s, 11.7 * s, 11.7 * s, 7.2 * s, 12 * s, 2 * s)
      ..close();

    final paint = Paint();
    if (solidColor != null) {
      paint.color = solidColor!;
    } else {
      paint.shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Color(0xFF4285F4),
          Color(0xFF9B72CB),
          Color(0xFFD96570),
        ],
        stops: [0.0, 0.5, 1.0],
      ).createShader(Rect.fromLTWH(2 * s, 2 * s, 20 * s, 20 * s));
    }

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _GeminiSparklePainter oldDelegate) =>
      oldDelegate.solidColor != solidColor;
}
