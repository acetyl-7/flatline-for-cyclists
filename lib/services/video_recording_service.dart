import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:camera/camera.dart';
import 'package:path_provider/path_provider.dart';
import 'package:power_meter_mvp/services/telemetry_service.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:sensors_plus/sensors_plus.dart';

class VideoRecordingService extends ChangeNotifier {
  CameraController? _cameraController;
  CameraController? get cameraController => _cameraController;

  bool _isRecording = false;
  bool get isRecording => _isRecording;

  int _frameCounter = 0;
  int get frameCounter => _frameCounter;

  String? _lastExportedPath;
  String? get lastExportedPath => _lastExportedPath;

  bool _cameraPermissionGranted = false;
  bool get cameraPermissionGranted => _cameraPermissionGranted;

  // Buffer em memória para os dados do CSV (alta performance)
  final List<String> _csvRecords = [];

  // Subscrições e caches para Giroscópio e Acelerómetro em bruto (alta frequência)
  StreamSubscription<AccelerometerEvent>? _accelerometerSubscription;
  StreamSubscription<GyroscopeEvent>? _gyroscopeSubscription;
  Timer? _recordingTimer;
  double _latestAccelX = 0.0;
  double _latestAccelY = 0.0;
  double _latestAccelZ = 0.0;
  double _latestGyroX = 0.0;
  double _latestGyroY = 0.0;
  double _latestGyroZ = 0.0;

  VideoRecordingService() {
    _checkPermissions();
  }

  /// Verifica as permissões de câmara
  Future<void> _checkPermissions() async {
    final status = await Permission.camera.status;
    _cameraPermissionGranted = status.isGranted;
    notifyListeners();
  }

  /// Solicita permissão de câmara
  Future<bool> requestPermissions() async {
    final status = await Permission.camera.request();
    _cameraPermissionGranted = status.isGranted;
    notifyListeners();
    return _cameraPermissionGranted;
  }

  /// Inicializa a câmara frontal do telemóvel e inicia a gravação do fluxo de imagens sincronizado.
  Future<void> startRecording(TelemetryService telemetryService) async {
    if (_isRecording) return;

    // Verificar/Solicitar permissão
    if (!_cameraPermissionGranted) {
      final granted = await requestPermissions();
      if (!granted) {
        throw Exception("Camera permission missing. Cannot start recording.");
      }
    }

    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        throw Exception("No physical camera found on the device.");
      }

      // Detetar a câmara frontal (Pixel 9a ou qualquer dispositivo Android)
      final frontCamera = cameras.firstWhere(
        (camera) => camera.lensDirection == CameraLensDirection.front,
        orElse: () => cameras.first, // Fallback para a câmara traseira se não houver frontal
      );

      // Inicializar o controller em 720p (ResolutionPreset.high) sem áudio para poupança de bateria
      _cameraController = CameraController(
        frontCamera,
        ResolutionPreset.high,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.yuv420, // Padrão Android otimizado
      );

      await _cameraController!.initialize();

      // Subscrever às streams de alta frequência dos sensores em bruto
      _latestAccelX = 0.0;
      _latestAccelY = 0.0;
      _latestAccelZ = 0.0;
      _latestGyroX = 0.0;
      _latestGyroY = 0.0;
      _latestGyroZ = 0.0;

      _accelerometerSubscription = accelerometerEventStream().listen((AccelerometerEvent event) {
        _latestAccelX = event.x;
        _latestAccelY = event.y;
        _latestAccelZ = event.z;
      });

      _gyroscopeSubscription = gyroscopeEventStream().listen((GyroscopeEvent event) {
        _latestGyroX = event.x;
        _latestGyroY = event.y;
        _latestGyroZ = event.z;
      });

      // Configurar o buffer de telemetria expandida ( Raw Data )
      _frameCounter = 0;
      _csvRecords.clear();
      _csvRecords.add("timestamp,frame_id,speed_kmh,incline_percent,altitude_m,watts_est,bpm_est,accel_x,accel_y,accel_z,gyro_x,gyro_y,gyro_z");
      _lastExportedPath = null;

      _isRecording = true;
      notifyListeners();

      // Iniciar gravação de vídeo real (MP4)
      await _cameraController!.startVideoRecording();

      // Iniciar Timer periódico de alta precisão a ~30Hz (33.3ms) para recolha de dados
      _recordingTimer = Timer.periodic(const Duration(milliseconds: 33), (timer) {
        if (!_isRecording) return;

        _frameCounter++;
        final int timestampMs = DateTime.now().millisecondsSinceEpoch;

        // Capturar dados instantâneos da telemetria ativa
        final double watts = telemetryService.powerWatts;
        final double grade = telemetryService.gradePercent;
        final double speed = telemetryService.speedKmh;
        final double altitude = telemetryService.altitude;

        // Guardar no buffer em memória com alinhamento de alta frequência
        _csvRecords.add(
          "$timestampMs,"
          "$_frameCounter,"
          "${speed.toStringAsFixed(2)},"
          "${grade.toStringAsFixed(2)},"
          "${altitude.toStringAsFixed(1)},"
          "${watts.toStringAsFixed(1)},"
          "${telemetryService.estimatedHr.toStringAsFixed(0)},"
          "${_latestAccelX.toStringAsFixed(4)},"
          "${_latestAccelY.toStringAsFixed(4)},"
          "${_latestAccelZ.toStringAsFixed(4)},"
          "${_latestGyroX.toStringAsFixed(4)},"
          "${_latestGyroY.toStringAsFixed(4)},"
          "${_latestGyroZ.toStringAsFixed(4)}"
        );
        
        // Notificar ouvintes a cada 30 frames para atualizar o contador no ecrã de forma suave
        if (_frameCounter % 30 == 0) {
          notifyListeners();
        }
      });

    } catch (e) {
      _isRecording = false;
      _cameraController?.dispose();
      _cameraController = null;
      debugPrint("Error starting video recording: $e");
      rethrow;
    }
  }

  /// Pára a captura de imagens, liberta os recursos da câmara e exporta o ficheiro CSV final.
  Future<String?> stopRecordingAndExport() async {
    if (!_isRecording) return null;

    _isRecording = false;
    notifyListeners();

    // Cancelar o timer periódico de gravação de telemetria
    _recordingTimer?.cancel();
    _recordingTimer = null;

    // Cancelar subscrições dos sensores
    await _accelerometerSubscription?.cancel();
    _accelerometerSubscription = null;
    await _gyroscopeSubscription?.cancel();
    _gyroscopeSubscription = null;

    final directory = await getApplicationDocumentsDirectory();
    final String dateString = DateTime.now()
        .toIso8601String()
        .replaceAll(':', '-')
        .replaceAll('.', '-');

    // Parar gravação de vídeo real (MP4) e copiar para a pasta de documentos
    try {
      if (_cameraController != null && _cameraController!.value.isRecordingVideo) {
        final XFile videoFile = await _cameraController!.stopVideoRecording();
        final String videoPath = '${directory.path}/power_meter_flight_$dateString.mp4';
        await File(videoFile.path).copy(videoPath);
        debugPrint("Video MP4 successfully exported to: $videoPath");
      }
    } catch (e) {
      debugPrint("Error stopping camera video recording: $e");
    }

    try {
      await _cameraController?.dispose();
    } catch (e) {
      debugPrint("Error releasing camera resources: $e");
    }
    _cameraController = null;

    // Escrita rápida em disco do ficheiro CSV compilado
    if (_csvRecords.length <= 1) {
      notifyListeners();
      return null;
    }

    try {
      final String filePath = '${directory.path}/power_meter_flight_$dateString.csv';
      final File file = File(filePath);
      
      // Escrita única de alto desempenho
      await file.writeAsString(_csvRecords.join('\n'));
      
      _lastExportedPath = filePath;
      notifyListeners();
      
      return filePath;
    } catch (e) {
      debugPrint("Error exporting synchronized CSV log: $e");
      rethrow;
    }
  }

  /// Obtém todas as sessões guardadas (ficheiros CSV) ordenadas pela mais recente
  Future<List<File>> getSavedSessions() async {
    try {
      final directory = await getApplicationDocumentsDirectory();
      if (!await directory.exists()) return [];

      final List<FileSystemEntity> files = directory.listSync();
      final List<File> csvFiles = files
          .whereType<File>()
          .where((file) {
            final name = file.path.split(Platform.isWindows ? '\\' : '/').last;
            return name.startsWith('power_meter_flight_') && name.endsWith('.csv');
          })
          .toList();

      // Ordenar por nome de ficheiro descrescente (já que contém o timestamp ISO formatado)
      csvFiles.sort((a, b) {
        final nameA = a.path.split(Platform.isWindows ? '\\' : '/').last;
        final nameB = b.path.split(Platform.isWindows ? '\\' : '/').last;
        return nameB.compareTo(nameA);
      });

      return csvFiles;
    } catch (e) {
      debugPrint("Error listing saved sessions: $e");
      return [];
    }
  }

  /// Elimina uma sessão (ficheiro CSV e correspondente MP4 se existir)
  Future<void> deleteSession(String csvPath) async {
    try {
      final File csvFile = File(csvPath);
      if (await csvFile.exists()) {
        await csvFile.delete();
      }

      final String mp4Path = csvPath.endsWith('.csv')
          ? csvPath.substring(0, csvPath.length - 4) + '.mp4'
          : csvPath.replaceAll('.csv', '.mp4');
      final File mp4File = File(mp4Path);
      if (await mp4File.exists()) {
        await mp4File.delete();
      }
      
      notifyListeners();
    } catch (e) {
      debugPrint("Error deleting session files: $e");
      rethrow;
    }
  }

  @override
  void dispose() {
    _recordingTimer?.cancel();
    _cameraController?.dispose();
    _accelerometerSubscription?.cancel();
    _gyroscopeSubscription?.cancel();
    super.dispose();
  }
}
