// 新增提醒對話框的價格參考，以真實 zh-TW 翻譯斷言整句：一般測試的 `.tr()`
// 只回 key，看不到日期與價格有沒有代進「最近收盤 {}: {} 元」。真實翻譯
// 寫入全域 Localization.instance、會污染同檔其他測試，故獨立成檔
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/utils/clock.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/domain/models/live_quote.dart';
import 'package:daredevil/presentation/providers/live_quote_provider.dart';
import 'package:daredevil/presentation/providers/providers.dart';
import 'package:daredevil/presentation/widgets/price_alert_dialog.dart';

import '../../helpers/provider_test_helpers.dart';
import '../../helpers/widget_test_helpers.dart';

class _Clock implements AppClock {
  _Clock(this.value);
  final DateTime value;
  @override
  DateTime now() => value;
}

/// 固定報價、不發請求的報價中心
class _Center extends LiveQuoteCenter {
  _Center(this.initial);
  final LiveQuoteState initial;

  @override
  LiveQuoteState build() => initial;

  @override
  void register(Object owner, List<LiveQuoteRegistration> entries) {}

  @override
  void unregister(Object owner) {}

  @override
  void setAppVisible(bool visible) {}
}

void main() {
  setUpAll(() async {
    await setupTestLocalization();
  });

  Future<void> open(
    WidgetTester tester,
    DateTime latestDate, {
    double? livePrice,
  }) async {
    tester.view.physicalSize = const Size(5000, 4000);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      buildProviderTestApp(
        CreatePriceAlertDialog(
          symbol: '2330',
          latestPrice: DailyPriceEntry(
            symbol: '2330',
            date: latestDate,
            close: 850,
            priceChange: 0,
          ),
        ),
        overrides: [
          appClockProvider.overrideWithValue(
            _Clock(DateTime(2026, 10, 6, 10, 15)),
          ),
        ],
        zhTranslations: true,
        liveQuoteCenter: () => _Center(
          LiveQuoteState(
            entries: {
              if (livePrice != null)
                '2330': LiveQuoteEntry(
                  symbol: '2330',
                  date: DateTime(2026, 10, 6),
                  price: livePrice,
                  displaySource: LiveDisplaySource.trade,
                  previousClose: 850,
                  quoteTime: '10:14:50',
                  isClosingQuote: false,
                ),
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('盤後價停在之前的交易日：「最近收盤 月/日: 價格 元」', (tester) async {
    await open(tester, DateTime(2026, 9, 30));
    expect(find.text('最近收盤 9/30: 850.00 元'), findsOneWidget);
  });

  testWidgets('盤後價是今天：「目前價格: 價格 元」', (tester) async {
    await open(tester, DateTime(2026, 10, 6));
    expect(find.text('目前價格: 850.00 元'), findsOneWidget);
  });

  testWidgets(
    '收盤後檢查那一組：Mac 寫由排程通知，手機寫要開 App',
    (tester) async {
      await open(tester, DateTime(2026, 10, 6));

      final onMac = defaultTargetPlatform == TargetPlatform.macOS;
      expect(
        find.text('收盤後每日更新跑完才檢查,由 Mac 的排程通知,不用開著 App'),
        onMac ? findsOneWidget : findsNothing,
      );
      expect(
        find.text('收盤後在 App 裡更新時才檢查,沒開 App 不會通知'),
        onMac ? findsNothing : findsOneWidget,
      );
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  testWidgets('盤中有即時報價：「目前價格」寫即時價', (tester) async {
    await open(tester, DateTime(2026, 10, 5), livePrice: 880);
    expect(find.text('目前價格: 880.00 元'), findsOneWidget);
  });
}
