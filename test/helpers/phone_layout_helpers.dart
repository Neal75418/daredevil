import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:daredevil/presentation/widgets/app_shell.dart';

/// 真實手機版面情境。App 鎖定直放（lib/main.dart 的
/// `setPreferredOrientations`、iOS Info.plist），不測橫放；字級上限依
/// iOS 輔助使用大字（約 3 倍）。
class PhoneScenario {
  const PhoneScenario(
    this.name,
    this.size, {
    required this.dpr,
    required this.textScale,
    required this.paddingTop,
    required this.paddingBottom,
  });

  final String name;

  /// 邏輯尺寸
  final Size size;
  final double dpr;
  final double textScale;

  /// 狀態列／瀏海與 home indicator（邏輯像素）
  final double paddingTop;
  final double paddingBottom;

  @override
  String toString() => name;
}

const phoneScenarios = [
  PhoneScenario(
    'iPhone SE、字級 1.0',
    Size(375, 667),
    dpr: 2,
    textScale: 1.0,
    paddingTop: 20,
    paddingBottom: 0,
  ),
  PhoneScenario(
    'iPhone SE、字級 2.0',
    Size(375, 667),
    dpr: 2,
    textScale: 2.0,
    paddingTop: 20,
    paddingBottom: 0,
  ),
  PhoneScenario(
    'iPhone SE、字級 3.0',
    Size(375, 667),
    dpr: 2,
    textScale: 3.0,
    paddingTop: 20,
    paddingBottom: 0,
  ),
  PhoneScenario(
    '390×844、字級 3.0',
    Size(390, 844),
    dpr: 3,
    textScale: 3.0,
    paddingTop: 47,
    paddingBottom: 34,
  ),
];

/// 一般字級：沒有、有底部橫條的手機各一種
final normalTextPhones = [
  phoneScenarios.first,
  const PhoneScenario(
    '390×844、字級 1.0',
    Size(390, 844),
    dpr: 3,
    textScale: 1.0,
    paddingTop: 47,
    paddingBottom: 34,
  ),
];

/// 套用情境到測試 view，tearDown 時還原。保留區要同時設 padding 與 viewPadding：
/// Scaffold 右下角的按鈕看的是 viewPadding，只設 padding 的話按鈕會比手機上低
void applyPhoneScenario(WidgetTester tester, PhoneScenario s) {
  final safeArea = FakeViewPadding(
    top: s.paddingTop * s.dpr,
    bottom: s.paddingBottom * s.dpr,
  );
  tester.view
    ..devicePixelRatio = s.dpr
    ..physicalSize = s.size * s.dpr
    ..padding = safeArea
    ..viewPadding = safeArea;
  tester.platformDispatcher.textScaleFactorTestValue = s.textScale;
  addTearDown(() {
    tester.view
      ..resetDevicePixelRatio()
      ..resetPhysicalSize()
      ..resetPadding()
      ..resetViewPadding();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
  });
}

/// 把分頁放進真的 [AppShell]：不到 600 寬是底部導覽列，以上是側邊導覽列
Widget inPhoneShell(Widget tab) => _PhoneShell(tab);

class _PhoneShell extends StatefulWidget {
  const _PhoneShell(this.tab);

  final Widget tab;

  @override
  State<_PhoneShell> createState() => _PhoneShellState();
}

class _PhoneShellState extends State<_PhoneShell> {
  late final _router = GoRouter(
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (_, _, shell) => AppShell(navigationShell: shell),
        branches: [
          StatefulShellBranch(
            routes: [GoRoute(path: '/', builder: (_, _) => widget.tab)],
          ),
        ],
      ),
    ],
  );

  @override
  void dispose() {
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Router.withConfig(config: _router);
}

/// 把頁面的直向清單捲到最底。還沒建出來的列會讓總長一路變，要捲到不再變
Future<void> scrollToBottom(WidgetTester tester) async {
  final position = tester
      .stateList<ScrollableState>(find.byType(Scrollable))
      .firstWhere((s) => s.axisDirection == AxisDirection.down)
      .position;
  for (var i = 0; i < 50 && position.extentAfter > 0; i++) {
    position.jumpTo(position.maxScrollExtent);
    await tester.pump();
  }
  expect(position.extentAfter, 0, reason: '前提：已經捲到底');
}

/// 每個直向清單都捲到底後，[target] 必須完整位於右下角新增按鈕的上方：
/// 按鈕浮在清單上面，底下不留空間的話最後一筆永遠被蓋住
Future<void> expectClearOfAddButton(WidgetTester tester, Finder target) async {
  for (final scrollable
      in tester
          .stateList<ScrollableState>(find.byType(Scrollable))
          .where((s) => s.axisDirection == AxisDirection.down)
          .toList()) {
    scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
  }
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
  final button = tester.getRect(find.byType(FloatingActionButton));
  expect(tester.getRect(target).bottom, lessThanOrEqualTo(button.top));
}

/// 捲到底後，[target] 必須完整位於底部導覽列上方（沒被疊住）
Future<void> expectAboveNavBar(WidgetTester tester, Finder target) async {
  final scrollable = find.ancestor(
    of: target,
    matching: find.byType(Scrollable),
  );
  if (scrollable.evaluate().isNotEmpty) {
    await tester.drag(scrollable.first, const Offset(0, -2000));
    // EmptyState 有循環動畫，pumpAndSettle 等不到靜止
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }
  final nav = tester.getRect(find.byType(NavigationBar));
  expect(tester.getRect(target).bottom, lessThanOrEqualTo(nav.top + 0.5));
}
