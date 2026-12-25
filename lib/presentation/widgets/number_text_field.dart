import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 只能填數字的輸入欄：預設到小數第 2 位，[integerOnly] 時只收整數。
///
/// 電腦上開著注音輸入法時，數字鍵打出來的是注音符號、數字鍵盤打出來的可能是
/// 全形數字，都會被濾掉、看起來像按了沒反應，所以收到注音、中文或全形字時在
/// 欄位下方提示切換輸入法。不換算成數字：組字中的文字會整段重送，換算可能多出
/// 位數，存成錯的金額或股數。
class NumberTextField extends StatefulWidget {
  const NumberTextField({
    super.key,
    required this.controller,
    this.decoration = const InputDecoration(),
    this.integerOnly = false,
    this.onChanged,
  });

  final TextEditingController controller;
  final InputDecoration decoration;
  final bool integerOnly;
  final ValueChanged<String>? onChanged;

  @override
  State<NumberTextField> createState() => _NumberTextFieldState();
}

class _NumberTextFieldState extends State<NumberTextField> {
  static final _chineseInput = RegExp(
    r'[ㄅ-ㄯˇˋˊ˙一-鿿\u3000-\u303f\uff01-\uff5e]',
  );

  /// 先濾掉數字與小數點以外的字：[_twoDecimals] 只留開頭符合的那一段，在數字
  /// 中間打到別的字時，後面的數字會一起不見
  static final _digitsAndPoint = FilteringTextInputFormatter.allow(
    RegExp(r'[\d.]'),
  );
  static final _twoDecimals = FilteringTextInputFormatter.allow(
    RegExp(r'^\d*\.?\d{0,2}'),
  );

  bool _needsEnglishInput = false;

  /// 放在過濾之前，才看得到被濾掉的字
  late final _detector = TextInputFormatter.withFunction((_, newValue) {
    final chinese = _chineseInput.hasMatch(newValue.text);
    if (chinese != _needsEnglishInput) {
      setState(() => _needsEnglishInput = chinese);
    }
    return newValue;
  });

  /// 離開欄位時留下的內容已經是數字，提示不用留著
  void _onFocusChange(bool hasFocus) {
    if (!hasFocus && _needsEnglishInput) {
      setState(() => _needsEnglishInput = false);
    }
  }

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    includeSemantics: false,
    onFocusChange: _onFocusChange,
    child: TextField(
      controller: widget.controller,
      decoration: _needsEnglishInput
          ? widget.decoration.copyWith(
              errorText: 'common.numberNeedsEnglishInput'.tr(),
              errorMaxLines: 2,
            )
          : widget.decoration,
      keyboardType: widget.integerOnly
          ? TextInputType.number
          : const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [
        _detector,
        if (widget.integerOnly)
          FilteringTextInputFormatter.digitsOnly
        else ...[
          _digitsAndPoint,
          _twoDecimals,
        ],
      ],
      onChanged: widget.onChanged,
    ),
  );
}
