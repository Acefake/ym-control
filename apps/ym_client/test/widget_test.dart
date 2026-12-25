import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ym_client/app.dart';
import 'package:ym_client/models/device.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('device ID normalize, format, and generator helpers', () {
    expect(normalizeDeviceId('100 200-300'), '100200300');
    expect(formatDeviceId('100200300'), '100 200 300');
    expect(formatDeviceId('my-host'), 'myhost');

    final id = generateHostDeviceId();
    expect(id.length, 9);
    expect(RegExp(r'^\d{9}$').hasMatch(id), isTrue);

    final pwd = generateHostPassword(8);
    expect(pwd.length, 8);
  });

  test('server URL normalize, health URI, and localhost helpers', () {
    expect(normalizeServerUrl(''), 'ws://127.0.0.1:21115/ws');
    expect(
      normalizeServerUrl('https://ym.onrender.com'),
      'wss://ym.onrender.com/ws',
    );
    expect(
      normalizeServerUrl('https://demo.trycloudflare.com/'),
      'wss://demo.trycloudflare.com/ws',
    );
    expect(
      normalizeServerUrl('http://192.168.1.10:21115'),
      'ws://192.168.1.10:21115/ws',
    );
    expect(
      normalizeServerUrl('ym.example.com'),
      'wss://ym.example.com/ws',
    );
    expect(
      normalizeServerUrl('192.168.1.20:21115'),
      'ws://192.168.1.20:21115/ws',
    );
    expect(
      normalizeServerUrl('wss://ym.example.com/custom/ws'),
      'wss://ym.example.com/custom/ws',
    );
    expect(
      serverHealthUri('wss://ym.onrender.com/ws').toString(),
      'https://ym.onrender.com/health',
    );
    expect(
      serverHealthUri('http://127.0.0.1:21115').toString(),
      'http://127.0.0.1:21115/health',
    );
    expect(isLocalhostServerUrl('ws://127.0.0.1:21115/ws'), isTrue);
    expect(isLocalhostServerUrl('localhost:21115'), isTrue);
    expect(isLocalhostServerUrl('https://ym.onrender.com'), isFalse);
  });

  testWidgets('HomeScreen renders host control code, remote card, and opens SettingsScreen',
      (tester) async {
    await tester.pumpWidget(const YmControlApp());
    await tester.pumpAndSettle();

    expect(find.text('YM Control'), findsOneWidget);
    expect(find.text('允许控制本机'), findsOneWidget);
    expect(find.text('本机设备控制码'), findsOneWidget);
    expect(find.text('控制远程设备'), findsOneWidget);
    expect(find.text('连接远程桌面'), findsOneWidget);

    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();

    expect(find.text('连接设置'), findsOneWidget);
    expect(find.text('测试服务器连通性'), findsOneWidget);
    expect(find.text('关闭窗口时最小化到系统托盘（保持被控在线）'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('默认画质与帧率'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('默认画质与帧率'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byType(SegmentedButton<TouchInputMode>),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.byType(SegmentedButton<TouchInputMode>), findsOneWidget);
  });
}
