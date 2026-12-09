import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:daredevil/core/utils/device_time.dart';
import 'package:daredevil/presentation/providers/live_price_provider.dart';
import 'package:daredevil/presentation/providers/settings_provider.dart';
import 'package:daredevil/presentation/widgets/data_as_of_label.dart';

/// 個股頁各分頁判斷區塊資料時間用的狀態。「現在」與頁頭判斷「今日資料」
/// 用同一個來源（[DeviceTime]）
AsOfContext watchStockDetailAsOf(WidgetRef ref, String symbol) => AsOfContext(
  basis: ref.watch(stockDetailAsOfBasisProvider(symbol)),
  now: DeviceTime.now(),
  showRocYear: ref.watch(settingsProvider.select((s) => s.showROCYear)),
);
