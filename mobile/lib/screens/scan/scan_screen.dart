import 'dart:io';
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

enum CameraPermissionState {
  initial,
  requesting,
  granted,
  denied,
  permanentlyDenied,
  unavailable,
  error,
}

class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key});

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> with WidgetsBindingObserver {
  List<CameraDescription> _availableCameras = [];
  CameraController? _cameraController;
  int _selectedCameraIndex = 0;

  CameraPermissionState _permissionState = CameraPermissionState.initial;
  bool _isCameraInitialized = false;
  bool _isTakingPicture = false;
  bool _isPreviewActive = true;
  String? _statusMessage;

  XFile? _capturedImage;
  Map<String, dynamic>? _capturedImageMetadata;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initializeCameraWorkflow();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _disposeCameraController();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final CameraController? controller = _cameraController;
    if (controller == null || !controller.value.isInitialized) {
      return;
    }

    if (state == AppLifecycleState.inactive) {
      _disposeCameraController();
    } else if (state == AppLifecycleState.resumed) {
      if (_permissionState == CameraPermissionState.granted &&
          _isPreviewActive) {
        _initCurrentCamera();
      }
    }
  }

  Future<void> _disposeCameraController() async {
    if (_cameraController != null) {
      final oldController = _cameraController;
      _cameraController = null;
      if (mounted) {
        setState(() {
          _isCameraInitialized = false;
        });
      }
      await oldController?.dispose();
    }
  }

  Future<void> _initializeCameraWorkflow() async {
    setState(() {
      _permissionState = CameraPermissionState.requesting;
      _statusMessage = 'Checking camera permission...';
    });

    final status = await Permission.camera.status;

    if (status.isGranted) {
      await _onPermissionGranted();
    } else if (status.isPermanentlyDenied) {
      setState(() {
        _permissionState = CameraPermissionState.permanentlyDenied;
        _statusMessage =
            'Camera permission is permanently disabled. Please enable it from device settings.';
      });
    } else {
      final requestResult = await Permission.camera.request();
      if (requestResult.isGranted) {
        await _onPermissionGranted();
      } else if (requestResult.isPermanentlyDenied) {
        setState(() {
          _permissionState = CameraPermissionState.permanentlyDenied;
          _statusMessage =
              'Camera permission is permanently disabled. Please enable it from device settings.';
        });
      } else {
        setState(() {
          _permissionState = CameraPermissionState.denied;
          _statusMessage = 'Camera permission is required to scan your crop.';
        });
      }
    }
  }

  Future<void> _onPermissionGranted() async {
    setState(() {
      _permissionState = CameraPermissionState.granted;
      _statusMessage = 'Initializing camera hardware...';
    });

    try {
      _availableCameras = await availableCameras();
      if (_availableCameras.isEmpty) {
        setState(() {
          _permissionState = CameraPermissionState.unavailable;
          _statusMessage = 'No camera device detected on this hardware.';
        });
        return;
      }

      await _initCurrentCamera();
    } catch (e) {
      setState(() {
        _permissionState = CameraPermissionState.error;
        _statusMessage = 'Error accessing camera: $e';
      });
    }
  }

  Future<void> _initCurrentCamera() async {
    if (_availableCameras.isEmpty) return;

    await _disposeCameraController();

    final camera = _availableCameras[_selectedCameraIndex];
    final controller = CameraController(
      camera,
      ResolutionPreset.medium,
      enableAudio: false,
      imageFormatGroup: ImageFormatGroup.jpeg,
    );

    _cameraController = controller;

    try {
      await controller.initialize();
      if (mounted) {
        setState(() {
          _isCameraInitialized = true;
          _isPreviewActive = true;
          _statusMessage = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isCameraInitialized = false;
          _statusMessage = 'Failed to initialize camera preview: $e';
        });
      }
    }
  }

  Future<void> _toggleCameraPreview() async {
    if (_isPreviewActive) {
      await _disposeCameraController();
      setState(() {
        _isPreviewActive = false;
      });
    } else {
      setState(() {
        _isPreviewActive = true;
      });
      await _initCurrentCamera();
    }
  }

  Future<void> _switchCamera() async {
    if (_availableCameras.length < 2) return;
    setState(() {
      _selectedCameraIndex =
          (_selectedCameraIndex + 1) % _availableCameras.length;
    });
    await _initCurrentCamera();
  }

  Future<void> _capturePhoto() async {
    final controller = _cameraController;
    if (controller == null ||
        !controller.value.isInitialized ||
        _isTakingPicture) {
      return;
    }

    try {
      setState(() {
        _isTakingPicture = true;
      });

      final XFile imageFile = await controller.takePicture();
      final File file = File(imageFile.path);
      final int fileSizeBytes = await file.length();
      final DateTime timestamp = DateTime.now();

      // Read image metadata (dimensions & file info) modularly for future ML consumer
      final metadata = {
        'path': imageFile.path,
        'name': imageFile.name,
        'timestamp': timestamp.toIso8601String(),
        'fileSizeBytes': fileSizeBytes,
        'lensDirection': controller.description.lensDirection.name,
        'resolutionPreset': controller.resolutionPreset.name,
      };

      if (mounted) {
        setState(() {
          _capturedImage = imageFile;
          _capturedImageMetadata = metadata;
          _isTakingPicture = false;
        });

        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Image captured successfully!'),
            duration: Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isTakingPicture = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to capture photo: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  void _clearCapturedImage() {
    setState(() {
      _capturedImage = null;
      _capturedImageMetadata = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text(
          'Scan',
          style: TextStyle(
            color: Color(0xFF27421D),
            fontWeight: FontWeight.bold,
            fontSize: 22,
          ),
        ),
        centerTitle: true,
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16.0),
            child: Container(
              width: 40,
              height: 40,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                color: Color(0xFF27421D),
              ),
              child: IconButton(
                padding: EdgeInsets.zero,
                icon: const Icon(Icons.refresh, color: Colors.white, size: 22),
                tooltip: 'Switch / Refresh Camera',
                onPressed: () {
                  if (_availableCameras.length > 1 && _isPreviewActive) {
                    _switchCamera();
                  } else {
                    _initializeCameraWorkflow();
                  }
                },
              ),
            ),
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Live Camera Viewport
            _buildCameraViewport(),
            const SizedBox(height: 16),

            // Camera Action Buttons
            _buildCameraControls(),
            const SizedBox(height: 20),

            // Captured Image Display & Metadata (if captured)
            if (_capturedImage != null) ...[
              _buildCapturedImageSection(),
              const SizedBox(height: 20),
            ],

            // Scan Results / ML Future Integration Section
            _buildScanResultsSection(),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }

  Widget _buildCameraViewport() {
    final theme = Theme.of(context);

    // 1. Permission requesting
    if (_permissionState == CameraPermissionState.requesting) {
      return Container(
        height: 350,
        decoration: BoxDecoration(
          color: const Color(0xFF1F3D17),
          borderRadius: BorderRadius.circular(24),
        ),
        child: const Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              CircularProgressIndicator(color: Colors.white),
              SizedBox(height: 16),
              Text(
                'Checking camera permissions...',
                style: TextStyle(color: Colors.white),
              ),
            ],
          ),
        ),
      );
    }

    // 2. Permission denied
    if (_permissionState == CameraPermissionState.denied) {
      return Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: theme.colorScheme.errorContainer.withValues(alpha: 0.3),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: theme.colorScheme.error.withValues(alpha: 0.5),
          ),
        ),
        child: Column(
          children: [
            Icon(
              Icons.no_photography_outlined,
              size: 52,
              color: theme.colorScheme.error,
            ),
            const SizedBox(height: 12),
            Text(
              'Camera Permission Required',
              style: theme.textTheme.titleMedium?.copyWith(
                color: theme.colorScheme.error,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Camera permission is required to scan your crop.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _initializeCameraWorkflow,
              icon: const Icon(Icons.refresh),
              label: const Text('Grant Camera Permission'),
            ),
          ],
        ),
      );
    }

    // 3. Permission permanently denied
    if (_permissionState == CameraPermissionState.permanentlyDenied) {
      return Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: theme.colorScheme.errorContainer.withValues(alpha: 0.3),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: theme.colorScheme.error.withValues(alpha: 0.5),
          ),
        ),
        child: Column(
          children: [
            Icon(
              Icons.settings_outlined,
              size: 52,
              color: theme.colorScheme.error,
            ),
            const SizedBox(height: 12),
            Text(
              'Permission Disabled',
              style: theme.textTheme.titleMedium?.copyWith(
                color: theme.colorScheme.error,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Permission is disabled. Please enable it from your device settings.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: () async {
                await openAppSettings();
              },
              icon: const Icon(Icons.open_in_new),
              label: const Text('Open Settings'),
            ),
          ],
        ),
      );
    }

    // 4. Unavailable camera
    if (_permissionState == CameraPermissionState.unavailable ||
        _permissionState == CameraPermissionState.error) {
      return Container(
        height: 350,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: const Color(0xFF1F3D17),
          borderRadius: BorderRadius.circular(24),
        ),
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(
                Icons.warning_amber_rounded,
                size: 48,
                color: Colors.orangeAccent,
              ),
              const SizedBox(height: 12),
              Text(
                _statusMessage ?? 'Camera unavailable on this device.',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _initializeCameraWorkflow,
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: const BorderSide(color: Colors.white),
                ),
                icon: const Icon(Icons.refresh),
                label: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }

    // 5. Live Camera Preview when granted
    if (_permissionState == CameraPermissionState.granted) {
      if (!_isPreviewActive) {
        return Container(
          height: 360,
          decoration: BoxDecoration(
            color: const Color(0xFF1F3D17),
            borderRadius: BorderRadius.circular(24),
          ),
          child: Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(
                  Icons.videocam_off_outlined,
                  size: 52,
                  color: Colors.white70,
                ),
                const SizedBox(height: 12),
                const Text(
                  'Camera Preview Paused',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Tap "Resume" below to reactivate preview',
                  style: TextStyle(color: Colors.white70, fontSize: 13),
                ),
              ],
            ),
          ),
        );
      }

      if (_isCameraInitialized && _cameraController != null) {
        return Container(
          height: 360,
          decoration: BoxDecoration(
            color: const Color(0xFF1D3B16),
            borderRadius: BorderRadius.circular(24),
          ),
          padding: const EdgeInsets.all(10),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: Stack(
              fit: StackFit.expand,
              children: [
                CameraPreview(_cameraController!),
                // Viewfinder scanning overlay guide
                Positioned.fill(
                  child: Container(
                    margin: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.85),
                        width: 1.8,
                      ),
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                ),
                // Live camera feed visual tag badge
                Positioned(
                  bottom: 22,
                  left: 22,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: const BoxDecoration(
                            shape: BoxShape.circle,
                            color: Color(0xFF66BB6A),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          'Live Camera Feed (${_cameraController!.resolutionPreset.name})',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      }

      return Container(
        height: 360,
        decoration: BoxDecoration(
          color: const Color(0xFF1F3D17),
          borderRadius: BorderRadius.circular(24),
        ),
        child: const Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              CircularProgressIndicator(color: Colors.white),
              SizedBox(height: 12),
              Text(
                'Starting camera preview...',
                style: TextStyle(color: Colors.white),
              ),
            ],
          ),
        ),
      );
    }

    return const SizedBox.shrink();
  }

  Widget _buildCameraControls() {
    if (_permissionState != CameraPermissionState.granted) {
      return const SizedBox.shrink();
    }

    return Row(
      children: [
        // Capture Photo Button
        Expanded(
          child: FilledButton.icon(
            onPressed:
                (_isCameraInitialized && _isPreviewActive && !_isTakingPicture)
                ? _capturePhoto
                : null,
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF27421D),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(28),
              ),
            ),
            icon: _isTakingPicture
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.camera_alt_outlined),
            label: Text(_isTakingPicture ? 'Capturing...' : 'Capture Image'),
          ),
        ),
        const SizedBox(width: 12),

        // Pause/Resume toggle
        Expanded(
          child: OutlinedButton.icon(
            onPressed: _toggleCameraPreview,
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFF27421D),
              side: const BorderSide(color: Color(0xFF27421D), width: 1.5),
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(28),
              ),
            ),
            icon: Icon(_isPreviewActive ? Icons.pause : Icons.play_arrow),
            label: Text(_isPreviewActive ? 'Pause' : 'Resume'),
          ),
        ),
      ],
    );
  }

  Widget _buildCapturedImageSection() {
    final theme = Theme.of(context);
    final metadata = _capturedImageMetadata;

    return Card(
      color: const Color(0xFFFAFCF5),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: Color(0xFFE2E9D4), width: 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            leading: const Icon(Icons.image_outlined, color: Color(0xFF27421D)),
            title: const Text(
              'Captured Photograph',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: Color(0xFF27421D),
              ),
            ),
            subtitle: Text('Saved at ${metadata?['timestamp'] ?? ''}'),
            trailing: IconButton(
              icon: const Icon(Icons.close),
              tooltip: 'Clear image',
              onPressed: _clearCapturedImage,
            ),
          ),
          if (_capturedImage != null)
            Image.file(
              File(_capturedImage!.path),
              height: 220,
              fit: BoxFit.cover,
            ),
          Padding(
            padding: const EdgeInsets.all(14.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Image Metadata for ML Pipeline:',
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: const Color(0xFF27421D),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '• Path: ${_capturedImage?.path}\n'
                  '• Size: ${((metadata?['fileSizeBytes'] ?? 0) / 1024).toStringAsFixed(1)} KB\n'
                  '• Lens: ${metadata?['lensDirection']}\n'
                  '• Geolocation Hook: Available for GPS coordinate tagging',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: const Color(0xFF5A7250),
                    fontFamily: 'monospace',
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildScanResultsSection() {
    return Card(
      color: const Color(0xFFFAFCF5),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: Color(0xFFE2E9D4), width: 1),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFE5ECCF),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.eco_outlined,
                    color: Color(0xFF27421D),
                    size: 22,
                  ),
                ),
                const SizedBox(width: 12),
                const Text(
                  'Scan Diagnostics & Analysis',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF27421D),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: const Color(0xFFEAF1DB),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Text(
                'ML analysis will be connected here.',
                style: TextStyle(
                  fontStyle: FontStyle.italic,
                  color: Color(0xFF38572A),
                  fontSize: 14,
                ),
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'Once independent ML/CV modules are integrated, disease and pest classification will consume the captured frame/image directly.',
              style: TextStyle(
                color: Color(0xFF5A7250),
                fontSize: 13,
                height: 1.35,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
