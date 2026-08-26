import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img_lib;
import 'package:tflite_flutter/tflite_flutter.dart';
import 'package:camera/camera.dart';
import '../models/prediction_result.dart';

/// Preprocessed payload returned by background isolate.
class _PreprocessedData {
  final List<List<List<List<double>>>> tensor;
  final double blurScore;
  _PreprocessedData(this.tensor, this.blurScore);
}

/// Service managing TensorFlow Lite V4 model loading, image quality analysis (blur detection),
/// frame preprocessing, and on-device inference with rejection logic.
class MLInferenceService {
  static final MLInferenceService _instance = MLInferenceService._internal();
  factory MLInferenceService() => _instance;
  MLInferenceService._internal();

  static const String modelAssetPath = 'assets/ml/plant_pest_classifier_final_v4.tflite';
  static const String classMappingAssetPath = 'assets/ml/class_mapping_v4.json';
  static const String configAssetPath = 'assets/ml/inference_config_v4.json';

  static const int inputWidth = 224;
  static const int inputHeight = 224;
  static const int inputChannels = 3;
  static const int numClasses = 7;

  /// Default 7-class mapping from source of truth.
  static const Map<int, String> fallbackClassMapping = {
    0: 'soybean_healthy',
    1: 'soybean_bacterial_blight',
    2: 'soybean_whitefly',
    3: 'cotton_healthy',
    4: 'cotton_bacterial_blight',
    5: 'cotton_pink_bollworm',
    6: 'negative',
  };

  Interpreter? _interpreter;
  Map<int, String> _classMapping = fallbackClassMapping;
  bool _isInitialized = false;

  // V4 Thresholds (loaded from inference_config_v4.json or fallback defaults)
  double _confidenceThreshold = 0.55;
  double _marginThreshold = 0.05;
  double _blurThreshold = 1293.81396484375;
  bool isBlurCheckEnabled = true;

  double get confidenceThreshold => _confidenceThreshold;
  double get marginThreshold => _marginThreshold;
  double get blurThreshold => _blurThreshold;

  set confidenceThreshold(double value) {
    _confidenceThreshold = value.clamp(0.0, 1.0);
  }

  set marginThreshold(double value) {
    _marginThreshold = value.clamp(0.0, 1.0);
  }

  set blurThreshold(double value) {
    _blurThreshold = value.clamp(0.0, 10000.0);
  }

  bool get isInitialized => _isInitialized && _interpreter != null;
  Map<int, String> get classMapping => Map.unmodifiable(_classMapping);

  /// Initializes the TFLite V4 interpreter and loads config assets.
  Future<void> initialize() async {
    if (_isInitialized) return;

    try {
      // 1. Load class mapping and inference config
      await _loadClassMapping();
      await _loadInferenceConfig();

      // 2. Initialize TFLite Interpreter
      final options = InterpreterOptions()..threads = Platform.isAndroid ? 4 : 2;

      _interpreter = await Interpreter.fromAsset(
        modelAssetPath,
        options: options,
      );

      _interpreter?.allocateTensors();
      _isInitialized = true;
      debugPrint('[MLInferenceService] V4 Model loaded. Input: ${_interpreter?.getInputTensor(0).shape}, Output: ${_interpreter?.getOutputTensor(0).shape}');
    } catch (e, stack) {
      debugPrint('[MLInferenceService] V4 Initialization failed: $e\n$stack');
      _isInitialized = false;
      rethrow;
    }
  }

  Future<void> _loadClassMapping() async {
    try {
      final jsonString = await rootBundle.loadString(classMappingAssetPath);
      final Map<String, dynamic> rawMap = json.decode(jsonString);
      final mapped = <int, String>{};
      rawMap.forEach((key, value) {
        final intIndex = int.tryParse(key);
        if (intIndex != null) {
          mapped[intIndex] = value.toString();
        }
      });
      if (mapped.length == numClasses) {
        _classMapping = mapped;
      } else {
        _classMapping = fallbackClassMapping;
      }
    } catch (e) {
      debugPrint('[MLInferenceService] Failed loading class_mapping_v4.json ($e), using fallback.');
      _classMapping = fallbackClassMapping;
    }
  }

  Future<void> _loadInferenceConfig() async {
    try {
      final jsonString = await rootBundle.loadString(configAssetPath);
      final Map<String, dynamic> config = json.decode(jsonString);
      if (config.containsKey('confidence_threshold')) {
        _confidenceThreshold = (config['confidence_threshold'] as num).toDouble();
      }
      if (config.containsKey('margin_threshold')) {
        _marginThreshold = (config['margin_threshold'] as num).toDouble();
      }
      if (config.containsKey('blur_threshold')) {
        _blurThreshold = (config['blur_threshold'] as num).toDouble();
      }
      debugPrint('[MLInferenceService] Config loaded: conf=$_confidenceThreshold, margin=$_marginThreshold, blur=$_blurThreshold');
    } catch (e) {
      debugPrint('[MLInferenceService] Failed loading inference_config_v4.json ($e), using default thresholds.');
    }
  }

  /// Runs inference on an image [File] with full V4 rejection evaluation.
  Future<PredictionResult> classifyImageFile(File imageFile) async {
    if (!_isInitialized || _interpreter == null) {
      await initialize();
    }

    final bytes = await imageFile.readAsBytes();
    return classifyImageBytes(bytes);
  }

  /// Runs inference on raw image bytes (e.g. JPEG/PNG).
  Future<PredictionResult> classifyImageBytes(Uint8List bytes) async {
    if (!_isInitialized || _interpreter == null) {
      await initialize();
    }

    final stopwatch = Stopwatch()..start();

    debugPrint('[FP_TRACE] PREPROCESS_START');
    final preprocessed = await compute(_preprocessImageBytes, bytes);
    if (preprocessed == null) {
      throw Exception('Failed to decode or preprocess image bytes.');
    }
    debugPrint('[FP_TRACE] PREPROCESS_COMPLETE\n  width=${MLInferenceService.inputWidth}\n  height=${MLInferenceService.inputHeight}\n  bytes=${bytes.length}');
    debugPrint('[FP_TRACE] QUALITY_CHECK_START\n  variance=${preprocessed.blurScore}');
    final isClear = preprocessed.blurScore >= _blurThreshold;
    debugPrint('[FP_TRACE] QUALITY_CHECK_RESULT\n  clear=$isClear\n  variance=${preprocessed.blurScore}');

    debugPrint('[FP_TRACE] V4_START');
    final outputTensor = List.generate(
      1,
      (_) => List<double>.filled(numClasses, 0.0),
    );

    _interpreter!.run(preprocessed.tensor, outputTensor);
    stopwatch.stop();

    final probabilities = List<double>.from(outputTensor[0]);

    final result = PredictionResult.evaluate(
      probabilities: probabilities,
      classMapping: _classMapping,
      blurScore: isBlurCheckEnabled ? preprocessed.blurScore : _blurThreshold + 1.0,
      confidenceThreshold: _confidenceThreshold,
      marginThreshold: _marginThreshold,
      blurThreshold: _blurThreshold,
      inferenceTimeMs: stopwatch.elapsedMilliseconds,
    );

    debugPrint('[FP_TRACE] V4_RESULT\n  class=${result.predictedClass}\n  condition=${result.condition}\n  confidence=${result.confidencePercentage}\n  margin=${result.marginPercentage}\n  imageClear=${!result.isBlurry}');
    return result;
  }

  /// Runs inference on a live [CameraImage] frame stream.
  Future<PredictionResult> classifyCameraImage(CameraImage cameraImage) async {
    if (!_isInitialized || _interpreter == null) {
      await initialize();
    }

    final stopwatch = Stopwatch()..start();

    final preprocessed = _preprocessCameraImage(cameraImage);
    if (preprocessed == null) {
      throw Exception('Unsupported camera image format.');
    }

    final outputTensor = List.generate(
      1,
      (_) => List<double>.filled(numClasses, 0.0),
    );

    _interpreter!.run(preprocessed.tensor, outputTensor);
    stopwatch.stop();

    final probabilities = List<double>.from(outputTensor[0]);

    return PredictionResult.evaluate(
      probabilities: probabilities,
      classMapping: _classMapping,
      blurScore: isBlurCheckEnabled ? preprocessed.blurScore : _blurThreshold + 1.0,
      confidenceThreshold: _confidenceThreshold,
      marginThreshold: _marginThreshold,
      blurThreshold: _blurThreshold,
      inferenceTimeMs: stopwatch.elapsedMilliseconds,
    );
  }

  /// Converts a [CameraImage] to a 4D input tensor and computes image blur score.
  _PreprocessedData? _preprocessCameraImage(CameraImage image) {
    img_lib.Image? rgbImage;

    if (image.format.group == ImageFormatGroup.yuv420) {
      rgbImage = _convertYUV420ToImage(image);
    } else if (image.format.group == ImageFormatGroup.bgra8888) {
      rgbImage = _convertBGRA8888ToImage(image);
    } else if (image.format.group == ImageFormatGroup.jpeg) {
      rgbImage = img_lib.decodeJpg(image.planes[0].bytes);
    }

    if (rgbImage == null) return null;

    final blurScore = computeLaplacianVariance(rgbImage);

    final resized = img_lib.copyResize(
      rgbImage,
      width: inputWidth,
      height: inputHeight,
      interpolation: img_lib.Interpolation.linear,
    );

    final tensor = _imageToTensor(resized);
    return _PreprocessedData(tensor, blurScore);
  }

  /// Converts YUV420 camera frame planes into an [img_lib.Image].
  img_lib.Image _convertYUV420ToImage(CameraImage image) {
    final int width = image.width;
    final int height = image.height;
    final img = img_lib.Image(width: width, height: height);

    final yPlane = image.planes[0];
    final uPlane = image.planes[1];
    final vPlane = image.planes[2];

    final int yRowStride = yPlane.bytesPerRow;
    final int uvRowStride = uPlane.bytesPerRow;
    final int uvPixelStride = uPlane.bytesPerPixel ?? 1;

    for (int y = 0; y < height; y++) {
      for (int x = 0; x < width; x++) {
        final int uvIndex = (y >> 1) * uvRowStride + (x >> 1) * uvPixelStride;
        final int yIndex = y * yRowStride + x;

        final int yVal = yPlane.bytes[yIndex];
        final int uVal = uPlane.bytes[uvIndex];
        final int vVal = vPlane.bytes[uvIndex];

        int r = (yVal + (1.370705 * (vVal - 128))).round().clamp(0, 255);
        int g = (yVal - (0.337633 * (uVal - 128)) - (0.698001 * (vVal - 128))).round().clamp(0, 255);
        int b = (yVal + (1.732446 * (uVal - 128))).round().clamp(0, 255);

        img.setPixelRgb(x, y, r, g, b);
      }
    }
    return img;
  }

  /// Converts BGRA8888 camera frame planes (iOS) into an [img_lib.Image].
  img_lib.Image _convertBGRA8888ToImage(CameraImage image) {
    final plane = image.planes[0];
    return img_lib.Image.fromBytes(
      width: image.width,
      height: image.height,
      bytes: plane.bytes.buffer,
      order: img_lib.ChannelOrder.bgra,
    );
  }

  /// Releases model resources and closes interpreter.
  void dispose() {
    _interpreter?.close();
    _interpreter = null;
    _isInitialized = false;
  }
}

/// Standalone top-level isolate function for decoding, blur calculation, and preprocessing.
_PreprocessedData? _preprocessImageBytes(Uint8List bytes) {
  final decoded = img_lib.decodeImage(bytes);
  if (decoded == null) return null;

  final blurScore = computeLaplacianVariance(decoded);

  final resized = img_lib.copyResize(
    decoded,
    width: MLInferenceService.inputWidth,
    height: MLInferenceService.inputHeight,
    interpolation: img_lib.Interpolation.linear,
  );

  final tensor = _imageToTensor(resized);
  return _PreprocessedData(tensor, blurScore);
}

/// Computes the variance of the Laplacian over a grayscale image.
/// Higher values mean crisp, high-frequency edges; lower values indicate blur/smoothness.
double computeLaplacianVariance(img_lib.Image image) {
  final width = image.width;
  final height = image.height;
  if (width < 3 || height < 3) return 0.0;

  // Compute grayscale luminance values
  final gray = Float64List(width * height);
  for (int y = 0; y < height; y++) {
    for (int x = 0; x < width; x++) {
      final p = image.getPixel(x, y);
      gray[y * width + x] = 0.299 * p.r + 0.587 * p.g + 0.114 * p.b;
    }
  }

  double sum = 0.0;
  double sumSq = 0.0;
  int count = 0;

  // OpenCV cv2.Laplacian(gray, cv2.CV_64F, ksize=3) formula:
  // d2x = (topLeft - 2*top + topRight) + 2*(left - 2*center + right) + (bottomLeft - 2*bottom + bottomRight)
  // d2y = (topLeft - 2*left + bottomLeft) + 2*(top - 2*center + bottom) + (topRight - 2*right + bottomRight)
  // lap = d2x + d2y
  for (int y = 1; y < height - 1; y++) {
    for (int x = 1; x < width - 1; x++) {
      final center = gray[y * width + x];
      final topLeft = gray[(y - 1) * width + (x - 1)];
      final top = gray[(y - 1) * width + x];
      final topRight = gray[(y - 1) * width + (x + 1)];
      final left = gray[y * width + (x - 1)];
      final right = gray[y * width + (x + 1)];
      final bottomLeft = gray[(y + 1) * width + (x - 1)];
      final bottom = gray[(y + 1) * width + x];
      final bottomRight = gray[(y + 1) * width + (x + 1)];

      final d2x = (topLeft - 2.0 * top + topRight) +
          2.0 * (left - 2.0 * center + right) +
          (bottomLeft - 2.0 * bottom + bottomRight);
      final d2y = (topLeft - 2.0 * left + bottomLeft) +
          2.0 * (top - 2.0 * center + bottom) +
          (topRight - 2.0 * right + bottomRight);
      final lap = d2x + d2y;

      sum += lap;
      sumSq += lap * lap;
      count++;
    }
  }

  if (count == 0) return 0.0;
  final mean = sum / count;
  final variance = (sumSq / count) - (mean * mean);
  return variance;
}

/// Converts an [img_lib.Image] into 4D tensor `[1, 224, 224, 3]` with RGB values in `[0.0, 255.0]`.
List<List<List<List<double>>>> _imageToTensor(img_lib.Image image) {
  final tensor = List.generate(
    1,
    (_) => List.generate(
      MLInferenceService.inputHeight,
      (y) => List.generate(
        MLInferenceService.inputWidth,
        (x) {
          final pixel = image.getPixel(x, y);
          return [
            pixel.r.toDouble(),
            pixel.g.toDouble(),
            pixel.b.toDouble(),
          ];
        },
      ),
    ),
  );
  return tensor;
}
