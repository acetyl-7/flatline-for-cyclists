import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:power_meter_mvp/services/telemetry_service.dart';
import 'package:power_meter_mvp/services/video_recording_service.dart';
import 'package:power_meter_mvp/screens/session_detail_screen.dart';
import 'package:share_plus/share_plus.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  
  // Forçar orientação vertical para ciclocomputador montado no guiador
  SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
  ]);

  // Estilizar a barra de estado e de navegação do Android para preto total (AMOLED)
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: Color(0xFF000000),
    systemNavigationBarIconBrightness: Brightness.light,
  ));

  runApp(const PowerMeterApp());
}

class PowerMeterApp extends StatelessWidget {
  const PowerMeterApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Flatlining - For Cyclists',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF000000),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFFCCFF00), // Neon Lime
          secondary: Color(0xFF00F0FF), // Electric Cyan
          surface: Color(0xFF0D0D13), // Deep dark surface card
        ),
        fontFamily: 'Roboto', // Monospace-friendly numbers
      ),
      home: const DashboardScreen(),
    );
  }
}

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen>
    with SingleTickerProviderStateMixin {
  late final TelemetryService _telemetryService;
  late final VideoRecordingService _videoRecordingService;
  late final Listenable _appStateListenable;
  late final AnimationController _pulseController;
  late final Animation<double> _pulseAnimation;

  // Controllers para Perfil do Utilizador
  late final TextEditingController _ageController;
  late final TextEditingController _weightController;
  late final TextEditingController _hrRestController;
  late final TextEditingController _hrMaxController;
  late final TextEditingController _ftpController;
  late BikePosition _selectedPosition;

  @override
  void initState() {
    super.initState();
    _telemetryService = TelemetryService();
    _videoRecordingService = VideoRecordingService();
    _appStateListenable = Listenable.merge([_telemetryService, _videoRecordingService]);

    _ageController = TextEditingController(text: _telemetryService.userAge.toString());
    _weightController = TextEditingController(text: _telemetryService.userWeight.toStringAsFixed(0));
    _hrRestController = TextEditingController(text: _telemetryService.userHrRest.toString());
    _hrMaxController = TextEditingController(text: _telemetryService.userHrMax.toString());
    _ftpController = TextEditingController(text: _telemetryService.userFtp.toString());
    _selectedPosition = _telemetryService.bikePosition;

    // Carregar perfil assincronamente e atualizar controladores
    _telemetryService.init().then((_) {
      if (mounted) {
        setState(() {
          _ageController.text = _telemetryService.userAge.toString();
          _weightController.text = _telemetryService.userWeight.toStringAsFixed(0);
          _hrRestController.text = _telemetryService.userHrRest.toString();
          _hrMaxController.text = _telemetryService.userHrMax.toString();
          _ftpController.text = _telemetryService.userFtp.toString();
          _selectedPosition = _telemetryService.bikePosition;
        });
      }
    });

    // Configurar animação de pulso neon para indicar "Voo" ativo
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500),
    );
    
    _pulseAnimation = Tween<double>(begin: 0.15, end: 0.8).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );

    // Ouvir alterações no serviço para iniciar/parar animação
    _telemetryService.addListener(_handleTelemetryStateChange);
  }

  void _handleTelemetryStateChange() {
    if (_telemetryService.isTracking) {
      if (!_pulseController.isAnimating) {
        _pulseController.repeat(reverse: true);
      }
    } else {
      if (_pulseController.isAnimating) {
        _pulseController.stop();
        _pulseController.reset();
      }
    }
  }

  @override
  void dispose() {
    _telemetryService.removeListener(_handleTelemetryStateChange);
    _telemetryService.dispose();
    _videoRecordingService.dispose();
    _pulseController.dispose();

    _ageController.dispose();
    _weightController.dispose();
    _hrRestController.dispose();
    _hrMaxController.dispose();
    _ftpController.dispose();
    super.dispose();
  }

  // Formata a duração em HH:MM:SS
  String _formatDuration(Duration d) {
    String twoDigits(int n) => n.toString().padLeft(2, '0');
    final hours = twoDigits(d.inHours);
    final minutes = twoDigits(d.inMinutes.remainder(60));
    final seconds = twoDigits(d.inSeconds.remainder(60));
    return "$hours:$minutes:$seconds";
  }

  // Define a cor da inclinação dinamicamente baseado na percentagem
  Color _getGradeColor(double grade) {
    if (grade < -1.0) {
      return const Color(0xFF00F0FF); // Descida: Electric Cyan
    } else if (grade <= 3.0) {
      return const Color(0xFF39FF14); // Plano/Fácil: Neon Green
    } else if (grade <= 7.0) {
      return const Color(0xFFFFD700); // Moderado: Dourado
    } else {
      return const Color(0xFFFF3366); // Subida Íngreme: Hot Coral
    }
  }

  // Desenha o widget de cockpit principal
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      drawer: _buildProfileDrawer(context),
      drawerEnableOpenDragGesture: !_telemetryService.isTracking,
      body: AnimatedBuilder(
        animation: _appStateListenable,
        builder: (context, _) {
          // Se as permissões necessárias não forem concedidas, exibir ecrã de setup
          final bool hasAllPermissions = _telemetryService.locationPermissionGranted &&
              _videoRecordingService.cameraPermissionGranted;
          if (!hasAllPermissions) {
            return _buildPermissionRequiredScreen();
          }

          return SafeArea(
            bottom: false,
            child: Stack(
              children: [
                // Fundo decorativo sutil com grelha de cockpit de alto contraste
                Positioned.fill(
                  child: CustomPaint(
                    painter: CockpitGridPainter(),
                  ),
                ),

                // Conteúdo principal
                Column(
                  children: [
                    // 1. Barra Superior de Status (GPS & Barómetro info)
                    _buildHeaderBar(),

                    // 2. Painel Lateral/Superior de Estatísticas Rápidas (Tempo & Distância)
                    _buildStatsRow(),

                    const SizedBox(height: 10),

                    // 3. Área Principal de Métricas Dinâmicas (Velocidade, Inclinação, Potência)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16.0),
                        child: AnimatedBuilder(
                          animation: _pulseAnimation,
                          builder: (context, child) {
                            return Container(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(24),
                                border: Border.all(
                                  color: _telemetryService.isTracking
                                      ? const Color(0xFFCCFF00).withOpacity(_pulseAnimation.value)
                                      : Colors.white12,
                                  width: _telemetryService.isTracking ? 2.0 : 1.0,
                                ),
                                boxShadow: _telemetryService.isTracking
                                    ? [
                                        BoxShadow(
                                          color: const Color(0xFFCCFF00).withOpacity(_pulseAnimation.value * 0.15),
                                          blurRadius: 20,
                                          spreadRadius: 2,
                                        )
                                      ]
                                    : null,
                              ),
                              child: child,
                            );
                          },
                          child: Container(
                            decoration: BoxDecoration(
                              color: const Color(0xFF07070A),
                              borderRadius: BorderRadius.circular(24),
                            ),
                            padding: const EdgeInsets.all(20),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                              children: [
                                // Métrica 1 & Métrica 2 lado a lado (Velocidade & Potência)
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                                  children: [
                                    Expanded(
                                      child: _buildMetricBlock(
                                        label: "SPEED",
                                        value: _telemetryService.speedKmh.toStringAsFixed(1),
                                        unit: "km/h",
                                        valueColor: const Color(0xFFFFFFFF),
                                        valueSize: 32,
                                      ),
                                    ),
                                    Container(width: 1, height: 40, color: Colors.white10),
                                    Expanded(
                                      child: _buildMetricBlock(
                                        label: "POWER",
                                        value: _telemetryService.powerWatts.toStringAsFixed(0),
                                        unit: "W",
                                        valueColor: const Color(0xFFCCFF00), // Lime
                                        valueSize: 32,
                                        hasGlow: true,
                                      ),
                                    ),
                                  ],
                                ),

                                const Divider(color: Colors.white10, height: 2, thickness: 1),

                                // Métrica 3 (Protagonista): Frequência Cardíaca Estimada
                                Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    PulsingHeart(bpm: _telemetryService.estimatedHr),
                                    const SizedBox(height: 6),
                                    _buildMetricBlock(
                                      label: "ESTIMATED HEART RATE",
                                      value: _telemetryService.estimatedHr.toStringAsFixed(0),
                                      unit: "BPM",
                                      valueColor: const Color(0xFFFF2255), // Coral Red
                                      valueSize: 84,
                                      hasGlow: true,
                                    ),
                                  ],
                                ),

                                const Divider(color: Colors.white10, height: 2, thickness: 1),

                                // Métrica 4: Inclinação
                                _buildMetricBlock(
                                  label: "GRADE",
                                  value: "${_telemetryService.gradePercent > 0 ? '+' : ''}${_telemetryService.gradePercent.toStringAsFixed(1)}",
                                  unit: "%",
                                  valueColor: _getGradeColor(_telemetryService.gradePercent),
                                  valueSize: 32,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),

                    const SizedBox(height: 12),

                    // Mensagem de Erro ou Alerta Dinâmico se houver
                    if (_telemetryService.errorMessage != null)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16.0),
                        child: Text(
                          _telemetryService.errorMessage!,
                          style: const TextStyle(color: Colors.redAccent, fontWeight: FontWeight.bold),
                          textAlign: TextAlign.center,
                        ),
                      ),

                    // Painel de Temperatura Ambiente Pré-Voo
                    _buildTemperatureControl(),

                    const SizedBox(height: 8),

                    // 4. Botão de Voo Gigante (Design robusto para uso com luvas de ciclismo)
                    _buildGloveFriendlyFlightButton(),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  // Widget para criar blocos de métricas gigantes de forma padronizada
  Widget _buildMetricBlock({
    required String label,
    required String value,
    required String unit,
    required Color valueColor,
    required double valueSize,
    bool hasGlow = false,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: const TextStyle(
            color: Colors.white38,
            fontSize: 12,
            fontWeight: FontWeight.w900,
            letterSpacing: 2,
          ),
        ),
        const SizedBox(height: 4),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(
              value,
              style: TextStyle(
                color: valueColor,
                fontSize: valueSize,
                fontWeight: FontWeight.w900,
                fontFeatures: const [FontFeature.tabularFigures()], // Evita jitter de texto
                shadows: hasGlow
                    ? [
                        Shadow(
                          color: valueColor.withOpacity(0.5),
                          blurRadius: 20,
                        ),
                      ]
                    : null,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              unit,
              style: const TextStyle(
                color: Colors.white54,
                fontSize: 22,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      ],
    );
  }

  // Barra de status com indicadores de sinal de GPS e sensores
  Widget _buildHeaderBar() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 12.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          // Lado Esquerdo: Definições + Título Responsivo com Expanded
          Expanded(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Builder(
                  builder: (context) => IconButton(
                    icon: Icon(
                      Icons.settings,
                      color: _telemetryService.isTracking ? Colors.white24 : const Color(0xFFCCFF00),
                      size: 22,
                    ),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    onPressed: _telemetryService.isTracking
                        ? null
                        : () => Scaffold.of(context).openDrawer(),
                  ),
                ),
                const SizedBox(width: 12),
                IconButton(
                  icon: Icon(
                    Icons.history_rounded,
                    color: _telemetryService.isTracking ? Colors.white24 : const Color(0xFF00F0FF),
                    size: 22,
                  ),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  onPressed: _telemetryService.isTracking
                      ? null
                      : () => _showHistoryBottomSheet(context),
                ),
                const SizedBox(width: 12),
                Image.asset(
                  "media/flatliningLogo.png",
                  height: 20,
                  errorBuilder: (context, error, stackTrace) => const Icon(
                    Icons.directions_bike_rounded,
                    color: Color(0xFFCCFF00),
                    size: 20,
                  ),
                ),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    "FLATLINING",
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1.5,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          // Lado Direito: Chips de status de sensores físicos e câmara REC
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_videoRecordingService.isRecording) ...[
                _buildRecordingDot(),
                const SizedBox(width: 6),
              ],
              _buildSensorChip(
                label: "GPS",
                isActive: _telemetryService.locationPermissionGranted,
                activeColor: Colors.greenAccent,
              ),
              const SizedBox(width: 6),
              _buildSensorChip(
                label: "BARO",
                isActive: _telemetryService.hasBarometer,
                activeColor: Colors.greenAccent,
                info: _telemetryService.hasBarometer ? null : "GPS ALT",
              ),
            ],
          )
        ],
      ),
    );
  }

  Widget _buildRecordingDot() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: const Color(0xFFFF3366).withOpacity(0.15),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: const Color(0xFFFF3366).withOpacity(0.4),
          width: 1,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.fiber_manual_record, color: Color(0xFFFF3366), size: 8),
          const SizedBox(width: 4),
          Text(
            "REC ${_videoRecordingService.frameCounter}",
            style: const TextStyle(
              color: Color(0xFFFF3366),
              fontSize: 9,
              fontWeight: FontWeight.bold,
              letterSpacing: 0.5,
            ),
          ),
        ],
      ),
    );
  }

  // Chip indicador para estado dos sensores
  Widget _buildSensorChip({
    required String label,
    required bool isActive,
    required Color activeColor,
    String? info,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: isActive ? activeColor.withOpacity(0.1) : Colors.white10,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isActive ? activeColor.withOpacity(0.4) : Colors.white24,
          width: 1,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 5,
            height: 5,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: isActive ? activeColor : Colors.grey,
            ),
          ),
          const SizedBox(width: 5),
          Text(
            info ?? label,
            style: TextStyle(
              color: isActive ? Colors.white : Colors.white30,
              fontSize: 9,
              fontWeight: FontWeight.bold,
              letterSpacing: 0.5,
            ),
          ),
        ],
      ),
    );
  }

  // Row horizontal para tempo de corrida, quilometragem, altitude e calorias
  Widget _buildStatsRow() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
        decoration: BoxDecoration(
          color: const Color(0xFF09090D),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white10, width: 1),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            // Bloco de Tempo
            Expanded(
              child: Column(
                children: [
                  const Text(
                    "DURATION",
                    style: TextStyle(color: Colors.white38, fontSize: 9, fontWeight: FontWeight.bold, letterSpacing: 1),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _formatDuration(_telemetryService.duration),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.5,
                    ),
                  ),
                ],
              ),
            ),
            Container(width: 1, height: 25, color: Colors.white10),
            // Bloco de Distância
            Expanded(
              child: Column(
                children: [
                  const Text(
                    "DISTANCE",
                    style: TextStyle(color: Colors.white38, fontSize: 9, fontWeight: FontWeight.bold, letterSpacing: 1),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(
                        _telemetryService.distanceKm.toStringAsFixed(2),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(width: 1),
                      const Text(
                        " km",
                        style: TextStyle(color: Colors.white54, fontSize: 10),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Container(width: 1, height: 25, color: Colors.white10),
            // Bloco de Altitude
            Expanded(
              child: Column(
                children: [
                  const Text(
                    "ALTITUDE",
                    style: TextStyle(color: Colors.white38, fontSize: 9, fontWeight: FontWeight.bold, letterSpacing: 1),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(
                        _telemetryService.altitude.toStringAsFixed(0),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(width: 1),
                      const Text(
                        " m",
                        style: TextStyle(color: Colors.white54, fontSize: 10),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Container(width: 1, height: 25, color: Colors.white10),
            // Bloco de Calorias
            Expanded(
              child: Column(
                children: [
                  const Text(
                    "CALORIES",
                    style: TextStyle(color: Colors.white38, fontSize: 9, fontWeight: FontWeight.bold, letterSpacing: 1),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(
                        _telemetryService.calories.toStringAsFixed(0),
                        style: const TextStyle(
                          color: Color(0xFFCCFF00),
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(width: 1),
                      const Text(
                        " kcal",
                        style: TextStyle(color: Colors.white54, fontSize: 10),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // Controle tátil e minimalista de temperatura ambiente pré-voo
  Widget _buildTemperatureControl() {
    final bool isTracking = _telemetryService.isTracking;
    final double currentTemp = _telemetryService.ambientTemperature;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
        decoration: BoxDecoration(
          color: const Color(0xFF09090D),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isTracking ? Colors.white10 : const Color(0xFFCCFF00).withOpacity(0.2),
            width: 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.thermostat_rounded,
                      color: isTracking ? Colors.white30 : const Color(0xFFCCFF00),
                      size: 18,
                    ),
                    const SizedBox(width: 6),
                    const Text(
                      "AMBIENT TEMPERATURE",
                      style: TextStyle(
                        color: Colors.white38,
                        fontSize: 10,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1,
                      ),
                    ),
                  ],
                ),
                Row(
                  children: [
                    Text(
                      "${currentTemp.toStringAsFixed(1)}°C",
                      style: TextStyle(
                        color: isTracking ? Colors.white54 : const Color(0xFFCCFF00),
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (isTracking) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: Colors.white12,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.lock_rounded, color: Colors.white30, size: 10),
                            SizedBox(width: 2),
                            Text(
                              "FROZEN",
                              style: TextStyle(
                                color: Colors.white30,
                                fontSize: 8,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
            const SizedBox(height: 4),
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 4,
                activeTrackColor: const Color(0xFFCCFF00),
                inactiveTrackColor: Colors.white12,
                thumbColor: const Color(0xFFCCFF00),
                overlayColor: const Color(0xFFCCFF00).withOpacity(0.12),
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
              ),
              child: Slider(
                value: currentTemp,
                min: 0.0,
                max: 40.0,
                divisions: 40,
                onChanged: isTracking
                    ? null
                    : (double value) {
                        setState(() {
                          _telemetryService.ambientTemperature = value;
                        });
                      },
              ),
            ),
          ],
        ),
      ),
    );
  }

  // Botão gigante, ergonómico e altamente visível no guiador
  Widget _buildGloveFriendlyFlightButton() {
    final bool isTracking = _telemetryService.isTracking;
    return Container(
      width: double.infinity,
      height: 90,
      padding: const EdgeInsets.only(left: 16, right: 16, bottom: 20),
      child: ElevatedButton(
        style: ElevatedButton.styleFrom(
          backgroundColor: isTracking ? const Color(0xFFFF3366) : const Color(0xFFCCFF00),
          foregroundColor: isTracking ? Colors.white : Colors.black,
          elevation: 8,
          shadowColor: isTracking ? const Color(0xFFFF3366).withOpacity(0.5) : const Color(0xFFCCFF00).withOpacity(0.5),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
        ),
        onPressed: () async {
          // Efeito de feedback tátil
          HapticFeedback.heavyImpact();
          final messenger = ScaffoldMessenger.of(context);

          if (isTracking) {
            await _telemetryService.stopFlight();
            try {
              final String? csvPath = await _videoRecordingService.stopRecordingAndExport();
              if (csvPath != null && mounted) {
                _showFlightCompletedDialog(context, csvPath);
              }
            } catch (e) {
              if (mounted) {
                messenger.showSnackBar(
                  SnackBar(
                    content: Text("Error exporting CSV: $e"),
                    backgroundColor: Colors.redAccent,
                  ),
                );
              }
            }
          } else {
            await _telemetryService.startFlight();
            try {
              await _videoRecordingService.startRecording(_telemetryService);
            } catch (e) {
              if (mounted) {
                messenger.showSnackBar(
                  SnackBar(
                    content: Text("Error starting camera: $e"),
                    backgroundColor: Colors.redAccent,
                  ),
                );
              }
            }
          }
        },
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              isTracking ? Icons.stop_rounded : Icons.play_arrow_rounded,
              size: 32,
              color: isTracking ? Colors.white : Colors.black,
            ),
            const SizedBox(width: 10),
            Text(
              isTracking ? "STOP" : "START",
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w900,
                letterSpacing: 2,
                color: isTracking ? Colors.white : Colors.black,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // Tela dedicada para solicitar acesso a GPS e Câmara antes de abrir o cockpit
  Widget _buildPermissionRequiredScreen() {
    final bool gpsGranted = _telemetryService.locationPermissionGranted;
    final bool camGranted = _videoRecordingService.cameraPermissionGranted;

    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: const Color(0xFFCCFF00).withOpacity(0.1),
                shape: BoxShape.circle,
                border: Border.all(color: const Color(0xFFCCFF00).withOpacity(0.3), width: 2),
              ),
              child: const Icon(
                Icons.settings_input_component_rounded,
                size: 64,
                color: Color(0xFFCCFF00),
              ),
            ),
            const SizedBox(height: 32),
            const Text(
              "Permissions Required",
              style: TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.w900,
                letterSpacing: 0.5,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            const Text(
              "To start the synchronized ride on your cycling computer, we require the following hardware permissions:\n\n"
              "1. Location (GPS): speed, distance, and telemetry.\n"
              "2. Front Camera: capture and recording of synchronized frames.",
              style: TextStyle(
                fontSize: 13,
                color: Colors.white60,
                height: 1.5,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 30),
            _buildPermissionIndicatorRow("GPS Location", gpsGranted),
            const SizedBox(height: 12),
            _buildPermissionIndicatorRow("Front Camera", camGranted),
            const SizedBox(height: 40),
            SizedBox(
              width: double.infinity,
              height: 60,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFCCFF00),
                  foregroundColor: Colors.black,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                onPressed: () async {
                  if (!gpsGranted) {
                    await _telemetryService.requestPermissions();
                  }
                  if (!camGranted) {
                    await _videoRecordingService.requestPermissions();
                  }
                },
                child: const Text(
                  "GRANT PERMISSIONS",
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPermissionIndicatorRow(String label, bool isGranted) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(
          isGranted ? Icons.check_circle_outline_rounded : Icons.cancel_outlined,
          color: isGranted ? Colors.greenAccent : Colors.redAccent,
          size: 20,
        ),
        const SizedBox(width: 8),
        Text(
          label,
          style: TextStyle(
            color: isGranted ? Colors.white70 : Colors.white30,
            fontSize: 14,
            fontWeight: FontWeight.bold,
          ),
        ),
      ],
    );
  }

  // Diálogo Interativo de Voo Concluído
  void _showFlightCompletedDialog(BuildContext context, String csvPath) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        return AlertDialog(
          backgroundColor: const Color(0xFF0D0D13),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
            side: const BorderSide(color: Color(0xFFCCFF00), width: 1.5),
          ),
          title: Row(
            children: [
              const Icon(Icons.celebration_rounded, color: Color(0xFFCCFF00), size: 28),
              const SizedBox(width: 10),
              const Text(
                "Ride Completed!",
                style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                "Your workout has been recorded and telemetry data was synchronized perfectly.",
                style: TextStyle(color: Colors.white70, fontSize: 14, height: 1.4),
              ),
              const SizedBox(height: 16),
              Text(
                "Duration: ${_formatDuration(_telemetryService.duration)}",
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 4),
              Text(
                "Distance: ${_telemetryService.distanceKm.toStringAsFixed(2)} km",
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 12),
              const Text(
                "File saved locally in Android Documents.",
                style: TextStyle(color: Colors.white30, fontSize: 11),
              ),
            ],
          ),
          actionsAlignment: MainAxisAlignment.center,
          actionsPadding: const EdgeInsets.only(bottom: 24, left: 16, right: 16),
          actions: [
            Column(
              children: [
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFCCFF00),
                      foregroundColor: Colors.black,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: () {
                      Navigator.pop(context); // Fechar diálogo
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => SessionDetailScreen(csvPath: csvPath),
                        ),
                      );
                    },
                    child: const Text(
                      "VIEW SESSION DETAILS",
                      style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: 0.5),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text(
                    "Close",
                    style: TextStyle(color: Colors.white54),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  // Gaveta lateral para configurar o Perfil Biométrico do Utilizador
  Widget _buildProfileDrawer(BuildContext context) {
    _selectedPosition = _telemetryService.bikePosition;
    return Drawer(
      backgroundColor: const Color(0xFF07070A),
      child: StatefulBuilder(
        builder: (BuildContext drawerContext, StateSetter setDrawerState) {
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(24.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Column(
                      children: [
                        Image.asset(
                          "media/flatliningLogo.png",
                          height: 64,
                          errorBuilder: (context, error, stackTrace) => const Icon(
                            Icons.directions_bike_rounded,
                            color: Color(0xFFCCFF00),
                            size: 48,
                          ),
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          "FLATLINING",
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 22,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 3.0,
                          ),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          "FOR CYCLISTS",
                          style: TextStyle(
                            color: Color(0xFFCCFF00),
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 4.0,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  const Divider(color: Colors.white10, height: 1, thickness: 1),
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      const Icon(Icons.account_circle_rounded, color: Color(0xFFCCFF00), size: 20),
                      const SizedBox(width: 8),
                      const Text(
                        "BIOMETRIC PROFILE",
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 1.5,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    "Configure your biological metrics for power estimation and Karvonen heart rate calculation.",
                    style: TextStyle(color: Colors.white30, fontSize: 11, height: 1.4),
                  ),
                  const SizedBox(height: 24),
                  Expanded(
                    child: SingleChildScrollView(
                      child: Column(
                        children: [
                          _buildDrawerInputField(
                            label: "Age (Years)",
                            controller: _ageController,
                            keyboardType: TextInputType.number,
                            icon: Icons.calendar_today_rounded,
                          ),
                          const SizedBox(height: 16),
                          _buildDrawerInputField(
                            label: "Body Weight (kg)",
                            controller: _weightController,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            icon: Icons.monitor_weight_outlined,
                          ),
                          const SizedBox(height: 16),
                          _buildDrawerInputField(
                            label: "Resting Heart Rate (BPM)",
                            controller: _hrRestController,
                            keyboardType: TextInputType.number,
                            icon: Icons.favorite_border_rounded,
                          ),
                          const SizedBox(height: 16),
                          _buildDrawerInputField(
                            label: "Maximum Heart Rate (BPM)",
                            controller: _hrMaxController,
                            keyboardType: TextInputType.number,
                            icon: Icons.favorite_rounded,
                          ),
                          const SizedBox(height: 16),
                          _buildDrawerInputField(
                            label: "FTP (Watts)",
                            controller: _ftpController,
                            keyboardType: TextInputType.number,
                            icon: Icons.bolt_rounded,
                          ),
                          const SizedBox(height: 16),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                "BICYCLE POSITION",
                                style: TextStyle(
                                  color: Colors.white38,
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  letterSpacing: 1,
                                ),
                              ),
                              const SizedBox(height: 6),
                              DropdownButtonFormField<BikePosition>(
                                value: _selectedPosition,
                                dropdownColor: const Color(0xFF0F0F16),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.bold,
                                ),
                                decoration: InputDecoration(
                                  filled: true,
                                  fillColor: const Color(0xFF0F0F16),
                                  prefixIcon: const Icon(Icons.directions_bike_rounded, color: Color(0xFFCCFF00), size: 18),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    borderSide: const BorderSide(color: Colors.white10),
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    borderSide: const BorderSide(color: Color(0xFFCCFF00), width: 1.5),
                                  ),
                                ),
                                items: const [
                                  DropdownMenuItem(
                                    value: BikePosition.tops,
                                    child: Text("Hands on Tops (Climb)"),
                                  ),
                                  DropdownMenuItem(
                                    value: BikePosition.hoods,
                                    child: Text("Hands on Hoods (Normal)"),
                                  ),
                                  DropdownMenuItem(
                                    value: BikePosition.drops,
                                    child: Text("Hands on Drops (Aero)"),
                                  ),
                                ],
                                onChanged: (BikePosition? newValue) {
                                  if (newValue != null) {
                                    setDrawerState(() {
                                      _selectedPosition = newValue;
                                    });
                                  }
                                },
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                        ],
                      ),
                    ),
                  ),
                  SizedBox(
                    width: double.infinity,
                    height: 54,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFCCFF00),
                        foregroundColor: Colors.black,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: () {
                        final int age = int.tryParse(_ageController.text) ?? 30;
                        final double weight = double.tryParse(_weightController.text) ?? 87.0;
                        final int hrRest = int.tryParse(_hrRestController.text) ?? 60;
                        final int hrMax = int.tryParse(_hrMaxController.text) ?? 190;
                        final int ftp = int.tryParse(_ftpController.text) ?? 200;

                        _telemetryService.updateProfile(
                          age: age,
                          weight: weight,
                          hrRest: hrRest,
                          hrMax: hrMax,
                          ftp: ftp,
                          bikePosition: _selectedPosition,
                        );

                        HapticFeedback.mediumImpact();
                        Navigator.pop(drawerContext); // Fechar Drawer
                        
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text("Changes applied"),
                            backgroundColor: Color(0xFF0D0D13),
                            duration: Duration(seconds: 2),
                          ),
                        );
                      },
                      child: const Text(
                        "SAVE CHANGES",
                        style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: 0.5),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildDrawerInputField({
    required String label,
    required TextEditingController controller,
    required TextInputType keyboardType,
    required IconData icon,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label.toUpperCase(),
          style: const TextStyle(
            color: Colors.white38,
            fontSize: 10,
            fontWeight: FontWeight.bold,
            letterSpacing: 1,
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          keyboardType: keyboardType,
          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontFamily: 'monospace'),
          decoration: InputDecoration(
            filled: true,
            fillColor: const Color(0xFF0F0F16),
            prefixIcon: Icon(icon, color: const Color(0xFFCCFF00), size: 18),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: Colors.white10),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: Color(0xFFCCFF00), width: 1.5),
            ),
          ),
        ),
      ],
    );
  }


  void _showHistoryBottomSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF07070A),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) {
        return DraggableScrollableSheet(
          initialChildSize: 0.7,
          minChildSize: 0.5,
          maxChildSize: 0.95,
          expand: false,
          builder: (context, scrollController) {
            return StatefulBuilder(
              builder: (context, setSheetState) {
                return FutureBuilder<List<File>>(
                  future: _videoRecordingService.getSavedSessions(),
                  builder: (context, snapshot) {
                    if (snapshot.connectionState == ConnectionState.waiting) {
                      return const Center(
                        child: CircularProgressIndicator(
                          color: Color(0xFF00F0FF),
                        ),
                      );
                    }

                    final sessions = snapshot.data ?? [];

                    return Padding(
                      padding: const EdgeInsets.only(top: 16.0, left: 16.0, right: 16.0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Center(
                            child: Container(
                              width: 40,
                              height: 4,
                              decoration: BoxDecoration(
                                color: Colors.white24,
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Row(
                                children: [
                                  const Icon(
                                    Icons.history_rounded,
                                    color: Color(0xFF00F0FF),
                                    size: 22,
                                  ),
                                  const SizedBox(width: 8),
                                  const Text(
                                    "PAST SESSIONS",
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 16,
                                      fontWeight: FontWeight.w900,
                                      letterSpacing: 1.5,
                                    ),
                                  ),
                                ],
                              ),
                              Text(
                                "${sessions.length} Ride${sessions.length == 1 ? '' : 's'}",
                                style: const TextStyle(
                                  color: Colors.white30,
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            "Tap to open flight analysis, click share to export telemetry to your PC, or delete to free space.",
                            style: TextStyle(
                              color: Colors.white30,
                              fontSize: 11,
                              height: 1.4,
                            ),
                          ),
                          const SizedBox(height: 16),
                          const Divider(color: Colors.white10, height: 1, thickness: 1),
                          const SizedBox(height: 12),
                          Expanded(
                            child: sessions.isEmpty
                                ? Center(
                                    child: Column(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        const Icon(
                                          Icons.directions_bike_rounded,
                                          color: Colors.white12,
                                          size: 64,
                                        ),
                                        const SizedBox(height: 16),
                                        const Text(
                                          "No recorded sessions found",
                                          style: TextStyle(
                                            color: Colors.white38,
                                            fontSize: 14,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                        const SizedBox(height: 4),
                                        const Text(
                                          "Complete a flight to start tracking telemetry.",
                                          style: TextStyle(
                                            color: Colors.white24,
                                            fontSize: 11,
                                          ),
                                        ),
                                      ],
                                    ),
                                  )
                                : ListView.builder(
                                    controller: scrollController,
                                    itemCount: sessions.length,
                                    itemBuilder: (context, index) {
                                      final csvFile = sessions[index];
                                      final csvPath = csvFile.path;
                                      final fileName = csvPath.split(Platform.isWindows ? '\\' : '/').last;
                                      
                                      String displayDate = "Unknown Date";
                                      try {
                                        final datePart = fileName
                                            .replaceFirst('power_meter_flight_', '')
                                            .replaceFirst('.csv', '');
                                        
                                        final parts = datePart.split('T');
                                        if (parts.length == 2) {
                                          final dateStr = parts[0];
                                          final timeStr = parts[1].replaceAll('-', ':');
                                          
                                          final timeClean = "${timeStr.split(':')[0]}:${timeStr.split(':')[1]}";
                                          
                                          final dateParts = dateStr.split('-');
                                          if (dateParts.length == 3) {
                                            final year = dateParts[0];
                                            final monthNum = int.tryParse(dateParts[1]) ?? 1;
                                            final day = dateParts[2];
                                            
                                            const months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
                                            final month = months[monthNum - 1];
                                            
                                            displayDate = "$day $month $year • $timeClean";
                                          }
                                        }
                                      } catch (e) {
                                        displayDate = fileName;
                                      }

                                      final String mp4Path = csvPath.replaceAll('.csv', '.mp4');
                                      final bool hasVideo = File(mp4Path).existsSync();
                                      
                                      int fileSizeKb = 0;
                                      try {
                                        fileSizeKb = (csvFile.lengthSync() / 1024).round();
                                      } catch (_) {}

                                      return Padding(
                                        padding: const EdgeInsets.only(bottom: 12.0),
                                        child: InkWell(
                                          onTap: () {
                                            Navigator.pop(context);
                                            Navigator.push(
                                              context,
                                              MaterialPageRoute(
                                                builder: (context) => SessionDetailScreen(csvPath: csvPath),
                                              ),
                                            );
                                          },
                                          borderRadius: BorderRadius.circular(16),
                                          child: Container(
                                            decoration: BoxDecoration(
                                              color: const Color(0xFF0D0D13),
                                              borderRadius: BorderRadius.circular(16),
                                              border: Border.all(color: Colors.white10, width: 1),
                                            ),
                                            padding: const EdgeInsets.all(16),
                                            child: Row(
                                              children: [
                                                Expanded(
                                                  child: Column(
                                                    crossAxisAlignment: CrossAxisAlignment.start,
                                                    children: [
                                                      Text(
                                                        displayDate,
                                                        style: const TextStyle(
                                                          color: Colors.white,
                                                          fontSize: 14,
                                                          fontWeight: FontWeight.bold,
                                                        ),
                                                      ),
                                                      const SizedBox(height: 4),
                                                      Row(
                                                        children: [
                                                          Text(
                                                            "$fileSizeKb KB",
                                                            style: const TextStyle(
                                                              color: Colors.white38,
                                                              fontSize: 11,
                                                            ),
                                                          ),
                                                          const SizedBox(width: 8),
                                                          Container(
                                                            width: 4,
                                                            height: 4,
                                                            decoration: const BoxDecoration(
                                                              shape: BoxShape.circle,
                                                              color: Colors.white24,
                                                            ),
                                                          ),
                                                          const SizedBox(width: 8),
                                                          Container(
                                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                            decoration: BoxDecoration(
                                                              color: hasVideo
                                                                  ? const Color(0xFF00F0FF).withOpacity(0.1)
                                                                  : Colors.amber.withOpacity(0.1),
                                                              borderRadius: BorderRadius.circular(6),
                                                              border: Border.all(
                                                                color: hasVideo
                                                                    ? const Color(0xFF00F0FF).withOpacity(0.3)
                                                                    : Colors.amber.withOpacity(0.3),
                                                                width: 0.5,
                                                              ),
                                                            ),
                                                            child: Text(
                                                              hasVideo ? "CSV + VIDEO" : "CSV ONLY",
                                                              style: TextStyle(
                                                                color: hasVideo ? const Color(0xFF00F0FF) : Colors.amber,
                                                                fontSize: 9,
                                                                fontWeight: FontWeight.bold,
                                                              ),
                                                            ),
                                                          ),
                                                        ],
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                                Row(
                                                  mainAxisSize: MainAxisSize.min,
                                                  children: [
                                                    IconButton(
                                                      icon: const Icon(Icons.share_rounded, color: Color(0xFF00F0FF), size: 20),
                                                      onPressed: () async {
                                                        try {
                                                          final List<XFile> files = [XFile(csvPath)];
                                                          if (hasVideo) {
                                                            files.add(XFile(mp4Path));
                                                          }
                                                          await Share.shareXFiles(files, text: 'Flatlining Session - $fileName');
                                                        } catch (e) {
                                                          if (context.mounted) {
                                                            ScaffoldMessenger.of(context).showSnackBar(
                                                              SnackBar(
                                                                content: Text("Error sharing session: $e"),
                                                                backgroundColor: Colors.redAccent,
                                                              ),
                                                            );
                                                          }
                                                        }
                                                      },
                                                    ),
                                                    IconButton(
                                                      icon: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent, size: 20),
                                                      onPressed: () {
                                                        _showDeleteConfirmationDialog(context, csvPath, () {
                                                          setSheetState(() {});
                                                        });
                                                      },
                                                    ),
                                                  ],
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                          ),
                        ],
                      ),
                    );
                  },
                );
              },
            );
          },
        );
      },
    );
  }

  void _showDeleteConfirmationDialog(BuildContext context, String csvPath, VoidCallback onDeleted) {
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          backgroundColor: const Color(0xFF0D0D13),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: const BorderSide(color: Colors.redAccent, width: 1.5),
          ),
          title: const Row(
            children: [
              Icon(Icons.warning_amber_rounded, color: Colors.redAccent, size: 28),
              SizedBox(width: 10),
              Text(
                "Delete Session?",
                style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900),
              ),
            ],
          ),
          content: const Text(
            "This will permanently delete the telemetry log (.csv) and the synchronized video recording (.mp4) from this device. This cannot be undone.",
            style: TextStyle(color: Colors.white70, fontSize: 13, height: 1.4),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text("CANCEL", style: TextStyle(color: Colors.white54)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.redAccent,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              onPressed: () async {
                Navigator.pop(context);
                try {
                  await _videoRecordingService.deleteSession(csvPath);
                  onDeleted();
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text("Session deleted successfully"),
                        backgroundColor: Colors.redAccent,
                      ),
                    );
                  }
                } catch (e) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text("Error deleting session: $e"),
                        backgroundColor: Colors.redAccent,
                      ),
                    );
                  }
                }
              },
              child: const Text("DELETE", style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        );
      },
    );
  }
}

// Widget do Coração Pulsante Adaptável ao Ritmo Cardíaco
class PulsingHeart extends StatefulWidget {
  final double bpm;
  const PulsingHeart({super.key, required this.bpm});

  @override
  State<PulsingHeart> createState() => _PulsingHeartState();
}

class _PulsingHeartState extends State<PulsingHeart> with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _animation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
    );
    _animation = Tween<double>(begin: 0.85, end: 1.15).animate(
      CurvedAnimation(parent: _controller, curve: Curves.bounceOut),
    );
    _updateDuration();
    _controller.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(PulsingHeart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.bpm != widget.bpm) {
      _updateDuration();
      _controller.repeat(reverse: true);
    }
  }

  void _updateDuration() {
    final double safeBpm = widget.bpm > 30.0 ? widget.bpm : 60.0;
    final double durationSeconds = 30.0 / safeBpm;
    _controller.duration = Duration(milliseconds: (durationSeconds * 1000).toInt());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ScaleTransition(
      scale: _animation,
      child: const Icon(
        Icons.favorite_rounded,
        color: Color(0xFFFF2255),
        size: 56,
      ),
    );
  }
}

/// Desenha linhas de grelha técnicas de fundo com um design cyberpunk desportivo minimalista.
class CockpitGridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white.withOpacity(0.015)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;

    // Desenhar linhas horizontais a cada 40px
    for (double y = 0; y < size.height; y += 50) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }

    // Desenhar linhas verticais a cada 40px
    for (double x = 0; x < size.width; x += 50) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
