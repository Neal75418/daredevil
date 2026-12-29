import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/presentation/widgets/score_tier_badge.dart';
import 'package:daredevil/presentation/widgets/stock_card_sparkline.dart';

import 'package:daredevil/core/theme/app_theme.dart';
import 'package:daredevil/core/theme/color_contrast.dart';
import 'package:daredevil/core/theme/semantic_colors.dart';
import 'package:daredevil/domain/models/live_quote.dart';
import 'package:daredevil/presentation/widgets/stock_card.dart';
import 'package:daredevil/presentation/widgets/stock_card_live.dart';

import '../../helpers/price_flash_helpers.dart';
import '../../helpers/widget_test_helpers.dart';

/// 取趨勢箭頭的顏色（守門用：形狀可留，顏色不得是股價紅綠）
Color? _trendIconColor(WidgetTester tester) {
  final icons = tester
      .widgetList<Icon>(find.byType(Icon))
      .where(
        (i) =>
            i.icon == Icons.trending_up_rounded ||
            i.icon == Icons.trending_down_rounded ||
            i.icon == Icons.trending_flat_rounded,
      );
  return icons.single.color;
}

void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  group('StockCard', () {
    // 強弱只由分級徽章表達。曾有「分數 ≥ 80 在深色主題換漸層底」的第二層
    // 視覺，門檻與強／中／弱（45／25／12）不同、淺色主題又看不到。
    testWidgets('深色主題下高分與低分卡片外框樣式相同', (tester) async {
      BoxDecoration cardDecoration() => tester
          .widgetList<Container>(find.byType(Container))
          .map((c) => c.decoration)
          .whereType<BoxDecoration>()
          .firstWhere((d) => d.borderRadius == BorderRadius.circular(16));

      await tester.pumpWidget(
        buildTestApp(
          const StockCard(symbol: '2330', score: 100),
          brightness: Brightness.dark,
        ),
      );
      final high = cardDecoration();

      await tester.pumpWidget(
        buildTestApp(
          const StockCard(symbol: '2330', score: 15),
          brightness: Brightness.dark,
        ),
      );
      final low = cardDecoration();

      expect(high.gradient, isNull);
      expect(high, low);
    });

    testWidgets('displays symbol', (tester) async {
      await tester.pumpWidget(buildTestApp(const StockCard(symbol: '2330')));

      expect(find.text('2330'), findsOneWidget);
    });

    testWidgets('displays stock name when provided', (tester) async {
      await tester.pumpWidget(
        buildTestApp(const StockCard(symbol: '2330', stockName: '台積電')),
      );

      expect(find.text('台積電'), findsOneWidget);
    });

    testWidgets('hides stock name when null', (tester) async {
      await tester.pumpWidget(buildTestApp(const StockCard(symbol: '2330')));

      // Only symbol text should be present
      expect(find.text('2330'), findsOneWidget);
    });

    testWidgets('displays TPEx market label', (tester) async {
      await tester.pumpWidget(
        buildTestApp(
          const StockCard(symbol: '6488', stockName: '環球晶', market: 'TPEx'),
        ),
      );

      expect(find.text('櫃'), findsOneWidget);
    });

    testWidgets('does not display market label for TWSE', (tester) async {
      await tester.pumpWidget(
        buildTestApp(
          const StockCard(symbol: '2330', stockName: '台積電', market: 'TWSE'),
        ),
      );

      expect(find.text('櫃'), findsNothing);
    });

    // 配色與文字必須同時中性 —— flat-value sign/color 缺陷類第三輪
    //
    // 卡片的 priceColor 由 StockCard 算好後傳進 StockCardPriceSection，
    // 原本直接吃未捨入的 priceChange：文字顯示 0.00% 但整塊仍著跌色（綠），
    // 文字與配色互相矛盾。修正後與 stock_preview_sheet 同一慣例——先捨入
    // 到顯示精度再取色。
    testWidgets('微負值 -0.004：漲跌區塊用中性色（不著跌色）', (tester) async {
      tester.view.physicalSize = const Size(3000, 2400);
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        buildTestApp(
          const StockCard(
            symbol: '2330',
            latestClose: 100,
            priceChange: -0.004,
          ),
        ),
      );
      await tester.pump();

      final changeText = tester.widget<Text>(find.textContaining('0.00%'));
      expect(changeText.style?.color, AppTheme.getFlatColor(Brightness.light));
    });

    testWidgets('真實下跌仍著跌色（未過度中性化）', (tester) async {
      tester.view.physicalSize = const Size(3000, 2400);
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        buildTestApp(
          const StockCard(symbol: '2330', latestClose: 97, priceChange: -3.0),
        ),
      );
      await tester.pump();

      final changeText = tester.widget<Text>(find.textContaining('-3.00%'));
      expect(
        changeText.style?.color,
        isNot(AppTheme.getFlatColor(Brightness.light)),
      );
    });

    testWidgets('極窄卡片下雙 score 徽章等比縮小不溢位', (tester) async {
      // 迴歸：header 的分數徽章原為剛性寬度，卡片被格狀清單擠窄時
      // RenderFlex overflow（production log 2026-07-13：header
      // constraints w<=72.4, overflow 0.65~4.7px）。修正後徽章以
      // Flexible+FittedBox 等比縮小。
      // 註：價格區塊（StockCardPriceSection）的剛性寬度在窄卡片是
      // 既有的獨立問題，不在本迴歸範圍。
      await tester.pumpWidget(
        buildTestApp(
          const Center(
            child: SizedBox(
              width: 100,
              child: StockCard(symbol: '2330', dualScore: (62, 62)),
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
    });

    testWidgets('極窄卡片下單一 score 徽章分支同樣不溢位', (tester) async {
      await tester.pumpWidget(
        buildTestApp(
          const Center(
            child: SizedBox(
              width: 100,
              child: StockCard(symbol: '2330', score: 62),
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
    });

    testWidgets('窄卡片下徽章+剛性釘選鈕共存不溢位', (tester) async {
      await tester.pumpWidget(
        buildTestApp(
          Center(
            child: SizedBox(
              width: 140,
              child: StockCard(
                symbol: '2330',
                dualScore: const (62, 62),
                pinned: false,
                onPinToggle: () {},
              ),
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
    });

    // 6 碼的 ETF 代號比徽章寬：平分寬度時代號只拿到一半、變成「00…」
    for (final (name, card) in [
      ('單一分數', StockCard(symbol: '00981A', score: 62, onPinToggle: () {})),
      (
        '雙分數',
        StockCard(
          symbol: '00981A',
          dualScore: const (62, 45),
          onPinToggle: () {},
        ),
      ),
    ]) {
      testWidgets('🚨 代號放得下就完整顯示，縮的是徽章（$name）', (tester) async {
        await tester.pumpWidget(
          buildTestApp(Center(child: SizedBox(width: 280, child: card))),
        );

        final symbol = tester.renderObject<RenderParagraph>(
          find.descendant(
            of: find.text('00981A'),
            matching: find.byType(RichText),
          ),
        );
        final badge = tester.getSize(find.byType(FittedBox)).width;
        final needed = symbol.getMaxIntrinsicWidth(double.infinity);
        expect(
          symbol.size.width + badge,
          lessThan(needed * 2),
          reason: '前提：這個寬度平分時放不下代號',
        );
        expect(symbol.size.width, moreOrLessEquals(needed));
        expect(badge, greaterThan(0), reason: '徽章還在');
      });
    }

    testWidgets('正常寬度下釘選鈕貼齊 header 右緣', (tester) async {
      // 迴歸鎖：pin 若被包進 loose Flexible，用不完的 flex 配額會變成
      // 尾端留白（不回填 Spacer），pin 會往左漂數十 px——pin 必須
      // 維持剛性（stock_card.dart header 註解）。
      await tester.pumpWidget(
        buildTestApp(
          Center(
            child: SizedBox(
              width: 400,
              child: StockCard(
                symbol: '2330',
                stockName: '台積電',
                dualScore: const (62, 62),
                pinned: false,
                onPinToggle: () {},
              ),
            ),
          ),
        ),
      );

      final pin = find.byIcon(Icons.push_pin_outlined);
      // 祖先 Row 有兩層（header Row 與卡片外層 Row），取最窄者 = header
      final headerRect = find
          .ancestor(of: pin, matching: find.byType(Row))
          .evaluate()
          .map((e) => tester.getRect(find.byWidget(e.widget)))
          .reduce((a, b) => a.width <= b.width ? a : b);
      final pinRect = tester.getRect(pin);
      // 剛性 pin：icon 右緣距 header 右緣僅 InkWell padding（2px）；
      // 漂移 bug 下會拉開數十 px
      expect(
        headerRect.right - pinRect.right,
        lessThan(8),
        reason: 'pin 應貼齊 header 右緣，而非漂在 Flexible 配額留白左側',
      );
    });

    testWidgets('calls onTap callback when tapped', (tester) async {
      var tapped = false;
      await tester.pumpWidget(
        buildTestApp(StockCard(symbol: '2330', onTap: () => tapped = true)),
      );

      await tester.tap(find.byType(InkWell));
      expect(tapped, true);
    });

    testWidgets('calls onLongPress callback', (tester) async {
      var longPressed = false;
      await tester.pumpWidget(
        buildTestApp(
          StockCard(symbol: '2330', onLongPress: () => longPressed = true),
        ),
      );

      await tester.longPress(find.byType(InkWell));
      expect(longPressed, true);
    });

    testWidgets('shows watchlist button when onWatchlistTap provided', (
      tester,
    ) async {
      await tester.pumpWidget(
        buildTestApp(StockCard(symbol: '2330', onWatchlistTap: () {})),
      );

      expect(find.byIcon(Icons.star_outline_rounded), findsOneWidget);
    });

    testWidgets('shows filled star when in watchlist', (tester) async {
      await tester.pumpWidget(
        buildTestApp(
          StockCard(symbol: '2330', isInWatchlist: true, onWatchlistTap: () {}),
        ),
      );

      expect(find.byIcon(Icons.star_rounded), findsOneWidget);
    });

    testWidgets('calls onWatchlistTap when star tapped', (tester) async {
      var watchlistTapped = false;
      await tester.pumpWidget(
        buildTestApp(
          StockCard(
            symbol: '2330',
            onWatchlistTap: () => watchlistTapped = true,
          ),
        ),
      );

      await tester.tap(find.byIcon(Icons.star_outline_rounded));
      expect(watchlistTapped, true);
    });

    testWidgets('hides watchlist button when onWatchlistTap is null', (
      tester,
    ) async {
      await tester.pumpWidget(buildTestApp(const StockCard(symbol: '2330')));

      expect(find.byIcon(Icons.star_outline_rounded), findsNothing);
      expect(find.byIcon(Icons.star_rounded), findsNothing);
    });

    testWidgets('shows trend icon for UP state', (tester) async {
      await tester.pumpWidget(
        buildTestApp(const StockCard(symbol: '2330', trendState: 'UP')),
      );

      // 趨勢箭頭**保留台股紅漲綠跌**(2026-08-16 走了一圈的結論,理由見
      // stock_card._buildTrendIndicator 的 doc)。曾兩度改掉(文字標籤、
      // 中性色)又退回:卡片內的「矛盾」是審查自提的顧慮而非實際困擾,
      // 而 36 張卡的網格靠顏色掃描,拿掉是淨損失。真正該守的界線在警示頁
      // ——不同概念不得都用趨勢箭頭。
      expect(find.byIcon(Icons.trending_up_rounded), findsOneWidget);
      expect(
        _trendIconColor(tester),
        AppTheme.upColor,
        reason: '多頭結構著紅是台股慣例,不得再被「去顏色」改掉',
      );
    });

    testWidgets('shows trend icon for DOWN state', (tester) async {
      await tester.pumpWidget(
        buildTestApp(const StockCard(symbol: '2330', trendState: 'DOWN')),
      );

      expect(find.byIcon(Icons.trending_down_rounded), findsOneWidget);
      expect(
        _trendIconColor(tester),
        PriceColors.downFor(Brightness.light),
        reason: '空頭結構著綠是台股慣例',
      );
    });

    testWidgets('null trendState 不顯示趨勢 icon(2026-08-01 語意翻轉:未評分不得宣稱持平)', (
      tester,
    ) async {
      await tester.pumpWidget(buildTestApp(const StockCard(symbol: '2330')));

      expect(find.byIcon(Icons.trending_flat_rounded), findsNothing);
    });

    testWidgets('displays close price and positive change', (tester) async {
      await tester.pumpWidget(
        buildTestApp(
          const StockCard(symbol: '2330', latestClose: 580.0, priceChange: 3.5),
        ),
      );

      expect(find.text('580.00'), findsOneWidget);
      // 格式包含絕對漲跌金額："+19.61 (+3.50%)"
      expect(find.textContaining('+3.50%'), findsOneWidget);
    });

    testWidgets('displays negative change', (tester) async {
      await tester.pumpWidget(
        buildTestApp(
          const StockCard(
            symbol: '2330',
            latestClose: 580.0,
            priceChange: -2.5,
          ),
        ),
      );

      expect(find.textContaining('-2.50%'), findsOneWidget);
    });

    testWidgets('displays reasons as tags', (tester) async {
      await tester.pumpWidget(
        buildTestApp(
          const StockCard(
            symbol: '2330',
            reasons: ['REVERSAL_W2S', 'VOLUME_SPIKE'],
          ),
        ),
      );

      // 測試環境未載入翻譯資源，.tr() 回傳原始 key
      expect(find.text('reasons.reversalW2S'), findsOneWidget);
      expect(find.text('reasons.volumeSpike'), findsOneWidget);
    });

    testWidgets('limits displayed reasons to 2', (tester) async {
      await tester.pumpWidget(
        buildTestApp(
          const StockCard(
            symbol: '2330',
            reasons: ['REVERSAL_W2S', 'VOLUME_SPIKE', 'TECH_BREAKOUT'],
          ),
        ),
      );

      expect(find.text('reasons.reversalW2S'), findsOneWidget);
      expect(find.text('reasons.volumeSpike'), findsOneWidget);
      expect(find.text('reasons.breakout'), findsNothing);
    });

    group('score tier badge（評分改進 #5：分級為主視覺、數字退小字）', () {
      /// 取徽章標籤文字（.tr() 在測試環境回傳 i18n key）的實際顏色
      Color? tierLabelColor(WidgetTester tester, String key) {
        return tester.widget<Text>(find.text(key)).style?.color;
      }

      ColorScheme schemeOf(WidgetTester tester) =>
          Theme.of(tester.element(find.byType(StockCard))).colorScheme;

      testWidgets('score >= 45 → 「強」徽章（ScoreTierBadge 強色）', (tester) async {
        await tester.pumpWidget(
          buildTestApp(const StockCard(symbol: '2330', score: 55.0)),
        );
        // 分級用品牌色深淺（非漲跌紅綠）：強＝實心、字用 onPrimary
        expect(
          tierLabelColor(tester, 'score.tier.strong'),
          schemeOf(tester).onPrimary,
        );
        // 確切分數退為小字、中性色（不再暗示假精確度）
        expect(find.text('55'), findsOneWidget);
      });

      testWidgets('score [25,45) → 「中」徽章', (tester) async {
        await tester.pumpWidget(
          buildTestApp(const StockCard(symbol: '2330', score: 40.0)),
        );
        expect(
          tierLabelColor(tester, 'score.tier.medium'),
          schemeOf(tester).primary,
        );
      });

      testWidgets('score [12,25) → 「弱」徽章', (tester) async {
        await tester.pumpWidget(
          buildTestApp(const StockCard(symbol: '2330', score: 15.0)),
        );
        expect(
          tierLabelColor(tester, 'score.tier.weak'),
          schemeOf(tester).onSurfaceVariant,
        );
      });

      testWidgets('score < 12 → 「觀察」徽章（觀察區列）', (tester) async {
        await tester.pumpWidget(
          buildTestApp(const StockCard(symbol: '2330', score: 9.0)),
        );
        expect(find.text('score.tier.observation'), findsOneWidget);
      });
    });
    group('漲跌停與即時資料(盤中即時報價)', () {
      testWidgets('盤後:漲 10% 標「漲停」(推算)', (tester) async {
        await tester.pumpWidget(
          buildTestApp(
            const StockCard(
              symbol: '2330',
              stockName: '測試',
              latestClose: 110,
              priceChange: 10,
            ),
          ),
        );
        expect(find.text('price.limitUp'), findsOneWidget);
      });

      testWidgets('🚨 有交易所漲跌停價時以價格判斷:差一檔不標漲停', (tester) async {
        await tester.pumpWidget(
          buildTestApp(
            const StockCard(
              symbol: 'A',
              stockName: '測試',
              latestClose: 43.95,
              priceChange: 9.875,
              live: StockCardLive(limitUp: 44.0, limitDown: 36.0),
            ),
          ),
        );
        expect(find.text('price.limitUp'), findsNothing);
        expect(find.byIcon(Icons.arrow_upward_rounded), findsNothing);
      });

      testWidgets('🚨 鎖漲停 → 名稱列標「漲停鎖」、價格區塊有漲停標記', (tester) async {
        await tester.pumpWidget(
          buildTestApp(
            const StockCard(
              symbol: 'A',
              stockName: '測試',
              latestClose: 44.0,
              priceChange: 10.0,
              live: StockCardLive(
                limitUp: 44.0,
                limitDown: 36.0,
                limitUpLocked: true,
              ),
            ),
          ),
        );
        expect(find.text('price.limitUpLocked'), findsOneWidget);
        expect(find.byIcon(Icons.arrow_upward_rounded), findsOneWidget);
      });

      testWidgets('設定關閉漲跌停提示 → 名稱列與價格區塊都不標', (tester) async {
        await tester.pumpWidget(
          buildTestApp(
            const StockCard(
              symbol: '2330',
              stockName: '測試',
              latestClose: 110,
              priceChange: 10,
              showLimitMarkers: false,
            ),
          ),
        );
        expect(find.text('price.limitUp'), findsNothing);
        expect(find.byIcon(Icons.arrow_upward_rounded), findsNothing);
      });

      testWidgets('例外標示顯示在名稱列;沒有名稱時照樣顯示', (tester) async {
        await tester.pumpWidget(
          buildTestApp(
            const StockCard(
              symbol: '2330',
              latestClose: 100,
              priceChange: 1,
              live: StockCardLive(caption: 'liveQuote.cardPaused'),
            ),
          ),
        );
        expect(find.text('liveQuote.cardPaused'), findsOneWidget);
      });

      for (final brightness in [Brightness.light, Brightness.dark]) {
        testWidgets('🚨 例外標示灰字 $brightness:對卡片實際底色 ≥ 4.5', (tester) async {
          await tester.pumpWidget(
            buildTestApp(
              const StockCard(
                symbol: '2330',
                stockName: '測試',
                latestClose: 100,
                priceChange: 1,
                live: StockCardLive(caption: 'liveQuote.cardPaused'),
              ),
              brightness: brightness,
            ),
          );
          final cardColor = tester
              .widgetList<Container>(find.byType(Container))
              .map((c) => c.decoration)
              .whereType<BoxDecoration>()
              .firstWhere((d) => d.borderRadius == BorderRadius.circular(16))
              .color!;
          final textColor = tester
              .widget<Text>(find.text('liveQuote.cardPaused'))
              .style!
              .color!;
          expect(
            ColorContrast.ratio(textColor, cardColor),
            greaterThanOrEqualTo(4.5),
          );
        });
      }

      for (final brightness in [Brightness.light, Brightness.dark]) {
        for (final up in [true, false]) {
          testWidgets(
            '🚨 閃色最濃時 $brightness ${up ? '漲' : '跌'}:現價數字對實際底色 ≥ 4.5',
            (tester) async {
              Widget card(int id) => buildTestApp(
                StockCard(
                  symbol: '2330',
                  stockName: '測試',
                  latestClose: 100,
                  priceChange: up ? 1 : -1,
                  live: StockCardLive(
                    flash: LiveQuoteFlash(id: id, up: up),
                  ),
                ),
                brightness: brightness,
              );
              await tester.pumpWidget(card(1));
              await tester.pumpWidget(card(2));
              await tester.pump();

              final tint = priceFlashTint(tester)!;
              final cardColor = tester
                  .widgetList<Container>(find.byType(Container))
                  .map((c) => c.decoration)
                  .whereType<BoxDecoration>()
                  .firstWhere(
                    (d) => d.borderRadius == BorderRadius.circular(16),
                  )
                  .color!;
              final textColor = priceFlashTextColor(tester);
              final composite = ColorContrast.compositeOver(
                tint.withValues(alpha: 1),
                cardColor,
                tint.a,
              );
              expect(
                ColorContrast.ratio(textColor, composite),
                greaterThanOrEqualTo(4.5),
              );
            },
          );
        }
      }
    });
  });

  group('釘選鈕（出場層 Phase 2）', () {
    testWidgets('onPinToggle 提供時顯示 outline 圖示、點擊觸發 callback', (tester) async {
      var toggled = 0;
      await tester.pumpWidget(
        buildTestApp(
          StockCard(
            symbol: '2330',
            score: 30.0,
            pinned: false,
            onPinToggle: () => toggled++,
          ),
        ),
      );
      expect(find.byIcon(Icons.push_pin_outlined), findsOneWidget);
      await tester.tap(find.byIcon(Icons.push_pin_outlined));
      expect(toggled, 1);
    });

    testWidgets('pinned = true 顯示實心圖示', (tester) async {
      await tester.pumpWidget(
        buildTestApp(
          StockCard(
            symbol: '2330',
            score: 30.0,
            pinned: true,
            onPinToggle: () {},
          ),
        ),
      );
      expect(find.byIcon(Icons.push_pin), findsOneWidget);
    });

    testWidgets('未提供 onPinToggle → 不顯示釘選鈕（scan 頁不受影響）', (tester) async {
      await tester.pumpWidget(
        buildTestApp(const StockCard(symbol: '2330', score: 30.0)),
      );
      expect(find.byIcon(Icons.push_pin_outlined), findsNothing);
      expect(find.byIcon(Icons.push_pin), findsNothing);
    });
  });

  group('未評分股票的趨勢指示(2026-08-01 複審 sweep)', () {
    testWidgets('trendState null → 不渲染任何趨勢 icon(沒評分不得宣稱持平)', (tester) async {
      await tester.pumpWidget(
        buildTestApp(const StockCard(symbol: '9999', stockName: '未評分股')),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(find.byIcon(Icons.trending_flat_rounded), findsNothing);
      expect(find.byIcon(Icons.trending_up_rounded), findsNothing);
      expect(find.byIcon(Icons.trending_down_rounded), findsNothing);
    });

    testWidgets('trendState UP → 正常顯示趨勢 icon(guard 不誤傷)', (tester) async {
      await tester.pumpWidget(
        buildTestApp(
          const StockCard(symbol: '2330', stockName: '台積電', trendState: 'UP'),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(find.byIcon(Icons.trending_up_rounded), findsOneWidget);
    });
  });

  // 走勢圖的顏色原本跟著今日漲跌：線明明往上卻是跌色（2026-09-25 實機
  // 2208）。改依走勢圖自己畫出來那段的漲跌。
  group('走勢圖顏色', () {
    const rising = [10.0, 10.2, 10.4, 10.3, 10.6, 10.8, 11.0, 11.2];

    Color sparklineColor(WidgetTester tester) =>
        tester.widget<MiniSparkline>(find.byType(MiniSparkline)).color;

    testWidgets('今日下跌、近期上漲 → 走勢圖用漲色', (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        buildTestApp(
          const StockCard(
            symbol: '2208',
            latestClose: 11.2,
            priceChange: -1.02,
            recentPrices: rising,
          ),
        ),
      );
      expect(
        sparklineColor(tester),
        AppTheme.getPriceColor(1, Brightness.light),
      );
    });

    testWidgets('今日上漲、近期下跌 → 走勢圖用跌色', (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        buildTestApp(
          StockCard(
            symbol: '2208',
            latestClose: 10.0,
            priceChange: 2.3,
            recentPrices: rising.reversed.toList(),
          ),
        ),
      );
      expect(
        sparklineColor(tester),
        AppTheme.getPriceColor(-1, Brightness.light),
      );
    });
  });

  // 窄卡片時徽章包在 FittedBox 裡等比縮小：雙分數的徽章不得比單一分數
  // 縮得更小（兩個數字並排曾讓 390pt 的分級字縮到約 0.42 倍）。比較同寬
  // 下分級字的實際渲染高度，與測試字型寬窄無關。
  testWidgets('窄卡片：雙分數的分級字與單一分數同樣大', (tester) async {
    tester.view.physicalSize = const Size(390, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    Future<double> tierTextHeight(StockCard card) async {
      await tester.pumpWidget(buildTestApp(card));
      return tester.getRect(find.text('score.tier.medium')).height;
    }

    // 比較有效的前提：單一分數時 FittedBox 就已在縮（否則雙分數多出的
    // 寬度可能也不縮，測試會沒意義地一直綠——例如改載真實翻譯後）
    void expectScaling() {
      expect(
        tester.getSize(find.byType(FittedBox)).width,
        lessThan(tester.getSize(find.byType(ScoreTierBadge)).width),
        reason: '測試條件失效：單一分數的徽章沒有被縮放',
      );
    }

    const common = (symbol: '5608', name: '四維航', close: 17.0, change: -1.16);
    final single = await tierTextHeight(
      StockCard(
        symbol: common.symbol,
        stockName: common.name,
        latestClose: common.close,
        priceChange: common.change,
        score: 30,
      ),
    );
    expectScaling();
    final dual = await tierTextHeight(
      StockCard(
        symbol: common.symbol,
        stockName: common.name,
        latestClose: common.close,
        priceChange: common.change,
        score: 30,
        dualScore: (15, 30),
      ),
    );
    expect(dual, moreOrLessEquals(single, epsilon: 0.01));
  });
}
