import 'dart:async';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

enum LocationState {
  initial,
  checking,
  serviceDisabled,
  permissionDenied,
  permissionPermanentlyDenied,
  ready,
  error,
}

class MapScreen extends StatefulWidget {
  const MapScreen({super.key});

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  LocationState _locationState = LocationState.initial;
  Position? _currentPosition;
  String? _errorMessage;
  StreamSubscription<Position>? _positionStreamSubscription;

  @override
  void initState() {
    super.initState();
    _checkLocationAndListen();
  }

  @override
  void dispose() {
    _positionStreamSubscription?.cancel();
    super.dispose();
  }

  Future<void> _checkLocationAndListen() async {
    setState(() {
      _locationState = LocationState.checking;
      _errorMessage = null;
    });

    try {
      // 1. Check if location services are enabled on device
      final bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        setState(() {
          _locationState = LocationState.serviceDisabled;
          _errorMessage = 'Location services are disabled on your device.';
        });
        return;
      }

      // 2. Check and request location permissions
      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied) {
          setState(() {
            _locationState = LocationState.permissionDenied;
            _errorMessage =
                'Location permission is required to locate your field.';
          });
          return;
        }
      }

      if (permission == LocationPermission.deniedForever) {
        setState(() {
          _locationState = LocationState.permissionPermanentlyDenied;
          _errorMessage =
              'Location permission is permanently disabled. Please enable it from your device settings.';
        });
        return;
      }

      // 3. Permission granted: Get current position
      final Position initialPosition = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 10),
        ),
      );

      if (mounted) {
        setState(() {
          _currentPosition = initialPosition;
          _locationState = LocationState.ready;
        });
      }

      // 4. Start listening to position stream for live movement updates
      await _positionStreamSubscription?.cancel();
      _positionStreamSubscription =
          Geolocator.getPositionStream(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.high,
              distanceFilter: 2, // notify every 2 meters
            ),
          ).listen(
            (Position updatedPosition) {
              if (mounted) {
                setState(() {
                  _currentPosition = updatedPosition;
                  _locationState = LocationState.ready;
                });
              }
            },
            onError: (error) {
              if (mounted) {
                setState(() {
                  _errorMessage = 'Position stream error: $error';
                });
              }
            },
          );
    } catch (e) {
      if (mounted) {
        setState(() {
          _locationState = LocationState.error;
          _errorMessage = 'Failed to acquire location: $e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF27421D),
      appBar: AppBar(
        backgroundColor: const Color(0xFF27421D),
        elevation: 0,
        scrolledUnderElevation: 0,
        title: const Text(
          'Map',
          style: TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.bold,
            fontSize: 22,
          ),
        ),
        centerTitle: true,
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16.0),
            child: IconButton(
              icon: const Icon(Icons.my_location, color: Colors.white),
              tooltip: 'Refresh Location',
              onPressed: _checkLocationAndListen,
            ),
          ),
        ],
      ),
      body: Stack(
        children: [
          // 1. Full-Screen Interactive Map Canvas (Dominant background layer)
          Positioned.fill(child: _buildMapPresentationArea()),

          // 2. Collapsible & Draggable Bottom Sheet (Google Maps Style)
          DraggableScrollableSheet(
            initialChildSize: 0.28,
            minChildSize: 0.16,
            maxChildSize: 0.65,
            snap: true,
            snapSizes: const [0.16, 0.28, 0.65],
            builder: (BuildContext context, ScrollController scrollController) {
              return Container(
                decoration: const BoxDecoration(
                  color: Color(
                    0xFFF3F5EA,
                  ), // Pale natural cream background matching design
                  borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black26,
                      blurRadius: 12,
                      spreadRadius: 2,
                      offset: Offset(0, -4),
                    ),
                  ],
                ),
                child: Stack(
                  children: [
                    // Bottom-right leaf branch watermark matching design screenshot
                    Positioned(
                      bottom: 0,
                      right: 0,
                      width: 140,
                      height: 140,
                      child: IgnorePointer(
                        child: CustomPaint(
                          painter: _BottomRightLeafSheetPainter(),
                        ),
                      ),
                    ),

                    // Scrollable content inside bottom sheet
                    SingleChildScrollView(
                      controller: scrollController,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16.0,
                        vertical: 8.0,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // Center Drag Handle Pill Bar
                          Center(
                            child: Container(
                              width: 44,
                              height: 4.5,
                              margin: const EdgeInsets.only(top: 4, bottom: 12),
                              decoration: BoxDecoration(
                                color: const Color(0xFFC4D1B5),
                                borderRadius: BorderRadius.circular(3),
                              ),
                            ),
                          ),

                          // Location Services Disabled / Status Card
                          _buildLocationStatusCard(),
                          const SizedBox(height: 14),

                          // Map Controls Section
                          _buildMapControls(),
                          const SizedBox(height: 24),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildLocationStatusCard() {
    final theme = Theme.of(context);

    if (_locationState == LocationState.checking) {
      return Card(
        color: const Color(0xFFFAFCF5),
        child: const Padding(
          padding: EdgeInsets.symmetric(horizontal: 16.0, vertical: 12.0),
          child: Row(
            children: [
              SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Color(0xFF27421D),
                ),
              ),
              SizedBox(width: 14),
              Expanded(
                child: Text(
                  'Acquiring real-time GPS location...',
                  style: TextStyle(color: Color(0xFF27421D), fontSize: 13),
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (_locationState == LocationState.serviceDisabled) {
      return Container(
        padding: const EdgeInsets.all(14.0),
        decoration: BoxDecoration(
          color: const Color(
            0xFFF9EAE8,
          ), // Compact reddish light card from design
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: const Color(0xFFF3C7C3)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.location_off, color: Color(0xFF902A2A), size: 20),
                SizedBox(width: 8),
                Text(
                  'Location Services Disabled',
                  style: TextStyle(
                    color: Color(0xFF902A2A),
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              _errorMessage ?? 'Location services are disabled on your device.',
              style: const TextStyle(color: Color(0xFF5C2C2C), fontSize: 13),
            ),
            const SizedBox(height: 10),
            FilledButton.icon(
              onPressed: () async {
                await Geolocator.openLocationSettings();
              },
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF27421D),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                minimumSize: const Size(0, 36),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                ),
              ),
              icon: const Icon(Icons.settings, size: 16),
              label: const Text(
                'Open Location Settings',
                style: TextStyle(fontSize: 13),
              ),
            ),
          ],
        ),
      );
    }

    if (_locationState == LocationState.permissionDenied) {
      return Container(
        padding: const EdgeInsets.all(14.0),
        decoration: BoxDecoration(
          color: const Color(0xFFF9EAE8),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: const Color(0xFFF3C7C3)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(
                  Icons.location_disabled,
                  color: Color(0xFF902A2A),
                  size: 20,
                ),
                SizedBox(width: 8),
                Text(
                  'Location Permission Required',
                  style: TextStyle(
                    color: Color(0xFF902A2A),
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              'Location permission is required to locate your field.',
              style: TextStyle(color: Color(0xFF5C2C2C), fontSize: 13),
            ),
            const SizedBox(height: 10),
            FilledButton.icon(
              onPressed: _checkLocationAndListen,
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF27421D),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                minimumSize: const Size(0, 36),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                ),
              ),
              icon: const Icon(Icons.refresh, size: 16),
              label: const Text(
                'Grant Permission',
                style: TextStyle(fontSize: 13),
              ),
            ),
          ],
        ),
      );
    }

    if (_locationState == LocationState.permissionPermanentlyDenied) {
      return Container(
        padding: const EdgeInsets.all(14.0),
        decoration: BoxDecoration(
          color: const Color(0xFFF9EAE8),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: const Color(0xFFF3C7C3)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(
                  Icons.settings_outlined,
                  color: Color(0xFF902A2A),
                  size: 20,
                ),
                SizedBox(width: 8),
                Text(
                  'Permission Disabled',
                  style: TextStyle(
                    color: Color(0xFF902A2A),
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              'Permission is disabled. Please enable it from your device settings.',
              style: TextStyle(color: Color(0xFF5C2C2C), fontSize: 13),
            ),
            const SizedBox(height: 10),
            FilledButton.icon(
              onPressed: () async {
                await Geolocator.openAppSettings();
              },
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF27421D),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                minimumSize: const Size(0, 36),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                ),
              ),
              icon: const Icon(Icons.open_in_new, size: 16),
              label: const Text(
                'Open App Settings',
                style: TextStyle(fontSize: 13),
              ),
            ),
          ],
        ),
      );
    }

    if (_locationState == LocationState.error && _currentPosition == null) {
      return Container(
        padding: const EdgeInsets.all(14.0),
        decoration: BoxDecoration(
          color: const Color(0xFFF9EAE8),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: const Color(0xFFF3C7C3)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(
                  Icons.warning_amber_rounded,
                  color: Color(0xFF902A2A),
                  size: 20,
                ),
                SizedBox(width: 8),
                Text(
                  'Location Error',
                  style: TextStyle(
                    color: Color(0xFF902A2A),
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              _errorMessage ?? 'Unable to fetch location coordinates.',
              style: const TextStyle(color: Color(0xFF5C2C2C), fontSize: 13),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: _checkLocationAndListen,
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFF27421D),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                minimumSize: const Size(0, 36),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                ),
              ),
              icon: const Icon(Icons.refresh, size: 16),
              label: const Text(
                'Retry GPS Query',
                style: TextStyle(fontSize: 13),
              ),
            ),
          ],
        ),
      );
    }

    // Ready state: Display real GPS coordinates
    final pos = _currentPosition;
    return Card(
      color: const Color(0xFFFAFCF5),
      child: Padding(
        padding: const EdgeInsets.all(14.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.gps_fixed, color: Color(0xFF27421D), size: 20),
                const SizedBox(width: 8),
                const Text(
                  'Real GPS Position',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF27421D),
                    fontSize: 14,
                  ),
                ),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFE5ECCF),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Row(
                    children: [
                      CircleAvatar(
                        radius: 3.5,
                        backgroundColor: Color(0xFF27421D),
                      ),
                      SizedBox(width: 5),
                      Text(
                        'Live Stream',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF27421D),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Lat: ${pos != null ? pos.latitude.toStringAsFixed(6) : "N/A"}',
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF27421D),
                    fontSize: 13,
                  ),
                ),
                Text(
                  'Long: ${pos != null ? pos.longitude.toStringAsFixed(6) : "N/A"}',
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF27421D),
                    fontSize: 13,
                  ),
                ),
                Text(
                  '±${pos?.accuracy.toStringAsFixed(1) ?? "0"}m',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: const Color(0xFF5A7250),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMapPresentationArea() {
    final pos = _currentPosition;

    return Container(
      color: const Color(
        0xFF3B5B2A,
      ), // Full-screen GIS agricultural map green background
      child: Stack(
        alignment: Alignment.center,
        children: [
          // Full-screen background crop grid pattern representing GIS map canvas
          Positioned.fill(
            child: CustomPaint(
              painter: _GridPainter(
                lineColor: Colors.white.withValues(alpha: 0.16),
              ),
            ),
          ),

          // Highlighted Crop Plot Box (matching design screenshot)
          Container(
            width: 180,
            height: 180,
            decoration: BoxDecoration(
              color: const Color(0xFF2C491F).withValues(alpha: 0.65),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.9),
                width: 2.2,
                style: BorderStyle.solid,
              ),
            ),
            child: const Center(
              child: CircleAvatar(
                radius: 22,
                backgroundColor: Color(0xFFDCE9C7),
                child: Icon(Icons.eco, color: Color(0xFF27421D), size: 24),
              ),
            ),
          ),

          // User Location Blue Dot Indicator (Bottom Right of field)
          Positioned(
            right: 85,
            bottom: 220,
            child: Container(
              padding: const EdgeInsets.all(3.5),
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white,
              ),
              child: Container(
                width: 18,
                height: 18,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: Color(0xFF2196F3),
                ),
              ),
            ),
          ),

          // Live GPS marker coordinate chip
          if (pos != null)
            Positioned(
              top: 16,
              left: 16,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  'GPS: ${pos.latitude.toStringAsFixed(4)}, ${pos.longitude.toStringAsFixed(4)}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    fontFamily: 'monospace',
                  ),
                ),
              ),
            ),

          // Floating Layer Control Button (Top Right)
          Positioned(
            top: 20,
            right: 16,
            child: Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: const Color(0xFF243B1A).withValues(alpha: 0.85),
                shape: BoxShape.circle,
              ),
              child: IconButton(
                icon: const Icon(
                  Icons.layers_outlined,
                  color: Colors.white,
                  size: 22,
                ),
                tooltip: 'Field Layers',
                onPressed: () {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Field Layers overlay toggled'),
                      duration: Duration(seconds: 1),
                    ),
                  );
                },
              ),
            ),
          ),

          // Informational GIS integration badge (Bottom Left above sheet collapsed height)
          Positioned(
            bottom: 140,
            left: 16,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.65),
                borderRadius: BorderRadius.circular(22),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 9,
                    height: 9,
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      color: Color(0xFF66BB6A),
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Text(
                    'Map SDK & GIS integration point',
                    style: TextStyle(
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
    );
  }

  Widget _buildMapControls() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Map Controls',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.bold,
            color: Color(0xFF27421D),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _checkLocationAndListen,
                style: OutlinedButton.styleFrom(
                  backgroundColor: const Color(0xFFFAFCF5),
                  foregroundColor: const Color(0xFF27421D),
                  side: const BorderSide(color: Color(0xFFD2DEC0), width: 1.5),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(28),
                  ),
                ),
                icon: const Icon(Icons.my_location, size: 18),
                label: const Text(
                  'Recentre Position',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Field Layers (GIS integration point)'),
                      duration: Duration(seconds: 2),
                    ),
                  );
                },
                style: OutlinedButton.styleFrom(
                  backgroundColor: const Color(0xFFFAFCF5),
                  foregroundColor: const Color(0xFF27421D),
                  side: const BorderSide(color: Color(0xFFD2DEC0), width: 1.5),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(28),
                  ),
                ),
                icon: const Icon(Icons.layers_outlined, size: 18),
                label: const Text(
                  'Field Layers',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _GridPainter extends CustomPainter {
  final Color lineColor;

  _GridPainter({required this.lineColor});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = lineColor
      ..strokeWidth = 1.0;

    const double step = 30.0;

    for (double x = 0; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }

    for (double y = 0; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _GridPainter oldDelegate) =>
      oldDelegate.lineColor != lineColor;
}

class _BottomRightLeafSheetPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final stemPaint = Paint()
      ..color = const Color(0xFF8BAE68).withValues(alpha: 0.35)
      ..strokeWidth = 2.0
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    final leafPaint = Paint()
      ..color = const Color(0xFF7A9D57).withValues(alpha: 0.3)
      ..style = PaintingStyle.fill;

    final leafOutline = Paint()
      ..color = const Color(0xFF5A7A3B).withValues(alpha: 0.2)
      ..strokeWidth = 1.0
      ..style = PaintingStyle.stroke;

    final path = Path()
      ..moveTo(size.width, size.height * 0.75)
      ..quadraticBezierTo(
        size.width * 0.5,
        size.height * 0.65,
        size.width * 0.2,
        size.height * 0.2,
      );

    canvas.drawPath(path, stemPaint);

    _drawLeaf(
      canvas,
      Offset(size.width * 0.75, size.height * 0.7),
      2.2,
      leafPaint,
      leafOutline,
    );
    _drawLeaf(
      canvas,
      Offset(size.width * 0.58, size.height * 0.58),
      -1.8,
      leafPaint,
      leafOutline,
    );
    _drawLeaf(
      canvas,
      Offset(size.width * 0.4, size.height * 0.4),
      2.0,
      leafPaint,
      leafOutline,
    );
  }

  void _drawLeaf(
    Canvas canvas,
    Offset center,
    double angle,
    Paint fill,
    Paint outline,
  ) {
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(angle);

    final leafPath = Path()
      ..moveTo(0, 0)
      ..cubicTo(10, -15, 18, -10, 24, 0)
      ..cubicTo(18, 10, 10, 15, 0, 0);

    canvas.drawPath(leafPath, fill);
    canvas.drawPath(leafPath, outline);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
