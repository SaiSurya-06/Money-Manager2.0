import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';

/// The top of a page: its lead figure in the lamplight, on the fine line engraving of a banknote.
///
/// Make it the first child of the page's scroll view, with no padding around it. It reaches both screen edges and
/// is also painted up behind the app bar, so that scroll view needs `clipBehavior: Clip.none`.
class PageHero extends StatelessWidget {
  const PageHero({super.key, required this.child, this.padding = const EdgeInsets.fromLTRB(16, 8, 16, 24)});

  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final inset = MediaQuery.paddingOf(context);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          top: -_barHeight(context),
          left: 0,
          right: 0,
          bottom: 0,
          child: RepaintBoundary(child: CustomPaint(painter: _HeroPainter(palette))),
        ),
        Padding(
          // Without an app bar the figure has to clear the status bar itself, and without a SafeArea the camera of a
          // phone on its side; with them these insets are zero.
          padding: padding + EdgeInsets.fromLTRB(inset.left, inset.top, inset.right, 0),
          child: SizedBox(width: double.infinity, child: child),
        ),
      ],
    );
  }
}

/// The height of the bar above the page, with the status bar in it.
double _barHeight(BuildContext context) {
  MediaQuery.orientationOf(context); // the status bar's part changes when the phone is turned
  return Scaffold.maybeOf(context)?.appBarMaxHeight ?? 0;
}

class _HeroPainter extends CustomPainter {
  const _HeroPainter(this.palette);

  final AppPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final area = Offset.zero & size;
    canvas.saveLayer(area, Paint());
    canvas.clipRect(area);
    final lamp = palette.lamp;

    // The lamp hangs above the left edge, over the figure.
    canvas.drawRect(
      area,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [lamp.withValues(alpha: palette.dark ? 0.14 : 0.34), lamp.withValues(alpha: 0)],
        ).createShader(area),
    );
    final reach = math.max(size.height, size.width * 0.8);
    final bulb = Offset(size.width * 0.12, -size.height * 0.05);
    canvas.drawRect(
      area,
      Paint()
        ..shader = RadialGradient(
          colors: [lamp.withValues(alpha: palette.dark ? 0.20 : 0.55), lamp.withValues(alpha: 0)],
        ).createShader(Rect.fromCircle(center: bulb, radius: reach)),
    );

    // Guilloche rosette: two bands of interlaced cosine rings, running off the right edge.
    final centre = Offset(size.width - 24, size.height * 0.46);
    const outer = 176.0;
    final gold = palette.dark ? AppColors.gold : palette.gold;
    final strong = palette.dark ? 0.34 : 0.20;
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.75
      ..shader = RadialGradient(
        colors: [gold.withValues(alpha: strong), gold.withValues(alpha: strong * 0.7), gold.withValues(alpha: 0)],
        stops: const [0, 0.5, 1],
      ).createShader(Rect.fromCircle(center: centre, radius: outer));
    for (final (ring, swing, lobes, strands) in const [(120.0, 44.0, 12, 10), (52.0, 20.0, 8, 7)]) {
      for (var strand = 0; strand < strands; strand++) {
        final shift = strand * 2 * math.pi / strands;
        canvas.drawPath(
          Path()
            ..addPolygon([
              for (var degree = 0; degree < 360; degree += 2)
                centre +
                    Offset.fromDirection(
                      degree * math.pi / 180,
                      ring + swing * math.cos(lobes * degree * math.pi / 180 + shift),
                    ),
            ], true),
          line,
        );
      }
    }

    // However low the hero is, light and engraving are gone at its lower edge.
    canvas.drawRect(
      area,
      Paint()
        ..blendMode = BlendMode.dstIn
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.white, Colors.white, Color(0x00FFFFFF)],
          stops: [0, 0.4, 1],
        ).createShader(area),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_HeroPainter old) => old.palette != palette;
}

/// The page's name as the headline of its hero. To a screen reader it is what the app bar's own title was: a heading
/// that names the page as it opens.
class PageName extends StatelessWidget {
  const PageName(this.name, {super.key});

  final String name;

  @override
  Widget build(BuildContext context) => Semantics(
        header: true,
        namesRoute: true,
        child: Text(name, style: Theme.of(context).textTheme.headlineMedium),
      );
}

/// The glass of an app bar: clear while the page is at its top, frosted once content passes under it.
/// Use as `AppBar(flexibleSpace: const GlassBar())`.
class GlassBar extends StatelessWidget {
  const GlassBar({super.key, this.depth = 0});

  /// How many scroll views the one it watches lies in.
  final int depth;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return _ScrolledPast(
      0,
      depth: depth,
      (context, under) => under == 0
          ? const SizedBox.expand()
          : ClipRect(
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 20 * under, sigmaY: 20 * under),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: palette.canvas.withValues(alpha: 0.72 * under),
                    border: Border(bottom: BorderSide(color: palette.line.withValues(alpha: palette.line.a * under))),
                  ),
                  child: const SizedBox.expand(),
                ),
              ),
            ),
    );
  }
}

/// A scrolling area with the glass of the app bar above it. For a page where a second list would switch the bar's own
/// glass: tabs that keep their place, a drawer, a text field of several lines. Its AppBar has no `flexibleSpace`.
class UnderGlass extends StatelessWidget {
  const UnderGlass({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final bar = _barHeight(context);
    return ScrollNotificationObserver(
      child: Stack(
        fit: StackFit.passthrough,
        clipBehavior: Clip.none,
        children: [
          child,
          Positioned(top: -bar, left: 0, right: 0, height: bar, child: const GlassBar()),
        ],
      ),
    );
  }
}

/// The page's name in the app bar, for a page whose hero is its name: it takes over when the hero has scrolled away.
class BarTitle extends StatelessWidget {
  const BarTitle(this.title, {super.key});

  final String title;

  @override
  Widget build(BuildContext context) => _ScrolledPast(
        40, // the hero's headline is under the bar by then
        (context, past) => past == 0
            ? const SizedBox.shrink()
            : Opacity(opacity: past, child: FittedBox(fit: BoxFit.scaleDown, child: Text(title))),
      );
}

/// A hero that stays in place while [child] scrolls below it. On a screen too low for both (a phone on its side, a
/// small one with large text) they scroll as one, under glass, or next to nothing would be left for [child].
class StandingHero extends StatefulWidget {
  const StandingHero({super.key, required this.hero, required this.child});

  final Widget hero, child;

  static bool scrolls(BuildContext context) =>
      MediaQuery.sizeOf(context).height < MediaQuery.textScalerOf(context).scale(13) * 50;

  @override
  State<StandingHero> createState() => _StandingHeroState();
}

class _StandingHeroState extends State<StandingHero> {
  final _hero = GlobalKey();

  // The same widgets either way: turning the phone must not lose the place in a list, or what is open or being typed.
  @override
  Widget build(BuildContext context) {
    final low = StandingHero.scrolls(context);
    final hero = KeyedSubtree(key: _hero, child: widget.hero);
    return Column(
      children: [
        low ? const SizedBox.shrink() : hero,
        Expanded(
          child: UnderGlass(
            child: NestedScrollView(
              clipBehavior: Clip.none, // so the hero is also painted behind the app bar
              headerSliverBuilder: (_, __) => [SliverToBoxAdapter(child: low ? hero : null)],
              body: ClipRect(
                child: LayoutBuilder(
                  builder: (_, room) {
                    // Below a hero that scrolls it may start with only its edge on the screen; what it keeps above its
                    // own list needs room all the same.
                    final height = math.max(low ? 128.0 : 0.0, room.maxHeight);
                    return OverflowBox(
                      alignment: Alignment.topCenter,
                      minHeight: height,
                      maxHeight: height,
                      // The hero keeps its content clear of a camera at the side by itself.
                      child: SafeArea(top: false, bottom: false, child: widget.child),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The hairline between a [StandingHero] and its list: it appears once rows have scrolled away beneath it.
class ScrollHairline extends StatelessWidget {
  const ScrollHairline({super.key});

  @override
  Widget build(BuildContext context) =>
      StandingHero.scrolls(context) ? const SizedBox.shrink() : const SizedBox(height: 1, child: GlassBar(depth: 1));
}

/// Eases from 0 to 1 once the page has scrolled more than [distance], and back.
class _ScrolledPast extends StatefulWidget {
  const _ScrolledPast(this.distance, this.builder, {this.depth = 0});

  final double distance;
  final int depth;
  final Widget Function(BuildContext context, double past) builder;

  @override
  State<_ScrolledPast> createState() => _ScrolledPastState();
}

class _ScrolledPastState extends State<_ScrolledPast> {
  ScrollNotificationObserverState? _observer;
  bool _past = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _observer?.removeListener(_onScroll);
    _observer = ScrollNotificationObserver.maybeOf(context)?..addListener(_onScroll);
  }

  @override
  void dispose() {
    _observer?.removeListener(_onScroll);
    super.dispose();
  }

  void _onScroll(ScrollNotification notification) {
    if (notification.depth != widget.depth || notification.metrics.axis != Axis.vertical) return;
    final past = notification.metrics.extentBefore > widget.distance;
    if (past != _past) setState(() => _past = past);
  }

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(end: _past ? 1 : 0),
        duration: const Duration(milliseconds: 160),
        builder: (context, past, _) => widget.builder(context, past),
      );
}
