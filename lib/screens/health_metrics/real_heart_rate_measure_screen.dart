import 'dart:async';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';

import '../../widgets/aurora_page.dart';
import '../../widgets/tv1_glass_widgets.dart';

/// Kết quả đo PPG thu trực tiếp từ Camera + Flash của điện thoại.
class RealHeartRateResult {
  final int bpm;
  final int signalQuality;
  final int averageBrightness;
  final int hrvMs;
  final List<double> waveform;

  const RealHeartRateResult({
    required this.bpm,
    required this.signalQuality,
    required this.averageBrightness,
    required this.hrvMs,
    required this.waveform,
  });
}

/// Peak intervals remain in acquisition order for RMSSD.
class CameraBeatTracker {
  final List<int> _intervals = [];
  int? _lastPeakMs;
  List<int> get intervals => List<int>.unmodifiable(_intervals);

  void reset() {
    _intervals.clear();
    _lastPeakMs = null;
  }

  bool isFresh(int nowMs) => _lastPeakMs != null &&
      nowMs >= _lastPeakMs! && nowMs - _lastPeakMs! <= 1500;

  bool registerPeak(int nowMs) {
    final previous = _lastPeakMs;
    if (previous == null) {
      _lastPeakMs = nowMs;
      return false;
    }
    final interval = nowMs - previous;
    // Ignore duplicate peaks without moving the anchor.
    if (interval < 350) return false;
    // Re-anchor after a gap: otherwise all later peaks stay too far away.
    if (interval > 1500) {
      reset();
      _lastPeakMs = nowMs;
      return false;
    }
    if (_intervals.length >= 2) {
      final sorted = List<int>.from(_intervals)..sort();
      final median = sorted[sorted.length ~/ 2];
      if ((interval - median).abs() / median > 0.30) {
        // Break the segment rather than bridging over a rejected interval.
        reset();
        _lastPeakMs = nowMs;
        return false;
      }
    }
    _lastPeakMs = nowMs;
    _intervals.add(interval);
    if (_intervals.length > 12) _intervals.removeAt(0);
    return true;
  }

  static double rmssd(List<int> chronologicalIntervals) {
    if (chronologicalIntervals.length < 2) {
      throw ArgumentError('At least two intervals are required.');
    }
    double sum = 0;
    for (int i = 1; i < chronologicalIntervals.length; i++) {
      final difference = chronologicalIntervals[i] - chronologicalIntervals[i - 1];
      sum += difference * difference;
    }
    return math.sqrt(sum / (chronologicalIntervals.length - 1));
  }
}

class RealHeartRateMeasureScreen extends StatefulWidget {
  const RealHeartRateMeasureScreen({super.key});

  @override
  State<RealHeartRateMeasureScreen> createState() =>
      _RealHeartRateMeasureScreenState();
}

class _RealHeartRateMeasureScreenState
    extends State<RealHeartRateMeasureScreen> {
  static const int _measureSeconds = 15;

  CameraController? _camera;
  Timer? _timer;

  bool _starting = false;
  bool _measuring = false;
  bool _fingerSignalAvailable = false;

  int _elapsedSeconds = 0;
  int _signalQuality = 0;
  int _averageBrightness = 0;
  int? _currentBpm;

  String _message =
      'Đặt nhẹ đầu ngón tay lên Camera sau và đèn Flash.';

  final List<double> _brightnessSamples = [];
  final List<double> _filteredSamples = [];
  final CameraBeatTracker _beats = CameraBeatTracker();
  final Stopwatch _signalClock = Stopwatch();
  List<int> get _beatIntervals => _beats.intervals;
  final List<double> _recentSignal = [];

  DateTime? _lastUiUpdate;

  bool get _cameraReady =>
      _camera != null && _camera!.value.isInitialized;

  @override
  void dispose() {
    _timer?.cancel();
    _turnOffAndDisposeCamera();
    super.dispose();
  }

  Future<void> _startMeasurement() async {
    if (_starting || _measuring) return;

    setState(() {
      _starting = true;
      _elapsedSeconds = 0;
      _signalQuality = 0;
      _averageBrightness = 0;
      _currentBpm = null;
      _fingerSignalAvailable = false;
      _message = 'Đang khởi tạo Camera...';
    });

    _resetSignal();
    _signalClock..reset()..start();

    try {
      final cameras = await availableCameras();

      if (cameras.isEmpty) {
        throw Exception('Thiết bị không có Camera.');
      }

      final backCamera = cameras.firstWhere(
        (camera) => camera.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );

      final controller = CameraController(
        backCamera,
        ResolutionPreset.low,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.yuv420,
      );

      _camera = controller;

      await controller.initialize();
      await controller.setFlashMode(FlashMode.torch);

      if (!mounted) {
        await _turnOffAndDisposeCamera();
        return;
      }

      setState(() {
        _starting = false;
        _measuring = true;
        _message =
            'Đang đo. Giữ ngón tay cố định trên Camera và Flash.';
      });

      await controller.startImageStream(_processCameraFrame);

      _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!mounted || !_measuring) {
          timer.cancel();
          return;
        }

        setState(() {
          _elapsedSeconds++;
        });

        if (_elapsedSeconds >= _measureSeconds) {
          timer.cancel();
          _finishMeasurement();
        }
      });
    } catch (error) {
      await _turnOffAndDisposeCamera();

      if (!mounted) return;

      setState(() {
        _starting = false;
        _measuring = false;
        _message = 'Không thể mở Camera hoặc Flash: $error';
      });
    }
  }

  void _processCameraFrame(CameraImage image) {
    if (!_measuring || image.planes.isEmpty) return;

    // Lấy độ sáng trung bình vùng trung tâm của mặt phẳng Y (YUV420).
    final plane = image.planes.first;
    final bytes = plane.bytes;
    final rowStride = plane.bytesPerRow;
    final pixelStride = plane.bytesPerPixel ?? 1;
    final width = image.width;
    final height = image.height;

    final left = (width * 0.25).round();
    final right = (width * 0.75).round();
    final top = (height * 0.25).round();
    final bottom = (height * 0.75).round();

    double total = 0;
    int count = 0;
    for (int y = top; y < bottom; y += 4) {
      for (int x = left; x < right; x += 4) {
        final index = y * rowStride + x * pixelStride;
        if (index < 0 || index >= bytes.length) continue;
        total += bytes[index];
        count++;
      }
    }
    if (count == 0) return;

    final brightness = total / count;
    _averageBrightness = brightness.round();

    // Ngưỡng này chỉ loại vùng quá tối/sáng; không khẳng định đã nhận diện ngón tay.
    if (brightness < 18 || brightness > 245) {
      _fingerSignalAvailable = false;
      _signalQuality = 0;
      _resetSignal();
      _currentBpm = null;
      _updateUiThrottled();
      return;
    }

    _fingerSignalAvailable = true;
    _brightnessSamples.add(brightness);
    if (_brightnessSamples.length > 75) {
      _brightnessSamples.removeAt(0);
    }
    if (_brightnessSamples.length < 25) {
      _updateUiThrottled();
      return;
    }

    // Khử thành phần DC bằng trung bình trượt, sau đó làm mượt nhẹ để giảm nhiễu.
    final baseline = _brightnessSamples.reduce((a, b) => a + b) /
        _brightnessSamples.length;
    final detrended = brightness - baseline;
    _filteredSamples.add(detrended);
    if (_filteredSamples.length > 180) {
      _filteredSamples.removeAt(0);
    }
    if (_filteredSamples.length < 5) {
      _updateUiThrottled();
      return;
    }

    final n = _filteredSamples.length;
    final smooth = (_filteredSamples[n - 1] +
            2 * _filteredSamples[n - 2] +
            _filteredSamples[n - 3]) /
        4.0;
    _recentSignal.add(smooth);
    if (_recentSignal.length > 150) {
      _recentSignal.removeAt(0);
    }
    if (_recentSignal.length < 12) {
      _updateUiThrottled();
      return;
    }

    final recent = _recentSignal;
    final mean = recent.reduce((a, b) => a + b) / recent.length;
    double variance = 0;
    double minValue = double.infinity;
    double maxValue = -double.infinity;
    for (final value in recent) {
      final d = value - mean;
      variance += d * d;
      if (value < minValue) minValue = value;
      if (value > maxValue) maxValue = value;
    }
    final deviation = math.sqrt(variance / recent.length);
    final amplitude = maxValue - minValue;

    // Chất lượng dựa trên biên độ có thể quan sát và độ nhất quán nhịp.
    final intervalQuality = _calculateIntervalConsistency();
    final amplitudeQuality = (amplitude * 18).round().clamp(0, 55);
    _signalQuality = (amplitudeQuality * 0.55 + intervalQuality * 0.45)
        .round()
        .clamp(0, 100);

    // Đỉnh cục bộ với ngưỡng thích nghi; tránh đếm lại cùng một đỉnh.
    final length = recent.length;
    final previous = recent[length - 3];
    final peak = recent[length - 2];
    final next = recent[length - 1];
    final threshold = math.max(0.12, deviation * 0.45);
    final isPeak = previous < peak && peak >= next && peak > mean + threshold;

    if (isPeak && deviation > 0.08 && amplitude > 0.25) {
      _registerPeak();
    }
    _updateUiThrottled();
  }

  int _calculateIntervalConsistency() {
    if (_beatIntervals.length < 3) return 0;
    final sorted = List<int>.from(_beatIntervals)..sort();
    final median = sorted[sorted.length ~/ 2].toDouble();
    if (median <= 0) return 0;
    final deviations = sorted.map((v) => (v - median).abs()).toList()..sort();
    final mad = deviations[deviations.length ~/ 2];
    final relativeError = mad / median;
    return ((1 - relativeError * 3).clamp(0.0, 1.0) * 100).round();
  }

  void _registerPeak() {
    if (!_beats.registerPeak(_signalClock.elapsedMilliseconds)) {
      if (_beatIntervals.isEmpty) _currentBpm = null;
      return;
    }
    final accepted = List<int>.from(_beatIntervals)..sort();
    final medianInterval = accepted[accepted.length ~/ 2];
    final bpm = (60000 / medianInterval).round();
    if (bpm >= 40 && bpm <= 180) _currentBpm = bpm;
  }

  void _updateUiThrottled() {
    if (!mounted) return;

    final now = DateTime.now();

    if (_lastUiUpdate != null &&
        now.difference(_lastUiUpdate!).inMilliseconds < 250) {
      return;
    }

    _lastUiUpdate = now;

    setState(() {
      if (!_fingerSignalAvailable) {
        _message =
            'Chưa nhận được tín hiệu phù hợp. Kiểm tra vị trí ngón tay.';
      } else if (_currentBpm == null) {
        _message = 'Đang thu thập và phân tích tín hiệu PPG...';
      } else {
        _message = 'Đã phát hiện tín hiệu mạch. Đang tiếp tục đo...';
      }
    });
  }

  Future<void> _finishMeasurement() async {
    if (!_measuring) return;

    _timer?.cancel();
    _measuring = false; // Freeze samples before any asynchronous cleanup.

    final chronologicalIntervals = List<int>.from(_beatIntervals);
    final intervals = List<int>.from(chronologicalIntervals)..sort();

    if (intervals.length < 5 || _signalQuality < 20 ||
        !_fingerSignalAvailable || !_beats.isFresh(_signalClock.elapsedMilliseconds)) {
      await _turnOffAndDisposeCamera();

      if (!mounted) return;

      setState(() {
        _measuring = false;
        _starting = false;
        _message =
            'Tín hiệu chưa đủ ổn định để tính BPM. Vui lòng đo lại.';
      });
      return;
    }

    // Dùng trung vị để giảm ảnh hưởng của một vài nhịp bắt sai.
    final medianInterval = intervals[intervals.length ~/ 2];
    final bpm = (60000 / medianInterval).round();

    // Không trả kết quả nếu các khoảng nhịp còn dao động quá lớn.
    final deviations = intervals
        .map((value) => (value - medianInterval).abs())
        .toList()
      ..sort();
    final medianAbsoluteDeviation = deviations[deviations.length ~/ 2];
    final relativeJitter = medianAbsoluteDeviation / medianInterval;

    if (bpm < 40 || bpm > 180 || relativeJitter > 0.18) {
      await _turnOffAndDisposeCamera();

      if (!mounted) return;

      setState(() {
        _measuring = false;
        _message = 'Kết quả không hợp lệ. Vui lòng đo lại.';
      });
      return;
    }

    // RMSSD ước tính từ các khoảng nhịp liên tiếp; với camera điện thoại
    // chỉ nên xem là chỉ số tham khảo, không phải HRV y khoa.
    final hrv = CameraBeatTracker.rmssd(chronologicalIntervals).round();

    final waveform = _buildNormalizedWaveform();

    final result = RealHeartRateResult(
      bpm: bpm,
      signalQuality: _signalQuality,
      averageBrightness: _averageBrightness,
      hrvMs: hrv,
      waveform: waveform,
    );

    await _turnOffAndDisposeCamera();

    if (!mounted) return;

    Navigator.pop(context, result);
  }

  List<double> _buildNormalizedWaveform() {
    if (_filteredSamples.isEmpty) {
      return List<double>.filled(90, 0);
    }

    final mean = _filteredSamples.reduce((a, b) => a + b) /
        _filteredSamples.length;

    double maxAbs = 0;
    for (final value in _filteredSamples) {
      final difference = (value - mean).abs();
      if (difference > maxAbs) maxAbs = difference;
    }

    if (maxAbs == 0) {
      return List<double>.filled(90, 0);
    }

    return _filteredSamples.map((value) {
      return ((value - mean) / maxAbs).clamp(-1.0, 1.0).toDouble();
    }).toList();
  }

  Future<void> _cancelMeasurement() async {
    _measuring = false;
    _timer?.cancel();
    await _turnOffAndDisposeCamera();

    if (!mounted) return;

    setState(() {
      _starting = false;
      _measuring = false;
      _elapsedSeconds = 0;
      _currentBpm = null;
      _signalQuality = 0;
      _fingerSignalAvailable = false;
      _message = 'Đã hủy phép đo.';
    });
  }

  Future<void> _turnOffAndDisposeCamera() async {
    final controller = _camera;
    _camera = null;
    _signalClock.stop();

    if (controller == null) return;

    try {
      if (controller.value.isInitialized) {
        if (controller.value.isStreamingImages) {
          await controller.stopImageStream();
        }

        await controller.setFlashMode(FlashMode.off);
      }
    } catch (_) {
      // Camera có thể đã bị hệ điều hành ngắt.
    }

    await controller.dispose();
  }

  void _resetSignal() {
    _brightnessSamples.clear();
    _filteredSamples.clear();
    _beats.reset();
    _recentSignal.clear();
    _lastUiUpdate = null;
  }

  @override
  Widget build(BuildContext context) {
    final progress =
        (_elapsedSeconds / _measureSeconds).clamp(0.0, 1.0).toDouble();
    const auroraCyan = Color(0xFF7DD3FC);
    const auroraMint = Color(0xFF6EE7B7);
    const auroraRed = Color(0xFFFF8A9A);

    return AuroraPage(
      title: 'Đo nhịp tim thực tế',
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Tv1GlassCard(
              padding: const EdgeInsets.all(16),
              borderRadius: BorderRadius.circular(18),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: auroraCyan.withValues(alpha: 0.16),
                      border: Border.all(
                        color: auroraCyan.withValues(alpha: 0.45),
                      ),
                    ),
                    child: const Icon(
                      Icons.camera_alt_rounded,
                      color: auroraCyan,
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'ĐO THỰC TẾ BẰNG CAMERA + FLASH',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 0.35,
                          ),
                        ),
                        SizedBox(height: 5),
                        Text(
                          'Dữ liệu được lấy trực tiếp từ Camera điện thoại.',
                          style: TextStyle(
                            color: Color(0xFFE0F2FE),
                            fontSize: 12,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Tv1GlassCard(
              padding: const EdgeInsets.all(10),
              borderRadius: BorderRadius.circular(20),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: AspectRatio(
                  aspectRatio: _cameraReady ? _camera!.value.aspectRatio : 1.45,
                  child: _cameraReady
                      ? CameraPreview(_camera!)
                      : Container(
                          color: const Color(0xFF1E1B4B).withValues(alpha: 0.72),
                          child: const Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.camera_alt_outlined,
                                color: auroraCyan,
                                size: 54,
                              ),
                              SizedBox(height: 10),
                              Text(
                                'Camera sau điện thoại',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              SizedBox(height: 5),
                              Text(
                                'Hình ảnh Camera sẽ xuất hiện tại đây',
                                style: TextStyle(
                                  color: Color(0xFFCBD5E1),
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                        ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Tv1GlassCard(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: const [
                      Icon(Icons.info_outline_rounded,
                          color: auroraCyan, size: 20),
                      SizedBox(width: 8),
                      Text(
                        'HƯỚNG DẪN ĐO',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _instructionRow('1',
                      'Đặt nhẹ đầu ngón tay lên Camera sau và Flash.'),
                  _instructionRow('2', 'Che vùng Camera bằng đầu ngón tay.'),
                  _instructionRow('3', 'Giữ yên tay trong suốt quá trình đo.'),
                  _instructionRow('4',
                      'Không ấn quá mạnh và dừng đo nếu điện thoại nóng.'),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Tv1GlassCard(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 22),
              borderRadius: BorderRadius.circular(22),
              child: Column(
                children: [
                  Container(
                    width: 58,
                    height: 58,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: auroraRed.withValues(alpha: 0.14),
                      border: Border.all(
                        color: auroraRed.withValues(alpha: 0.45),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: auroraRed.withValues(alpha: 0.18),
                          blurRadius: 20,
                        ),
                      ],
                    ),
                    child: const Icon(
                      Icons.favorite_rounded,
                      color: auroraRed,
                      size: 30,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    _currentBpm?.toString() ?? '--',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 54,
                      height: 1.1,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'BPM - Nhịp tim/phút',
                    style: TextStyle(
                      color: Color(0xFFE0F2FE),
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.09),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.16),
                      ),
                    ),
                    child: Text(
                      _message,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        height: 1.45,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Tv1GlassCard(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'TIẾN TRÌNH ĐO',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 12,
                          letterSpacing: 0.4,
                        ),
                      ),
                      Text(
                        '${_elapsedSeconds}s / ${_measureSeconds}s',
                        style: const TextStyle(
                          color: auroraCyan,
                          fontWeight: FontWeight.w600,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: LinearProgressIndicator(
                      value: progress,
                      minHeight: 9,
                      backgroundColor: Colors.white.withValues(alpha: 0.16),
                      valueColor:
                          const AlwaysStoppedAnimation<Color>(auroraMint),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      const Icon(Icons.graphic_eq_rounded,
                          color: auroraMint, size: 19),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'Chất lượng tín hiệu',
                          style: TextStyle(
                            color: Color(0xFFE0F2FE),
                            fontSize: 12,
                          ),
                        ),
                      ),
                      Text(
                        '$_signalQuality%',
                        style: const TextStyle(
                          color: auroraMint,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            if (!_measuring)
              FilledButton.icon(
                onPressed: _starting ? null : _startMeasurement,
                icon: _starting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.play_arrow_rounded),
                label: Text(
                  _starting ? 'Đang khởi tạo...' : 'Bắt đầu đo thực tế',
                ),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                  backgroundColor: const Color(0xFF0284C7),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(
                      color: auroraCyan.withValues(alpha: 0.55),
                    ),
                  ),
                ),
              )
            else
              FilledButton.icon(
                onPressed: _cancelMeasurement,
                icon: const Icon(Icons.stop_rounded),
                label: const Text('Hủy phép đo'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                  backgroundColor: const Color(0xFFBE3854),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(
                      color: auroraRed.withValues(alpha: 0.6),
                    ),
                  ),
                ),
              ),
            const SizedBox(height: 12),
            const Text(
              'Kết quả mang tính tham khảo, không thay thế thiết bị y tế chuyên dụng.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Color(0xFFDBEAFE),
                fontSize: 10,
                height: 1.4,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _instructionRow(String number, String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 23,
            height: 23,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: const Color(0xFF7DD3FC).withValues(alpha: 0.17),
              border: Border.all(
                color: const Color(0xFF7DD3FC).withValues(alpha: 0.45),
              ),
            ),
            child: Text(
              number,
              style: const TextStyle(
                color: Color(0xFF7DD3FC),
                fontSize: 11,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                color: Color(0xFFE0F2FE),
                fontSize: 12,
                height: 1.45,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
