import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';

import '../../controllers/nutrition_controller.dart';
import '../../models/food.dart';
import '../../services/auth_service.dart';
import '../../services/nutrition_ai_parser.dart';
import '../../widgets/aurora_page.dart';
import '../../widgets/tv1_glass_widgets.dart';

class FoodImageAnalysisScreen extends StatefulWidget {
  const FoodImageAnalysisScreen({super.key});

  @override
  State<FoodImageAnalysisScreen> createState() =>
      _FoodImageAnalysisScreenState();
}

class _FoodImageAnalysisScreenState
    extends State<FoodImageAnalysisScreen> {
  // Android Emulator: 10.0.2.2.
  // Chrome: chạy với --dart-define=API_BASE_URL=http://127.0.0.1:3000.
  static const String _configuredApiBaseUrl =
      String.fromEnvironment('API_BASE_URL');

  String get _apiBaseUrl {
    if (_configuredApiBaseUrl.isNotEmpty) {
      return _configuredApiBaseUrl;
    }

    // Chrome gọi Backend cùng máy qua loopback;
    // Android Emulator dùng 10.0.2.2.
    return kIsWeb
        ? 'http://127.0.0.1:3000'
        : 'http://10.0.2.2:3000';
  }

  final NutritionAiParser _aiParser = const NutritionAiParser();

  final ImagePicker _picker = ImagePicker();

  final NutritionController controller = NutritionController();

  XFile? _image;
  Uint8List? _imageBytes;

  List<Food> _recognizedFoods = [];

  String _note = '';

  bool _loading = false;
  bool _saving = false;

  String? _error;

  String _selectedMealType = 'Bữa trưa';

  final List<String> _mealTypes = [
    'Bữa sáng',
    'Bữa trưa',
    'Bữa tối',
    'Bữa phụ',
  ];

  Future<void> _pickImage(ImageSource source) async {
    if (_loading || _saving) return;

    try {
      final image = await _picker.pickImage(
        source: source,
        imageQuality: 85,
        maxWidth: 1600,
        maxHeight: 1600,
      );

      if (image == null || !mounted) return;

      final bytes = await image.readAsBytes();

      if (bytes.isEmpty) {
        throw StateError('Ảnh được chọn không có dữ liệu.');
      }

      setState(() {
        _image = image;
        _imageBytes = bytes;
        _recognizedFoods = [];
        _note = '';
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _error = 'Không thể mở ảnh: ${errorText(e)}';
      });
    }
  }

  Future<void> _analyzeImage() async {
    final bytes = _imageBytes;
    final image = _image;

    if (bytes == null || image == null || _loading || _saving) {
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
      _recognizedFoods = [];
      _note = '';
    });

    try {
      final request = http.MultipartRequest(
        'POST',
        Uri.parse('$_apiBaseUrl/analyze-food'),
      );

      request.files.add(
        http.MultipartFile.fromBytes(
          'image',
          bytes,
          filename: image.name,
        ),
      );

      final streamed = await request.send().timeout(
        const Duration(seconds: 120),
      );

      final response = await http.Response.fromStream(streamed);

      dynamic decoded;

      try {
        decoded = jsonDecode(response.body);
      } on FormatException {
        throw const FormatException(
          'Máy chủ trả về JSON không hợp lệ.',
        );
      }

      if (response.statusCode < 200 || response.statusCode >= 300) {
        final message = decoded is Map
            ? decoded['error']?.toString()
            : null;

        throw StateError(
          message ?? 'Máy chủ không phân tích được ảnh.',
        );
      }

      if (decoded is! Map) {
        throw const FormatException(
          'Kết quả AI phải là một đối tượng JSON.',
        );
      }

      final data = Map<String, dynamic>.from(decoded);

      final userId = AuthService().currentUser?.id;

      if (userId == null) {
        throw StateError('Không tìm thấy tài khoản đăng nhập.');
      }

      final parsed = _aiParser.parseResponse(
        data,
        userId: userId,
      );

      if (!mounted) return;

      setState(() {
        _recognizedFoods = parsed.foods;
        _note = parsed.note;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _error = 'Phân tích thất bại: ${errorText(e)}';
      });
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
        });
      }
    }
  }

  Future<void> _saveToDiary() async {
    if (_saving || _loading) return;

    if (_recognizedFoods.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Không có món ăn hợp lệ để lưu.'),
        ),
      );
      return;
    }

    final userId = AuthService().currentUser?.id;

    if (userId == null) {
      showErrorSnack(
        context,
        'Không tìm thấy tài khoản đăng nhập.',
      );
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      await controller.ensureLoaded(userId: userId);

      await controller.addRecognizedMeal(
        mealType: _selectedMealType,
        recognizedFoods: _recognizedFoods,
      );

      if (!mounted) return;

      final warning = controller.refreshWarning;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            warning == null
                ? 'Đã lưu bữa ăn vào SQLite.'
                : 'Đã lưu bữa ăn. $warning',
          ),
        ),
      );

      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _error = errorText(e);
      });

      showErrorSnack(
        context,
        'Không thể lưu bữa ăn: ${errorText(e)}',
      );
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
        });
      }
    }
  }

  String _format(double value) {
    if (!value.isFinite) return 'Không hợp lệ';

    if (value == value.roundToDouble()) {
      return value.toInt().toString();
    }

    return value.toStringAsFixed(1);
  }

  Widget _nutritionRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label),
          Text(
            value,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AuroraPage(
      title: 'Nhận diện món ăn',
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Tv1GlassCard(
            padding: EdgeInsets.zero,
            child: SizedBox(
              height: 230,
              child: _imageBytes == null
                  ? const Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.fastfood,
                          size: 58,
                          color: Color(0xFF7DD3FC),
                        ),
                        SizedBox(height: 12),
                        Text('Chụp hoặc chọn ảnh món ăn'),
                      ],
                    )
                  : ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: Image.memory(
                        _imageBytes!,
                        fit: BoxFit.cover,
                        width: double.infinity,
                      ),
                    ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _loading || _saving
                      ? null
                      : () => _pickImage(ImageSource.camera),
                  icon: const Icon(Icons.camera_alt_outlined),
                  label: const Text('Chụp ảnh'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _loading || _saving
                      ? null
                      : () => _pickImage(ImageSource.gallery),
                  icon: const Icon(Icons.photo_library_outlined),
                  label: const Text('Thư viện'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: _imageBytes == null || _loading || _saving
                ? null
                : _analyzeImage,
            icon: _loading
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.auto_awesome),
            label: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                _loading
                    ? 'Đang nhận diện...'
                    : 'Phân tích dinh dưỡng',
              ),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Tv1GlassCard(
              surfaceColor: const Color(0x55B91C1C),
              child: Text(_error!),
            ),
          ],
          if (_note.isNotEmpty && _recognizedFoods.isEmpty) ...[
            const SizedBox(height: 14),
            Tv1GlassCard(
              child: Text(_note),
            ),
          ],
          if (_recognizedFoods.isNotEmpty) ...[
            const SizedBox(height: 20),
            const Text(
              'Kết quả ước tính',
              style: TextStyle(
                fontSize: 21,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'AI chỉ ước tính từ ảnh. Kiểm tra lại các giá trị trước khi lưu.',
              style: TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 12),
            ..._recognizedFoods.map(
              (food) => Tv1GlassCard(
                margin: const EdgeInsets.only(bottom: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      food.name,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Khẩu phần: ${_format(food.portionGrams!)} g',
                    ),
                    const Divider(
                      color: Colors.white30,
                      height: 20,
                    ),
                    _nutritionRow(
                      'Năng lượng',
                      '${_format(food.calories)} kcal',
                    ),
                    _nutritionRow(
                      'Protein',
                      '${_format(food.protein)} g',
                    ),
                    _nutritionRow(
                      'Carbohydrate',
                      '${_format(food.carb)} g',
                    ),
                    _nutritionRow(
                      'Chất béo',
                      '${_format(food.fat)} g',
                    ),
                  ],
                ),
              ),
            ),
            if (_note.isNotEmpty) ...[
              const SizedBox(height: 8),
              Tv1GlassCard(
                child: Text(_note),
              ),
            ],
            const SizedBox(height: 14),
            DropdownButtonFormField<String>(
              value: _selectedMealType,
              decoration: Tv1GlassTheme.inputDecoration(
                labelText: 'Lưu vào bữa ăn',
              ),
              dropdownColor: const Color(0xFF312E81),
              items: _mealTypes.map((type) {
                return DropdownMenuItem(
                  value: type,
                  child: Text(type),
                );
              }).toList(),
              onChanged: _saving
                  ? null
                  : (value) {
                      if (value != null) {
                        setState(() {
                          _selectedMealType = value;
                        });
                      }
                    },
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _saving ? null : _saveToDiary,
              icon: _saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.save_outlined),
              label: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  _saving
                      ? 'Đang lưu...'
                      : 'Lưu vào nhật ký dinh dưỡng',
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}