import 'package:flutter_test/flutter_test.dart';
import 'package:power_meter_mvp/main.dart';

void main() {
  testWidgets('PowerMeterApp smoke test', (WidgetTester tester) async {
    // Build our app and trigger a frame.
    await tester.pumpWidget(const PowerMeterApp());

    // Verificar se o app renderiza a tela de solicitação de permissões (onde diz 'Permissão de GPS Requerida')
    // ou se renderiza o painel principal.
    expect(find.textContaining('GPS'), findsWidgets);
  });
}
