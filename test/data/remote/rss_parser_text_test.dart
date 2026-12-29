import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:daredevil/data/remote/rss_parser.dart';

class _MockDio extends Mock implements Dio {}

/// 新聞來源把標題與內文裡的字寫成字元參照（有的還編了兩次）時，存進去的要是字。
void main() {
  const source = NewsFeedSource(
    name: '測試來源',
    url: 'https://news.example.tw/rss',
    category: 'market',
  );

  late _MockDio dio;
  late RssParser parser;

  setUp(() {
    dio = _MockDio();
    parser = RssParser(dio: dio);
  });

  Future<List<RssNewsItem>> parse(String xml) {
    when(() => dio.get<dynamic>(any())).thenAnswer(
      (_) async => Response<dynamic>(
        requestOptions: RequestOptions(path: source.url),
        statusCode: 200,
        data: xml,
      ),
    );
    return parser.parseFeed(source);
  }

  test('RSS：標題與內文的字元參照解開，部首字元換成一般的字', () async {
    final items = await parse('''
<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0"><channel>
<item>
  <title><![CDATA[焦點股》期元大S&amp;amp;P黃金正2：逆勢&#12068;漲]]></title>
  <link>https://news.example.tw/1</link>
  <description><![CDATA[<p>穆迪(Moody&#039;s Ratings)授予評等，&#12068;漲&nbsp;3%</p>]]></description>
</item>
<item>
  <title>SK Networks收購FSK L&amp;amp;S</title>
  <link>https://news.example.tw/2</link>
</item>
</channel></rss>''');

    expect(items.map((i) => i.title), [
      '焦點股》期元大S&P黃金正2：逆勢大漲',
      'SK Networks收購FSK L&S',
    ]);
    expect(items.first.content, "穆迪(Moody's Ratings)授予評等，大漲 3%");
  });

  test('內文裡寫成 &lt;、&gt; 的小於、大於留著，不被當成標籤去掉', () async {
    final items = await parse('''
<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0"><channel>
<item>
  <title>殖利率區間</title>
  <link>https://news.example.tw/4</link>
  <description><![CDATA[<p>殖利率 &lt;5% 且 &gt;3% 的個股</p>]]></description>
</item>
</channel></rss>''');

    expect(items.single.content, '殖利率 <5% 且 >3% 的個股');
  });

  test('Atom：標題與摘要也一樣', () async {
    final items = await parse('''
<?xml version="1.0" encoding="UTF-8"?>
<feed xmlns="http://www.w3.org/2005/Atom">
<entry>
  <title><![CDATA[A&amp;B 宣布&#12068;型併購]]></title>
  <link href="https://news.example.tw/3"/>
  <id>tag:news.example.tw,2026:3</id>
  <summary><![CDATA[交易對&#12101;為 C&amp;D]]></summary>
</entry>
</feed>''');

    expect(items.single.title, 'A&B 宣布大型併購');
    expect(items.single.content, '交易對方為 C&D');
  });
}
