import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:path_provider/path_provider.dart';

/// Representa uma amostra na fila deslizante para o cálculo da inclinação.
class TelemetrySample {
  final DateTime timestamp;
  final double cumulativeDistance; // em metros
  final double altitude; // em metros

  TelemetrySample({
    required this.timestamp,
    required this.cumulativeDistance,
    required this.altitude,
  });
}

enum BikePosition {
  tops,   // Mãos nos Tops (Subida) -> CdA = 0.40
  hoods,  // Mãos nos Hoods (Normal) -> CdA = 0.32
  drops,  // Mãos nos Drops (Aero) -> CdA = 0.28
}

class TelemetryService extends ChangeNotifier {
  // Constantes Físicas da Bicicleta
  static const double mBike = 9.5; // kg Scott S30
  static const double g = 9.80665; // m/s^2 (gravidade standard)
  static const double crr = 0.005; // asfalto rolling resistance
  static const double rho = 1.225; // kg/m^3 air density
  static const double eta = 0.95; // 95% eficiência da transmissão

  // Perfil do Utilizador (Dados Biométricos & Configurações)
  int _userAge = 30;
  int get userAge => _userAge;

  double _userWeight = 87.0;
  double get userWeight => _userWeight;

  int _userHrRest = 60;
  int get userHrRest => _userHrRest;

  int _userHrMax = 190;
  int get userHrMax => _userHrMax;

  int _userFtp = 200; // Functional Threshold Power (Watts)
  int get userFtp => _userFtp;

  BikePosition _bikePosition = BikePosition.hoods;
  BikePosition get bikePosition => _bikePosition;

  // Temperatura Ambiente (°C)
  double _ambientTemperature = 20.0;
  double get ambientTemperature => _ambientTemperature;

  set ambientTemperature(double temp) {
    _ambientTemperature = temp;
    notifyListeners();
  }

  // CdA dinâmico baseado na posição
  double get currentCdA {
    switch (_bikePosition) {
      case BikePosition.tops:
        return 0.40;
      case BikePosition.hoods:
        return 0.32;
      case BikePosition.drops:
        return 0.28;
    }
  }

  // Massa total dinâmica (Utilizador + Scott S30)
  double get mTotal => _userWeight + mBike;

  // Frequência Cardíaca Estimada (BPM)
  double _estimatedHr = 60.0;
  double get estimatedHr => _estimatedHr;

  // Calorias queimadas acumuladas (kcal)
  double _calories = 0.0;
  double get calories => _calories;

  /// Método de inicialização assíncrona para carregar o perfil de utilizador persistido
  Future<void> init() async {
    await _loadProfile();
  }

  Future<void> _loadProfile() async {
    try {
      final directory = await getApplicationDocumentsDirectory();
      final file = File('${directory.path}/user_profile.json');
      if (await file.exists()) {
        final content = await file.readAsString();
        final Map<String, dynamic> data = jsonDecode(content);
        
        _userAge = data['age'] ?? 30;
        _userWeight = (data['weight'] as num?)?.toDouble() ?? 87.0;
        _userHrRest = data['hrRest'] ?? 60;
        _userHrMax = data['hrMax'] ?? 190;
        _userFtp = data['ftp'] ?? 200;
        
        final String? savedPosition = data['bikePosition'];
        _bikePosition = BikePosition.values.firstWhere(
          (e) => e.name == savedPosition,
          orElse: () => BikePosition.hoods,
        );

        if (!_isTracking) {
          _estimatedHr = _userHrRest.toDouble();
        }
        notifyListeners();
        debugPrint("User profile loaded successfully from disk.");
      }
    } catch (e) {
      debugPrint("Error loading biometric profile: $e");
    }
  }

  Future<void> _saveProfile() async {
    try {
      final directory = await getApplicationDocumentsDirectory();
      final file = File('${directory.path}/user_profile.json');
      final Map<String, dynamic> data = {
        'age': _userAge,
        'weight': _userWeight,
        'hrRest': _userHrRest,
        'hrMax': _userHrMax,
        'ftp': _userFtp,
        'bikePosition': _bikePosition.name,
      };
      await file.writeAsString(jsonEncode(data));
      debugPrint("User profile saved successfully to disk.");
    } catch (e) {
      debugPrint("Error saving biometric profile: $e");
    }
  }

  // Variáveis de Estado de Voo
  bool _isTracking = false;
  bool get isTracking => _isTracking;

  double _speedKmh = 0.0;
  double get speedKmh => _speedKmh;

  double _gradePercent = 0.0;
  double get gradePercent => _gradePercent;

  double _powerWatts = 0.0;
  double get powerWatts => _powerWatts;

  double _altitude = 0.0;
  double get altitude => _altitude;

  double _distanceKm = 0.0;
  double get distanceKm => _distanceKm;

  Duration _duration = Duration.zero;
  Duration get duration => _duration;

  bool _hasBarometer = false;
  bool get hasBarometer => _hasBarometer;

  bool _locationPermissionGranted = false;
  bool get locationPermissionGranted => _locationPermissionGranted;

  String? _errorMessage;
  String? get errorMessage => _errorMessage;

  // Streams e Subscriptions
  StreamSubscription<Position>? _gpsSubscription;
  StreamSubscription<BarometerEvent>? _barometerSubscription;
  Timer? _flightTimer;

  // Variáveis Internas de Cálculo
  double _cumulativeDistance = 0.0; // metros
  double _smoothedAltitude = 0.0; // metros
  bool _firstAltitudeSet = false;
  Position? _lastPosition;

  // Fila deslizante para inclinação (últimos 8 segundos)
  final List<TelemetrySample> _samples = [];

  // Filtro EMA para altitude (constante de suavização)
  static const double _emaAlpha = 0.15; 

  TelemetryService() {
    _checkPermissions();
  }

  /// Verifica e atualiza o estado das permissões necessárias.
  Future<void> _checkPermissions() async {
    final status = await Permission.location.status;
    _locationPermissionGranted = status.isGranted;
    notifyListeners();
  }

  /// Solicita permissão de localização.
  Future<bool> requestPermissions() async {
    final status = await Permission.location.request();
    _locationPermissionGranted = status.isGranted;
    if (!_locationPermissionGranted) {
      _errorMessage = "Location permission is required for the cycling computer.";
    } else {
      _errorMessage = null;
    }
    notifyListeners();
    return _locationPermissionGranted;
  }

  /// Inicializa os sensores e começa o rastreamento em tempo real ("Voo").
  Future<void> startFlight() async {
    if (_isTracking) return;

    // Verificar e solicitar permissão se necessário
    if (!_locationPermissionGranted) {
      final granted = await requestPermissions();
      if (!granted) return;
    }

    _isTracking = true;
    _speedKmh = 0.0;
    _gradePercent = 0.0;
    _powerWatts = 0.0;
    _distanceKm = 0.0;
    _cumulativeDistance = 0.0;
    _calories = 0.0;
    _duration = Duration.zero;
    _firstAltitudeSet = false;
    _lastPosition = null;
    _samples.clear();
    _errorMessage = null;
    _estimatedHr = _userHrRest.toDouble();

    notifyListeners();

    // Ligar o Wakelock (manter ecrã ativo)
    try {
      await WakelockPlus.enable();
    } catch (e) {
      debugPrint("Wakelock falhou: $e");
    }

    // Subscrever ao Barómetro (alta frequência de leituras)
    try {
      _barometerSubscription = barometerEventStream().listen(
        (BarometerEvent event) {
          _handlePressureUpdate(event.pressure);
        },
        onError: (error) {
          debugPrint("Barómetro não disponível ou falhou: $error");
          _hasBarometer = false;
          notifyListeners();
        },
        cancelOnError: false,
      );
    } catch (e) {
      debugPrint("Erro ao iniciar Barómetro: $e");
      _hasBarometer = false;
    }

    // Subscrever ao GPS (tipicamente atualizações a 1Hz)
    const LocationSettings locationSettings = LocationSettings(
      accuracy: LocationAccuracy.best,
      distanceFilter: 0, // Obter atualizações constantes de velocidade
    );

    try {
      _gpsSubscription = Geolocator.getPositionStream(locationSettings: locationSettings).listen(
        (Position position) {
          _handleLocationUpdate(position);
        },
        onError: (error) {
          _errorMessage = "GPS Error: $error";
          notifyListeners();
        },
      );
    } catch (e) {
      _errorMessage = "Error starting GPS: $e";
      _isTracking = false;
      notifyListeners();
      return;
    }

    // Iniciar o cronómetro da atividade (1Hz)
    _flightTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      _duration = Duration(seconds: _duration.inSeconds + 1);
      updateHeartRate();
      // Acumular calorias: watts * segundos / 1000.0 (equivalência metabólica padrão)
      _calories += _powerWatts / 1000.0;
      notifyListeners();
    });
  }

  /// Para o rastreamento em tempo real ("Voo") e desliga os sensores para poupar bateria.
  Future<void> stopFlight() async {
    if (!_isTracking) return;

    _isTracking = false;

    // Cancelar Subscriptions e Timers
    await _gpsSubscription?.cancel();
    _gpsSubscription = null;

    await _barometerSubscription?.cancel();
    _barometerSubscription = null;

    _flightTimer?.cancel();
    _flightTimer = null;

    // Desligar o Wakelock (permitir que o ecrã desligue)
    try {
      await WakelockPlus.disable();
    } catch (e) {
      debugPrint("Wakelock falhou: $e");
    }

    // Reset de velocidades/potência/frequência para zero/repouso
    _speedKmh = 0.0;
    _powerWatts = 0.0;
    _gradePercent = 0.0;
    _estimatedHr = _userHrRest.toDouble();
    _lastPosition = null;

    notifyListeners();
  }

  /// Converte a pressão barométrica (hPa) em altitude física (metros)
  /// e aplica um filtro de média móvel exponencial (EMA).
  void _handlePressureUpdate(double pressureHpa) {
    _hasBarometer = true;
    
    // Fórmula barométrica para altitude
    final double rawAltitude = 44330.0 * (1.0 - math.pow(pressureHpa / 1013.25, 0.190295));

    if (!_firstAltitudeSet) {
      _smoothedAltitude = rawAltitude;
      _firstAltitudeSet = true;
    } else {
      // Suavização EMA
      _smoothedAltitude = (_emaAlpha * rawAltitude) + ((1.0 - _emaAlpha) * _smoothedAltitude);
    }

    _altitude = _smoothedAltitude;
    notifyListeners();
  }

  /// Processa novas localizações do GPS, calcula distâncias e estima a inclinação e potência.
  void _handleLocationUpdate(Position position) {
    if (!_isTracking) return;

    // 1. Atualizar Velocidade (m/s para km/h)
    // Usamos a velocidade do próprio GPS se for válida (> 0), caso contrário 0.0
    final double speedMps = position.speed >= 0.0 ? position.speed : 0.0;
    _speedKmh = speedMps * 3.6;

    // 2. Fallback de Altitude se não houver barómetro
    if (!_hasBarometer) {
      if (!_firstAltitudeSet) {
        _smoothedAltitude = position.altitude;
        _firstAltitudeSet = true;
      } else {
        // Suavização do GPS é mais lenta devido ao ruído (alpha menor)
        _smoothedAltitude = (0.08 * position.altitude) + (0.92 * _smoothedAltitude);
      }
      _altitude = _smoothedAltitude;
    }

    // 3. Atualizar Distância Acumulada
    if (_lastPosition != null) {
      final double distanceDelta = Geolocator.distanceBetween(
        _lastPosition!.latitude,
        _lastPosition!.longitude,
        position.latitude,
        position.longitude,
      );

      // Ignorar ruídos de GPS quando parado (ex: pulos de sinal)
      if (speedMps > 0.3 && distanceDelta > 0.2) {
        _cumulativeDistance += distanceDelta;
        _distanceKm = _cumulativeDistance / 1000.0;
      }
    }
    _lastPosition = position;

    // 4. Registar amostra na fila deslizante para inclinação
    final now = DateTime.now();
    _samples.add(TelemetrySample(
      timestamp: now,
      cumulativeDistance: _cumulativeDistance,
      altitude: _smoothedAltitude,
    ));

    // Remover amostras mais antigas que 8 segundos para manter janela reativa mas estável
    final cutoff = now.subtract(const Duration(seconds: 8));
    _samples.removeWhere((s) => s.timestamp.isBefore(cutoff));

    // 5. Calcular Inclinação (Grade %)
    if (_samples.length >= 2 && speedMps > 0.5) {
      final firstSample = _samples.first;
      final lastSample = _samples.last;

      final double deltaD = lastSample.cumulativeDistance - firstSample.cumulativeDistance;
      final double deltaH = lastSample.altitude - firstSample.altitude;

      // Só atualiza a inclinação se tivermos percorrido uma distância mínima fiável
      if (deltaD > 5.0) {
        // Inclinação como rácio decimal (ex: 0.07 para 7%)
        final double slopeRatio = deltaH / deltaD;
        
        // Limitar valores absurdos causados por ruído (ex: +- 35%)
        final double clampedSlopeRatio = slopeRatio.clamp(-0.35, 0.35);
        _gradePercent = clampedSlopeRatio * 100.0;
      }
    } else {
      // Se parado ou velocidade muito baixa, a inclinação vai para 0%
      _gradePercent = 0.0;
    }

    // 6. Calcular a Potência Estimada (Watts)
    _powerWatts = _calculateEstimatedPower(speedMps, _gradePercent / 100.0);

    notifyListeners();
  }

  /// Implementação do motor de física de ciclismo para estimativa de potência em tempo real.
  double _calculateEstimatedPower(double speedMps, double slopeRatio) {
    if (speedMps < 0.2) return 0.0; // Sem potência se o ciclista estiver praticamente parado

    // Ângulo da estrada baseado na inclinação decimal
    final double theta = math.atan(slopeRatio);

    // 1. Força Gravítica: F_g = m * g * sin(theta) (Negativa em descidas)
    final double fGravity = mTotal * g * math.sin(theta);

    // 2. Resistência ao Rolamento: F_r = m * g * Crr * cos(theta) (Sempre positiva a opor-se ao movimento)
    final double fRolling = mTotal * g * crr * math.cos(theta);

    // 3. Arrasto Aerodinâmico: F_d = 0.5 * CdA * rho * v^2 (Sempre positiva a opor-se ao movimento)
    final double fDrag = 0.5 * currentCdA * rho * speedMps * speedMps;

    // Força Total Necessária para Avançar
    final double fTotal = fGravity + fRolling + fDrag;

    // Potência Bruta na Roda (Força * Velocidade)
    final double powerAtWheels = fTotal * speedMps;

    // Potência Real nas Bielas considerando a perda mecânica da transmissão
    final double powerAtCrank = powerAtWheels / eta;

    // Garantir que a potência nunca é menor do que zero (descidas rápidas não geram potência passiva)
    return math.max(0.0, powerAtCrank);
  }

  /// Lógica algorítmica temporária que estima o BPM cruzando Watts e perfil cardíaco,
  /// simulando o atraso cardíaco dinâmico (cardiac lag).
  void updateHeartRate() {
    if (!_isTracking) return;

    // Rácio de esforço baseado no FTP do utilizador (clamped entre 0.0 e 1.2)
    final double ftpVal = _userFtp > 0 ? _userFtp.toDouble() : 200.0;
    final double effortRatio = (_powerWatts / ftpVal).clamp(0.0, 1.2);

    // Frequência cardíaca alvo calculada pelo método de Karvonen (Frequência Cardíaca de Reserva)
    double targetHr = _userHrRest + (_userHrMax - _userHrRest) * effortRatio;

    // Stress Térmico (Desvio Cardíaco): acima de 22°C, incrementa 0.8 BPM por cada grau Celsius
    if (_ambientTemperature > 22.0) {
      final double thermalDrift = (_ambientTemperature - 22.0) * 0.8;
      targetHr += thermalDrift;
    }

    // Cardiac Lag: reage ao esforço com amortecimento físico (EMA com constante beta de 0.08 por segundo)
    const double cardiacLagBeta = 0.08;
    _estimatedHr = _estimatedHr + cardiacLagBeta * (targetHr - _estimatedHr);

    // Garantir que fica dentro dos limites fisiológicos configurados
    _estimatedHr = _estimatedHr.clamp(_userHrRest.toDouble(), _userHrMax.toDouble());
  }

  /// Atualiza o perfil
  void updateProfile({
    required int age,
    required double weight,
    required int hrRest,
    required int hrMax,
    required int ftp,
    required BikePosition bikePosition,
  }) {
    _userAge = age;
    _userWeight = weight;
    _userHrRest = hrRest;
    _userHrMax = hrMax;
    _userFtp = ftp;
    _bikePosition = bikePosition;
    
    if (!_isTracking) {
      _estimatedHr = _userHrRest.toDouble();
    }
    _saveProfile();
    notifyListeners();
  }

  @override
  void dispose() {
    _gpsSubscription?.cancel();
    _barometerSubscription?.cancel();
    _flightTimer?.cancel();
    super.dispose();
  }
}
