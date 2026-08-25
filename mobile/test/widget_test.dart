import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app/screens/main_navigation_screen.dart';
import 'package:app/screens/auth/login_screen.dart';
import 'package:app/screens/auth/register_screen.dart';
import 'package:app/app/theme/app_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('MainNavigationScreen renders with 4-item bottom navigation and interacts with Assistant',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const MainNavigationScreen(),
      ),
    );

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
    await tester.tap(find.byIcon(Icons.send_rounded));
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

    expect(find.text('Farmer Profile'), findsOneWidget);
    expect(find.text('Account Information'), findsOneWidget);

    // 6. Navigate back to Assistant screen (state preserved)
    await tester.tap(find.byIcon(Icons.smart_toy_outlined));
    await tester.pump();

    expect(find.text('What is this disease?'), findsOneWidget);
  });

  testWidgets('LoginScreen renders email and password fields with validations',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const LoginScreen(),
      ),
    );

    expect(find.text('Welcome to Krishi AI'), findsOneWidget);
    expect(find.text('Email Address'), findsOneWidget);
    expect(find.text('Password'), findsOneWidget);
    expect(find.text('Sign In'), findsOneWidget);
    expect(find.text('Create Account'), findsOneWidget);

    // Tap Sign In with empty fields
    await tester.tap(find.widgetWithText(FilledButton, 'Sign In'));
    await tester.pump();

    expect(find.text('Please enter your email address.'), findsOneWidget);
    expect(find.text('Please enter your password.'), findsOneWidget);
  });

  testWidgets('RegisterScreen validates name, email, and password matching',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const RegisterScreen(),
      ),
    );

    expect(find.text('Create Account'), findsWidgets);
    expect(find.text('Full Name'), findsOneWidget);
    expect(find.text('Email Address'), findsOneWidget);
    expect(find.text('Confirm Password'), findsOneWidget);

    // Tap Create Account with empty fields
    await tester.tap(find.widgetWithText(FilledButton, 'Create Account'));
    await tester.pump();

    expect(find.text('Full Name is required.'), findsOneWidget);
    expect(find.text('Email address is required.'), findsOneWidget);
    expect(find.text('Password is required.'), findsOneWidget);
  });
}
