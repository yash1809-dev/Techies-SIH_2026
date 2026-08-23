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
      if (_permissionState == CameraPermissionState.granted && _isPreviewActive) {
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
    if (controller == null || !controller.value.isInitialized || _isTakingPicture) {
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
      appBar: AppBar(
        title: const Text('Scan'),
        actions: [
          if (_permissionState == CameraPermissionState.granted &&
              _availableCameras.length > 1 &&
              _isPreviewActive)
            IconButton(
              icon: const Icon(Icons.flip_camera_ios),
              tooltip: 'Switch Camera',
              onPressed: _switchCamera,
            ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Live Camera Preview or Permission State Card
            _buildCameraViewport(),
            const SizedBox(height: 16),

            // Camera Controls
            _buildCameraControls(),
            const SizedBox(height: 20),

            // Captured Image Display & Metadata
            if (_capturedImage != null) ...[
              _buildCapturedImageSection(),
              const SizedBox(height: 20),
            ],

            // Scan Results / ML Future Integration Section
            _buildScanResultsSection(),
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
        height: 280,
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
        ),
        child: const Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 16),
              Text('Checking camera permissions...'),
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
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: theme.colorScheme.error.withValues(alpha: 0.5)),
        ),
        child: Column(
          children: [
            Icon(Icons.no_photography_outlined, size: 52, color: theme.colorScheme.error),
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
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: theme.colorScheme.error.withValues(alpha: 0.5)),
        ),
        child: Column(
          children: [
            Icon(Icons.settings_outlined, size: 52, color: theme.colorScheme.error),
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
        height: 240,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.warning_amber_rounded, size: 48, color: theme.colorScheme.error),
              const SizedBox(height: 12),
              Text(
                _statusMessage ?? 'Camera unavailable on this device.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _initializeCameraWorkflow,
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
          height: 280,
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: theme.colorScheme.outlineVariant),
          ),
          child: Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.videocam_off_outlined,
                    size: 52, color: theme.colorScheme.onSurfaceVariant),
                const SizedBox(height: 12),
                Text(
                  'Camera Preview Paused',
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  'Tap "Resume Camera" below to reactivate preview',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        );
      }

      if (_isCameraInitialized && _cameraController != null) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Container(
            color: Colors.black,
            height: 320,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Center(
                  child: CameraPreview(_cameraController!),
                ),
                // Viewfinder scanning overlay guide
                Positioned.fill(
                  child: Container(
                    margin: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.7),
                        width: 1.5,
                      ),
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
                Positioned(
                  bottom: 8,
                  left: 8,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      'Live Camera Feed (${_cameraController!.resolutionPreset.name})',
                      style: const TextStyle(color: Colors.white, fontSize: 11),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      }

      return Container(
        height: 280,
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
        ),
        child: const Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 12),
              Text('Starting camera preview...'),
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

    return Column(
      children: [
        Row(
          children: [
            // Capture Photo Button
            Expanded(
              flex: 3,
              child: FilledButton.icon(
                onPressed: (_isCameraInitialized && _isPreviewActive && !_isTakingPicture)
                    ? _capturePhoto
                    : null,
                icon: _isTakingPicture
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : const Icon(Icons.camera_alt),
                label: Text(_isTakingPicture ? 'Capturing...' : 'Capture Image'),
              ),
            ),
            const SizedBox(width: 8),

            // Start/Stop Live Preview toggle
            Expanded(
              flex: 2,
              child: OutlinedButton.icon(
                onPressed: _toggleCameraPreview,
                icon: Icon(_isPreviewActive ? Icons.pause : Icons.play_arrow),
                label: Text(_isPreviewActive ? 'Pause' : 'Resume'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildCapturedImageSection() {
    final theme = Theme.of(context);
    final metadata = _capturedImageMetadata;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            leading: Icon(Icons.image, color: theme.colorScheme.primary),
            title: const Text('Captured Photograph'),
            subtitle: Text('Local file saved at ${metadata?['timestamp'] ?? ''}'),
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
            padding: const EdgeInsets.all(12.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Image Metadata for ML Pipeline:',
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '• Path: ${_capturedImage?.path}\n'
                  '• Size: ${((metadata?['fileSizeBytes'] ?? 0) / 1024).toStringAsFixed(1)} KB\n'
                  '• Lens: ${metadata?['lensDirection']}\n'
                  '• Geolocation Hook: Available for GPS coordinate tagging',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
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
    final theme = Theme.of(context);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.analytics_outlined,
                  color: theme.colorScheme.secondary,
                ),
                const SizedBox(width: 8),
                Text(
                  'Scan Diagnostics & Analysis',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                'ML analysis will be connected here.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontStyle: FontStyle.italic,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Once independent ML/CV modules are integrated, disease and pest classification will consume the captured frame/image directly.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
