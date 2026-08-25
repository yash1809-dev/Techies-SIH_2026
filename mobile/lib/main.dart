import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'app/app.dart';
import 'firebase_options.dart';
import 'services/notification_service.dart';
import 'services/alert_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
  } catch (e) {
    debugPrint('[Firebase] Initialization notice: $e');
  }

  // Initialize notification infrastructure
  try {
    await NotificationService.instance.initialize();
  } catch (e) {
    debugPrint('[Notifications] Init error: $e');
  }

  // Start background weather alert polling
  try {
    AlertService.instance.startPolling();
  } catch (e) {
    debugPrint('[AlertService] Start error: $e');
  }

  runApp(const App());
}
