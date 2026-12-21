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
    expect(find.text('默认画质与帧率'), findsOneWidget);
    expect(find.byType(SegmentedButton<TouchInputMode>), findsOneWidget);
  });
}
