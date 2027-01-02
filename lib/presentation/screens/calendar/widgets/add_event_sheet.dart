import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:daredevil/core/exceptions/app_exception.dart';
import 'package:daredevil/core/utils/error_display.dart';
import 'package:daredevil/core/utils/logger.dart';
import 'package:daredevil/data/database/app_database.dart';
import 'package:daredevil/presentation/providers/event_calendar_provider.dart';
import 'package:daredevil/presentation/providers/providers.dart';
import 'package:daredevil/core/theme/design_tokens.dart';
import 'package:daredevil/core/utils/device_time.dart';
import 'package:daredevil/presentation/widgets/reveal_after_build.dart';

/// 新增/編輯事件 BottomSheet
class AddEventSheet extends ConsumerStatefulWidget {
  const AddEventSheet({super.key, this.initialDate, this.existingEvent});

  final DateTime? initialDate;

  /// 傳入既有事件時進入編輯模式
  final StockEventEntry? existingEvent;

  @override
  ConsumerState<AddEventSheet> createState() => _AddEventSheetState();
}

class _AddEventSheetState extends ConsumerState<AddEventSheet> {
  final _titleController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _symbolController = TextEditingController();
  final _titleFieldKey = GlobalKey();
  final _stockFieldKey = GlobalKey();

  /// 沒填標題時寫在欄位下方。不用 SnackBar：它在這個面板後面，會被蓋住
  String? _titleError;

  /// 打了字卻沒從清單點選、或搜尋失敗，寫在「關聯股票」欄位下方
  String? _stockError;

  /// 存不進去時寫在按鈕上方，不用 SnackBar 的理由同上
  String? _submitError;

  late DateTime _date;
  String? _selectedSymbol;

  // 搜尋結果
  List<StockMasterEntry> _searchResults = [];
  Timer? _debounce;

  bool get _isEditing => widget.existingEvent != null;

  @override
  void initState() {
    super.initState();
    final existing = widget.existingEvent;
    if (existing != null) {
      _titleController.text = existing.title;
      _descriptionController.text = existing.description ?? '';
      _date = existing.eventDate;
      _selectedSymbol = existing.symbol;
      if (existing.symbol != null) {
        _symbolController.text = existing.symbol!;
      }
    } else {
      _date = widget.initialDate ?? DeviceTime.now();
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _titleController.dispose();
    _descriptionController.dispose();
    _symbolController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Padding(
      padding: EdgeInsets.only(
        left: DesignTokens.spacing16,
        right: DesignTokens.spacing16,
        top: DesignTokens.spacing16,
        bottom:
            MediaQuery.of(context).viewInsets.bottom + DesignTokens.spacing16,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 標題列
            Row(
              children: [
                Text(
                  (_isEditing ? 'calendar.editEvent' : 'calendar.addEvent')
                      .tr(),
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const Spacer(),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            const SizedBox(height: DesignTokens.spacing16),

            // 事件標題
            TextField(
              key: _titleFieldKey,
              controller: _titleController,
              onChanged: (_) {
                if (_titleError != null) setState(() => _titleError = null);
              },
              decoration: InputDecoration(
                labelText: 'calendar.eventTitle'.tr(),
                border: const OutlineInputBorder(),
                errorText: _titleError,
                errorMaxLines: 2,
              ),
              autofocus: true,
              maxLength: 100,
            ),
            const SizedBox(height: DesignTokens.spacing12),

            // 事件日期
            InkWell(
              onTap: _pickDate,
              child: InputDecorator(
                decoration: InputDecoration(
                  labelText: 'calendar.eventDate'.tr(),
                  border: const OutlineInputBorder(),
                  suffixIcon: const Icon(Icons.calendar_today),
                ),
                child: Text(DateFormat('yyyy/MM/dd').format(_date)),
              ),
            ),
            const SizedBox(height: DesignTokens.spacing12),

            // 關聯股票（選填）。選好之後不能打字：改了字、存的卻還是原本那檔，
            // 要換先按叉
            if (_selectedSymbol != null)
              InputDecorator(
                decoration: InputDecoration(
                  labelText: 'calendar.eventStock'.tr(),
                  border: const OutlineInputBorder(),
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.clear),
                    onPressed: () {
                      setState(() {
                        _selectedSymbol = null;
                        _symbolController.clear();
                        _searchResults = [];
                      });
                    },
                  ),
                ),
                child: Text(
                  _symbolController.text,
                  style: theme.textTheme.bodyLarge,
                ),
              )
            else
              TextField(
                key: _stockFieldKey,
                controller: _symbolController,
                decoration: InputDecoration(
                  labelText: 'calendar.eventStock'.tr(),
                  border: const OutlineInputBorder(),
                  errorText: _stockError,
                  errorMaxLines: 3,
                ),
                onChanged: _onSymbolSearch,
              ),

            // 搜尋結果
            if (_searchResults.isNotEmpty && _selectedSymbol == null)
              Container(
                constraints: const BoxConstraints(maxHeight: 150),
                margin: const EdgeInsets.only(top: DesignTokens.spacing4),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(DesignTokens.radiusMd),
                  border: Border.all(color: theme.colorScheme.outlineVariant),
                ),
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
                          _symbolController.text =
                              '${stock.symbol} ${stock.name}';
                          _searchResults = [];
                          _stockError = null;
                        });
                      },
                    );
                  },
                ),
              ),

            const SizedBox(height: DesignTokens.spacing12),

            // 描述
            TextField(
              controller: _descriptionController,
              decoration: InputDecoration(
                labelText: 'calendar.eventDescription'.tr(),
                border: const OutlineInputBorder(),
              ),
              maxLines: 3,
              maxLength: 500,
            ),
            const SizedBox(height: DesignTokens.spacing24),

            if (_submitError case final error?) ...[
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
                    onPressed: _submit,
                    child: Text(
                      MaterialLocalizations.of(context).okButtonLabel,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickDate() async {
    // 存完會關掉最上面那一頁：開著日期選擇器的話關到的是它，面板留著、再按
    // 就存兩筆
    if (_isSubmitting) return;
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked != null) {
      setState(() => _date = picked);
    }
  }

  void _onSymbolSearch(String query) {
    _debounce?.cancel();
    setState(() {
      _stockError = null;
      if (query.length < 2) _searchResults = [];
    });
    if (query.length < 2) return;
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      if (!mounted) return;
      try {
        final stockRepo = ref.read(stockRepositoryProvider);
        final results = await stockRepo.searchStocks(query);
        if (mounted && _symbolController.text == query) {
          setState(() => _searchResults = results.take(8).toList());
        }
      } catch (e) {
        AppLogger.warning('AddEventSheet', '搜尋股票失敗', e);
        if (mounted && _symbolController.text == query) {
          setState(() {
            _searchResults = [];
            _stockError = ErrorDisplay.message(e);
          });
        }
      }
    });
  }

  bool _isSubmitting = false;

  /// 面板還開著。關閉的動畫跑完之前 [mounted] 仍是 true，只看它的話，關掉之後
  /// 才存完會再多關一頁
  bool get _isOpen => mounted && ModalRoute.of(context)?.isActive == true;

  Future<void> _submit() async {
    if (_isSubmitting) return;
    final title = _titleController.text.trim();
    // 照存的話會變成沒有股票，而且看不出來
    final stockNotPicked =
        _selectedSymbol == null && _symbolController.text.trim().isNotEmpty;
    setState(() {
      _titleError = title.isEmpty ? 'calendar.titleRequired'.tr() : null;
      _stockError = stockNotPicked ? 'calendar.stockNotPicked'.tr() : null;
      _submitError = null;
    });
    if (title.isEmpty || stockNotPicked) {
      revealAfterBuild(title.isEmpty ? _titleFieldKey : _stockFieldKey);
      return;
    }

    _isSubmitting = true;
    try {
      var message =
          (_isEditing ? 'calendar.eventUpdated' : 'calendar.eventAdded').tr();
      try {
        await _save(title);
      } on SavedButStaleException catch (e) {
        // 已經存好了：照樣關掉面板，留著讓人再按會存兩筆
        AppLogger.warning('AddEventSheet', '已儲存、重讀行事曆失敗', e);
        message = ErrorDisplay.message(e);
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
        );
        if (_isOpen) Navigator.of(context).pop();
      }
    } catch (e) {
      AppLogger.warning('AddEventSheet', _isEditing ? '更新事件失敗' : '新增事件失敗', e);
      if (mounted) setState(() => _submitError = ErrorDisplay.message(e));
    } finally {
      _isSubmitting = false;
    }
  }

  /// 寫入事件；欄位已經過 [_submit] 檢查
  Future<void> _save(String title) {
    final notifier = ref.read(eventCalendarProvider.notifier);
    final trimmedDescription = _descriptionController.text.trim();
    final description = trimmedDescription.isEmpty ? null : trimmedDescription;

    if (widget.existingEvent case final event?) {
      return notifier.updateEvent(
        id: event.id,
        symbol: _selectedSymbol,
        eventDate: _date,
        title: title,
        description: description,
      );
    }
    return notifier.addEvent(
      symbol: _selectedSymbol,
      eventDate: _date,
      title: title,
      description: description,
    );
  }
}
