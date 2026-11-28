import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// Decorative layers stay centered on the shield, even as auth content scrolls.
class _ShieldDecoration extends StatelessWidget {
  const _ShieldDecoration({required this.child});
  final Widget child;

  static const double shieldHeight = 72;

  Widget _layer(double size, Widget layer) => Positioned(
    width: size,
    height: size,
    top: (shieldHeight - size) / 2,
    child: IgnorePointer(child: RepaintBoundary(child: layer)),
  );

  Widget _grain() => Image.asset(
    'assets/images/panel-grain.png',
    excludeFromSemantics: true,
    repeat: ImageRepeat.repeat,
    scale: 256 / 180,
    alignment: Alignment.topLeft,
  );

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final light = brightness == Brightness.light;
    return Stack(
      clipBehavior: Clip.none,
      alignment: Alignment.center,
      children: [
        if (light)
          _layer(
            1400,
            Opacity(
              opacity: 0.16,
              child: ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: AppColors.authGrainMask.createShader,
                child: _grain(),
              ),
            ),
          ),
        _layer(
          light ? 800 : 840,
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: AppColors.authShieldBloom(brightness),
            ),
          ),
        ),
        if (light)
          _layer(
            960,
            Opacity(
              opacity: 0.85,
              child: ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: AppColors.authWhiteGrainMask.createShader,
                child: ColorFiltered(
                  colorFilter: AppColors.authWhiteGrainFilter,
                  child: _grain(),
                ),
              ),
            ),
          ),
        child,
      ],
    );
  }
}

/// Paints shield decoration outside form scroll clips, beneath all controls.
class AuthShieldBackdrop extends StatefulWidget {
  const AuthShieldBackdrop({super.key, required this.child});
  final Widget child;

  @override
  State<AuthShieldBackdrop> createState() => _AuthShieldBackdropState();
}

class _AuthShieldBackdropState extends State<AuthShieldBackdrop> {
  final _anchors = _ShieldAnchors();
  final _flowKey = GlobalKey();

  @override
  void dispose() {
    _anchors.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _ShieldScope(
    anchors: _anchors,
    child: NotificationListener<ScrollNotification>(
      onNotification: (_) {
        _anchors.repaint();
        return false;
      },
      child: ClipRect(
        child: Stack(
          children: [
            Positioned.fill(
              child: IgnorePointer(
                child: Flow(
                  key: _flowKey,
                  clipBehavior: Clip.none,
                  delegate: _ShieldPosition(_anchors, _flowKey),
                  children: const [
                    _ShieldDecoration(child: SizedBox.square(dimension: 72)),
                  ],
                ),
              ),
            ),
            widget.child,
          ],
        ),
      ),
    ),
  );
}

class _ShieldAnchors extends ChangeNotifier {
  final keys = <GlobalKey>[];
  bool _disposed = false;
  void repaint() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class _ShieldScope extends InheritedWidget {
  const _ShieldScope({required this.anchors, required super.child});
  final _ShieldAnchors anchors;
  @override
  bool updateShouldNotify(_ShieldScope oldWidget) =>
      anchors != oldWidget.anchors;
}

class _ShieldPosition extends FlowDelegate {
  _ShieldPosition(this.anchors, this.flowKey) : super(repaint: anchors);
  final _ShieldAnchors anchors;
  final GlobalKey flowKey;

  @override
  BoxConstraints getConstraintsForChild(int i, BoxConstraints constraints) =>
      const BoxConstraints.tightFor(width: 72, height: 72);

  @override
  void paintChildren(FlowPaintingContext context) {
    final flow = flowKey.currentContext?.findRenderObject();
    if (flow == null || !flow.attached) return;
    // During AnimatedSwitcher transitions use the incoming mounted hero only.
    for (final key in anchors.keys.reversed) {
      final anchor = key.currentContext?.findRenderObject();
      if (anchor is RenderBox && anchor.attached && anchor.hasSize) {
        context.paintChild(0, transform: anchor.getTransformTo(flow));
        return;
      }
    }
  }

  @override
  bool shouldRepaint(_ShieldPosition oldDelegate) => true;
}

class AuthShieldSurface extends StatefulWidget {
  const AuthShieldSurface({super.key, required this.child});
  final Widget child;
  static const double shieldHeight = 72;

  @override
  State<AuthShieldSurface> createState() => _AuthShieldSurfaceState();
}

class _AuthShieldSurfaceState extends State<AuthShieldSurface> {
  final _anchor = GlobalKey();
  _ShieldAnchors? _anchors;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = context
        .dependOnInheritedWidgetOfExactType<_ShieldScope>()
        ?.anchors;
    if (identical(next, _anchors)) return;
    _anchors?.keys.remove(_anchor);
    _anchors?.repaint();
    _anchors = next;
    next?.keys.add(_anchor);
    next?.repaint();
  }

  @override
  void dispose() {
    _anchors?.keys.remove(_anchor);
    _anchors?.repaint();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shield = SizedBox.square(
      key: _anchor,
      dimension: AuthShieldSurface.shieldHeight,
      child: widget.child,
    );
    return _anchors == null ? _ShieldDecoration(child: shield) : shield;
  }
}
