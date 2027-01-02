import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:daredevil/core/constants/api_config.dart';
import 'package:daredevil/domain/services/live_quote/live_quote_merge.dart';
import 'package:daredevil/presentation/providers/alert_live_provider.dart';
import 'package:daredevil/presentation/providers/live_quote_provider.dart';
import 'package:daredevil/presentation/providers/notification_provider.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/presentation/providers/price_alert_provider.dart';
import 'package:daredevil/presentation/widgets/live_quote_scope.dart';
import 'package:daredevil/presentation/widgets/number_text_field.dart';
import 'package:daredevil/presentation/widgets/reveal_after_build.dart';
import 'package:daredevil/core/constants/market_codes.dart';
import 'package:daredevil/core/constants/rule_params.dart';
import 'package:daredevil/core/theme/design_tokens.dart';

/// 顯示建立或編輯價格警示的對話框
///
/// 傳入 [existingAlert] 時為編輯模式，pre-populate 既有值。
Future<bool?> showCreatePriceAlertDialog({
  required BuildContext context,
  required String symbol,
  String? stockName,
  DailyPriceEntry? latestPrice,
  String? market,
  PriceAlertEntry? existingAlert,
}) {
  return showDialog<bool>(
    context: context,
    builder: (context) => CreatePriceAlertDialog(
      symbol: symbol,
      stockName: stockName,
      latestPrice: latestPrice,
      market: market,
      existingAlert: existingAlert,
    ),
  );
}

/// 建立價格警示的對話框
class CreatePriceAlertDialog extends ConsumerStatefulWidget {
  const CreatePriceAlertDialog({
    super.key,
    required this.symbol,
    this.stockName,
    this.latestPrice,
    this.market,
    this.existingAlert,
  });

  final String symbol;
  final String? stockName;

  /// 這一檔盤後最新一筆;對話框開著時依合併規則換成即時價,用來預填價位與
  /// 顯示價格參考
  final DailyPriceEntry? latestPrice;

  /// 市場別;有值時對話框開著就向報價中心登記這一檔
  final String? market;
  final PriceAlertEntry? existingAlert;

  bool get isEditing => existingAlert != null;

  @override
  ConsumerState<CreatePriceAlertDialog> createState() =>
      _CreatePriceAlertDialogState();
}

class _CreatePriceAlertDialogState
    extends ConsumerState<CreatePriceAlertDialog> {
  late AlertType _selectedType;
  final _valueController = TextEditingController();
  final _noteController = TextEditingController();
  final _valueFieldKey = GlobalKey();
  final _submitErrorKey = GlobalKey();
  bool _isCreating = false;

  /// 寫在數值欄下方，不用 SnackBar：手機上對話框會把它蓋住
  String? _valueError;

  /// 存不進去時寫在內容最下面，不用 SnackBar 的理由同上
  String? _submitError;

  /// 最近一次自動填進目標值欄的內容:欄位還是它時,價格更新跟著換;使用者
  /// 改過就不動。編輯模式不自動填,一直是 null
  String? _prefill;

  (String, DailyPriceEntry?) get _priceKey =>
      (widget.symbol, widget.latestPrice);

  /// 依目前選的類型填目標值欄(價位型填價格,其餘填類型預設門檻)
  void _fill(double? price) {
    final text = _selectedType.initialInputText(currentPrice: price);
    _prefill = text;
    // 報價每輪都是新的一筆、價格常常沒變:內容一樣就不寫,寫了游標會被重設
    if (_valueController.text != text) {
      _valueController.text = text;
      _valueError = null;
    }
  }

  @override
  void initState() {
    super.initState();
    if (widget.existingAlert case final alert?) {
      // 編輯模式：pre-populate 既有值
      _selectedType = AlertType.fromValue(alert.alertType);
      _valueController.text = alert.targetValue.toStringAsFixed(2);
      _noteController.text = alert.note ?? '';
    } else {
      // 建立模式
      _selectedType = AlertType.above;
      _fill(ref.read(alertDialogPriceProvider(_priceKey)).price);
    }
  }

  @override
  void dispose() {
    _valueController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final merged = ref.watch(alertDialogPriceProvider(_priceKey));
    ref.listen(alertDialogPriceProvider(_priceKey), (_, next) {
      if (_valueController.text == _prefill) _fill(next.price);
    });

    final dialog = AlertDialog(
      title: Text(widget.isEditing ? 'alert.edit'.tr() : 'alert.create'.tr()),
      content: ConstrainedBox(
        // 對話框需要寬度上限(2026-08-08 實機:3740px 的視窗下整個拉滿,
        // 「179.95」在最左、「元」在最右,兩者視覺上斷開)。AlertDialog
        // 本身不限內容寬度,而裡面的 Wrap 會吃滿可用寬度。560 是 Material 3
        // 對話框的標準上限;窄視窗時它只是上限、不影響收縮。
        constraints: const BoxConstraints(maxWidth: 560),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 股票資訊
              Container(
                padding: const EdgeInsets.all(DesignTokens.spacing12),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(DesignTokens.radiusMd),
                ),
                child: Row(
                  children: [
                    Text(
                      widget.symbol,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (widget.stockName != null) ...[
                      const SizedBox(width: DesignTokens.spacing8),
                      Expanded(
                        child: Text(
                          widget.stockName!,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ],
                ),
              ),

              const SizedBox(height: DesignTokens.spacing16),

              // 警示類型選擇
              Text(
                'alert.type'.tr(),
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: DesignTokens.spacing8),
              // 🚨 不可用 SegmentedButton(2026-08-08 實機:視窗縮小時
              // RenderFlex overflow,標籤被壓成直排)。SegmentedButton 本質是
              // 一個 **Row——不換行、不捲動**,設計給 2~5 個互斥選項;這裡有
              // 23 種已實作的提醒類型,任何寬度不夠的視窗都必然爆版。
              // Wrap + ChoiceChip 會依可用寬度自動換行。
              //
              // 分成兩組(2026-08-08):這 23 種**不等價**——只有價格高於/
              // 低於會在盤中檢查,其餘 21 種等每日更新跑完才檢查。平鋪成
              // 一排會讓人以為全部都是即時的。
              _buildTypeGroup(
                context,
                theme,
                title: 'alert.typeGroup.intraday'.tr(),
                subtitle: 'alert.typeGroup.intradayHint'.tr(),
                types: AlertType.values
                    .where(
                      (t) =>
                          t.isImplemented &&
                          AlertParams.intradayMonitoredTypes.contains(t.value),
                    )
                    .toList(),
              ),
              const SizedBox(height: DesignTokens.spacing12),
              _buildTypeGroup(
                context,
                theme,
                title: 'alert.typeGroup.daily'.tr(),
                // 收盤後的檢查：Mac 由排程做，手機只有 App 裡的更新會做
                subtitle: defaultTargetPlatform == TargetPlatform.macOS
                    ? 'alert.typeGroup.dailyHintMac'.tr()
                    : 'alert.typeGroup.dailyHint'.tr(),
                types: AlertType.values
                    .where(
                      (t) =>
                          t.isImplemented &&
                          !AlertParams.intradayMonitoredTypes.contains(t.value),
                    )
                    .toList(),
              ),
              const SizedBox(height: DesignTokens.spacing16),

              // 目標值輸入（自動觸發型不需要，整欄隱藏）
              if (_selectedType.requiresTargetValue) ...[
                NumberTextField(
                  key: _valueFieldKey,
                  controller: _valueController,
                  onChanged: (_) {
                    if (_valueError != null) setState(() => _valueError = null);
                  },
                  decoration: InputDecoration(
                    labelText: _getValueLabel(),
                    hintText: _getValueHint(),
                    suffixText: _getValueSuffix(),
                    errorText: _valueError,
                    errorMaxLines: 2,
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: DesignTokens.spacing16),
              ],

              if (_getTypeHint() case final hint?) ...[
                Text(
                  hint,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: DesignTokens.spacing16),
              ],

              // 備註輸入（選填）
              TextField(
                controller: _noteController,
                decoration: InputDecoration(
                  labelText: 'alert.note'.tr(),
                  hintText: 'alert.noteHint'.tr(),
                  border: const OutlineInputBorder(),
                ),
                maxLines: 2,
                maxLength: 500,
              ),

              // 價格參考
              if (merged.price case final price?) ...[
                const SizedBox(height: DesignTokens.spacing12),
                Text(
                  _priceText(merged.kind, price),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],

              if (_submitError case final error?) ...[
                const SizedBox(height: DesignTokens.spacing12),
                Text(
                  error,
                  key: _submitErrorKey,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isCreating ? null : () => Navigator.pop(context, false),
          child: Text('common.cancel'.tr()),
        ),
        FilledButton(
          onPressed: _isCreating ? null : _createAlert,
          child: _isCreating
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(
                  widget.isEditing ? 'common.save'.tr() : 'alert.create'.tr(),
                ),
        ),
      ],
    );

    final market = widget.market;
    if (market == null) return dialog;
    return LiveQuoteScope(
      registrations: [
        LiveQuoteRegistration(
          symbol: widget.symbol,
          market: market,
          hasOfficialToday: merged.kind == MergedPriceKind.official,
        ),
      ],
      child: dialog,
    );
  }

  /// 不是今天的價格(沒有即時報價、盤後還停在之前的交易日)寫「最近收盤」
  /// 加日期,不寫「目前價格」
  String _priceText(MergedPriceKind kind, double price) {
    final text = price.toStringAsFixed(2);
    return switch ((kind, widget.latestPrice)) {
      (MergedPriceKind.fallback, final latest?) => 'alert.lastClosePrice'.tr(
        args: ['${latest.date.month}/${latest.date.day}', text],
      ),
      _ => 'alert.currentPrice'.tr(args: [text]),
    };
  }

  Widget _buildTypeGroup(
    BuildContext context,
    ThemeData theme, {
    required String title,
    required String subtitle,
    required List<AlertType> types,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: theme.textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        Text(
          subtitle,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: DesignTokens.spacing8),
        Wrap(
          spacing: DesignTokens.spacing8,
          runSpacing: DesignTokens.spacing8,
          children: [
            for (final type in types)
              ChoiceChip(
                label: Text(
                  _getTypeLabel(type),
                  style: const TextStyle(fontSize: DesignTokens.fontSizeSm),
                ),
                selected: _selectedType == type,
                // 編輯模式鎖定類型：editAlert 只更新數值與備註，切了也不會存
                onSelected: widget.isEditing && type != _selectedType
                    ? null
                    : (picked) {
                        if (!picked) return; // 互斥:不允許取消選取
                        setState(() {
                          _selectedType = type;
                          _valueError = null;
                          _fill(
                            ref.read(alertDialogPriceProvider(_priceKey)).price,
                          );
                        });
                      },
              ),
          ],
        ),
      ],
    );
  }

  String _getTypeLabel(AlertType type) {
    return type.label;
  }

  /// 突破壓力、跌破支撐、52 週新高新低與均線：寫出什麼情況設了不會響
  String? _getTypeHint() {
    const levelArgs = {'days': '${RuleParams.historyRequiredDays}'};
    return switch (_selectedType) {
      AlertType.week52High || AlertType.week52Low => 'alert.hint.week52'.tr(
        namedArgs: const {'days': '$kNewHighLowMinHistoryDays'},
      ),
      AlertType.breakResistance => 'alert.hint.resistance'.tr(
        namedArgs: levelArgs,
      ),
      AlertType.breakSupport => 'alert.hint.support'.tr(namedArgs: levelArgs),
      AlertType.crossAboveMa ||
      AlertType.crossBelowMa => 'alert.hint.maCross'.tr(),
      _ => null,
    };
  }

  String _getValueLabel() {
    if (!_selectedType.requiresTargetValue) {
      return ''; // 不需要數值
    }
    return switch (_selectedType) {
      AlertType.above || AlertType.below => 'alert.targetPrice'.tr(),
      AlertType.changePct => 'alert.targetPercent'.tr(),
      AlertType.volumeAbove => 'alert.targetVolume'.tr(),
      AlertType.rsiOverbought ||
      AlertType.rsiOversold => 'alert.rsiThreshold'.tr(),
      AlertType.crossAboveMa || AlertType.crossBelowMa => 'alert.maDays'.tr(),
      AlertType.revenueYoySurge => 'alert.revenueYoyThreshold'.tr(),
      AlertType.highDividendYield => 'alert.dividendYieldThreshold'.tr(),
      AlertType.peUndervalued => 'alert.peThreshold'.tr(),
      _ => '',
    };
  }

  String? _getValueSuffix() {
    if (_selectedType.isPriceTarget) return 'alert.currency'.tr();
    return switch (_selectedType) {
      AlertType.changePct ||
      AlertType.revenueYoySurge ||
      AlertType.highDividendYield => '%',
      AlertType.volumeAbove => 'alert.unit.lots'.tr(),
      AlertType.peUndervalued => 'alert.unit.times'.tr(),
      AlertType.crossAboveMa ||
      AlertType.crossBelowMa => 'alert.unit.dayMa'.tr(),
      _ => null,
    };
  }

  String _getValueHint() {
    if (!_selectedType.requiresTargetValue) {
      return ''; // 不需要數值
    }
    return switch (_selectedType) {
      AlertType.above || AlertType.below => 'alert.priceHint'.tr(),
      AlertType.changePct => 'alert.percentHint'.tr(),
      AlertType.volumeAbove => 'alert.volumeHint'.tr(),
      AlertType.rsiOverbought => 'alert.rsiOverboughtHint'.tr(),
      AlertType.rsiOversold => 'alert.rsiOversoldHint'.tr(),
      AlertType.crossAboveMa || AlertType.crossBelowMa => 'alert.maHint'.tr(),
      _ => '',
    };
  }

  /// 數值欄填的不能用時，要寫在欄位下方的話；可以用時是 null
  String? _checkValue(String text) {
    if (!_selectedType.requiresTargetValue) return null;
    if (text.isEmpty) return 'alert.emptyValue'.tr();
    final value = double.tryParse(text);
    if (value == null || value <= 0) return 'alert.mustBePositive'.tr();

    final isMaCross =
        _selectedType == AlertType.crossAboveMa ||
        _selectedType == AlertType.crossBelowMa;
    if (isMaCross &&
        (value != value.truncateToDouble() ||
            value < AlertParams.maCrossMinDays ||
            value > AlertParams.maCrossMaxDays)) {
      return 'alert.maDaysOutOfRange'.tr(
        namedArgs: {
          'min': '${AlertParams.maCrossMinDays}',
          'max': '${AlertParams.maCrossMaxDays}',
        },
      );
    }
    return null;
  }

  Future<void> _createAlert() async {
    final valueText = _valueController.text.trim();
    final valueError = _checkValue(valueText);
    setState(() {
      _valueError = valueError;
      _submitError = null;
      _isCreating = valueError == null;
    });
    if (valueError != null) {
      revealAfterBuild(_valueFieldKey);
      return;
    }

    final value = double.tryParse(valueText);

    // 建立提醒前確保已取得通知權限
    final hasPermission = await ref
        .read(notificationProvider.notifier)
        .ensurePermission();

    if (!hasPermission && mounted) {
      // 權限被拒絕，顯示提示但仍允許建立提醒（只是不會收到通知）
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('notification.permissionDenied'.tr()),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: ApiConfig.alertDialogDurationSec),
        ),
      );
    }

    final note = _noteController.text.isEmpty ? null : _noteController.text;
    // 不需目標值的類型一律存 0，不讓欄位殘值（例如預填現價）混進門檻
    final targetValue = _selectedType.requiresTargetValue ? value! : 0.0;
    final bool success;

    if (widget.isEditing) {
      success = await ref
          .read(priceAlertProvider.notifier)
          .editAlert(
            id: widget.existingAlert!.id,
            targetValue: targetValue,
            note: note,
          );
    } else {
      success = await ref
          .read(priceAlertProvider.notifier)
          .createAlert(
            symbol: widget.symbol,
            alertType: _selectedType,
            targetValue: targetValue,
            note: note,
          );
    }

    if (mounted) {
      setState(() {
        _isCreating = false;
        if (!success) {
          _submitError = widget.isEditing
              ? 'alert.editFailed'.tr()
              : 'alert.createFailed'.tr();
        }
      });

      if (success) {
        HapticFeedback.lightImpact();
        Navigator.pop(context, true);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              widget.isEditing
                  ? 'alert.editSuccess'.tr()
                  : 'alert.created'.tr(),
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
      } else {
        revealAfterBuild(_submitErrorKey);
      }
    }
  }
}
