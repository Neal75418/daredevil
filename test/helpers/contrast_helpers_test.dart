import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'contrast_helpers.dart';

void main() {
  // 對白底：#777777 是 4.48:1（文字不足、圖示足夠），#999999 是 2.85:1
  const nearMiss = Color(0xFF777777);
  const faint = Color(0xFF999999);

  Future<void> pump(WidgetTester tester, Widget child) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        backgroundColor: Colors.white,
        body: Column(children: [child]),
      ),
    ),
  );

  testWidgets('文字要 4.5:1、圖示只要 3:1', (tester) async {
    await pump(
      tester,
      const Column(
        children: [
          Text('字', style: TextStyle(color: nearMiss)),
          Icon(Icons.info, color: nearMiss),
        ],
      ),
    );
    expect(lowContrastNeutrals(), [startsWith('「字」 #FF777777 疊在 #FFFFFFFF')]);

    await pump(tester, const Icon(Icons.info, color: faint));
    expect(lowContrastNeutrals(), [startsWith('圖示 #FF999999')]);
  });

  testWidgets('彩色字與停用狀態的字不算，其他淡字照算', (tester) async {
    await pump(
      tester,
      Column(
        children: [
          const Text('漲', style: TextStyle(color: Color(0xFFFF9999))),
          for (final alpha in [0.2, 0.38])
            Text(
              '$alpha',
              style: TextStyle(color: Colors.black.withValues(alpha: alpha)),
            ),
        ],
      ),
    );
    expect(lowContrastNeutrals(), [startsWith('「0.2」 #33000000')]);
  });

  testWidgets('輸入框的標籤疊在填色上，框外的說明與圖示不是', (tester) async {
    await pump(
      tester,
      const TextField(
        decoration: InputDecoration(
          filled: true,
          fillColor: Colors.black,
          labelText: '標籤',
          labelStyle: TextStyle(color: Color(0xFF333333)),
          helperText: '說明',
          helperStyle: TextStyle(color: Color(0xFF333333)),
          icon: Icon(Icons.info, color: Color(0xFF333333)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      lowContrastNeutrals(),
      unorderedEquals([startsWith('「標籤」 #FF333333 疊在 #FF000000')]),
    );
  });

  testWidgets('直接用 InputDecorator 的欄位，填色來自主題也算進去', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          inputDecorationTheme: const InputDecorationThemeData(
            filled: true,
            fillColor: Colors.black,
          ),
        ),
        home: const Material(
          child: InputDecorator(
            decoration: InputDecoration(),
            child: Text('日期', style: TextStyle(color: Color(0xFF333333))),
          ),
        ),
      ),
    );
    expect(lowContrastNeutrals(), [startsWith('「日期」 #FF333333 疊在 #FF000000')]);
  });

  testWidgets('半透明底由外往內疊', (tester) async {
    await pump(
      tester,
      ColoredBox(
        color: Colors.black,
        child: Container(
          decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.5)),
          child: const Text('字', style: TextStyle(color: nearMiss)),
        ),
      ),
    );
    expect(lowContrastNeutrals(), [startsWith('「字」 #FF777777 疊在 #FF808080')]);
  });

  testWidgets('ListTile 與篩選鈕的底色（畫在 Material 上的 Ink）也算進去', (tester) async {
    await pump(
      tester,
      const Column(
        children: [
          ListTile(
            tileColor: Colors.black,
            title: Text('列', style: TextStyle(color: Color(0xFF333333))),
          ),
          Chip(
            backgroundColor: Colors.black,
            label: Text('鈕', style: TextStyle(color: Color(0xFF333333))),
          ),
        ],
      ),
    );
    expect(
      lowContrastNeutrals(),
      unorderedEquals([
        startsWith('「列」 #FF333333 疊在 #FF000000'),
        startsWith('「鈕」 #FF333333 疊在 #FF000000'),
      ]),
    );
  });

  testWidgets('漸層底量不到就略過，直到下一層不透明的底', (tester) async {
    await pump(
      tester,
      Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(colors: [Colors.white, Colors.black]),
        ),
        child: const Column(
          children: [
            Text('漸層上', style: TextStyle(color: faint)),
            ColoredBox(
              color: Colors.white,
              child: Text('白底上', style: TextStyle(color: faint)),
            ),
          ],
        ),
      ),
    );
    expect(lowContrastNeutrals(), [startsWith('「白底上」')]);
  });
}
