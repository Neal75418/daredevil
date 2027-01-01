import 'package:drift/drift.dart' hide Column;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/theme/app_theme.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/presentation/providers/providers.dart';
import 'package:daredevil/presentation/screens/short_sell/short_sell_ranking_screen.dart';

import '../../../helpers/widget_test_helpers.dart';

void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  late AppDatabase db;
  setUp(() => db = AppDatabase.forTesting());
  tearDown(() => db.close());

  List<String?> textsIn(WidgetTester tester, Finder area) => [
    for (final t in tester.widgetList<Text>(
      find.descendant(of: area, matching: find.byType(Text)),
    ))
      t.data,
  ];

  testWidgets('列的是融券餘額與增減，不是融資（2026/12/31 的官方數字）', (tester) async {
    await db.upsertStocks([
      for (final (symbol, name, market) in const [
        ('6182', '合晶', 'TPEx'),
        ('8299', '群聯', 'TPEx'),
        ('8926', '台汽電', 'TWSE'),
      ])
        StockMasterCompanion.insert(symbol: symbol, name: name, market: market),
    ]);
    await db.insertMarginTradingData([
      for (final (symbol, day, margin, short) in const [
        ('6182', 30, 31785.0, 443.0),
        ('6182', 31, 32984.0, 984.0),
        ('8299', 30, 6746.0, 392.0),
        ('8299', 31, 6703.0, 1428.0),
        ('8926', 30, 3422.0, 1252.0),
        ('8926', 31, 3303.0, 1830.0),
      ])
        MarginTradingCompanion.insert(
          symbol: symbol,
          date: DateTime(2026, 12, day),
          marginBalance: Value(margin),
          shortBalance: Value(short),
        ),
    ]);

    await tester.pumpWidget(
      // buildProviderTestApp 固定用共享的空資料庫、不能再換，所以自己包
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const ShortSellRankingScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(textsIn(tester, find.byType(AppBar)), [
      'shortSell.title',
      '2026/12/31',
    ]);
    expect(textsIn(tester, find.byType(ListView)), [
      '#', 'shortSell.stock', 'shortSell.currentBalance', 'shortSell.change', //
      '1', '8299', '群聯', '1.4K', '+1.0K',
      '2', '8926', '台汽電', '1.8K', '+578',
      '3', '6182', '合晶', '984', '+541',
    ]);
    expect(
      tester.widget<Text>(find.text('+541')).style?.color,
      AppTheme.downColor,
      reason: '融券增加＝看空',
    );
  });
}
