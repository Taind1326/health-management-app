import 'dart:async';
import 'dart:math' as math;
import 'real_heart_rate_measure_screen.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../controllers/health_metric_controller.dart';
import '../../widgets/aurora_page.dart';
import '../../widgets/tv1_glass_widgets.dart';

/// Keeps provenance when returning a measurement to the input form.
class HeartRateMeasurement {
  final int bpm;
  final bool isCamera;
  final DateTime recordedAt;
  const HeartRateMeasurement({required this.bpm, required this.isCamera,
    required this.recordedAt});
  String get sourceLabel => isCamera
      ? 'Camera + Flash PPG' : 'Mô phỏng (dữ liệu giả lập)';
  String get sourceNote => isCamera
      ? '[CAMERA] Ước tính từ Camera + Flash PPG'
      : '[DEMO] Dữ liệu mô phỏng, không phải nhịp tim đo từ cơ thể';
}

/// Màn hình Đo nhịp tim bằng đèn Flash & Cảm biến quang học PPG (Photoplethysmography).
/// Tích hợp bộ mô phỏng Cụm Camera + Đèn Flash LED + Ngón tay ảo trực quan để dễ dàng
/// trình diễn (Fake Demo) đầy đủ nguyên lý quang học ngay trên máy ảo Android Studio.
class HeartRateMeasureScreen extends StatefulWidget {
  /// Nếu `returnValueOnly = true` (mở từ màn hình Thêm chỉ số), màn hình sẽ trả về số BPM
  /// kèm nguồn và thời gian cho form thay vì tự lưu mới. Ngược lại sẽ lưu trực tiếp vào SQLite qua Controller.
  final bool returnValueOnly;

  const HeartRateMeasureScreen({super.key, this.returnValueOnly = false});

  @override
  State<HeartRateMeasureScreen> createState() => _HeartRateMeasureScreenState();
}

class _HeartRateMeasureScreenState extends State<HeartRateMeasureScreen>
    with SingleTickerProviderStateMixin {
  bool _flashEnabled = true;
  bool _isMeasuring = false;
  bool _isCompleted = false;
  bool _isSaving = false;
  bool _isRealResult = false;
  DateTime? _resultRecordedAt;

  // Trạng thái phục vụ Fake Demo trực quan trên máy ảo Android Studio
  bool _showDemoPanel = true;
  bool _fingerPlaced = false;
  bool _holdToScanMode = false;
  bool _simulateMotionNoise = false;
  int _simulatedTargetBpm = 72;

  String _selectedState = 'Đang nghỉ ngơi';
  static const Map<String, ({int baseBpm, IconData icon})> _bodyStates = {
    'Đang nghỉ ngơi': (baseBpm: 72, icon: Icons.weekend_outlined),
    'Sau vận động': (baseBpm: 112, icon: Icons.directions_run),
    'Trước khi ngủ': (baseBpm: 62, icon: Icons.bedtime_outlined),
    'Đang căng thẳng': (baseBpm: 92, icon: Icons.psychology_outlined),
    'Nhịp chậm (Test)': (baseBpm: 52, icon: Icons.monitor_heart_outlined),
  };

  double _progress = 0.0;
  int _elapsedMs = 0;
  static const int _totalMeasureMs = 8000; // 8 giây đo chuẩn PPG

  int _currentBpm = 0;
  int _finalBpm = 0;
  int _signalQuality = 98;
  int _hrvMs = 45;
  int _redChannelValue = 28; // Cường độ kênh màu Đỏ (0-255) thu từ Camera
  double _instantPulseIntensity = 0.0; // 0..1 dùng để nhấp nháy mao mạch đỏ

  final List<double> _wavePoints = List<double>.filled(90, 0.0, growable: true);
  double _phase = 0.0;

  Timer? _timer;
  late final AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 800),
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    _pulseController.dispose();
    super.dispose();
  }

  void _syncPulseAnimationSpeed(int bpm) {
    final safeBpm = bpm.clamp(40, 180);
    final halfBeatMs = (30000 / safeBpm).round().clamp(160, 800);
    _pulseController.duration = Duration(milliseconds: halfBeatMs);
    if (_isMeasuring && _fingerPlaced && !_pulseController.isAnimating) {
      _pulseController.repeat(reverse: true);
    }
  }

  int _computeSignalQuality() {
    if (!_fingerPlaced) return 0;
    int quality = _flashEnabled ? 98 : 52;
    if (_simulateMotionNoise) quality -= 26;
    return quality.clamp(12, 99);
  }

  int _computeIdleRedChannel() {
    if (!_fingerPlaced) {
      return _flashEnabled ? 38 : 24;
    }
    return _flashEnabled ? 236 : 54;
  }

  void _selectPresetState(String stateName) {
    final preset = _bodyStates[stateName];
    if (preset == null) return;
    setState(() {
      _selectedState = stateName;
      _simulatedTargetBpm = preset.baseBpm;
      if (_isMeasuring && _fingerPlaced) {
        _currentBpm = preset.baseBpm;
        _syncPulseAnimationSpeed(_currentBpm);
      }
    });
  }

  void _startMeasurement({bool autoPlaceFinger = true}) {
    if (_isMeasuring) return;
    HapticFeedback.mediumImpact();

    final rng = math.Random();
    final base = _simulatedTargetBpm;

    setState(() {
      _isRealResult = false;
      _resultRecordedAt = null;
      if (autoPlaceFinger) {
        _fingerPlaced = true;
      }
      _isMeasuring = true;
      _isCompleted = false;
      _progress = 0.0;
      _elapsedMs = 0;
      _currentBpm = _fingerPlaced ? base : 0;
      _signalQuality = _computeSignalQuality();
      _redChannelValue = _computeIdleRedChannel();
      _hrvMs = (3100 ~/ base.clamp(45, 160)) + rng.nextInt(12);
      for (int i = 0; i < _wavePoints.length; i++) {
        _wavePoints[i] = 0.0;
      }
    });

    _syncPulseAnimationSpeed(base);
    if (_fingerPlaced) {
      _pulseController.repeat(reverse: true);
    }

    const tickMs = 50;
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(milliseconds: tickMs), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }

      // Nếu nhấc ngón tay khỏi Camera: tạm dừng tiến trình & duỗi thẳng sóng PPG
      if (!_fingerPlaced) {
        if (_pulseController.isAnimating) {
          _pulseController.stop();
        }
        setState(() {
          _signalQuality = 0;
          _instantPulseIntensity = 0.0;
          _redChannelValue = _flashEnabled ? 38 : 24;
          _wavePoints.removeAt(0);
          _wavePoints.add((rng.nextDouble() - 0.5) * 0.04);
        });
        return;
      }

      if (!_pulseController.isAnimating) {
        _syncPulseAnimationSpeed(_simulatedTargetBpm);
        _pulseController.repeat(reverse: true);
      }

      // Khi tắt đèn Flash, tín hiệu yếu hơn nhưng vẫn cho phép mô phỏng ánh sáng môi trường
      _elapsedMs += tickMs;
      final p = (_elapsedMs / _totalMeasureMs).clamp(0.0, 1.0);

      final targetBpm = _simulatedTargetBpm;
      if (_currentBpm == 0) {
        _currentBpm = targetBpm;
      }

      // Tạo sóng mạch quang học PPG thực tế (dicrotic notch waveform)
      final activeBpm = _currentBpm.clamp(40, 185);
      final freq = (activeBpm / 60.0) * 2 * math.pi * (tickMs / 1000.0);
      _phase += freq;
      final cycle = _phase % (2 * math.pi);

      final primaryPeak = math.exp(-math.pow(cycle - 1.15, 2) / 0.16);
      final dicroticPeak =
          0.38 * math.exp(-math.pow(cycle - 2.35, 2) / 0.24);
      final baseline = 0.06 * math.sin(_phase * 0.5);

      // Biên độ sóng phụ thuộc vào việc bật đèn Flash và nhiễu chuyển động
      final flashGain = _flashEnabled ? 1.0 : 0.36;
      final motionJitter = _simulateMotionNoise
          ? (rng.nextDouble() - 0.5) * 0.55
          : (rng.nextDouble() - 0.5) * 0.03;

      final rawWave =
          ((primaryPeak + dicroticPeak + baseline - 0.34) * flashGain) +
              motionJitter;
      final sample = rawWave.clamp(-1.0, 1.0);

      // Độ sáng kênh màu Đỏ (Red Channel) của Camera biến thiên theo nhịp bơm máu mao mạch
      final pulseGlow = primaryPeak.clamp(0.0, 1.0);
      final simulatedRed = _flashEnabled
          ? (220 + (pulseGlow * 34) + (rng.nextInt(3) - 1)).round().clamp(0, 255)
          : (46 + (pulseGlow * 14) + (rng.nextInt(5) - 2)).round().clamp(0, 255);

      if (_elapsedMs % 650 == 0) {
        final jitterSpan = _simulateMotionNoise ? 9 : 3;
        final delta = rng.nextInt(jitterSpan * 2 + 1) - jitterSpan;
        _currentBpm = (targetBpm + delta).clamp(42, 195);
        _hrvMs = ((3000 ~/ _currentBpm) + rng.nextInt(10)).clamp(18, 95);
        _syncPulseAnimationSpeed(_currentBpm);
        HapticFeedback.selectionClick();
      }

      setState(() {
        _progress = p;
        _instantPulseIntensity = pulseGlow;
        _redChannelValue = simulatedRed;
        _signalQuality = _computeSignalQuality();
        _wavePoints.removeAt(0);
        _wavePoints.add(sample);
      });

      if (_elapsedMs >= _totalMeasureMs) {
        timer.cancel();
        _finishMeasurement();
      }
    });
  }

  void _toggleVirtualFinger() {
    HapticFeedback.selectionClick();
    setState(() {
      _fingerPlaced = !_fingerPlaced;
      _signalQuality = _computeSignalQuality();
      _redChannelValue = _computeIdleRedChannel();
      if (!_fingerPlaced) {
        _instantPulseIntensity = 0.0;
      }
    });
    if (_fingerPlaced && !_isMeasuring && !_isCompleted) {
      _startMeasurement(autoPlaceFinger: true);
    }
  }

  void _stopMeasurementEarly() {
    if (!_isMeasuring) return;
    _timer?.cancel();
    _pulseController.stop();
    _pulseController.reset();
    setState(() {
      _isMeasuring = false;
      _fingerPlaced = false;
      _progress = 0.0;
      _elapsedMs = 0;
      _instantPulseIntensity = 0.0;
      _redChannelValue = _computeIdleRedChannel();
    });
  }

  void _finishMeasurement() {
    _pulseController.stop();
    _pulseController.reset();
    HapticFeedback.heavyImpact();
    setState(() {
      _isMeasuring = false;
      _isCompleted = true;
      _finalBpm = _currentBpm > 0 ? _currentBpm : _simulatedTargetBpm;
      _resultRecordedAt = DateTime.now();
      _instantPulseIntensity = 0.25;
    });
  }

  String _getHeartStatus(int bpm) {
    if (bpm < 60) return 'Nhịp chậm';
    if (bpm > 100) return 'Nhịp nhanh';
    return 'Bình thường';
  }

  Color _getStatusColor(int bpm) {
    if (bpm < 50 || bpm > 120) return const Color(0xFFFB7185);
    if (bpm < 60 || bpm > 100) return const Color(0xFFFBBF24);
    return const Color(0xFF34D399);
  }

  Future<void> _saveMeasuredResult() async {
    if (_finalBpm <= 0 || _isSaving) return;

    final measurement = HeartRateMeasurement(
      bpm: _finalBpm, isCamera: _isRealResult,
      recordedAt: _resultRecordedAt ?? DateTime.now(),
    );
    if (widget.returnValueOnly) {
      Navigator.pop(context, measurement);
      return;
    }

    setState(() => _isSaving = true);
    try {
      final measurementNote = measurement.sourceNote;

      await HealthMetricController().addMetric(
        metricType: 'heart_rate',
        value: _finalBpm.toDouble(),
        note: measurementNote,
        recordedAt: measurement.recordedAt,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Đã lưu ${measurement.sourceLabel}: $_finalBpm bpm'),
          backgroundColor: const Color(0xFF059669),
        ),
      );
      Navigator.pop(context, _finalBpm);
    } catch (e) {
      if (!mounted) return;
      showErrorSnack(context, errorText(e));
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  Widget _buildCameraAndFlashModule() {
    final bool fingerMissingWhileMeasuring = _isMeasuring && !_fingerPlaced;
    final bool lowLightWarning =
        (_isMeasuring || _fingerPlaced) && !_flashEnabled;

    return Tv1GlassCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(
                Icons.camera_rear_outlined,
                color: Color(0xFF7DD3FC),
                size: 18,
              ),
              const SizedBox(width: 6),
              const Expanded(
                child: Text(
                  'Mô phỏng Cụm Camera Sau & Đèn Flash PPG',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 13.5,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: _fingerPlaced
                      ? const Color(0xFF34D399).withValues(alpha: 0.20)
                      : Colors.white.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: _fingerPlaced
                        ? const Color(0xFF34D399)
                        : Colors.white38,
                  ),
                ),
                child: Text(
                  _fingerPlaced ? '● ĐÃ ĐẶT NGÓN TAY' : '○ CHƯA ĐẶT TAY',
                  style: TextStyle(
                    color: _fingerPlaced
                        ? const Color(0xFF6EE7B7)
                        : Colors.white70,
                    fontSize: 10.5,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Cụm ống kính Camera quang học + Đèn Flash LED + Thông số kênh Đỏ
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // Khung vỏ cụm Camera + Đèn Flash giống mặt lưng điện thoại
              GestureDetector(
                onTap: _toggleVirtualFinger,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0F172A).withValues(alpha: 0.78),
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(
                      color: _fingerPlaced && _flashEnabled
                          ? const Color(0xFFFB7185)
                          : Colors.white.withValues(alpha: 0.30),
                      width: 1.5,
                    ),
                    boxShadow: [
                      if (_flashEnabled)
                        BoxShadow(
                          color: (_fingerPlaced
                                  ? const Color(0xFFF43F5E)
                                  : const Color(0xFFFDE047))
                              .withValues(alpha: 0.35),
                          blurRadius: 18,
                          spreadRadius: 2,
                        ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Ống kính Camera thu ánh sáng mao mạch
                      SizedBox(
                        width: 78,
                        height: 78,
                        child: CustomPaint(
                          painter: _CameraCapillaryLensPainter(
                            fingerPlaced: _fingerPlaced,
                            flashEnabled: _flashEnabled,
                            pulseIntensity: _instantPulseIntensity,
                            isMeasuring: _isMeasuring,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      // Cụm Đèn Flash LED (Torch)
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          GestureDetector(
                            onTap: () {
                              HapticFeedback.lightImpact();
                              setState(() {
                                _flashEnabled = !_flashEnabled;
                                _signalQuality = _computeSignalQuality();
                                _redChannelValue = _computeIdleRedChannel();
                              });
                            },
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 220),
                              width: 38,
                              height: 38,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                gradient: _flashEnabled
                                    ? RadialGradient(
                                        colors: [
                                          Colors.white,
                                          const Color(0xFFFEF08A),
                                          _fingerPlaced
                                              ? const Color(0xFFFB7185)
                                              : const Color(0xFFF59E0B),
                                        ],
                                      )
                                    : null,
                                color: _flashEnabled
                                    ? null
                                    : const Color(0xFF334155),
                                border: Border.all(
                                  color: _flashEnabled
                                      ? const Color(0xFFFDE047)
                                      : Colors.white38,
                                  width: 2,
                                ),
                                boxShadow: _flashEnabled
                                    ? [
                                        BoxShadow(
                                          color: const Color(0xFFFDE047)
                                              .withValues(alpha: 0.75),
                                          blurRadius: 16,
                                          spreadRadius: 3,
                                        ),
                                      ]
                                    : null,
                              ),
                              child: Icon(
                                _flashEnabled
                                    ? Icons.flashlight_on
                                    : Icons.flashlight_off,
                                size: 18,
                                color: _flashEnabled
                                    ? const Color(0xFF78350F)
                                    : Colors.white54,
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            _flashEnabled ? 'FLASH\nBẬT' : 'FLASH\nTẮT',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: _flashEnabled
                                  ? const Color(0xFFFDE047)
                                  : Colors.white54,
                              fontSize: 9.5,
                              fontWeight: FontWeight.bold,
                              height: 1.15,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 12),

              // Cột thông số quang học thu được từ Camera theo thời gian thực
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _flashEnabled
                                ? 'Đèn Flash: ĐANG BẬT'
                                : 'Đèn Flash: ĐANG TẮT',
                            style: TextStyle(
                              color: _flashEnabled
                                  ? const Color(0xFFFDE047)
                                  : Colors.white70,
                              fontWeight: FontWeight.bold,
                              fontSize: 12.5,
                            ),
                          ),
                        ),
                        SizedBox(
                          height: 28,
                          child: Switch(
                            value: _flashEnabled,
                            activeThumbColor: const Color(0xFFFDE047),
                            onChanged: (v) {
                              setState(() {
                                _flashEnabled = v;
                                _signalQuality = _computeSignalQuality();
                                _redChannelValue = _computeIdleRedChannel();
                              });
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Kênh Đỏ Camera (Red): $_redChannelValue / 255',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: LinearProgressIndicator(
                        value: (_redChannelValue / 255.0).clamp(0.0, 1.0),
                        minHeight: 6,
                        backgroundColor: Colors.white.withValues(alpha: 0.14),
                        valueColor: AlwaysStoppedAnimation<Color>(
                          _fingerPlaced && _flashEnabled
                              ? const Color(0xFFFB7185)
                              : const Color(0xFFFBBF24),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: _toggleVirtualFinger,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          backgroundColor: _fingerPlaced
                              ? const Color(0xFFE11D48).withValues(alpha: 0.22)
                              : const Color(0xFF0284C7).withValues(alpha: 0.25),
                          side: BorderSide(
                            color: _fingerPlaced
                                ? const Color(0xFFFB7185)
                                : const Color(0xFF7DD3FC),
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 6,
                          ),
                          minimumSize: const Size(0, 32),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        icon: Icon(
                          _fingerPlaced
                              ? Icons.pan_tool_alt_outlined
                              : Icons.fingerprint,
                          size: 16,
                          color: _fingerPlaced
                              ? const Color(0xFFFB7185)
                              : const Color(0xFF7DD3FC),
                        ),
                        label: Text(
                          _fingerPlaced
                              ? 'Nhấc ngón tay ra'
                              : 'Đặt ngón tay ảo',
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),

          // Cảnh báo trực quan khi nhấc ngón tay hoặc tắt đèn Flash lúc demo
          if (fingerMissingWhileMeasuring) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFE11D48).withValues(alpha: 0.22),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFFB7185)),
              ),
              child: const Row(
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    color: Color(0xFFFDA4AF),
                    size: 18,
                  ),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Đã nhấc ngón tay khỏi Camera! Tiến trình đang tạm dừng — hãy bấm "Đặt ngón tay ảo" để tiếp tục đo.',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ] else if (lowLightWarning) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFF59E0B).withValues(alpha: 0.20),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFFBBF24)),
              ),
              child: const Row(
                children: [
                  Icon(
                    Icons.flash_off,
                    color: Color(0xFFFDE047),
                    size: 18,
                  ),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Đèn Flash đang TẮT: Ánh sáng không đủ chiếu xuyên mao mạch nên kênh Đỏ thấp và sóng PPG yếu. Hãy bật Flash LED!',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 11.5,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ] else ...[
            const SizedBox(height: 10),
            Text(
              'Nguyên lý PPG: Đèn Flash chiếu sáng mao mạch đầu ngón tay, Camera ghi nhận biến thiên độ sáng kênh màu Đỏ theo từng nhịp tim co bóp.',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.80),
                fontSize: 11.5,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildEmulatorDemoControlPanel() {
    return Tv1GlassCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => setState(() => _showDemoPanel = !_showDemoPanel),
            child: Row(
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: const Color(0xFF38BDF8).withValues(alpha: 0.22),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFF7DD3FC)),
                  ),
                  child: const Text(
                    'DEMO STUDIO',
                    style: TextStyle(
                      color: Color(0xFF7DD3FC),
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Bảng giả lập cảm biến (Android Emulator)',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                  ),
                ),
                Icon(
                  _showDemoPanel ? Icons.expand_less : Icons.expand_more,
                  color: Colors.white70,
                ),
              ],
            ),
          ),
          if (_showDemoPanel) ...[
            const SizedBox(height: 12),
            // Kịch bản trạng thái cơ thể
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: _bodyStates.entries.map((entry) {
                  final selected = _selectedState == entry.key;
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      avatar: Icon(
                        entry.value.icon,
                        size: 16,
                        color: selected
                            ? Colors.white
                            : const Color(0xFF7DD3FC),
                      ),
                      label: Text('${entry.key} (~${entry.value.baseBpm})'),
                      selected: selected,
                      selectedColor: const Color(0xFF0284C7),
                      backgroundColor: Colors.white.withValues(alpha: 0.12),
                      labelStyle: TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight:
                            selected ? FontWeight.bold : FontWeight.normal,
                      ),
                      onSelected: (val) {
                        if (val) _selectPresetState(entry.key);
                      },
                    ),
                  );
                }).toList(),
              ),
            ),
            const SizedBox(height: 10),

            // Thanh trượt điều chỉnh BPM giả lập theo thời gian thực
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Nhịp tim giả lập: $_simulatedTargetBpm BPM',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                      fontSize: 12.5,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: _getStatusColor(_simulatedTargetBpm)
                        .withValues(alpha: 0.20),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    _getHeartStatus(_simulatedTargetBpm),
                    style: TextStyle(
                      color: _getStatusColor(_simulatedTargetBpm),
                      fontWeight: FontWeight.bold,
                      fontSize: 11,
                    ),
                  ),
                ),
              ],
            ),
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                activeTrackColor: const Color(0xFFFB7185),
                inactiveTrackColor: Colors.white24,
                thumbColor: Colors.white,
                overlayColor: const Color(0xFFFB7185).withValues(alpha: 0.25),
              ),
              child: Slider(
                value: _simulatedTargetBpm.toDouble(),
                min: 45,
                max: 160,
                divisions: 115,
                label: '$_simulatedTargetBpm bpm',
                onChanged: (val) {
                  final nextBpm = val.round();
                  setState(() {
                    _simulatedTargetBpm = nextBpm;
                    if (_isMeasuring && _fingerPlaced) {
                      _currentBpm = nextBpm;
                      _syncPulseAnimationSpeed(nextBpm);
                    }
                  });
                },
              ),
            ),

            // Các tùy chọn tương tác chuột khi demo trên máy ảo
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilterChip(
                  label: const Text(
                    'Nhấn giữ chuột để đo',
                    style: TextStyle(fontSize: 11.5, color: Colors.white),
                  ),
                  selected: _holdToScanMode,
                  selectedColor: const Color(0xFF0284C7),
                  checkmarkColor: Colors.white,
                  backgroundColor: Colors.white.withValues(alpha: 0.10),
                  onSelected: (val) {
                    setState(() => _holdToScanMode = val);
                  },
                ),
                FilterChip(
                  label: const Text(
                    'Giả lập rung tay (Nhiễu)',
                    style: TextStyle(fontSize: 11.5, color: Colors.white),
                  ),
                  selected: _simulateMotionNoise,
                  selectedColor: const Color(0xFFD97706),
                  checkmarkColor: Colors.white,
                  backgroundColor: Colors.white.withValues(alpha: 0.10),
                  onSelected: (val) {
                    setState(() {
                      _simulateMotionNoise = val;
                      _signalQuality = _computeSignalQuality();
                    });
                  },
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _openRealCameraMeasurement() async {
    if (_isMeasuring || _isSaving) return;

    final result = await Navigator.push<RealHeartRateResult>(
      context,
      MaterialPageRoute(
        builder: (_) => const RealHeartRateMeasureScreen(),
      ),
    );

    if (!mounted || result == null) return;

    setState(() {
      _isRealResult = true;
      _resultRecordedAt = DateTime.now();
      _isMeasuring = false;
      _isCompleted = true;
      _fingerPlaced = false;
      _finalBpm = result.bpm;
      _currentBpm = result.bpm;
      _progress = 1.0;
      _elapsedMs = _totalMeasureMs;
      _signalQuality = result.signalQuality;
      _redChannelValue = result.averageBrightness;
      _hrvMs = result.hrvMs;
      _instantPulseIntensity = 0.25;

      for (int i = 0; i < _wavePoints.length; i++) {
        final sourceIndex =
            (i * (result.waveform.length - 1) / (_wavePoints.length - 1))
                .round();
        _wavePoints[i] = result.waveform[sourceIndex];
      }
    });

    _pulseController.stop();
    _pulseController.reset();
  }

  @override
  Widget build(BuildContext context) {
    final displayBpm = _isCompleted
        ? _finalBpm
        : (_isMeasuring && _fingerPlaced ? _currentBpm : 0);

    return AuroraPage(
      title: 'Nhịp tim: Camera / Mô phỏng',
      actions: [
        IconButton(
          tooltip: 'Đo nhịp tim thực tế bằng Camera + Flash',
          onPressed: (_isMeasuring || _isSaving)
              ? null
              : _openRealCameraMeasurement,
          icon: const Icon(
            Icons.camera_alt_outlined,
            color: Color(0xFF6EE7B7),
          ),
        ),
        IconButton(
          tooltip: 'Bảng giả lập Android Studio',
          onPressed: () => setState(() => _showDemoPanel = !_showDemoPanel),
          icon: Icon(
            Icons.tune,
            color: _showDemoPanel ? const Color(0xFF7DD3FC) : Colors.white70,
          ),
        ),
        IconButton(
          tooltip: _flashEnabled ? 'Tắt đèn Flash' : 'Bật đèn Flash',
          onPressed: _isRealResult ? null : () {
            setState(() {
              _flashEnabled = !_flashEnabled;
              _signalQuality = _computeSignalQuality();
              _redChannelValue = _computeIdleRedChannel();
            });
          },
          icon: Icon(
            _flashEnabled ? Icons.flash_on : Icons.flash_off,
            color: _flashEnabled ? const Color(0xFFFDE047) : Colors.white70,
          ),
        ),
      ],
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 1. Cụm Camera sau + Đèn Flash LED + Cảm biến ngón tay trực quan
            Tv1GlassCard(
              padding: const EdgeInsets.all(14),
              child: Text(
                _isRealResult
                    ? 'NGUỒN: CAMERA + FLASH PPG — kết quả ước tính từ điện thoại.'
                    : 'CHẾ ĐỘ MÔ PHỎNG — BPM, HRV và sóng bên dưới là dữ liệu giả lập.',
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
              ),
            ),
            const SizedBox(height: 12),
            if (!_isRealResult) _buildCameraAndFlashModule(),
            const SizedBox(height: 14),

            // 2. Bảng điều khiển Fake Demo cho Android Studio Emulator
            if (!_isRealResult) _buildEmulatorDemoControlPanel(),
            const SizedBox(height: 18),

            // 3. Vòng cảm biến quang học & Nhịp đập trái tim
            Center(
              child: GestureDetector(
                onTap: _isRealResult || _holdToScanMode
                    ? null
                    : (_isMeasuring
                        ? _toggleVirtualFinger
                        : () => _startMeasurement(autoPlaceFinger: true)),
                onTapDown: !_isRealResult && _holdToScanMode
                    ? (_) {
                        if (!_isMeasuring) {
                          _startMeasurement(autoPlaceFinger: true);
                        } else {
                          setState(() {
                            _fingerPlaced = true;
                            _signalQuality = _computeSignalQuality();
                          });
                        }
                      }
                    : null,
                onTapUp: !_isRealResult && _holdToScanMode
                    ? (_) {
                        if (_isMeasuring) {
                          setState(() {
                            _fingerPlaced = false;
                            _signalQuality = 0;
                          });
                        }
                      }
                    : null,
                onTapCancel: !_isRealResult && _holdToScanMode
                    ? () {
                        if (_isMeasuring) {
                          setState(() {
                            _fingerPlaced = false;
                            _signalQuality = 0;
                          });
                        }
                      }
                    : null,
                child: AnimatedBuilder(
                  animation: _pulseController,
                  builder: (context, _) {
                    final scale = (_isMeasuring && _fingerPlaced)
                        ? 1.0 + (_pulseController.value * 0.06)
                        : 1.0;
                    return Transform.scale(
                      scale: scale,
                      child: SizedBox(
                        width: 226,
                        height: 226,
                        child: CustomPaint(
                          painter: _PpgRingPainter(
                            progress: _isCompleted ? 1.0 : _progress,
                            isMeasuring: _isMeasuring && _fingerPlaced,
                            flashEnabled: _flashEnabled,
                          ),
                          child: Center(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  _isMeasuring && !_fingerPlaced
                                      ? Icons.fingerprint
                                      : Icons.favorite,
                                  size: 44,
                                  color: (_isMeasuring && _fingerPlaced) ||
                                          _isCompleted
                                      ? const Color(0xFFFB7185)
                                      : const Color(0xFF7DD3FC),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  displayBpm > 0 ? '$displayBpm' : '--',
                                  style: const TextStyle(
                                    fontSize: 44,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.white,
                                    height: 1.0,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                const Text(
                                  'BPM (Nhịp/phút)',
                                  style: TextStyle(
                                    color: Color(0xFF7DD3FC),
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.16),
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                  child: Text(
                                    _isMeasuring
                                        ? (_fingerPlaced
                                            ? 'Đang đo ${(100 * _progress).toInt()}%...'
                                            : 'Tạm dừng (Đặt lại tay)')
                                        : (_isCompleted
                                            ? _getHeartStatus(_finalBpm)
                                            : (_holdToScanMode
                                                ? 'Nhấn giữ chuột để đo'
                                                : 'Chạm để bắt đầu đo')),
                                    style: TextStyle(
                                      color: _isCompleted
                                          ? _getStatusColor(_finalBpm)
                                          : (_isMeasuring && !_fingerPlaced
                                              ? const Color(0xFFFDE047)
                                              : Colors.white),
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
            const SizedBox(height: 18),

            // 4. Khung đồ thị sóng mạch quang học PPG trực tiếp
            Tv1GlassCard(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.monitor_heart_outlined,
                            color: Color(0xFFFB7185),
                            size: 18,
                          ),
                          SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              'Sóng mạch quang học (PPG)',
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ],
                      ),
                      Text(
                        '${_isRealResult ? 'Camera' : 'Giả lập'}: $_signalQuality% • HRV ${_isRealResult ? 'ước tính' : 'giả lập'}: $_hrvMs ms',
                        style: TextStyle(
                          color: _signalQuality >= 75
                              ? const Color(0xFF6EE7B7)
                              : const Color(0xFFFBBF24),
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  if (_simulateMotionNoise && _isMeasuring) ...[
                    const SizedBox(height: 6),
                    const Text(
                      '⚠️ Phát hiện nhiễu rung tay (Motion Artifact) — vui lòng giữ yên đầu ngón tay.',
                      style: TextStyle(
                        color: Color(0xFFFDE047),
                        fontSize: 11,
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 82,
                    child: CustomPaint(
                      painter: _PpgWaveformPainter(
                        points: _wavePoints,
                        isActive:
                            (_isMeasuring && _fingerPlaced) || _isCompleted,
                        isLowSignal: _isRealResult
                            ? _signalQuality < 20
                            : !_flashEnabled || _simulateMotionNoise,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // 5. Nút điều khiển Đo / Lưu kết quả
            if (!_isCompleted)
              FilledButton.icon(
                onPressed: _isMeasuring
                    ? _stopMeasurementEarly
                    : () => _startMeasurement(autoPlaceFinger: true),
                style: Tv1GlassTheme.primaryButtonStyle(
                  backgroundColor: _isMeasuring
                      ? const Color(0xFFE11D48)
                      : const Color(0xFF0284C7),
                ).copyWith(
                  padding: const WidgetStatePropertyAll(
                    EdgeInsets.symmetric(vertical: 16),
                  ),
                ),
                icon: Icon(
                  _isMeasuring ? Icons.stop_circle_outlined : Icons.fingerprint,
                ),
                label: Text(
                  _isMeasuring
                      ? 'Hủy lần đo'
                      : 'Đặt ngón tay ảo & Bắt đầu đo (8 giây)',
                ),
              )
            else ...[
              Tv1GlassCard(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    Icon(
                      Icons.verified_outlined,
                      color: _getStatusColor(_finalBpm),
                      size: 28,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${_isRealResult ? 'Kết quả camera' : 'Kết quả mô phỏng'}: $_finalBpm bpm',
                            style: TextStyle(
                              color: _getStatusColor(_finalBpm),
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _isRealResult
                                ? 'Ước tính từ camera, không phải kết luận chẩn đoán.'
                                : 'Dữ liệu giả lập để minh họa, không đánh giá sức khỏe.',
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _isSaving
                          ? null
                          : () => _startMeasurement(autoPlaceFinger: true),
                      style: Tv1GlassTheme.secondaryButtonStyle().copyWith(
                        padding: const WidgetStatePropertyAll(
                          EdgeInsets.symmetric(vertical: 14),
                        ),
                      ),
                      icon: const Icon(Icons.refresh),
                      label: const Text('Chạy lại mô phỏng'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: FilledButton.icon(
                      onPressed: _isSaving ? null : _saveMeasuredResult,
                      style: Tv1GlassTheme.primaryButtonStyle().copyWith(
                        padding: const WidgetStatePropertyAll(
                          EdgeInsets.symmetric(vertical: 14),
                        ),
                      ),
                      icon: const Icon(Icons.check_circle_outline),
                      label: Text(
                        widget.returnValueOnly
                            ? 'Dùng ${_isRealResult ? 'camera' : 'mô phỏng'} ($_finalBpm bpm)'
                            : 'Lưu ${_isRealResult ? 'camera' : 'mô phỏng'} ($_finalBpm bpm)',
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Vẽ mô phỏng Ống kính Camera thu tín hiệu quang học mao mạch đầu ngón tay.
/// - Khi chưa đặt ngón tay: hiển thị thấu kính tối và khung ngắm quang học.
/// - Khi đặt ngón tay + Bật Flash: hiển thị mô mao mạch đỏ tươi nhấp nháy theo từng nhịp bơm máu.
/// - Khi đặt ngón tay + Tắt Flash: hiển thị mô tối thiếu sáng.
class _CameraCapillaryLensPainter extends CustomPainter {
  final bool fingerPlaced;
  final bool flashEnabled;
  final double pulseIntensity;
  final bool isMeasuring;

  _CameraCapillaryLensPainter({
    required this.fingerPlaced,
    required this.flashEnabled,
    required this.pulseIntensity,
    required this.isMeasuring,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final outerRadius = size.width / 2;
    final lensRadius = outerRadius - 5;

    // Vành kim loại ống kính Camera
    final rimPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFF64748B), Color(0xFF1E293B), Color(0xFF475569)],
      ).createShader(Rect.fromCircle(center: center, radius: outerRadius));
    canvas.drawCircle(center, outerRadius, rimPaint);

    final lensRect = Rect.fromCircle(center: center, radius: lensRadius);
    canvas.save();
    canvas.clipPath(Path()..addOval(lensRect));

    if (!fingerPlaced) {
      // Khung ngắm Camera khi chưa có ngón tay che lên
      final bgPaint = Paint()
        ..shader = RadialGradient(
          colors: [
            flashEnabled ? const Color(0xFF334155) : const Color(0xFF0F172A),
            const Color(0xFF020617),
          ],
        ).createShader(lensRect);
      canvas.drawCircle(center, lensRadius, bgPaint);

      // Vòng phản xạ thấu kính & dấu cộng tâm ngắm
      final reticlePaint = Paint()
        ..color = Colors.white.withValues(alpha: 0.25)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0;
      canvas.drawCircle(center, lensRadius * 0.55, reticlePaint);
      canvas.drawLine(
        Offset(center.dx - 12, center.dy),
        Offset(center.dx + 12, center.dy),
        reticlePaint,
      );
      canvas.drawLine(
        Offset(center.dx, center.dy - 12),
        Offset(center.dx, center.dy + 12),
        reticlePaint,
      );
    } else if (flashEnabled) {
      // Ngón tay che kín Camera + Đèn Flash chiếu xuyên qua mao mạch máu (Đỏ rực nhấp nháy)
      final glow = pulseIntensity.clamp(0.0, 1.0);
      final coreColor = Color.lerp(
        const Color(0xFFDC2626),
        const Color(0xFFFF4D6D),
        glow,
      )!;
      final edgeColor = Color.lerp(
        const Color(0xFF7F1D1D),
        const Color(0xFFBE123C),
        glow,
      )!;

      final tissuePaint = Paint()
        ..shader = RadialGradient(
          center: const Alignment(0.25, -0.1),
          radius: 0.9,
          colors: [
            Color.lerp(const Color(0xFFFF8FA3), Colors.white, glow * 0.35)!,
            coreColor,
            edgeColor,
          ],
          stops: const [0.0, 0.52, 1.0],
        ).createShader(lensRect);
      canvas.drawCircle(center, lensRadius, tissuePaint);

      // Các đường vân ngón tay / vi mạch mờ bên trong ống kính
      final ridgePaint = Paint()
        ..color = const Color(0xFF450A0A).withValues(alpha: 0.22)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.3;
      for (int i = 1; i <= 4; i++) {
        canvas.drawArc(
          Rect.fromCircle(
            center: Offset(center.dx - 4, center.dy + 10),
            radius: i * 9.5,
          ),
          -math.pi * 0.85,
          math.pi * 0.7,
          false,
          ridgePaint,
        );
      }
    } else {
      // Ngón tay che kín Camera NHƯNG tắt đèn Flash -> Tối sẫm thiếu sáng
      final darkTissuePaint = Paint()
        ..shader = const RadialGradient(
          colors: [Color(0xFF3F1D24), Color(0xFF1A0B0E)],
        ).createShader(lensRect);
      canvas.drawCircle(center, lensRadius, darkTissuePaint);

      final ridgePaint = Paint()
        ..color = Colors.white.withValues(alpha: 0.10)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1;
      for (int i = 1; i <= 3; i++) {
        canvas.drawArc(
          Rect.fromCircle(
            center: Offset(center.dx, center.dy + 8),
            radius: i * 10.0,
          ),
          -math.pi * 0.8,
          math.pi * 0.6,
          false,
          ridgePaint,
        );
      }
    }

    // Nhãn trạng thái nhỏ trong ống kính
    final statusText = !fingerPlaced
        ? 'ĐẶT TAY'
        : (flashEnabled ? (isMeasuring ? 'REC ●' : 'PPG OK') : 'TỐI!');
    final tp = TextPainter(
      text: TextSpan(
        text: statusText,
        style: TextStyle(
          color: Colors.white.withValues(alpha: 0.92),
          fontSize: 9.5,
          fontWeight: FontWeight.w800,
          shadows: const [Shadow(color: Colors.black87, blurRadius: 4)],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(
      canvas,
      Offset(center.dx - tp.width / 2, center.dy + lensRadius * 0.42),
    );

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _CameraCapillaryLensPainter oldDelegate) {
    return oldDelegate.fingerPlaced != fingerPlaced ||
        oldDelegate.flashEnabled != flashEnabled ||
        oldDelegate.pulseIntensity != pulseIntensity ||
        oldDelegate.isMeasuring != isMeasuring;
  }
}

class _PpgRingPainter extends CustomPainter {
  final double progress;
  final bool isMeasuring;
  final bool flashEnabled;

  _PpgRingPainter({
    required this.progress,
    required this.isMeasuring,
    required this.flashEnabled,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.width / 2) - 14;

    // Quầng sáng đỏ hồng mô phỏng đèn Flash chiếu qua mao mạch ngón tay
    if (flashEnabled && isMeasuring) {
      final glowPaint = Paint()
        ..shader = RadialGradient(
          colors: [
            const Color(0xFFFB7185).withValues(alpha: 0.40),
            const Color(0xFFE11D48).withValues(alpha: 0.14),
            Colors.transparent,
          ],
        ).createShader(Rect.fromCircle(center: center, radius: radius + 12));
      canvas.drawCircle(center, radius + 12, glowPaint);
    }

    final bgRing = Paint()
      ..color = Colors.white.withValues(alpha: 0.16)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 10;
    canvas.drawCircle(center, radius, bgRing);

    if (progress > 0) {
      final arcPaint = Paint()
        ..shader = const SweepGradient(
          colors: [
            Color(0xFF38BDF8),
            Color(0xFFFB7185),
            Color(0xFFF43F5E),
            Color(0xFF38BDF8),
          ],
        ).createShader(Rect.fromCircle(center: center, radius: radius))
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 10;

      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        -math.pi / 2,
        2 * math.pi * progress,
        false,
        arcPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _PpgRingPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.isMeasuring != isMeasuring ||
        oldDelegate.flashEnabled != flashEnabled;
  }
}

class _PpgWaveformPainter extends CustomPainter {
  final List<double> points;
  final bool isActive;
  final bool isLowSignal;

  _PpgWaveformPainter({
    required this.points,
    required this.isActive,
    this.isLowSignal = false,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.12)
      ..strokeWidth = 0.8;

    for (int i = 1; i <= 3; i++) {
      final y = (size.height / 4) * i;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    if (points.isEmpty) return;

    final path = Path();
    final midY = size.height * 0.58;
    final amp = size.height * 0.36;

    for (int i = 0; i < points.length; i++) {
      final x = (i / (points.length - 1)) * size.width;
      final y = isActive ? (midY - points[i] * amp) : midY;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }

    final activeColor =
        isLowSignal ? const Color(0xFFFBBF24) : const Color(0xFFFB7185);

    final wavePaint = Paint()
      ..color = isActive ? activeColor : Colors.white38
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    canvas.drawPath(path, wavePaint);
  }

  @override
  bool shouldRepaint(covariant _PpgWaveformPainter oldDelegate) => true;
}