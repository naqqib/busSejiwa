import 'package:firebase_core/firebase_core.dart';
import 'package:material_ui/material_ui.dart';

import 'core/services/seed_data_service.dart';
import 'core/utils/app_transitions.dart';
import 'features/auth/auth_gate.dart';
import 'features/speed_alert/alert_feedback_service.dart';
import 'firebase_options.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );
  await AlertFeedbackService.initializeNotifications();
  SeedDataService.scheduleDemoBaselineResetOnStartup();
  runApp(const BusSejiwaApp());
}

class BusSejiwaApp extends StatelessWidget {
  const BusSejiwaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'BusSejiwa',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF1F6E5C),
          surface: const Color(0xFFF4FBF8),
        ),
        pageTransitionsTheme: const PageTransitionsTheme(
          builders: {
            TargetPlatform.android: SmoothPageTransitionsBuilder(),
            TargetPlatform.iOS: SmoothPageTransitionsBuilder(),
          },
        ),
      ),
      home: const AuthGate(),
    );
  }
}
