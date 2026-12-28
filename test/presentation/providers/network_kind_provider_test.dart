import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
// ignore: depend_on_referenced_packages, 換掉平台實作才測得到
import 'package:connectivity_plus_platform_interface/connectivity_plus_platform_interface.dart'
    show ConnectivityPlatform;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daredevil/presentation/providers/connectivity_provider.dart';

class _Platform extends ConnectivityPlatform {
  _Platform(this.current);
  List<ConnectivityResult> current;
  // ignore: close_sinks, 每條測試的 tearDown 會關
  final changes = StreamController<List<ConnectivityResult>>.broadcast();

  @override
  Future<List<ConnectivityResult>> checkConnectivity() async => current;

  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged => changes.stream;
}

void main() {
  Future<(_Platform, NetworkKind? Function())> build(
    List<ConnectivityResult> current,
  ) async {
    final original = ConnectivityPlatform.instance;
    final platform = _Platform(current);
    ConnectivityPlatform.instance = platform;
    addTearDown(() {
      ConnectivityPlatform.instance = original;
      return platform.changes.close();
    });
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final sub = container.listen(networkKindProvider, (_, _) {});
    await pumpEventQueue();
    return (platform, () => sub.read().value);
  }

  for (final (results, expected) in [
    ([ConnectivityResult.none], NetworkKind.offline),
    ([ConnectivityResult.mobile], NetworkKind.mobile),
    ([ConnectivityResult.mobile, ConnectivityResult.vpn], NetworkKind.mobile),
    ([ConnectivityResult.wifi], NetworkKind.other),
    ([ConnectivityResult.mobile, ConnectivityResult.wifi], NetworkKind.other),
    (
      [ConnectivityResult.mobile, ConnectivityResult.ethernet],
      NetworkKind.other,
    ),
    ([ConnectivityResult.vpn], NetworkKind.other),
  ]) {
    test(
      '${results.map((r) => r.name).join('＋')} → ${expected.name}',
      () async {
        final (_, kind) = await build(results);
        expect(kind(), expected);
      },
    );
  }

  // iPhone 開著 VPN 時，不管底下是 Wi-Fi 還是行動網路都只回 other
  for (final (platform, expected) in [
    (TargetPlatform.iOS, NetworkKind.mobile),
    (TargetPlatform.macOS, NetworkKind.other),
    (TargetPlatform.android, NetworkKind.other),
  ]) {
    test('${platform.name} 認不出是哪一種 → ${expected.name}', () async {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final (_, kind) = await build([ConnectivityResult.other]);
      expect(kind(), expected);
    });
  }

  test('iPhone 用 Wi-Fi：不必先問', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final (_, kind) = await build([ConnectivityResult.wifi]);
    expect(kind(), NetworkKind.other);
  });

  test('換網路時跟著變', () async {
    final (platform, kind) = await build([ConnectivityResult.wifi]);
    platform.changes.add([ConnectivityResult.mobile]);
    await pumpEventQueue();
    expect(kind(), NetworkKind.mobile);
    platform.changes.add([ConnectivityResult.none]);
    await pumpEventQueue();
    expect(kind(), NetworkKind.offline);
  });
}
