import 'dart:io';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

class SessionDetailScreen extends StatefulWidget {
  final String csvPath;
  const SessionDetailScreen({super.key, required this.csvPath});

  @override
  State<SessionDetailScreen> createState() => _SessionDetailScreenState();
}

class _SessionDetailScreenState extends State<SessionDetailScreen> {
  bool _isLoading = true;
  String? _errorMessage;

  // Estatísticas Calculadas
  double _avgWatts = 0.0;
  double _peakWatts = 0.0;
  double _avgBpm = 0.0;
  double _peakBpm = 0.0;
  Duration _flightDuration = Duration.zero;
  int _totalFrames = 0;
  int _fileSizeBytes = 0;
  String _fileName = '';
  bool _hasVideo = false;
  double _totalDistance = 0.0;
  double _totalCalories = 0.0;

  @override
  void initState() {
    super.initState();
    _parseCsvFile();
  }

  /// Lê o ficheiro CSV em segundo plano e calcula as estatísticas reais gravadas,
  /// funcionando como validação de integridade.
  Future<void> _parseCsvFile() async {
    try {
      final File file = File(widget.csvPath);
      if (!await file.exists()) {
        throw Exception("The log file was not found on disk.");
      }

      _fileSizeBytes = await file.length();
      _fileName = file.path.split(Platform.isWindows ? '\\' : '/').last;

      final lines = await file.readAsLines();
      if (lines.length <= 1) {
        throw Exception("The telemetry file is empty or corrupted.");
      }

      // Ignorar a primeira linha (cabeçalho)
      int validRecords = 0;
      double sumWatts = 0.0;
      double maxWatts = 0.0;
      double sumBpm = 0.0;
      double maxBpm = 0.0;
      double sumSpeed = 0.0;

      // Cabeçalho: frameId,timestampMs,watts,gradePercent,speedKmh,altitudeM,bpm
      for (int i = 1; i < lines.length; i++) {
        final line = lines[i].trim();
        if (line.isEmpty) continue;

        final parts = line.split(',');
        if (parts.length >= 13) {
          final double? speed = double.tryParse(parts[2]);
          final double? watts = double.tryParse(parts[5]);
          final double? bpm = double.tryParse(parts[6]);

          if (watts != null && bpm != null && speed != null) {
            validRecords++;
            sumWatts += watts;
            if (watts > maxWatts) maxWatts = watts;

            sumBpm += bpm;
            if (bpm > maxBpm) maxBpm = bpm;

            sumSpeed += speed;
          }
        }
      }

      if (validRecords == 0) {
        throw Exception("Could not parse any valid telemetry records.");
      }

      final String mp4Path = widget.csvPath.replaceAll('.csv', '.mp4');
      _hasVideo = await File(mp4Path).exists();

      // Calcular médias
      setState(() {
        _totalFrames = validRecords;
        _avgWatts = sumWatts / validRecords;
        _peakWatts = maxWatts;
        _avgBpm = sumBpm / validRecords;
        _peakBpm = maxBpm;
        
        // Estimar duração aproximada com base nos timestamps das linhas (ou ler o ficheiro)
        // Se a gravação foi feita a cerca de 30 frames por segundo, a duração é de frames / 30
        final int durationSeconds = (_totalFrames / 30.0).round();
        _flightDuration = Duration(seconds: durationSeconds);

        _totalDistance = sumSpeed / 108000.0;
        _totalCalories = sumWatts / 30000.0;

        _isLoading = false;
      });

    } catch (e) {
      setState(() {
        _errorMessage = e.toString();
        _isLoading = false;
      });
    }
  }

  Future<void> _shareSession() async {
    try {
      final List<XFile> files = [XFile(widget.csvPath)];
      final String mp4Path = widget.csvPath.replaceAll('.csv', '.mp4');
      if (await File(mp4Path).exists()) {
        files.add(XFile(mp4Path));
      }
      await Share.shareXFiles(files, text: 'Flatlining Session - $_fileName');
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text("Error sharing session files: $e"),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    }
  }

  // Formata duração em MM:SS ou HH:MM:SS
  String _formatDuration(Duration d) {
    String twoDigits(int n) => n.toString().padLeft(2, '0');
    final minutes = twoDigits(d.inMinutes.remainder(60));
    final seconds = twoDigits(d.inSeconds.remainder(60));
    if (d.inHours > 0) {
      return "${twoDigits(d.inHours)}:$minutes:$seconds";
    }
    return "$minutes:$seconds";
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF000000),
      body: SafeArea(
        child: _isLoading
            ? const Center(
                child: CircularProgressIndicator(
                  color: Color(0xFFCCFF00),
                ),
              )
            : _errorMessage != null
                ? _buildErrorView()
                : _buildDashboardView(),
      ),
    );
  }

  // Ecrã de visualização de erro caso o CSV falhe a carregar
  Widget _buildErrorView() {
    return Padding(
      padding: const EdgeInsets.all(32.0),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.error_outline_rounded, color: Colors.redAccent, size: 64),
          const SizedBox(height: 24),
          const Text(
            "Integrity Error",
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: Colors.white),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 12),
          Text(
            _errorMessage!,
            style: const TextStyle(fontSize: 14, color: Colors.white60, height: 1.4),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 40),
          SizedBox(
            width: double.infinity,
            height: 52,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.white24,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onPressed: () => Navigator.pop(context),
              child: const Text("BACK"),
            ),
          )
        ],
      ),
    );
  }

  // Dashboard de Cockpit principal de resumo de voo
  Widget _buildDashboardView() {
    return CustomScrollView(
      slivers: [
        // Cabeçalho de Navegação
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20.0, vertical: 16.0),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                IconButton(
                  icon: const Icon(Icons.arrow_back_ios_new_rounded, color: Colors.white, size: 20),
                  onPressed: () => Navigator.pop(context),
                ),
                Text(
                  "RIDE SUMMARY",
                  style: TextStyle(
                    color: Colors.white.withOpacity(0.9),
                    fontSize: 14,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 2.0,
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.share_rounded, color: Color(0xFF00F0FF), size: 22),
                  onPressed: _shareSession,
                ),
              ],
            ),
          ),
        ),

        // Bloco de Confirmação de Integridade do Ficheiro
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFF0D0D13),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFCCFF00).withOpacity(0.2), width: 1),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.check_circle, color: Color(0xFFCCFF00), size: 18),
                      const SizedBox(width: 8),
                      const Text(
                        "LOG INTEGRITY CONFIRMED",
                        style: TextStyle(
                          color: Color(0xFFCCFF00),
                          fontSize: 11,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 1,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    "File: $_fileName",
                    style: const TextStyle(color: Colors.white70, fontSize: 12, fontFamily: 'monospace'),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    "Size: ${(_fileSizeBytes / 1024).toStringAsFixed(1)} KB • Frames: $_totalFrames",
                    style: const TextStyle(color: Colors.white38, fontSize: 11),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Icon(
                        _hasVideo ? Icons.videocam_rounded : Icons.videocam_off_rounded,
                        color: _hasVideo ? const Color(0xFF00F0FF) : Colors.amber,
                        size: 14,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        _hasVideo ? "SYNCED VIDEO FILE DETECTED (.MP4)" : "NO SYNCED VIDEO DETECTED",
                        style: TextStyle(
                          color: _hasVideo ? const Color(0xFF00F0FF) : Colors.amber,
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),

        // Grelha Principal de Estatísticas Biométricas e Físicas
        SliverPadding(
          padding: const EdgeInsets.all(16.0),
          sliver: SliverGrid.count(
            crossAxisCount: 2,
            mainAxisSpacing: 16,
            crossAxisSpacing: 16,
            childAspectRatio: 1.25,
            children: [
              _buildStatsCard(
                label: "AVERAGE POWER",
                value: "${_avgWatts.toStringAsFixed(0)} W",
                accentColor: const Color(0xFFCCFF00),
                icon: Icons.flash_on,
              ),
              _buildStatsCard(
                label: "MAX POWER",
                value: "${_peakWatts.toStringAsFixed(0)} W",
                accentColor: const Color(0xFFFFD700),
                icon: Icons.bolt,
              ),
              _buildStatsCard(
                label: "AVG HEART RATE",
                value: "${_avgBpm.toStringAsFixed(0)} BPM",
                accentColor: const Color(0xFFFF2255),
                icon: Icons.favorite,
                hasGlow: true,
              ),
              _buildStatsCard(
                label: "MAX HEART RATE",
                value: "${_peakBpm.toStringAsFixed(0)} BPM",
                accentColor: const Color(0xFFFF5533),
                icon: Icons.favorite_border,
              ),
              _buildStatsCard(
                label: "RIDE TIME",
                value: _formatDuration(_flightDuration),
                accentColor: const Color(0xFF00F0FF),
                icon: Icons.timer,
              ),
              _buildStatsCard(
                label: "DISTANCE",
                value: "${_totalDistance.toStringAsFixed(2)} km",
                accentColor: const Color(0xFF39FF14),
                icon: Icons.directions_bike,
              ),
              _buildStatsCard(
                label: "CALORIES",
                value: "${_totalCalories.toStringAsFixed(0)} kcal",
                accentColor: const Color(0xFFCCFF00),
                icon: Icons.local_fire_department,
                hasGlow: true,
              ),
              _buildStatsCard(
                label: "CAMERA CAPTURE",
                value: "$_totalFrames f",
                accentColor: const Color(0xFFAA55FF),
                icon: Icons.videocam,
              ),
            ],
          ),
        ),

        // Botão Ergonómico de Conclusão no Rodapé
        SliverFillRemaining(
          hasScrollBody: false,
          child: Padding(
            padding: const EdgeInsets.only(left: 16, right: 16, bottom: 24, top: 16),
            child: Align(
              alignment: Alignment.bottomCenter,
              child: SizedBox(
                width: double.infinity,
                height: 64,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFCCFF00),
                    foregroundColor: Colors.black,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                    elevation: 8,
                    shadowColor: const Color(0xFFCCFF00).withOpacity(0.4),
                  ),
                  onPressed: () => Navigator.pop(context),
                  child: const Text(
                    "COMPLETE SESSION",
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1,
                    ),
                  ),
                ),
              ),
            ),
          ),
        )
      ],
    );
  }

  // Construtor ergonómico de cartões de estatísticas de alto impacto visual
  Widget _buildStatsCard({
    required String label,
    required String value,
    required Color accentColor,
    required IconData icon,
    bool hasGlow = false,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF09090D),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white10, width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                label,
                style: const TextStyle(color: Colors.white38, fontSize: 10, fontWeight: FontWeight.bold, letterSpacing: 0.5),
              ),
              Icon(icon, color: accentColor.withOpacity(0.6), size: 16),
            ],
          ),
          Text(
            value,
            style: TextStyle(
              color: accentColor,
              fontSize: 24,
              fontWeight: FontWeight.w900,
              shadows: hasGlow
                  ? [
                      Shadow(
                        color: accentColor.withOpacity(0.4),
                        blurRadius: 10,
                      ),
                    ]
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}
