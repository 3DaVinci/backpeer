import 'package:app/src/services/endpoints.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('по умолчанию — боевой координатор', () {
    expect(defaultCoordinator, 'https://api.backpeer.app');

    final endpoints = Endpoints.resolve({'HOME': '/tmp/backpeer-test-home'});
    expect(endpoints.coordinator, defaultCoordinator);
  });

  test('FS_COORDINATOR заменяет адрес по умолчанию', () {
    final endpoints = Endpoints.resolve({
      'HOME': '/tmp/backpeer-test-home',
      'FS_COORDINATOR': 'https://coordinator.example',
    });
    expect(endpoints.coordinator, 'https://coordinator.example');
  });
}
