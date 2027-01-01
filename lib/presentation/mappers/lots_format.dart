import 'dart:ui';

import 'package:easy_localization/easy_localization.dart';

import 'package:daredevil/core/utils/localized_number_format.dart';
import 'package:daredevil/core/utils/number_formatter.dart';

// 張數在卡片、表格與 K 線浮層上的寫法，全 App 共用：
// - 未滿一萬寫千分位整數，滿一萬縮成「1.5萬」；英文依 K／M
// - 一定看得到單位：接在數字後面，或寫在欄名、區塊標題（用 [formatLotsNumber]）
// - 不到一張的寫股數；單位寫在欄名或標題的表格捨入到整張
//
// 句子裡的張數（規則摘要、收盤摘要、警示）不縮寫，用
// [AppNumberFormat.integer] 寫完整數字，單位在翻譯字串裡。

/// 張數，不帶單位——給欄名或區塊標題已經寫明單位的表格。[lots] 的單位是張；[signed]
/// 為 true 時正數帶 `+`。先捨入到整張，捨入後是 0 的不帶正負號。
String formatLotsNumber(num lots, Locale locale, {bool signed = false}) {
  final rounded = AppNumberFormat.roundForDisplay(lots.toDouble(), 0);
  if (rounded == 0) return '0';
  return '${signed && rounded > 0 ? '+' : ''}'
      '${LocalizedNumberFormat.compact(rounded, locale)}';
}

/// 張數，帶單位。[lots] 的單位是張；[signed] 同 [formatLotsNumber]。
String formatLots(num lots, Locale locale, {bool signed = false}) =>
    '${formatLotsNumber(lots, locale, signed: signed)}'
    '${'stockDetail.unitShares'.tr()}';

/// 把股數寫成張數。[shares] 的單位是股：不到一張（1,000 股）的寫股數，0 寫
/// 0 張；[signed] 同 [formatLotsNumber]。
String formatSharesAsLots(num shares, Locale locale, {bool signed = false}) {
  if (shares == 0 || shares.abs() >= _sharesPerLot) {
    return formatLots(shares / _sharesPerLot, locale, signed: signed);
  }
  return '${signed && shares > 0 ? '+' : ''}'
      '${AppNumberFormat.integer(shares.toDouble())}'
      '${'stockDetail.unitOddShares'.tr()}';
}

const _sharesPerLot = 1000;
