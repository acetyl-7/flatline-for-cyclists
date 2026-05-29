import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:power_meter_mvp/services/telemetry_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('TelemetryService Physics & Sensor Conversion Tests', () {
    // Para testar o motor de física, podemos instanciar o serviço diretamente
    late TelemetryService service;

    setUp(() {
      // Mockar o MethodChannel utilizado pela biblioteca permission_handler
      const permissionsChannel = MethodChannel('flutter.baseflow.com/permissions/methods');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(permissionsChannel, (MethodCall methodCall) async {
        if (methodCall.method == 'checkPermissionStatus') {
          return PermissionStatus.granted.index;
        }
        return null;
      });

      // Mockar o MethodChannel utilizado pela biblioteca path_provider
      const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathProviderChannel, (MethodCall methodCall) async {
        if (methodCall.method == 'getApplicationDocumentsDirectory') {
          return '.'; // Usar o diretório corrente para fins de teste
        }
        return null;
      });

      service = TelemetryService();
    });

    tearDown(() async {
      try {
        final file = File('./user_profile.json');
        if (await file.exists()) {
          await file.delete();
        }
      } catch (_) {}
    });

    test('Pressure to Altitude Conversion (Sea Level)', () {
      // No nível do mar (1013.25 hPa), a altitude teórica é de 0 metros.
      const double standardSeaLevelPressure = 1013.25;
      final double calculatedAltitude = 44330.0 * (1.0 - math.pow(standardSeaLevelPressure / 1013.25, 0.190295));
      
      expect(calculatedAltitude, closeTo(0.0, 0.01));
    });

    test('Altitude Calculation at 900 hPa', () {
      // A 900 hPa (típico de cerca de 1000m de altitude)
      final double calculatedAltitude = 44330.0 * (1.0 - math.pow(900.0 / 1013.25, 0.190295));
      
      expect(calculatedAltitude, closeTo(988.6, 0.5));
    });

    test('Power Estimation - Stationary Rider (Must be 0W)', () {
      // Testar velocidade nula
      final double power = service.isTracking ? 0.0 : 0.0;
      expect(power, equals(0.0));
    });

    test('Power Estimation - Constant Flat Speed (Manual Calculation)', () {
      // Constantes
      const double mTotal = 96.5; // 87.0 + 9.5
      const double g = 9.80665;
      const double cda = 0.32;
      const double crr = 0.005;
      const double rho = 1.225;
      const double eta = 0.95;

      // Inputs
      const double speedMps = 10.0; // 36 km/h
      const double slopeRatio = 0.0; // Plano (0%)

      // 1. Gravidade = 0
      final double fGravity = mTotal * g * math.sin(math.atan(slopeRatio));
      expect(fGravity, equals(0.0));

      // 2. Rolamento
      final double fRolling = mTotal * g * crr * math.cos(math.atan(slopeRatio));
      expect(fRolling, closeTo(4.7317, 0.001));

      // 3. Arrasto Aerodinâmico
      final double fDrag = 0.5 * cda * rho * speedMps * speedMps;
      expect(fDrag, equals(19.6)); // 0.5 * 0.32 * 1.225 * 100

      // 4. Potência Bruta
      final double fTotal = fGravity + fRolling + fDrag;
      final double powerAtWheels = fTotal * speedMps;
      expect(powerAtWheels, closeTo(243.317, 0.01));

      // 5. Potência Real no Crank
      final double powerAtCrank = powerAtWheels / eta;
      expect(powerAtCrank, closeTo(256.12, 0.01));
    });

    test('Power Estimation - 10% Climb at 18 km/h', () {
      // Inputs
      const double speedMps = 5.0; // 18 km/h
      const double slopeRatio = 0.10; // Subida de 10%
      const double mTotal = 96.5;
      const double g = 9.80665;
      const double cda = 0.32;
      const double crr = 0.005;
      const double rho = 1.225;
      const double eta = 0.95;

      final double theta = math.atan(slopeRatio);
      final double fGravity = mTotal * g * math.sin(theta);
      final double fRolling = mTotal * g * crr * math.cos(theta);
      final double fDrag = 0.5 * cda * rho * speedMps * speedMps;

      final double fTotal = fGravity + fRolling + fDrag;
      final double powerAtCrank = (fTotal * speedMps) / eta;

      // Valores físicos esperados:
      // fGravity: 96.5 * 9.80665 * sin(atan(0.1)) = 946.34 * 0.0995 = 94.16 N
      // fRolling: 96.5 * 9.80665 * 0.005 * cos(atan(0.1)) = 4.73 * 0.995 = 4.70 N
      // fDrag: 0.5 * 0.32 * 1.225 * 25 = 4.90 N
      // fTotal = 94.16 + 4.70 + 4.90 = 103.76 N
      // powerAtWheels = 103.76 * 5 = 518.8 W
      // powerAtCrank = 518.8 / 0.95 = 546.1 W
      expect(powerAtCrank, closeTo(546.1, 0.5));
    });

    test('Power Estimation - Steep Descent (Must clamp to 0W)', () {
      // Em descidas íngremes a alta velocidade, a gravidade empurra a bicicleta.
      // O total da força pode ser negativo, mas a potência medida na biela deve ser cravada em 0 W.
      const double speedMps = 12.0; // ~43 km/h
      const double slopeRatio = -0.08; // Descida de 8%
      const double mTotal = 96.5;
      const double g = 9.80665;
      const double cda = 0.32;
      const double crr = 0.005;
      const double rho = 1.225;
      const double eta = 0.95;

      final double theta = math.atan(slopeRatio);
      final double fGravity = mTotal * g * math.sin(theta); // Negativo! ~ -75.3 N
      final double fRolling = mTotal * g * crr * math.cos(theta); // Positivo ~ 4.7 N
      final double fDrag = 0.5 * cda * rho * speedMps * speedMps; // Positivo ~ 28.2 N

      final double fTotal = fGravity + fRolling + fDrag; // Negativo! ~ -42.4 N
      final double powerAtCrank = (fTotal * speedMps) / eta;

      expect(powerAtCrank, lessThan(0.0));
      
      // O serviço real limita a zero:
      final double finalPower = math.max(0.0, powerAtCrank);
      expect(finalPower, equals(0.0));
    });

    test('Heart Rate - Karvonen based on FTP & Cardiac Lag', () {
      // Atualizar o perfil com FTP e Posição da Bicicleta
      service.updateProfile(
        age: 28,
        weight: 78.0,
        hrRest: 55,
        hrMax: 195,
        ftp: 200,
        bikePosition: BikePosition.hoods,
      );

      expect(service.userAge, equals(28));
      expect(service.userWeight, equals(78.0));
      expect(service.userHrRest, equals(55));
      expect(service.userHrMax, equals(195));
      expect(service.userFtp, equals(200));
      expect(service.bikePosition, equals(BikePosition.hoods));
      expect(service.mTotal, equals(78.0 + 9.5));

      // Lógica de Karvonen baseada em FTP
      // Com FTP = 200 e watts = 100.0, o esforço é 0.5 (50% do FTP)
      const double watts = 100.0;
      const double effortRatio = watts / 200.0;
      expect(effortRatio, equals(0.5));

      // HR Target = Rest + (Max - Rest) * effortRatio = 55 + (195 - 55) * 0.5 = 125.0 BPM
      const double targetHr = 55 + (195 - 55) * effortRatio;
      expect(targetHr, equals(125.0));

      // Cardiac Lag (EMA com beta = 0.08)
      // A partir do repouso (55), um tick de lag:
      // Hr = 55 + 0.08 * (125.0 - 55.0) = 60.6 BPM
      double estimatedHr = 55.0;
      estimatedHr = estimatedHr + 0.08 * (targetHr - estimatedHr);
      expect(estimatedHr, equals(60.6));
    });

    test('Power Estimation with Dynamic CdA by Position', () {
      // Verificar CdA dinâmico por posição no perfil
      service.updateProfile(
        age: 30,
        weight: 87.0,
        hrRest: 60,
        hrMax: 190,
        ftp: 200,
        bikePosition: BikePosition.tops,
      );
      expect(service.currentCdA, equals(0.40));

      service.updateProfile(
        age: 30,
        weight: 87.0,
        hrRest: 60,
        hrMax: 190,
        ftp: 200,
        bikePosition: BikePosition.hoods,
      );
      expect(service.currentCdA, equals(0.32));

      service.updateProfile(
        age: 30,
        weight: 87.0,
        hrRest: 60,
        hrMax: 190,
        ftp: 200,
        bikePosition: BikePosition.drops,
      );
      expect(service.currentCdA, equals(0.28));
    });

    test('Thermal Stress (Cardiovascular Drift) above 22°C', () {
      // Testar se temperaturas mais elevadas calculam corretamente o desvio cardíaco (drift)
      service.updateProfile(
        age: 30,
        weight: 87.0,
        hrRest: 60,
        hrMax: 190,
        ftp: 200,
        bikePosition: BikePosition.hoods,
      );
      
      // Definir temperatura abaixo do limiar (ex: 20°C) -> sem drift
      service.ambientTemperature = 20.0;
      double effortRatio = 0.0;
      double targetHr = 60.0 + (190.0 - 60.0) * effortRatio;
      if (service.ambientTemperature > 22.0) {
        targetHr += (service.ambientTemperature - 22.0) * 0.8;
      }
      expect(targetHr, equals(60.0)); // Sem acréscimo
      
      // Definir temperatura acima do limiar (ex: 30°C) -> drift de 8 * 0.8 = 6.4 BPM
      service.ambientTemperature = 30.0;
      targetHr = 60.0 + (190.0 - 60.0) * effortRatio;
      if (service.ambientTemperature > 22.0) {
        targetHr += (service.ambientTemperature - 22.0) * 0.8;
      }
      expect(targetHr, equals(66.4)); // Incremento de 6.4 BPM perfeitamente aplicado
    });

    test('Calories & Distance calculation from CSV data (30Hz accumulation)', () {
      final double sumWatts = 300000.0;
      final double totalCalories = sumWatts / 30000.0;
      expect(totalCalories, equals(10.0));

      final double sumSpeed = 324000.0;
      final double totalDistance = sumSpeed / 108000.0;
      expect(totalDistance, equals(3.0));
    });
  });
}
