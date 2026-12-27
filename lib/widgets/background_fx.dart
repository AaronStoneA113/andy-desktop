import 'package:material_ui/material_ui.dart';

class ThinkingHaloOverlay extends StatefulWidget {
  const ThinkingHaloOverlay({super.key, required this.isBusy});

  final bool isBusy;

  @override
  State<ThinkingHaloOverlay> createState() => _ThinkingHaloOverlayState();
}

class _ThinkingHaloOverlayState extends State<ThinkingHaloOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    );
    if (widget.isBusy) {
      _controller.repeat(reverse: true);
    }
  }

  @override
  void didUpdateWidget(covariant ThinkingHaloOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isBusy && !_controller.isAnimating) {
      _controller.repeat(reverse: true);
    } else if (!widget.isBusy && _controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 350),
        opacity: widget.isBusy ? 1.0 : 0.0,
        child: Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 40),
            child: AnimatedBuilder(
              animation: _controller,
              builder: (context, child) {
                final t = Curves.easeInOut.transform(_controller.value);
                final scale = 0.96 + (0.08 * t);
                final opacity = 0.65 + (0.35 * t);
                return Transform.scale(
                  scale: scale,
                  child: Opacity(opacity: opacity, child: child),
                );
              },
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final width = (constraints.maxWidth * 0.9).clamp(240.0, 760.0);
                  return Container(
                    width: width,
                    height: 190,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(190),
                      gradient: const RadialGradient(
                        center: Alignment.center,
                        radius: 0.72,
                        colors: [
                          Color(0x22FABD2F),
                          Color(0x0BFE8019),
                          Color(0x00000000),
                        ],
                        stops: [0.0, 0.55, 1.0],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class TopEdgeShimmer extends StatefulWidget {
  const TopEdgeShimmer({super.key, required this.isBusy});

  final bool isBusy;

  @override
  State<TopEdgeShimmer> createState() => _TopEdgeShimmerState();
}

class _TopEdgeShimmerState extends State<TopEdgeShimmer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    );
    if (widget.isBusy) {
      _controller.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant TopEdgeShimmer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isBusy && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!widget.isBusy && _controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 250),
        opacity: widget.isBusy ? 0.9 : 0.0,
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            final shift = -1.0 + (2.0 * _controller.value);
            return Container(
              height: 1.5,
              width: double.infinity,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment(shift - 0.6, 0),
                  end: Alignment(shift + 0.6, 0),
                  colors: const [
                    Color(0x00000000),
                    Color(0xFF4285F4),
                    Color(0xFFFABD2F),
                    Color(0xFFFE8019),
                    Color(0x00000000),
                  ],
                  stops: const [0.0, 0.25, 0.5, 0.75, 1.0],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
