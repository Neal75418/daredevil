import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/data/remote/twse_client.dart';
import 'package:daredevil/core/constants/market_index_names.dart';
import 'package:daredevil/core/theme/color_contrast.dart';
import 'package:daredevil/domain/models/live_quote.dart';
import 'package:daredevil/presentation/widgets/price_flash.dart';
import 'package:daredevil/presentation/widgets/market_dashboard/hero_index_section.dart';
import 'package:daredevil/presentation/screens/stock_detail/widgets/mini_trend_chart.dart';

import '../../../helpers/contrast_helpers.dart';
import '../../../helpers/price_flash_helpers.dart';
import '../../../helpers/widget_test_helpers.dart';

void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  TwseMarketIndex createIndex({
    double close = 22000.50,
    double change = 150.25,
    double changePercent = 0.69,
  }) {
    return TwseMarketIndex(
      date: DateTime(2026, 2, 15),
      name: '發行量加權股價指數',
      close: close,
      change: change,
      changePercent: changePercent,
    );
  }

  group('HeroIndexSection', () {
    for (final brightness in Brightness.values) {
      testWidgets('股息貢獻標籤看得清楚（${brightness.name}）', (tester) async {
        await tester.pumpWidget(
          buildTestApp(
            HeroIndexSection(
              index: createIndex(),
              dividendContributionPercent: 1.2,
            ),
            brightness: brightness,
          ),
        );
        await tester.pump(const Duration(seconds: 1));

        expect(
          find.text('marketOverview.dividendContribution'),
          findsOneWidget,
        );
        expect(lowContrastNeutrals(), isEmpty);
      });
    }

    testWidgets('displays formatted close price', (tester) async {
      await tester.pumpWidget(
        buildTestApp(HeroIndexSection(index: createIndex())),
      );

      // 22,000.50 should be displayed
      expect(find.text('22,000.50'), findsOneWidget);
    });

    testWidgets('shows positive sign for up market', (tester) async {
      await tester.pumpWidget(
        buildTestApp(HeroIndexSection(index: createIndex(change: 150.25))),
      );

      // +150.25 formatted
      expect(find.text('+150.25'), findsOneWidget);
    });

    testWidgets('shows no sign for down market', (tester) async {
      await tester.pumpWidget(
        buildTestApp(
          HeroIndexSection(
            index: createIndex(change: -80.10, changePercent: -0.36),
          ),
        ),
      );

      expect(find.text('-80.10'), findsOneWidget);
    });

    // 漲跌幅與摘要條共用 indexChangePercentText：正負號看 change，
    // 「方向 -、漲跌幅 0.00」的 -0.0 不能顯示成 +-0.00%
    testWidgets('漲跌幅：上漲帶 +、跌 2 點的 -0.0 顯示 -0.00%', (tester) async {
      await tester.pumpWidget(
        buildTestApp(HeroIndexSection(index: createIndex(change: 150.25))),
      );
      expect(find.text('+0.69%'), findsOneWidget);

      await tester.pumpWidget(
        buildTestApp(
          HeroIndexSection(index: createIndex(change: -2, changePercent: -0.0)),
        ),
      );
      expect(find.text('-0.00%'), findsOneWidget);
    });

    group('market stage row', () {
      // 持續上升 80 點 → 多頭排列（close > MA20 > MA60）
      final bullishHistory = List.generate(80, (i) => 22000.0 + i.toDouble());

      testWidgets('renders stage chip with sufficient stage history', (
        tester,
      ) async {
        await tester.pumpWidget(
          buildTestApp(
            HeroIndexSection(
              index: createIndex(),
              historyData: bullishHistory,
              stageHistory: bullishHistory,
            ),
          ),
        );

        // 位階 chip + 距 20MA / 距 60MA 乖離率（無載入翻譯時 .tr() 回傳 key）
        expect(find.text('marketOverview.stage.bullish'), findsOneWidget);
        expect(find.textContaining('marketOverview.biasMa20'), findsOneWidget);
      });

      testWidgets('🚨 neutral 依子狀態換措辭:V 轉站回雙均線 → 待黃金交叉', (tester) async {
        // 2026-08-12 實況形狀:崩跌後 V 轉,收盤站上雙均線但 20MA<60MA。
        // 修前一律顯示「均線糾結」,與畫面上 +4.4% 的正乖離自相矛盾。
        final reclaimHistory = [
          ...List.filled(30, 22000.0),
          ...List.filled(25, 18000.0),
          ...List.filled(5, 23000.0),
        ];
        await tester.pumpWidget(
          buildTestApp(
            HeroIndexSection(
              index: createIndex(),
              historyData: reclaimHistory,
              stageHistory: reclaimHistory,
            ),
          ),
        );

        expect(
          find.text('marketOverview.stage.neutralReclaim'),
          findsOneWidget,
        );
        expect(find.text('marketOverview.stage.neutral'), findsNothing);
      });

      testWidgets('shows insufficient muted text when stage history is short', (
        tester,
      ) async {
        // 少於 MA60 所需筆數（<60）→ 位階資料不足
        final shortHistory = List.generate(30, (i) => 22000.0 + i.toDouble());

        await tester.pumpWidget(
          buildTestApp(
            HeroIndexSection(
              index: createIndex(),
              historyData: shortHistory,
              stageHistory: shortHistory,
            ),
          ),
        );

        expect(find.text('marketOverview.stage.insufficient'), findsOneWidget);
        // 資料不足時不顯示位階 chip
        expect(find.text('marketOverview.stage.bullish'), findsNothing);
      });

      // 2026-08-05 複審翻轉:原「無歷史→整行消失」正是雙欄並排時
      // sparkline 一高一低的最後一個異構源(單側指數歷史缺漏時,一側
      // 有位階行、一側整行沒有,高度差 ~30px)。新語意:任何狀態都
      // 渲染**同高**的位階行,無歷史顯示「資料不足」。
      testWidgets('no stage history → 仍渲染同高位階行(資料不足)', (tester) async {
        await tester.pumpWidget(
          buildTestApp(HeroIndexSection(index: createIndex())),
        );

        expect(find.text('marketOverview.stage.insufficient'), findsOneWidget);
        expect(find.text('marketOverview.stage.bullish'), findsNothing);
      });

      // 判讀層（P2）— 位階乖離判讀行

      // ==================================================
      // 並排對齊(2026-08-02 使用者實機抓到「一高一低」)
      //
      // bias 判讀原為獨立一行:一側超跌一側無判讀時,兩卡 sparkline 與
      // 其下所有內容垂直錯位。判讀併入位階資訊列(同一行)後,兩卡結構
      // 恆定——此測試鎖住「異構雙卡 sparkline 同高」的不變量。
      // ==================================================
      group('並排雙卡對齊', () {
        testWidgets('🚨 一側有 bias 判讀、一側沒有:sparkline 不得一高一低', (tester) async {
          tester.view.physicalSize = const Size(4000, 2400);
          addTearDown(() => tester.view.resetPhysicalSize());

          // 左:緩升多頭、乖離溫和 → 無判讀行
          final mild = List.generate(80, (i) => 22000.0 + i * 2);
          // 右:平盤後暴跌 → bearish + 距 MA60 -31% → 超跌判讀
          final oversold = [...List.generate(79, (_) => 22000.0), 15000.0];

          await tester.pumpWidget(
            buildTestApp(
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: HeroIndexSection(
                      index: createIndex(),
                      historyData: mild,
                      stageHistory: mild,
                    ),
                  ),
                  Expanded(
                    child: HeroIndexSection(
                      index: createIndex(close: 15000, change: -7000),
                      historyData: oversold,
                      stageHistory: oversold,
                    ),
                  ),
                ],
              ),
            ),
          );

          final tops = find
              .byType(MiniTrendChart)
              .evaluate()
              .map((e) => tester.getRect(find.byWidget(e.widget)).top)
              .toList();
          expect(tops, hasLength(2));
          expect(tops[0], tops[1], reason: 'bias 判讀行不得把單側 sparkline 往下推(一高一低)');
        });
      });

      testWidgets(
        'renders stage-bias interpretation line when bias is extreme',
        (tester) async {
          tester.view.physicalSize = const Size(3000, 2400);
          addTearDown(() => tester.view.resetPhysicalSize());

          // 前 79 天平盤在 22000，最後一天暴衝到 30000。
          // close=30000 > MA20 > MA60，且距 MA60 乖離遠大於 15% → overheated。
          final overheatedHistory = [
            ...List.generate(79, (_) => 22000.0),
            30000.0,
          ];

          await tester.pumpWidget(
            buildTestApp(
              HeroIndexSection(
                index: createIndex(),
                historyData: overheatedHistory,
                stageHistory: overheatedHistory,
              ),
            ),
          );

          // 判讀已併入位階資訊列(RichText 單行,2026-08-02 對齊修復)
          expect(
            find.textContaining(
              'marketOverview.reading.stageBias.overheated',
              findRichText: true,
            ),
            findsOneWidget,
          );
        },
      );

      testWidgets(
        'no stage-bias line when bias is mild (bullish but not hot)',
        (tester) async {
          // 線性緩升：close 距 MA60 乖離僅約 0.1%，遠低於 15% 門檻 → 無判讀行
          await tester.pumpWidget(
            buildTestApp(
              HeroIndexSection(
                index: createIndex(),
                historyData: bullishHistory,
                stageHistory: bullishHistory,
              ),
            ),
          );

          // 位階 chip 仍在，但不應出現乖離判讀行
          expect(find.text('marketOverview.stage.bullish'), findsOneWidget);
          expect(
            find.textContaining(
              'marketOverview.reading.stageBias',
              findRichText: true,
            ),
            findsNothing,
          );
        },
      );
    });
  });

  group('showsDividendBadge', () {
    test('null 或絕對值低於 0.01 → 不顯示', () {
      expect(showsDividendBadge(null), isFalse);
      expect(showsDividendBadge(0.005), isFalse);
      expect(showsDividendBadge(-0.005), isFalse);
    });

    test('絕對值達 0.01 → 顯示（含負值）', () {
      expect(showsDividendBadge(0.01), isTrue);
      expect(showsDividendBadge(-0.5), isTrue);
    });
  });

  group('含息報酬指數徽章', () {
    const badgeKey = 'marketOverview.dividendContribution';

    testWidgets('加權指數＋有股息貢獻 → 顯示徽章', (tester) async {
      await tester.pumpWidget(
        buildTestApp(
          HeroIndexSection(
            index: createIndex(),
            dividendContributionPercent: 1.23,
          ),
        ),
      );
      expect(find.text(badgeKey).hitTestable(), findsOneWidget);
      expect(find.semantics.byLabel(RegExp(badgeKey)), findsWidgets);
    });

    testWidgets('股息貢獻為 null → 不顯示', (tester) async {
      await tester.pumpWidget(
        buildTestApp(HeroIndexSection(index: createIndex())),
      );
      expect(find.text(badgeKey), findsNothing);
    });

    testWidgets('股息貢獻小於 0.01% → 不顯示，也不留徽章的間距', (tester) async {
      // 儀表板裡 Hero 放在可捲動的欄位中，高度＝內容高度
      Future<double> heightWith(double? contribution) async {
        await tester.pumpWidget(
          buildTestApp(
            SingleChildScrollView(
              child: HeroIndexSection(
                index: createIndex(),
                dividendContributionPercent: contribution,
              ),
            ),
          ),
        );
        return tester.getSize(find.byType(HeroIndexSection)).height;
      }

      final withoutValue = await heightWith(null);
      final belowThreshold = await heightWith(0.005);
      expect(find.text(badgeKey), findsNothing);
      expect(belowThreshold, withoutValue);
    });

    // 並排時櫃買側保留這一行，兩欄下面的內容才對得齊
    testWidgets('保留徽章高度：與加權有徽章時同高；不保留時沒有這一行', (tester) async {
      Future<double> heightOf(HeroIndexSection hero) async {
        await tester.pumpWidget(
          buildTestApp(SingleChildScrollView(child: hero)),
        );
        return tester.getSize(find.byType(HeroIndexSection)).height;
      }

      final tpex = TwseMarketIndex(
        date: DateTime(2026, 2, 15),
        name: MarketIndexNames.tpexIndex,
        close: 250,
        change: 1,
        changePercent: 0.4,
      );
      final withBadge = await heightOf(
        HeroIndexSection(
          index: createIndex(),
          dividendContributionPercent: 1.23,
        ),
      );
      final reserved = await heightOf(
        HeroIndexSection(index: tpex, reserveBadgeSpace: true),
      );
      expect(
        find.text(badgeKey).hitTestable(),
        findsNothing,
        reason: '佔位不能被點到',
      );
      expect(
        find.semantics.byLabel(RegExp(badgeKey)),
        findsNothing,
        reason: '佔位不能被報讀軟體念出',
      );
      final plain = await heightOf(HeroIndexSection(index: tpex));

      expect(reserved, withBadge);
      expect(plain, lessThan(reserved));
    });

    testWidgets('櫃買指數 → 不顯示', (tester) async {
      await tester.pumpWidget(
        buildTestApp(
          HeroIndexSection(
            index: TwseMarketIndex(
              date: DateTime(2026, 2, 15),
              name: MarketIndexNames.tpexIndex,
              close: 250,
              change: 1,
              changePercent: 0.4,
            ),
            dividendContributionPercent: 1.23,
          ),
        ),
      );
      expect(find.text(badgeKey), findsNothing);
    });
  });

  group('非即時角標(2026-08-29 靜默稽核 #3)', () {
    testWidgets('🚨 isStale → 顯示「非即時」與資料日期', (tester) async {
      await tester.pumpWidget(
        buildTestApp(HeroIndexSection(index: createIndex(), isStale: true)),
      );
      expect(find.text('marketOverview.indexStale'), findsOneWidget);
    });

    testWidgets('即時資料 → 無角標(不誤標)', (tester) async {
      await tester.pumpWidget(
        buildTestApp(HeroIndexSection(index: createIndex())),
      );
      expect(find.text('marketOverview.indexStale'), findsNothing);
    });
  });

  group('盤中即時報價', () {
    final idx = TwseMarketIndex(
      date: DateTime(2026, 10, 6),
      name: MarketIndexNames.taiex,
      close: 20200,
      change: 200,
      changePercent: 1.0,
    );

    testWidgets('報價狀態顯示在點數下方', (tester) async {
      await tester.pumpWidget(
        buildTestApp(
          HeroIndexSection(index: idx, statusText: 'liveQuote.quoteTime'),
        ),
      );
      expect(find.text('liveQuote.quoteTime'), findsOneWidget);
    });

    for (final brightness in [Brightness.light, Brightness.dark]) {
      testWidgets('🚨 點數閃色最濃時 $brightness:對 Hero 卡實際底色 ≥ 4.5', (tester) async {
        Widget hero(int id) => buildTestApp(
          HeroIndexSection(
            index: idx,
            flash: LiveQuoteFlash(id: id, up: true),
          ),
          brightness: brightness,
        );
        await tester.pumpWidget(hero(1));
        await tester.pumpWidget(hero(2));
        await tester.pump();

        final tint = priceFlashTint(tester)!;
        final cardColor = Theme.of(
          tester.element(find.byKey(PriceFlash.tintKey)),
        ).colorScheme.surfaceContainerLowest;
        final text = priceFlashTextColor(tester);
        expect(
          ColorContrast.ratio(
            text,
            ColorContrast.compositeOver(
              tint.withValues(alpha: 1),
              cardColor,
              tint.a,
            ),
          ),
          greaterThanOrEqualTo(4.5),
        );
      });
    }
  });
}
