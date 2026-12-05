import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import '../../core/services/firestore_service.dart';
import '../home/home_screen.dart';
import 'dashboard_page.dart';
import '../../core/services/auth_service.dart';

/// Decides where a logged-in user goes (Figure 3 in the proposal: role?).
///  - operator / admin on the web  -> Operator & Admin Dashboard
///  - everyone else                -> passenger HomeScreen
class DashboardGate extends StatelessWidget {
  const DashboardGate({super.key});

  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return const HomeScreen();

    return FutureBuilder<AppUser?>(
      future: FirestoreService().getUser(uid),
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.waiting) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        final user = snap.data;
        if (user != null && user.isOperator) {
          return kIsWeb ? DashboardPage(user: user) : const _UseWebDashboard();
        }
        return const HomeScreen();
      },
    );
  }
}

class _UseWebDashboard extends StatelessWidget {
  const _UseWebDashboard();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.desktop_windows_outlined, size: 64),
              const SizedBox(height: 16),
              Text(
                'Operator and admin accounts use the web dashboard.',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              const Text(
                'Please log in on a computer browser, or use a '
                'passenger account on this app.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              FilledButton(
                onPressed: () => AuthService().logout(),
                child: const Text('Log out'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}