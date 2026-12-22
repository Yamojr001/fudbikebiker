import 'package:flutter_test/flutter_test.dart';
import 'package:fud_core/fud_core.dart';
import 'package:fud_biker_app/app/biker_app.dart';

void main() {
  testWidgets('FudBikerApp renders bootstrap screen with flavor config', (tester) async {
    final config = AppConfig.forEnvironment(
      FudEnvironment.dev,
      baseAppName: 'FUD Bike Biker',
    );
    await tester.pumpWidget(FudBikerApp(config: config));

    expect(find.text('FUD BIKE — Biker'), findsOneWidget);
    expect(find.text('Environment: DEV'), findsOneWidget);
  });
}
