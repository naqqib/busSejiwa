import 'package:material_ui/material_ui.dart';
import '../../core/models/models.dart';
import '../../core/utils/app_transitions.dart';
import 'active_bus_session_controller.dart';
import 'live_speed_screen.dart';

class OpenLiveSpeedButton extends StatelessWidget {
  final Bus bus;
  const OpenLiveSpeedButton({super.key, required this.bus});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      child: ElevatedButton.icon(
        style: ElevatedButton.styleFrom(
          backgroundColor: const Color(0xFF1F6E5C),
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(vertical: 16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          elevation: 2,
        ),
        icon: const Icon(Icons.speed_rounded),
        label: const Text(
          'Open Live Speed Monitor',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
          ),
        ),
        onPressed: () {
          ActiveBusSessionController.instance.setActiveBus(bus);
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => const LiveSpeedScreen(),
            ),
          );
        },
      ),
    );
  }
}
