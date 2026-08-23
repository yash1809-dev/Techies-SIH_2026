import 'package:app/app/app.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('App renders with 4-item bottom navigation and interacts with Assistant',
      (WidgetTester tester) async {
    // Build our app and trigger a frame.
    await tester.pumpWidget(const App());

    // 1. Initial screen should show bottom navigation with all 4 destinations
    expect(find.text('Scan'), findsWidgets);
    expect(find.text('Map'), findsWidgets);
    expect(find.text('Assistant'), findsWidgets);
    expect(find.text('Profile'), findsWidgets);

    // 2. Navigate to Map screen
    await tester.tap(find.byIcon(Icons.map_outlined));
    await tester.pump();

    expect(find.text('Map Controls'), findsOneWidget);
    expect(find.text('Field Layers'), findsOneWidget);

    // 3. Navigate to Assistant screen
    await tester.tap(find.byIcon(Icons.smart_toy_outlined));
    await tester.pump();

    expect(find.text('Ask about your crop, disease, pest or field.'), findsOneWidget);
    expect(find.text('Ask a question...'), findsOneWidget);

    // 4. Test typing and sending a message
    await tester.enterText(find.byType(TextField), 'What is this disease?');
    await tester.tap(find.byIcon(Icons.send));
    await tester.pump();

    // User message should appear immediately
    expect(find.text('What is this disease?'), findsOneWidget);
    expect(find.text('Assistant is thinking...'), findsOneWidget);

    // Advance time for mock response
    await tester.pump(const Duration(milliseconds: 700));

    // Mock response should appear
    expect(find.text('AI assistant integration will be connected here.'), findsOneWidget);

    // 5. Navigate to Profile screen
    await tester.tap(find.byIcon(Icons.person_outline));
    await tester.pump();

    expect(find.text('User Name'), findsOneWidget);
    expect(find.text('Preferred Language'), findsOneWidget);

    // 6. Navigate back to Assistant screen (state preserved)
    await tester.tap(find.byIcon(Icons.smart_toy_outlined));
    await tester.pump();

    expect(find.text('What is this disease?'), findsOneWidget);
  });
}
