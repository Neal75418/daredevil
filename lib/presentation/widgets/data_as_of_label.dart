import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import 'package:daredevil/core/utils/date_context.dart';
import 'package:daredevil/core/utils/taiwan_date_formatter.dart';

/// 區塊資料的更新頻率，決定標籤怎麼寫、什麼時候出現
enum DataAsOfKind {
  /// 每日資料：跟基準日不同才標
  daily,

  /// 每週資料（集保）：一律標
  weekly,

  /// 每月資料、只知道公布日（董監持股的出表日期）：一律標
  monthlyPublished,

  /// 每季資料：一律標季別
  quarterly,
}

/// 一個區塊的資料時間標籤
@immutable
class DataAsOf {
  const DataAsOf(this.kind, this.dateText);

  final DataAsOfKind kind;

  /// 日期（`12/8`，跨年 `2025/12/31`）或季別（`2026 Q3`）
  final String dateText;

  String text() => switch (kind) {
    DataAsOfKind.daily => 'dataAsOf.daily'.tr(namedArgs: {'date': dateText}),
    DataAsOfKind.weekly => 'dataAsOf.weekly'.tr(namedArgs: {'date': dateText}),
    DataAsOfKind.monthlyPublished => 'dataAsOf.monthlyPublished'.tr(
      namedArgs: {'date': dateText},
    ),
    DataAsOfKind.quarterly => dateText,
  };

  @override
  bool operator ==(Object other) =>
      other is DataAsOf && other.kind == kind && other.dateText == dateText;

  @override
  int get hashCode => Object.hash(kind, dateText);

  @override
  String toString() => 'DataAsOf($kind, $dateText)';
}

/// 判斷標籤所需的頁面狀態
@immutable
class AsOfContext {
  const AsOfContext({
    required this.basis,
    required this.now,
    required this.showRocYear,
  });

  /// 基準日：頁頭價格的日期；null＝頁面沒有日期，每日資料一律標
  final DateTime? basis;

  /// 判斷「今天」與要不要寫年份用的「現在」
  final DateTime now;

  /// 年份用民國年（設定頁「民國年」）
  final bool showRocYear;
}

/// 各區塊要不要標資料時間、標什麼（純函式；回傳 null＝不標）
abstract final class DataAsOfRule {
  /// 每日資料：跟基準日同一天不標，比基準日舊或新都標
  static DataAsOf? daily(DateTime? date, AsOfContext c) {
    if (date == null) return null;
    final basis = c.basis;
    if (basis != null && DateContext.isSameDay(date, basis)) return null;
    return DataAsOf(DataAsOfKind.daily, formatDate(date, c));
  }

  /// 每週資料：一律標
  static DataAsOf? weekly(DateTime? date, AsOfContext c) =>
      date == null ? null : DataAsOf(DataAsOfKind.weekly, formatDate(date, c));

  /// 每月資料（標公布日）：一律標
  static DataAsOf? monthlyPublished(DateTime? date, AsOfContext c) =>
      date == null
      ? null
      : DataAsOf(DataAsOfKind.monthlyPublished, formatDate(date, c));

  /// 每季資料：[quarterEnd] 是季末日期，標成季別（同 EPS 表的寫法）
  static DataAsOf? quarterly(DateTime? quarterEnd, AsOfContext c) {
    if (quarterEnd == null) return null;
    final quarter = ((quarterEnd.month - 1) ~/ 3) + 1;
    final text = c.showRocYear
        ? TaiwanDateFormatter.formatQuarter(quarterEnd.year, quarter)
        : '${quarterEnd.year} Q$quarter';
    return DataAsOf(DataAsOfKind.quarterly, text);
  }

  /// `M/D`（不補零，同頁頭）；年份與現在不同時前面加年份
  static String formatDate(DateTime date, AsOfContext c) {
    final monthDay = '${date.month}/${date.day}';
    if (date.year == c.now.year) return monthDay;
    final year = c.showRocYear
        ? TaiwanDateFormatter.toROCYear(date.year)
        : date.year;
    return '$year/$monthDay';
  }
}

/// 區塊的資料時間小字（次要文字色，不用警示色或紅綠）
class DataAsOfLabel extends StatelessWidget {
  const DataAsOfLabel(this.asOf, {super.key});

  final DataAsOf asOf;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(
      asOf.text(),
      style: theme.textTheme.labelSmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
  }
}
