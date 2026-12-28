import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/pages/dashboard/widgets/summary_cards.dart' show PinVerificationDialog;
import 'package:money_manager/theme/app_theme.dart';
import 'package:money_manager/widgets/common/empty_state.dart';
import 'package:money_manager/widgets/common/menu_text.dart';
import 'package:money_manager/widgets/common/page_hero.dart';
import 'package:money_manager/widgets/common/picker_theme.dart';
import 'package:money_manager/widgets/common/segment_track.dart';

void main() {
  Future<void> pump(WidgetTester tester, Widget page, {Size size = const Size(360, 640)}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(theme: AppTheme.darkTheme, home: page));
  }

  List<Widget> rowsOf(int count) => [for (var i = 0; i < count; i++) SizedBox(height: 100, child: Text('row $i'))];

  // Not clipped, as on every page with a hero.
  final rows = ListView(clipBehavior: Clip.none, cacheExtent: 2000, children: rowsOf(20));

  testWidgets('what is scrolled off a page is hidden from screen readers', (tester) async {
    final handle = tester.ensureSemantics();
    await pump(tester, Scaffold(body: rows));

    expect(tester.getSemantics(find.text('row 1')).hasFlag(SemanticsFlag.isHidden), isFalse);
    expect(tester.getSemantics(find.text('row 19', skipOffstage: false)).hasFlag(SemanticsFlag.isHidden), isTrue);
    handle.dispose();
  });

  testWidgets('opening a drawer does not take the frost off the bar of a scrolled page', (tester) async {
    await pump(
      tester,
      Scaffold(
        appBar: AppBar(title: const Text('Page')),
        drawer: Drawer(child: ListView(children: const [Text('Menu')])),
        body: UnderGlass(child: rows),
      ),
    );
    expect(find.byType(BackdropFilter), findsNothing);

    await tester.drag(find.text('row 3'), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(find.byType(BackdropFilter), findsOneWidget);

    tester.state<ScaffoldState>(find.byType(Scaffold)).openDrawer();
    await tester.pumpAndSettle();
    expect(find.text('Menu'), findsOneWidget);
    expect(find.byType(BackdropFilter), findsOneWidget);
  });

  testWidgets('a hero that stays in place gives way to its list only on a low screen', (tester) async {
    Widget page() => Scaffold(
          appBar: AppBar(title: const Text('Page')),
          body: StandingHero(
            hero: const PageHero(child: SizedBox(height: 320, child: Text('hero'))),
            child: Column(
              children: [
                const ScrollHairline(),
                const SizedBox(height: 64, child: Text('search')),
                Expanded(child: ListView(children: rowsOf(20))),
              ],
            ),
          ),
        );

    await pump(tester, page(), size: const Size(852, 360));
    expect(find.text('search').hitTestable(), findsNothing);
    await tester.drag(find.text('hero'), const Offset(0, -380)); // the hero's 352, and a little of the list
    await tester.pumpAndSettle();
    expect(find.text('hero').hitTestable(), findsNothing);
    expect(find.text('search').hitTestable(), findsOneWidget);
    expect(find.text('row 1').hitTestable(), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await pump(tester, page(), size: const Size(393, 852));
    await tester.drag(find.text('row 1'), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(find.text('hero').hitTestable(), findsOneWidget);
    expect(find.text('row 1').hitTestable(), findsNothing);
    expect(find.text('row 4').hitTestable(), findsOneWidget);
    expect(find.byType(BackdropFilter), findsOneWidget); // the hairline under the hero, and no glass on the bar
  });

  testWidgets('turning the phone keeps the place in the list and what is being typed', (tester) async {
    await pump(
      tester,
      Scaffold(
        appBar: AppBar(title: const Text('Page')),
        body: StandingHero(
          hero: const PageHero(child: SizedBox(height: 320, child: TextField())),
          child: Column(children: [const ScrollHairline(), Expanded(child: ListView(children: rowsOf(40)))]),
        ),
      ),
      size: const Size(393, 852),
    );
    await tester.drag(find.text('row 3'), const Offset(0, -900));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'tea');

    ScrollPosition list() => Scrollable.of(tester.element(find.textContaining('row', skipOffstage: false).first)).position;
    final place = list().pixels;
    expect(place, greaterThan(800));
    for (final size in const [Size(852, 393), Size(393, 852)]) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(list().pixels, place);
      expect(find.text('tea', skipOffstage: false), findsOneWidget);
      expect(tester.state<EditableTextState>(find.byType(EditableText)).widget.focusNode.hasFocus, isTrue);
    }
  });

  testWidgets('a dropdown keeps a long name on one line and shows all of it when open', (tester) async {
    const name = 'Subscriptions and memberships paid once a year';
    await pump(
      tester,
      Scaffold(
        body: DropdownButtonFormField<int>(
          isExpanded: true,
          value: 1,
          items: const [DropdownMenuItem(value: 1, child: MenuText(name)), DropdownMenuItem(value: 2, child: MenuText('Food'))],
          onChanged: (_) {},
        ),
      ),
    );
    expect(tester.widget<Text>(find.text(name)).overflow, TextOverflow.ellipsis);

    await tester.tap(find.text(name));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.text(name).last).overflow, isNull);
    expect(tester.getSize(find.text(name).last).height, greaterThan(tester.getSize(find.text('Food').last).height));
  });

  testWidgets('a segment can be chosen from a keyboard', (tester) async {
    final chosen = <String>[];
    await pump(
      tester,
      Scaffold(
        body: SegmentTrack([
          for (final label in ['Active', 'Archived'])
            (label: label, selected: label == 'Active', onTap: () => chosen.add(label), color: null),
        ]),
      ),
    );
    for (final key in [LogicalKeyboardKey.tab, LogicalKeyboardKey.tab, LogicalKeyboardKey.enter]) {
      await tester.sendKeyEvent(key);
      await tester.pump();
    }
    expect(chosen, ['Archived']);
  });

  testWidgets('large text leaves the range picker its whole Save button', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pump(
      tester,
      Builder(builder: (context) => TextButton(onPressed: () => pickDateRange(context), child: const Text('Open'))),
      size: const Size(800, 800),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(tester.getSize(find.widgetWithText(TextButton, 'Save')).height, greaterThanOrEqualTo(48));
  });

  testWidgets('an empty state scrolls where it has too little room', (tester) async {
    await pump(
      tester,
      const Scaffold(
        body: Align(
          alignment: Alignment.topCenter,
          child: SizedBox(height: 80, child: EmptyState('Nothing yet.', icon: Icons.receipt_long_outlined)),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    await tester.drag(find.byType(EmptyState), const Offset(0, -100));
    await tester.pump();
    expect(tester.getBottomLeft(find.text('Nothing yet.')).dy, lessThanOrEqualTo(80));
  });

  testWidgets('every key of the PIN dialog can be reached on a phone on its side', (tester) async {
    String? typed;
    await pump(
      tester,
      Scaffold(
        body: PinVerificationDialog(onVerify: (pin) async {
          typed = pin;
          return false;
        }),
      ),
      size: const Size(640, 360),
    );
    expect(tester.takeException(), isNull);
    for (final digit in ['1', '7', '9', '0']) {
      await tester.ensureVisible(find.text(digit));
      await tester.tap(find.text(digit));
      await tester.pump();
    }
    expect(typed, '1790');
  });
}
