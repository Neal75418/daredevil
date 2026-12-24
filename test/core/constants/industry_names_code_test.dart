import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/core/constants/heatmap_params.dart';
import 'package:daredevil/core/constants/industry_names.dart';

/// 官方產業別代碼對照；代碼與公司的對應以兩份名冊的實際回應核對過
/// （24＝半導體 2330、26＝光電 3008、91＝存託憑證 9103）。
void main() {
  test('代碼→收斂後的名稱', () {
    expect(IndustryNames.nameForCode('24'), '半導體業');
    expect(IndustryNames.nameForCode('26'), '光電業');
    expect(IndustryNames.nameForCode('01'), '水泥工業');
  });

  test('名稱經 normalize 收斂', () {
    expect(IndustryNames.nameForCode('31'), '其他電子類');
    expect(IndustryNames.nameForCode('37'), '運動休閒類');
  });

  test('存託憑證的名稱要跟熱力圖排除的是同一個', () {
    expect(
      HeatmapParams.isExcludedIndustry(IndustryNames.nameForCode('91')!),
      isTrue,
    );
  });

  test('未知代碼回 null（呼叫端保留資料庫原本的產業）', () {
    expect(IndustryNames.nameForCode('99'), isNull);
    expect(IndustryNames.nameForCode(''), isNull);
  });
}
