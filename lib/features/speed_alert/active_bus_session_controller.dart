import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/models/models.dart';
import '../../core/services/firestore_service.dart';

class ActiveBusSessionController extends ChangeNotifier {
  ActiveBusSessionController._();
  static final ActiveBusSessionController instance = ActiveBusSessionController._();

  Bus? _activeBus;
  Bus? get activeBus => _activeBus;

  bool _isLoading = false;
  bool get isLoading => _isLoading;

  Future<void> init() async {
    if (_activeBus != null || _isLoading) return;

    _isLoading = true;
    notifyListeners();

    try {
      final prefs = await SharedPreferences.getInstance();
      final lastBusId = prefs.getString('lastBusId');
      if (lastBusId != null) {
        _activeBus = await FirestoreService().getBusById(lastBusId);
      }
    } catch (e) {
      debugPrint('Error loading active bus: $e');
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> setActiveBus(Bus bus) async {
    _activeBus = bus;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('lastBusId', bus.id);
    } catch (e) {
      debugPrint('Error saving active bus: $e');
    }
  }
}
