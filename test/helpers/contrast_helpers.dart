import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:daredevil/core/theme/color_contrast.dart';

/// 畫面上一段文字或一個圖示畫出來的前景、底色與對比度
typedef ContrastSample = ({
  RenderParagraph paragraph,
  String text,
  bool isIcon,
  Color foreground,
  Color background,
  double ratio,
});

/// 目前畫面上每一段文字與圖示的對比。底色由外往內疊每一層祖先畫的底色。
///
/// 量不到的：輸入框裡打的字、漸層底（略過）、畫在 canvas 上的字（圖表）、疊在
/// 上面的兄弟元件（Stack）。[Opacity] 是刻意淡化，不計入。[Ink] 的底色疊在它所在的位置，
/// 中間隔著不透明的容器時實際上會被蓋住。
Iterable<ContrastSample> contrastSamples() sync* {
  for (final view in RendererBinding.instance.renderViews) {
    yield* _walk(view, const Color(0xFFFFFFFF));
  }
}

/// 對比不足的中性色（灰、白、黑）文字與圖示：文字要 4.5:1、圖示 3:1。
///
/// 只看中性色：漲跌、警示、品牌色另有取捨，見 semantic_colors_test。停用狀態
/// （Material 的 38% 不透明）不算，其他透明度照算。
List<String> lowContrastNeutrals() => {
  for (final s in contrastSamples())
    if (_isNeutral(s.foreground) &&
        !_isDisabled(s.foreground) &&
        s.ratio < (s.isIcon ? 3.0 : 4.5))
      _describe(s),
}.toList();

String _describe(ContrastSample s) =>
    '${s.isIcon ? '圖示' : '「${s.text}」'} ${_hex(s.foreground)} 疊在 '
    '${_hex(s.background)}：${s.ratio.toStringAsFixed(2)}:1';

bool _isDisabled(Color c) => (c.a - 0.38).abs() < 0.01;

bool _isNeutral(Color c) {
  final channels = [c.r, c.g, c.b]..sort();
  return channels.last - channels.first < 0.16;
}

String _hex(Color c) =>
    '#${c.toARGB32().toRadixString(16).padLeft(8, '0').toUpperCase()}';

Color _over(Color fg, Color bg) =>
    ColorContrast.compositeOver(fg.withValues(alpha: 1), bg, fg.a);

/// [background] 為 null＝不知道底色（漸層），直到下一層不透明的底色為止
Iterable<ContrastSample> _walk(RenderObject node, Color? background) sync* {
  final (color, unknown) = switch (node) {
    RenderDecoratedBox(
      position: DecorationPosition.background,
      :final decoration,
    ) =>
      _fill(decoration),
    RenderPhysicalShape(:final color) => (color, false),
    RenderPhysicalModel(:final color) => (color, false),
    // ColoredBox 的 render object 是私有類別
    _ when node.runtimeType.toString() == '_RenderColoredBox' => (
      (node as dynamic).color as Color?,
      false,
    ),
    _ => _fill(_inkOf(node)?.decoration),
  };
  if (unknown) {
    background = null;
  } else if (color != null) {
    background = background == null
        ? (color.a == 1 ? color : null)
        : _over(color, background);
  }

  if (node is RenderParagraph && background != null) {
    yield* _paragraph(node, node.text, null, background);
  }
  final children = <RenderObject>[];
  node.visitChildren(children.add);
  final field = _inputFieldOf(node);
  for (final child in children) {
    yield* _walk(
      child,
      field == null || background == null || field.outside.contains(child)
          ? background
          : _over(field.fill, background),
    );
  }
}

/// [node] 是輸入框時，回傳畫出來的填色（沒有填色時是透明）與畫在框外的說明、
/// 錯誤、字數與圖示。填色由兄弟元件畫，不是標籤與內文的祖先。
({Color fill, Set<RenderObject?> outside})? _inputFieldOf(RenderObject node) {
  // InputDecorator 的 render object 與畫框的 painter 都是私有類別
  if (node.runtimeType.toString() != '_RenderDecoration') return null;
  final field = node as dynamic;
  final frame = field.container as RenderCustomPaint;
  return (
    fill: (frame.foregroundPainter as dynamic).blendedColor as Color,
    outside: {
      field.helperError as RenderBox?,
      field.counter as RenderBox?,
      field.icon as RenderBox?,
    },
  );
}

(Color?, bool) _fill(Decoration? decoration) => switch (decoration) {
  BoxDecoration(:final color, :final gradient) => (color, gradient != null),
  ShapeDecoration(:final color, :final gradient) => (color, gradient != null),
  _ => (null, false),
};

/// [node] 是 [Ink] 最外層的 render object 時回傳那個 Ink。Ink 的底色畫在 Material
/// 上、不在自己的 render object 裡；ListTile 與篩選鈕都用它。
Ink? _inkOf(RenderObject node) {
  final creator = node.debugCreator;
  if (creator is! DebugCreator) return null;
  Ink? ink;
  creator.element.visitAncestorElements((parent) {
    if (parent.widget case final Ink widget) ink = widget;
    return false;
  });
  return ink;
}

Iterable<ContrastSample> _paragraph(
  RenderParagraph node,
  InlineSpan span,
  TextStyle? inherited,
  Color background,
) sync* {
  if (span is! TextSpan) return;
  final style = inherited?.merge(span.style) ?? span.style;
  final text = span.text?.trim() ?? '';
  final color = style?.color;
  if (text.isNotEmpty && color != null) {
    yield (
      paragraph: node,
      text: text,
      isIcon: style!.fontFamily?.contains('Icons') ?? false,
      foreground: color,
      background: background,
      ratio: ColorContrast.ratio(_over(color, background), background),
    );
  }
  for (final child in span.children ?? const <InlineSpan>[]) {
    yield* _paragraph(node, child, style, background);
  }
}
