import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:daredevil/core/utils/date_context.dart';
import 'package:daredevil/core/utils/error_display.dart';
import 'package:daredevil/core/utils/logger.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/data/repositories/portfolio_repository.dart';
import 'package:daredevil/data/repositories/portfolio_transaction_order.dart';
import 'package:daredevil/presentation/providers/portfolio_provider.dart';
import 'package:daredevil/presentation/providers/providers.dart';
import 'package:daredevil/core/theme/design_tokens.dart';
import 'package:daredevil/core/utils/device_time.dart';

/// 新增或編輯交易的 BottomSheet。
///
/// [adjustMode] 記錄股數調整（分割、面額變更、減資）：欄位不同，股票鎖住、沒有
/// 類型選擇。編輯既有的股數調整時自動進這個模式。
class AddTransactionSheet extends ConsumerStatefulWidget {
  const AddTransactionSheet({
    super.key,
    this.initialSymbol,
    this.existingTx,
    this.adjustMode = false,
  });

  final String? initialSymbol;
  final PortfolioTransactionEntry? existingTx;
  final bool adjustMode;

  bool get isEditing => existingTx != null;

  @override
  ConsumerState<AddTransactionSheet> createState() =>
      _AddTransactionSheetState();
}

class _AddTransactionSheetState extends ConsumerState<AddTransactionSheet> {
  late TransactionType _txType = widget.adjustMode
      ? TransactionType.adjust
      : TransactionType.buy;

  /// 股數調整不預設今天：晚幾天才補記時，預設今天會記錯生效日
  late DateTime? _date = widget.adjustMode ? null : DeviceTime.now();
  final _symbolController = TextEditingController();
  final _quantityController = TextEditingController();
  final _priceController = TextEditingController();
  final _feeController = TextEditingController();
  final _taxController = TextEditingController();
  final _noteController = TextEditingController();

  String? _selectedSymbol;
  String? _selectedStockName;
  List<StockMasterEntry> _searchResults = [];
  bool _isSearching = false;
  bool _isSubmitting = false;
  Timer? _searchDebounce;
  bool _feeManuallyEdited = false;
  bool _taxManuallyEdited = false;

  /// 送出的錯誤，顯示在按鈕上方。不用 SnackBar：它在這個面板後面，會被蓋住
  String? _error;

  /// 搜尋股票的錯誤，顯示在搜尋欄下方；手機開著鍵盤時看不到按鈕那一帶
  String? _searchError;

  bool get _isAdjust => _txType == TransactionType.adjust;

  @override
  void initState() {
    super.initState();
    if (widget.existingTx case final tx?) {
      // 編輯模式：pre-populate 既有值
      _selectedSymbol = tx.symbol;
      _symbolController.text = tx.symbol;
      _txType = TransactionType.fromValue(tx.txType);
      _date = tx.date;
      if (_isAdjust) {
        // 股數欄只能填整數，預填不能帶「.0」
        _quantityController.text = tx.quantity.round().toString();
        if (tx.price > 0) _priceController.text = _plainNumber(tx.price);
      } else {
        _quantityController.text = tx.quantity.toString();
        _priceController.text = tx.price.toString();
      }
      if (tx.fee > 0) _feeController.text = tx.fee.toString();
      if (tx.tax > 0) _taxController.text = tx.tax.toString();
      if (tx.note != null) _noteController.text = tx.note!;
      _loadStockName(tx.symbol);
    } else if (widget.initialSymbol != null) {
      _selectedSymbol = widget.initialSymbol;
      _symbolController.text = widget.initialSymbol!;
      _loadStockName(widget.initialSymbol!);
    }
  }

  Future<void> _loadStockName(String symbol) async {
    final stockRepo = ref.read(stockRepositoryProvider);
    final stock = await stockRepo.getStock(symbol);
    if (mounted && stock != null) {
      setState(() => _selectedStockName = stock.name);
    }
  }

  /// 整數不帶「.0」
  static String _plainNumber(double value) => value == value.roundToDouble()
      ? value.toStringAsFixed(0)
      : value.toString();

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _symbolController.dispose();
    _quantityController.dispose();
    _priceController.dispose();
    _feeController.dispose();
    _taxController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          DesignTokens.spacing24,
          DesignTokens.spacing16,
          DesignTokens.spacing24,
          DesignTokens.spacing24,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 標題列
            Row(
              children: [
                Expanded(
                  child: Text(
                    (_isAdjust
                            ? 'portfolio.adjustTitle'
                            : 'portfolio.addTransaction')
                        .tr(),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: DesignTokens.spacing16),

            // 股票搜尋
            if (_selectedSymbol == null) ...[
              TextField(
                controller: _symbolController,
                decoration: InputDecoration(
                  labelText: 'portfolio.selectStock'.tr(),
                  prefixIcon: const Icon(Icons.search),
                  border: const OutlineInputBorder(),
                  errorText: _searchError,
                  errorMaxLines: 3,
                ),
                onChanged: _onSearchChanged,
              ),
              if (_isSearching)
                const Padding(
                  padding: EdgeInsets.all(DesignTokens.spacing8),
                  child: Center(
                    child: SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                ),
              if (_searchResults.isNotEmpty)
                Container(
                  constraints: const BoxConstraints(maxHeight: 150),
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: _searchResults.length,
                    itemBuilder: (context, index) {
                      final stock = _searchResults[index];
                      return ListTile(
                        dense: true,
                        title: Text('${stock.symbol} ${stock.name}'),
                        onTap: () {
                          setState(() {
                            _selectedSymbol = stock.symbol;
                            _selectedStockName = stock.name;
                            _symbolController.text = stock.symbol;
                            _searchResults = [];
                          });
                        },
                      );
                    },
                  ),
                ),
            ] else ...[
              // 已選股票
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: DesignTokens.spacing12,
                  vertical: DesignTokens.spacing8,
                ),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(DesignTokens.radiusMd),
                ),
                child: Row(
                  children: [
                    Text(
                      '$_selectedSymbol ${_selectedStockName ?? ""}',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const Spacer(),
                    // 編輯時股票不能換：更新交易不寫股票，傳別的股票會被 repository
                    // 拒絕。股數調整是從那一檔的明細頁開的，也不能換
                    if (!widget.isEditing && !_isAdjust)
                      IconButton(
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: () {
                          setState(() {
                            _selectedSymbol = null;
                            _selectedStockName = null;
                            _symbolController.clear();
                          });
                        },
                      ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: DesignTokens.spacing16),

            // 交易類型（股數調整從持股明細頁進來，不在這裡選）
            if (!_isAdjust) ...[
              Text('portfolio.txType'.tr(), style: theme.textTheme.labelMedium),
              const SizedBox(height: DesignTokens.spacing8),
              SegmentedButton<TransactionType>(
                segments: [
                  ButtonSegment(
                    value: TransactionType.buy,
                    label: Text('portfolio.txBuy'.tr()),
                  ),
                  ButtonSegment(
                    value: TransactionType.sell,
                    label: Text('portfolio.txSell'.tr()),
                  ),
                  ButtonSegment(
                    value: TransactionType.dividendCash,
                    label: Text('portfolio.txDividendCash'.tr()),
                  ),
                  ButtonSegment(
                    value: TransactionType.dividendStock,
                    label: Text('portfolio.txDividendStock'.tr()),
                  ),
                ],
                selected: {_txType},
                // 編輯時類型不能換：更新交易不會寫入類型
                onSelectionChanged: widget.isEditing
                    ? null
                    : (set) => setState(() => _txType = set.first),
              ),
              const SizedBox(height: DesignTokens.spacing16),
            ],

            // 日期
            InkWell(
              // 送出時檢查的是按下當時的日期，途中不能改
              onTap: _isSubmitting ? null : _pickDate,
              child: InputDecorator(
                decoration: InputDecoration(
                  labelText:
                      (_isAdjust ? 'portfolio.adjustDate' : 'portfolio.txDate')
                          .tr(),
                  border: const OutlineInputBorder(),
                  suffixIcon: const Icon(Icons.calendar_today),
                ),
                child: Text(switch (_date) {
                  final date? => DateFormat('yyyy-MM-dd').format(date),
                  null => 'portfolio.adjustDatePlaceholder'.tr(),
                }),
              ),
            ),
            const SizedBox(height: DesignTokens.spacing12),

            // 數量 + 價格
            if (_isAdjust) ...[
              TextField(
                controller: _quantityController,
                decoration: InputDecoration(
                  labelText: 'portfolio.adjustSharesAfter'.tr(),
                  border: const OutlineInputBorder(),
                  helperText: _sharesBeforeText(),
                  helperMaxLines: 2,
                ),
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              ),
              const SizedBox(height: DesignTokens.spacing12),
              TextField(
                controller: _priceController,
                decoration: InputDecoration(
                  labelText: 'portfolio.adjustRefund'.tr(),
                  border: const OutlineInputBorder(),
                  suffixText: 'TWD',
                ),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}')),
                ],
              ),
            ] else if (_txType == TransactionType.dividendCash ||
                _txType == TransactionType.dividendStock) ...[
              TextField(
                controller: _quantityController,
                decoration: InputDecoration(
                  labelText: _txType == TransactionType.dividendCash
                      ? 'portfolio.dividendIncome'.tr()
                      : 'portfolio.txQuantity'.tr(),
                  border: const OutlineInputBorder(),
                  suffixText: _txType == TransactionType.dividendCash
                      ? 'TWD'
                      : null,
                ),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}')),
                ],
              ),
            ] else ...[
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _quantityController,
                      decoration: InputDecoration(
                        labelText: 'portfolio.txQuantity'.tr(),
                        border: const OutlineInputBorder(),
                      ),
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(
                          RegExp(r'^\d*\.?\d{0,2}'),
                        ),
                      ],
                      onChanged: (_) => _autoCalcFees(),
                    ),
                  ),
                  const SizedBox(width: DesignTokens.spacing12),
                  Expanded(
                    child: TextField(
                      controller: _priceController,
                      decoration: InputDecoration(
                        labelText: 'portfolio.txPrice'.tr(),
                        border: const OutlineInputBorder(),
                        suffixText: 'TWD',
                      ),
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(
                          RegExp(r'^\d*\.?\d{0,2}'),
                        ),
                      ],
                      onChanged: (_) => _autoCalcFees(),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: DesignTokens.spacing12),

              // 手續費 + 交易稅
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _feeController,
                      decoration: InputDecoration(
                        labelText: 'portfolio.txFee'.tr(),
                        border: const OutlineInputBorder(),
                        helperText: 'portfolio.feeAutoCalc'.tr(),
                        helperMaxLines: 2,
                      ),
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(
                          RegExp(r'^\d*\.?\d{0,2}'),
                        ),
                      ],
                      onChanged: (_) => _feeManuallyEdited = true,
                    ),
                  ),
                  const SizedBox(width: DesignTokens.spacing12),
                  Expanded(
                    child: TextField(
                      controller: _taxController,
                      decoration: InputDecoration(
                        labelText: 'portfolio.txTax'.tr(),
                        border: const OutlineInputBorder(),
                        helperText: _txType == TransactionType.sell
                            ? 'portfolio.taxAutoCalc'.tr()
                            : null,
                        helperMaxLines: 2,
                      ),
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(
                          RegExp(r'^\d*\.?\d{0,2}'),
                        ),
                      ],
                      onChanged: (_) => _taxManuallyEdited = true,
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: DesignTokens.spacing12),

            // 備註
            TextField(
              controller: _noteController,
              decoration: InputDecoration(
                labelText: 'portfolio.txNote'.tr(),
                border: const OutlineInputBorder(),
              ),
              maxLength: 500,
            ),
            const SizedBox(height: DesignTokens.spacing24),

            if (_error case final error?) ...[
              Text(
                error,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
              const SizedBox(height: DesignTokens.spacing12),
            ],

            // 按鈕
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(
                      MaterialLocalizations.of(context).cancelButtonLabel,
                    ),
                  ),
                ),
                const SizedBox(width: DesignTokens.spacing12),
                Expanded(
                  child: FilledButton(
                    onPressed: _isSubmitting ? null : _submit,
                    child: _isSubmitting
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Text(MaterialLocalizations.of(context).okButtonLabel),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _onSearchChanged(String query) {
    _searchDebounce?.cancel();

    if (query.length < 2) {
      setState(() {
        _searchResults = [];
        _isSearching = false;
        _searchError = null;
      });
      return;
    }

    _searchDebounce = Timer(const Duration(milliseconds: 300), () async {
      if (!mounted) return;
      setState(() {
        _isSearching = true;
        _searchError = null;
      });
      try {
        final stockRepo = ref.read(stockRepositoryProvider);
        final results = await stockRepo.searchStocks(query);
        if (mounted && _symbolController.text == query) {
          setState(() {
            _searchResults = results.take(5).toList();
            _isSearching = false;
          });
        }
      } catch (e) {
        AppLogger.warning('AddTransactionSheet', '搜尋股票失敗', e);
        if (mounted && _symbolController.text == query) {
          setState(() {
            _searchResults = [];
            _isSearching = false;
            _searchError = ErrorDisplay.message(e);
          });
        }
      }
    });
  }

  void _autoCalcFees() {
    final qty = double.tryParse(_quantityController.text) ?? 0;
    final price = double.tryParse(_priceController.text) ?? 0;

    if (qty > 0 && price > 0) {
      if (!_feeManuallyEdited) {
        _feeController.text = PortfolioRepository.calculateFee(
          qty,
          price,
        ).toStringAsFixed(0);
      }
      if (!_taxManuallyEdited && _txType == TransactionType.sell) {
        _taxController.text = PortfolioRepository.calculateTax(
          qty,
          price,
        ).toStringAsFixed(0);
      }
    }
  }

  /// 選的日期交易前持有幾股；還沒選日期、交易紀錄還沒讀到時為 null
  String? _sharesBeforeText() {
    final date = _date;
    final symbol = _selectedSymbol;
    if (date == null || symbol == null) return null;
    final transactions = ref.watch(positionTransactionsProvider(symbol)).value;
    if (transactions == null) return null;
    final shares = sharesHeldBefore(
      transactions,
      date,
      excludeId: widget.existingTx?.id,
    );
    // 股數最多到小數第 2 位，多的是加總留下的浮點殘量
    return 'portfolio.adjustSharesBefore'.tr(
      args: [_plainNumber((shares * 100).round() / 100)],
    );
  }

  Future<void> _pickDate() async {
    final now = DeviceTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: now,
      currentDate: now,
    );
    if (picked != null) setState(() => _date = picked);
  }

  /// 送出前的欄位檢查；回錯誤訊息的 key，沒問題回 null
  String? _validate() {
    if (_selectedSymbol == null) return 'portfolio.selectStock';
    final quantity = double.tryParse(_quantityController.text);
    final price = double.tryParse(_priceController.text);
    switch (_txType) {
      case TransactionType.buy || TransactionType.sell:
        if (quantity == null || quantity <= 0 || price == null || price <= 0) {
          return 'portfolio.invalidInput';
        }
      case TransactionType.dividendCash || TransactionType.dividendStock:
        if (quantity == null || quantity <= 0) return 'portfolio.invalidInput';
      case TransactionType.adjust:
        if (_date == null) return 'portfolio.adjustDateRequired';
        final shares = int.tryParse(_quantityController.text);
        if (shares == null || shares < 1) {
          return 'portfolio.adjustSharesInvalid';
        }
        if (_priceController.text.isNotEmpty && price == null) {
          return 'portfolio.invalidInput';
        }
    }
    return null;
  }

  /// 表單還開著。關閉的動畫跑完之前 [mounted] 仍是 true，只看它的話，關掉之後
  /// 還會寫入、會再多關一頁
  bool get _isOpen => mounted && ModalRoute.of(context)?.isActive == true;

  Future<void> _submit() async {
    if (_isSubmitting) return;
    final invalid = _validate();
    setState(() {
      _error = invalid?.tr();
      _isSubmitting = invalid == null;
    });
    if (invalid != null) return;

    final symbol = _selectedSymbol!;
    try {
      if (_isAdjust) {
        final hasClose = await _hasCloseOnDate(symbol, _date!);
        if (!_isOpen) return;
        if (!hasClose) {
          setState(() {
            _error = 'portfolio.adjustDateNoClose'.tr();
            _isSubmitting = false;
          });
          return;
        }
      }
      await _save(symbol, _date!);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              widget.isEditing
                  ? 'portfolio.transactionUpdated'.tr()
                  : 'portfolio.transactionAdded'.tr(),
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
        if (_isOpen) Navigator.of(context).pop();
      }
    } catch (e) {
      AppLogger.warning('AddTransactionSheet', '新增交易失敗: $symbol', e);
      if (mounted) {
        setState(() {
          _error = ErrorDisplay.message(e);
          _isSubmitting = false;
        });
      }
    }
  }

  /// 這檔到 [date] 有收盤了。沒有收盤可比時當成有：這時市值不會用到舊收盤。
  ///
  /// 恢復買賣日的收盤寫入之前就記，市值會是「新股數 × 舊收盤」
  Future<bool> _hasCloseOnDate(String symbol, DateTime date) async {
    final latest = await ref
        .read(portfolioProvider.notifier)
        .latestCloseDate(symbol);
    return latest == null || !latest.isBefore(DateContext.normalize(date));
  }

  /// 寫入交易；欄位已經過 [_validate]
  Future<void> _save(String symbol, DateTime date) async {
    final notifier = ref.read(portfolioProvider.notifier);
    final quantity = double.parse(_quantityController.text);
    final price = double.tryParse(_priceController.text) ?? 0;
    final fee = double.tryParse(_feeController.text);
    final tax = double.tryParse(_taxController.text);
    final trimmedNote = _noteController.text.trim();
    final note = trimmedNote.isEmpty ? null : trimmedNote;

    if (widget.existingTx case final tx?) {
      await notifier.updateTransaction(
        txId: tx.id,
        symbol: symbol,
        date: date,
        quantity: quantity,
        price: price,
        fee: fee,
        tax: tax,
        note: note,
      );
      return;
    }
    switch (_txType) {
      case TransactionType.buy:
        await notifier.addBuy(
          symbol: symbol,
          date: date,
          quantity: quantity,
          price: price,
          fee: fee,
          note: note,
        );
      case TransactionType.sell:
        await notifier.addSell(
          symbol: symbol,
          date: date,
          quantity: quantity,
          price: price,
          fee: fee,
          tax: tax,
          note: note,
        );
      case TransactionType.dividendCash || TransactionType.dividendStock:
        await notifier.addDividend(
          symbol: symbol,
          date: date,
          amount: quantity,
          isCash: _txType == TransactionType.dividendCash,
          note: note,
        );
      case TransactionType.adjust:
        await notifier.addAdjust(
          symbol: symbol,
          date: date,
          sharesAfter: int.parse(_quantityController.text),
          refund: price,
          note: note,
        );
    }
  }
}
