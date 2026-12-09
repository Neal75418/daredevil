import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:daredevil/core/utils/device_time.dart';
import 'package:daredevil/presentation/providers/live_price_provider.dart';
import 'package:daredevil/presentation/providers/settings_provider.dart';
import 'package:daredevil/presentation/widgets/data_as_of_label.dart';

/// 個股頁各分頁判斷區塊資料時間用的狀態。「現在」與頁頭判斷「今日資料」
/// 用同一個來源（[DeviceTime]）；跨過午夜等邊界時重算（基準日沒變也要重讀
/// 「現在」，開高低收卡的「今日交易」才不會過期）
AsOfContext watchStockDetailAsOf(WidgetRef ref, String symbol) {
  ref.watch(liveQuoteBoundaryProvider);
  return AsOfContext(
    basis: ref.watch(stockDetailAsOfBasisProvider(symbol)),
    now: DeviceTime.now(),
    showRocYear: ref.watch(settingsProvider.select((s) => s.showROCYear)),
  );
}
