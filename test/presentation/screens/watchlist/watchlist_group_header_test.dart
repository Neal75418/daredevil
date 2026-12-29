import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/presentation/screens/watchlist/watchlist_group_header.dart';

import '../../../helpers/widget_test_helpers.dart';

void main() {
  group('WatchlistGroupHeader', () {
    testWidgets('displays icon, title, and count', (tester) async {
      await tester.pumpWidget(
        buildTestApp(
          const WatchlistGroupHeader(icon: '⭐', title: '自選股', count: 5),
        ),
      );

      expect(find.text('⭐'), findsOneWidget);
      expect(find.text('自選股'), findsOneWidget);
      expect(find.text('5'), findsOneWidget);
    });

    testWidgets('displays zero count', (tester) async {
      await tester.pumpWidget(
        buildTestApp(
          const WatchlistGroupHeader(icon: '📊', title: '觀察', count: 0),
        ),
      );

      expect(find.text('0'), findsOneWidget);
    });

    for (final tappable in [true, false]) {
      testWidgets('名稱很長、手機寬（${tappable ? '可點' : '不可點'}）：名稱截斷，'
          '檔數${tappable ? '與箭頭' : ''}都在畫面內', (tester) async {
        tester.view.physicalSize = const Size(360, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          buildTestApp(
            WatchlistGroupHeader(
              icon: '📁',
              title: '長' * 50,
              count: 12,
              onToggle: tappable ? () {} : null,
            ),
          ),
        );

        expect(tester.takeException(), isNull);
        expect(
          tester.getSize(find.byType(WatchlistGroupHeader)).height,
          kMinInteractiveDimension,
          reason: '名稱只佔一行',
        );
        final right = tester.getRect(find.byType(WatchlistGroupHeader)).right;
        expect(tester.getRect(find.text('12')).right, lessThan(right));
        if (tappable) {
          expect(
            tester.getRect(find.byIcon(Icons.expand_less)).right,
            lessThan(right),
          );
        }
      });
    }

    testWidgets('可點：點整列任何地方都會呼叫 onToggle；展開時箭頭朝上、收合時朝下', (tester) async {
      var toggles = 0;
      for (final collapsed in [false, true]) {
        await tester.pumpWidget(
          buildTestApp(
            WatchlistGroupHeader(
              icon: '📈',
              title: '上升趨勢',
              count: 3,
              collapsed: collapsed,
              onToggle: () => toggles++,
            ),
          ),
        );

        expect(
          find.byIcon(collapsed ? Icons.expand_more : Icons.expand_less),
          findsOneWidget,
        );
        final box = tester.getRect(find.byType(WatchlistGroupHeader));
        await tester.tapAt(box.centerLeft + const Offset(4, 0));
        await tester.tapAt(box.centerRight - const Offset(4, 0));
      }

      expect(toggles, 4);
    });

    testWidgets('可點：報讀成按鈕，並帶展開／收合狀態', (tester) async {
      final handle = tester.ensureSemantics();
      for (final collapsed in [false, true]) {
        await tester.pumpWidget(
          buildTestApp(
            WatchlistGroupHeader(
              icon: '📈',
              title: '上升趨勢',
              count: 3,
              collapsed: collapsed,
              onToggle: () {},
            ),
          ),
        );

        final data = tester.getSemantics(find.text('上升趨勢')).getSemanticsData();
        expect(data.flagsCollection.isButton, isTrue);
        expect(
          data.flagsCollection.isExpanded,
          collapsed ? Tristate.isFalse : Tristate.isTrue,
        );
        expect(data.hasAction(SemanticsAction.tap), isTrue);
      }
      handle.dispose();
    });

    testWidgets('不可點（沒有 onToggle）：沒有箭頭、不是按鈕', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        buildTestApp(
          const WatchlistGroupHeader(icon: '📈', title: '上升趨勢', count: 3),
        ),
      );

      expect(find.byIcon(Icons.expand_less), findsNothing);
      expect(find.byIcon(Icons.expand_more), findsNothing);
      final data = tester.getSemantics(find.text('上升趨勢')).getSemanticsData();
      expect(data.flagsCollection.isButton, isFalse);
      expect(data.hasAction(SemanticsAction.tap), isFalse);
      handle.dispose();
    });

    testWidgets('可點與不可點一樣高，而且夠大好點', (tester) async {
      final heights = <double>[];
      for (final onToggle in <VoidCallback?>[() {}, null]) {
        await tester.pumpWidget(
          buildTestApp(
            Align(
              alignment: Alignment.topCenter,
              child: WatchlistGroupHeader(
                icon: '📈',
                title: '上升趨勢',
                count: 3,
                onToggle: onToggle,
              ),
            ),
          ),
        );
        heights.add(tester.getSize(find.byType(WatchlistGroupHeader)).height);
      }

      expect(heights[0], heights[1]);
      expect(heights[0], greaterThanOrEqualTo(kMinInteractiveDimension));
    });
  });
}
