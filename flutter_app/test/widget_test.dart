import 'package:flutter_test/flutter_test.dart';
import 'package:hamfilm_app/main.dart';

void main() {
  testWidgets('HamFilmApp smoke test', (WidgetTester tester) async {
    expect(const HamFilmApp(), isNotNull);
  });
}
