import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ym_client/app.dart';
import 'package:ym_client/models/device.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('device ID normalize and format helpers', () {
    expect(normalizeDeviceId('100 200-300'), '100200300');
    expect(formatDeviceId('100200300'), '100 200 300');
    expect(formatDeviceId('my-host'), 'myhost');
  });

  testWidgets('HomeScreen renders and opens SettingsScreen', (tester) async {
    await tester.pumpWidget(const YmControlApp());
    await tester.pumpAndSettle();

    expect(find.text('YM Control'), findsOneWidget);
    expect(find.text('发起远程控制'), findsOneWidget);
    expect(find.text('连接远程桌面'), findsOneWidget);

    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();

    expect(find.text('连接设置'), findsOneWidget);
    expect(find.text('默认画质与帧率'), findsOneWidget);
    expect(find.byType(SegmentedButton<TouchInputMode>), findsOneWidget);
  });
}
