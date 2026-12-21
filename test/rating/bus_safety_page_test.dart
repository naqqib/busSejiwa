import 'package:bussejiwa/features/rating/bus_safety_page.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('bus safety groups match the score colours', () {
    expect(groupOf(29.3), SafetyGroup.speeding); // red
    expect(groupOf(59.9), SafetyGroup.speeding);
    expect(groupOf(60), SafetyGroup.sometimes); // yellow
    expect(groupOf(79.9), SafetyGroup.sometimes);
    expect(groupOf(80), SafetyGroup.ok); // green
    expect(groupOf(100), SafetyGroup.ok);
  });
}