import 'package:flutter_test/flutter_test.dart';
import 'package:opencamscan/app.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('App renders home screen when splash is skipped', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const OpenCamScanApp(skipSplash: true));
    await tester.pumpAndSettle();

    expect(find.text('OpenCamScan'), findsOneWidget);
    expect(find.text('Scan Document'), findsOneWidget);
  });
}
