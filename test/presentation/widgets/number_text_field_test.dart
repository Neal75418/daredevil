import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/presentation/widgets/number_text_field.dart';

import '../../helpers/widget_test_helpers.dart';

void main() {
  setUpAll(setupTestLocalization);

  const hint = 'common.numberNeedsEnglishInput';
  late TextEditingController controller;
  late List<String> changes;

  setUp(() {
    controller = TextEditingController();
    changes = [];
  });
  tearDown(() => controller.dispose());

  Future<void> pumpField(
    WidgetTester tester, {
    bool integerOnly = false,
    InputDecoration decoration = const InputDecoration(),
  }) => tester.pumpWidget(
    buildTestApp(
      NumberTextField(
        controller: controller,
        integerOnly: integerOnly,
        decoration: decoration,
        onChanged: changes.add,
      ),
    ),
  );

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.pump();
  }

  for (final (integerOnly, typed, kept) in [
    (false, '12.34', '12.34'),
    (false, '12.345', '12.34'),
    (false, '12a', '12'),
    (false, '1,000.5', '1000.5'),
    (true, '12', '12'),
    (true, '1.2', '12'),
  ]) {
    testWidgets('只填整數：$integerOnly，輸入 $typed 留下 $kept', (tester) async {
      await pumpField(tester, integerOnly: integerOnly);
      await type(tester, typed);

      expect(controller.text, kept);
      expect(changes, [kept]);
      expect(find.text(hint), findsNothing);
    });
  }

  for (final typed in [
    ...['ㄅ', 'ˇ', 'ˋ', 'ˊ', '˙', 'ㄢ', '大'],
    ...['２', '．', '，', '。', '　'],
  ]) {
    testWidgets('輸入「$typed」：不留下，並提示切換輸入法', (tester) async {
      await pumpField(tester);
      await type(tester, typed);

      expect(controller.text, isEmpty);
      expect(find.text(hint), findsOneWidget);
    });
  }

  testWidgets('注音還在組字（沒有確認）也提示', (tester) async {
    await pumpField(tester, integerOnly: true);
    await tester.showKeyboard(find.byType(TextField));
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'ㄉ',
        selection: TextSelection.collapsed(offset: 1),
        composing: TextRange(start: 0, end: 1),
      ),
    );
    await tester.pump();

    expect(controller.text, isEmpty);
    expect(find.text(hint), findsOneWidget);
  });

  for (final (integerOnly, text, offset, typed, needsHint) in [
    (false, '500.5', 1, 'ㄉ', true),
    (false, '1000', 3, '大', true),
    (false, '1000', 3, 'a', false),
    (true, '1000', 1, 'ㄅ', true),
  ]) {
    testWidgets('「$text」第 $offset 位後面打「$typed」（只填整數：$integerOnly）：'
        '後面的數字還在', (tester) async {
      await pumpField(tester, integerOnly: integerOnly);
      await type(tester, text);
      changes.clear();
      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: text.replaceRange(offset, offset, typed),
          selection: TextSelection.collapsed(offset: offset + typed.length),
        ),
      );
      await tester.pump();

      expect(controller.text, text);
      expect(controller.selection.baseOffset, offset);
      expect(changes, isEmpty);
      expect(find.text(hint), needsHint ? findsOneWidget : findsNothing);
    });
  }

  testWidgets('離開欄位：提示消失，填好的數字還在', (tester) async {
    await pumpField(tester);
    await type(tester, '500ㄅ');
    expect(find.text(hint), findsOneWidget);

    FocusManager.instance.primaryFocus!.unfocus();
    await tester.pump();
    expect(find.text(hint), findsNothing);
    expect(controller.text, '500');
  });

  testWidgets('按一次 Tab 就到下一欄', (tester) async {
    final next = TextEditingController();
    addTearDown(next.dispose);
    await tester.pumpWidget(
      buildTestApp(
        Column(
          children: [
            NumberTextField(controller: controller),
            NumberTextField(controller: next),
          ],
        ),
      ),
    );
    await tester.tap(find.byType(TextField).first);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();

    bool focused(Finder field) => tester
        .widget<EditableText>(
          find.descendant(of: field, matching: find.byType(EditableText)),
        )
        .focusNode
        .hasFocus;
    expect(focused(find.byType(TextField).last), isTrue);
  });

  testWidgets('提示出現後改輸入數字：提示消失，原本的說明回來', (tester) async {
    await pumpField(
      tester,
      decoration: const InputDecoration(helperText: '說明'),
    );
    await type(tester, 'ㄅ');
    expect(find.text(hint), findsOneWidget);

    await type(tester, '5');
    expect(controller.text, '5');
    expect(find.text(hint), findsNothing);
    expect(find.text('說明'), findsOneWidget);
  });

  testWidgets('手機叫出數字鍵盤：整數欄沒有小數點', (tester) async {
    TextInputType? keyboard() =>
        tester.widget<TextField>(find.byType(TextField)).keyboardType;

    await pumpField(tester, integerOnly: true);
    expect(keyboard(), TextInputType.number);
    await pumpField(tester);
    expect(keyboard(), const TextInputType.numberWithOptions(decimal: true));
  });

  test('lib 的數字欄都用 NumberTextField，不自己接 FilteringTextInputFormatter', () {
    final users = [
      for (final file in Directory(
        'lib',
      ).listSync(recursive: true).whereType<File>())
        if (file.path.endsWith('.dart') &&
            file.readAsStringSync().contains('FilteringTextInputFormatter'))
          file.path,
    ];
    expect(users, ['lib/presentation/widgets/number_text_field.dart']);
  });
}
