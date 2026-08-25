import 'dart:async';
import 'package:flutter/material.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' as mapbox;
import '../../config/map_config.dart';
import '../../models/detection_record.dart';
import '../../models/farm_model.dart';
import '../../models/navigation_models.dart';
import '../../services/auth_service.dart';
import '../../services/detection_repository.dart';
import '../../services/farm_repository.dart';
import '../../services/geometry_service.dart';
import '../../services/location_service.dart';
import '../../services/routing_service.dart';
import 'widgets/farm_marker_sheet.dart';
import 'widgets/navigation_hud.dart';

enum MapInteractionMode {
  normal,
  markingFarm,
  navigating,
}

class MapScreen extends StatefulWidget {
  const MapScreen({super.key});

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  mapbox.MapboxMap? _mapboxMap;
  mapbox.PolygonAnnotationManager? _polygonManager;
  mapbox.PolylineAnnotationManager? _polylineManager;
  mapbox.PointAnnotationManager? _pointManager;

  MapInteractionMode _interactionMode = MapInteractionMode.normal;
  LocationQualityLevel _locationQuality = LocationQualityLevel.unavailable;
  GeoCoordinate? _currentLocation;

  // Farm state
  List<FarmModel> _userFarms = [];
  FarmModel? _activeFarm;
  StreamSubscription<List<FarmModel>>? _farmsSubscription;

  // Realtime Detections
  List<DetectionRecord> _detections = [];
  StreamSubscription<List<DetectionRecord>>? _detectionsSubscription;

  // Farm Creation Mode State
  final List<GeoCoordinate> _markingPoints = [];
  String? _markingValidationError;

  // Active Navigation State
  NavigationProgress? _navProgress;
  StreamSubscription<NavigationProgress>? _navSubscription;
  StreamSubscription<GeoCoordinate>? _locationStreamSubscription;

  bool _isSatellite = true;

  @override
  void initState() {
    super.initState();
    mapbox.MapboxOptions.setAccessToken(MapConfig.mapboxAccessToken);
    _initializeLocationAndStreams();
  }

  @override
  void dispose() {
    _locationStreamSubscription?.cancel();
    _farmsSubscription?.cancel();
    _detectionsSubscription?.cancel();
    _navSubscription?.cancel();
    RoutingService.instance.stopNavigation();
    super.dispose();
  }

  void _initializeLocationAndStreams() async {
    // 1. Check & acquire initial device GPS position
    final pos = await LocationService.instance.getCurrentPosition();
    if (mounted && pos != null) {
      setState(() {
        _currentLocation = pos;
        _locationQuality = LocationService.evaluateQuality(pos.accuracyMeters);
      });
      _moveCameraTo(pos.latitude, pos.longitude, zoom: MapConfig.defaultZoom);
    }

    // 2. Listen to continuous GPS updates
    LocationService.instance.startTracking(distanceFilterMeters: 2);
    _locationStreamSubscription = LocationService.instance.positionStream.listen((newPos) {
      if (!mounted) return;
      setState(() {
        _currentLocation = newPos;
        _locationQuality = LocationService.evaluateQuality(newPos.accuracyMeters);
      });
      _renderMapLayers();
    });

    // 3. Listen to authenticated user's farms
    final uid = AuthService.instance.currentUid;
    if (uid != null) {
      _farmsSubscription = FarmRepository.instance.streamUserFarms(uid).listen((farms) {
        if (!mounted) return;
        setState(() {
          _userFarms = farms;
          if (farms.isNotEmpty && (_activeFarm == null || !farms.any((f) => f.id == _activeFarm!.id))) {
            _activeFarm = farms.first;
          }
        });
        _renderMapLayers();
        if (_activeFarm != null && _interactionMode == MapInteractionMode.normal) {
          _fitCameraToFarm(_activeFarm!);
        }
      });

      // 4. Listen to authenticated user's disease scans
      _detectionsSubscription = DetectionRepository.instance.streamUserDetections(uid).listen((scans) {
        if (!mounted) return;
        setState(() {
          _detections = scans.where((s) => s.hasLocation).toList();
        });
        _renderMapLayers();
      });
    }

    // 5. Listen to routing progress
    _navSubscription = RoutingService.instance.progressStream.listen((progress) {
      if (!mounted) return;
      setState(() {
        _navProgress = progress;
        if (progress.status == NavigationStatus.idle || progress.status == NavigationStatus.failed) {
          _interactionMode = MapInteractionMode.normal;
        } else if (progress.status == NavigationStatus.navigating || progress.status == NavigationStatus.arrived) {
          _interactionMode = MapInteractionMode.navigating;
        }
      });
      _renderMapLayers();
    });
  }

  void _onMapCreated(mapbox.MapboxMap controller) async {
    _mapboxMap = controller;

    _polygonManager = await controller.annotations.createPolygonAnnotationManager();
    _polylineManager = await controller.annotations.createPolylineAnnotationManager();
    _pointManager = await controller.annotations.createPointAnnotationManager();

    _renderMapLayers();

    if (_currentLocation != null) {
      _moveCameraTo(_currentLocation!.latitude, _currentLocation!.longitude);
    }
  }

  void _handleMapTap(double lat, double lng) {
    if (_interactionMode == MapInteractionMode.markingFarm) {
      final newPoint = GeoCoordinate(latitude: lat, longitude: lng);
      setState(() {
        _markingPoints.add(newPoint);
        final validation = GeometryService.validateFarmPolygon(_markingPoints);
        _markingValidationError = _markingPoints.length >= 3 ? validation.errorMessage : null;
      });
      _renderMapLayers();
      return;
    }

    // Check if clicked near an existing disease marker
    if (_interactionMode == MapInteractionMode.normal) {
      final tapCoord = GeoCoordinate(latitude: lat, longitude: lng);
      DetectionRecord? closestScan;
      double minDistance = double.infinity;

      for (final scan in _detections) {
        if (scan.latitude != null && scan.longitude != null) {
          final scanCoord = GeoCoordinate(latitude: scan.latitude!, longitude: scan.longitude!);
          final dist = GeometryService.calculateHaversineDistance(tapCoord, scanCoord);
          if (dist < 35.0 && dist < minDistance) { // Tap tolerance radius 35m
            minDistance = dist;
            closestScan = scan;
          }
        }
      }

      if (closestScan != null) {
        _showScanDetailsModal(closestScan);
      }
    }
  }

  /// Re-renders all dynamic visual overlays (Farm polygon, boundary lines, markers, navigation route).
  void _renderMapLayers() async {
    if (_mapboxMap == null) return;

    try {
      await _polygonManager?.deleteAll();
      await _polylineManager?.deleteAll();
      await _pointManager?.deleteAll();

      // 1. Render Active Farm Boundary Polygon
      if (_activeFarm != null && _activeFarm!.boundary.length >= 3 && _interactionMode != MapInteractionMode.markingFarm) {
        final polygonCoords = _activeFarm!.boundary
            .map((p) => mapbox.Position(p.longitude, p.latitude))
            .toList();
        // Close polygon loop
        polygonCoords.add(mapbox.Position(_activeFarm!.boundary.first.longitude, _activeFarm!.boundary.first.latitude));

        await _polygonManager?.create(
          mapbox.PolygonAnnotationOptions(
            geometry: mapbox.Polygon(coordinates: [polygonCoords]),
            fillColor: Colors.green.withValues(alpha: 0.25).toARGB32(),
            fillOutlineColor: const Color(0xFF2E7D32).toARGB32(),
          ),
        );

        // Boundary outline polyline for crisp border
        final lineCoords = _activeFarm!.boundary
            .map((p) => mapbox.Position(p.longitude, p.latitude))
            .toList();
        lineCoords.add(mapbox.Position(_activeFarm!.boundary.first.longitude, _activeFarm!.boundary.first.latitude));
        await _polylineManager?.create(
          mapbox.PolylineAnnotationOptions(
            geometry: mapbox.LineString(coordinates: lineCoords),
            lineColor: const Color(0xFF4CAF50).toARGB32(),
            lineWidth: 3.5,
          ),
        );
      }

      // 2. Render In-Progress "Mark My Farm" Boundary
      if (_interactionMode == MapInteractionMode.markingFarm && _markingPoints.isNotEmpty) {
        final markLineCoords = _markingPoints
            .map((p) => mapbox.Position(p.longitude, p.latitude))
            .toList();

        if (_markingPoints.length >= 2) {
          await _polylineManager?.create(
            mapbox.PolylineAnnotationOptions(
              geometry: mapbox.LineString(coordinates: markLineCoords),
              lineColor: const Color(0xFFFF9800).toARGB32(),
              lineWidth: 3.0,
            ),
          );
        }

        if (_markingPoints.length >= 3) {
          final markPolygonCoords = List<mapbox.Position>.from(markLineCoords);
          markPolygonCoords.add(mapbox.Position(_markingPoints.first.longitude, _markingPoints.first.latitude));

          await _polygonManager?.create(
            mapbox.PolygonAnnotationOptions(
              geometry: mapbox.Polygon(coordinates: [markPolygonCoords]),
              fillColor: Colors.orange.withValues(alpha: 0.2).toARGB32(),
              fillOutlineColor: Colors.orange.toARGB32(),
            ),
          );
        }
      }

      // 3. Render Active Navigation Route Line
      if (_interactionMode == MapInteractionMode.navigating && _navProgress != null && _navProgress!.routeCoordinates.isNotEmpty) {
        final routeCoords = _navProgress!.routeCoordinates
            .map((c) => mapbox.Position(c.longitude, c.latitude))
            .toList();

        await _polylineManager?.create(
          mapbox.PolylineAnnotationOptions(
            geometry: mapbox.LineString(coordinates: routeCoords),
            lineColor: const Color(0xFF2196F3).toARGB32(),
            lineWidth: 5.0,
          ),
        );
      }

      // 4. Render Disease Scan Markers
      if (_interactionMode == MapInteractionMode.normal) {
        for (final scan in _detections) {
          if (scan.latitude != null && scan.longitude != null) {
            await _pointManager?.create(
              mapbox.PointAnnotationOptions(
                geometry: mapbox.Point(
                  coordinates: mapbox.Position(scan.longitude!, scan.latitude!),
                ),
                iconColor: scan.statusColor.toARGB32(),
                iconSize: 1.3,
                textField: scan.crop,
                textColor: Colors.white.toARGB32(),
                textSize: 11.0,
                textOffset: [0.0, 1.2],
              ),
            );
          }
        }
      }
    } catch (e) {
      debugPrint('[MapScreen] Render annotations error: $e');
    }
  }

  void _moveCameraTo(double lat, double lng, {double zoom = 17.0}) {
    _mapboxMap?.setCamera(
      mapbox.CameraOptions(
        center: mapbox.Point(coordinates: mapbox.Position(lng, lat)),
        zoom: zoom,
      ),
    );
  }

  void _fitCameraToFarm(FarmModel farm) {
    if (farm.boundary.isEmpty || _mapboxMap == null) return;
    final bbox = GeometryService.calculateBoundingBox(farm.boundary);

    final centerLat = (bbox.minLat + bbox.maxLat) / 2.0;
    final centerLng = (bbox.minLng + bbox.maxLng) / 2.0;

    _mapboxMap?.setCamera(
      mapbox.CameraOptions(
        center: mapbox.Point(coordinates: mapbox.Position(centerLng, centerLat)),
        zoom: 16.5,
      ),
    );
  }

  void _startMarkingFarm() {
    setState(() {
      _interactionMode = MapInteractionMode.markingFarm;
      _markingPoints.clear();
      _markingValidationError = null;
    });
    _renderMapLayers();

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Tap on the map around your field to drop boundary corner points.'),
        backgroundColor: Color(0xFF27421D),
        duration: Duration(seconds: 4),
      ),
    );
  }

  void _undoLastMarkingPoint() {
    if (_markingPoints.isEmpty) return;
    setState(() {
      _markingPoints.removeLast();
      final validation = GeometryService.validateFarmPolygon(_markingPoints);
      _markingValidationError = _markingPoints.length >= 3 ? validation.errorMessage : null;
    });
    _renderMapLayers();
  }

  void _cancelMarkingFarm() {
    setState(() {
      _interactionMode = MapInteractionMode.normal;
      _markingPoints.clear();
      _markingValidationError = null;
    });
    _renderMapLayers();
  }

  Future<void> _saveFarmBoundary() async {
    final validation = GeometryService.validateFarmPolygon(_markingPoints);
    if (!validation.isValid) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(validation.errorMessage ?? 'Invalid farm boundary.'),
          backgroundColor: Colors.red.shade700,
        ),
      );
      return;
    }

    final uid = AuthService.instance.currentUid;
    if (uid == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please log in to save your farm.')),
      );
      return;
    }

    // Prompt for farm name
    final nameController = TextEditingController(text: 'Farm ${_userFarms.length + 1}');
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Save Farm Boundary'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Area: ${(GeometryService.calculateGeodesicPolygonArea(_markingPoints) / 10000.0).toStringAsFixed(2)} ha '
              '(${_markingPoints.length} corner points)',
              style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF27421D)),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: nameController,
              decoration: const InputDecoration(
                labelText: 'Farm / Plot Name',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFF27421D)),
            child: const Text('Save Farm'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    final area = GeometryService.calculateGeodesicPolygonArea(_markingPoints);
    final centroid = GeometryService.calculateCentroid(_markingPoints);
    final now = DateTime.now();

    final newFarm = FarmModel(
      id: '',
      userId: uid,
      name: nameController.text.trim().isEmpty ? 'My Farm' : nameController.text.trim(),
      boundary: List.from(_markingPoints),
      center: centroid,
      areaSquareMeters: area,
      createdAt: now,
      updatedAt: now,
    );

    try {
      final savedId = await FarmRepository.instance.saveFarm(newFarm);
      setState(() {
        _activeFarm = FarmModel(
          id: savedId,
          userId: uid,
          name: newFarm.name,
          boundary: newFarm.boundary,
          center: newFarm.center,
          areaSquareMeters: newFarm.areaSquareMeters,
          createdAt: now,
          updatedAt: now,
        );
        _interactionMode = MapInteractionMode.normal;
        _markingPoints.clear();
      });

      _renderMapLayers();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Farm "${newFarm.name}" saved successfully!'),
            backgroundColor: const Color(0xFF2E7D32),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to save farm: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  void _showScanDetailsModal(DetectionRecord scan) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => FarmMarkerSheet(
        scan: scan,
        currentLocation: _currentLocation,
        onNavigate: () {
          Navigator.pop(ctx);
          _startNavigatingToScan(scan);
        },
      ),
    );
  }

  void _startNavigatingToScan(DetectionRecord scan) async {
    if (_currentLocation == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Acquiring your current GPS position...')),
      );
      final pos = await LocationService.instance.getCurrentPosition();
      if (pos == null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Cannot navigate: GPS position unavailable.'), backgroundColor: Colors.red),
          );
        }
        return;
      }
      _currentLocation = pos;
    }

    final progress = await RoutingService.instance.startNavigation(
      currentPosition: _currentLocation!,
      destinationScan: scan,
    );

    setState(() {
      _navProgress = progress;
      _interactionMode = MapInteractionMode.navigating;
    });

    _renderMapLayers();

    // Focus camera on route origin and destination
    if (scan.latitude != null && scan.longitude != null) {
      final midLat = (_currentLocation!.latitude + scan.latitude!) / 2.0;
      final midLng = (_currentLocation!.longitude + scan.longitude!) / 2.0;
      _moveCameraTo(midLat, midLng, zoom: 18.0);
    }
  }

  void _stopNavigation() {
    RoutingService.instance.stopNavigation();
    setState(() {
      _interactionMode = MapInteractionMode.normal;
      _navProgress = null;
    });
    _renderMapLayers();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF27421D),
      appBar: AppBar(
        backgroundColor: const Color(0xFF27421D),
        elevation: 0,
        scrolledUnderElevation: 0,
        title: Text(
          _interactionMode == MapInteractionMode.markingFarm
              ? 'Mark Farm Boundary'
              : (_interactionMode == MapInteractionMode.navigating ? 'Navigating Field' : 'Farm Map'),
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.bold,
            fontSize: 20,
          ),
        ),
        centerTitle: true,
        actions: [
          // Toggle Style (Satellite / Outdoors)
          IconButton(
            icon: Icon(
              _isSatellite ? Icons.satellite_alt : Icons.map_outlined,
              color: Colors.white,
            ),
            tooltip: _isSatellite ? 'Outdoors Map' : 'Satellite View',
            onPressed: () {
              setState(() {
                _isSatellite = !_isSatellite;
              });
              _mapboxMap?.loadStyleURI(
                _isSatellite ? MapConfig.satelliteStyleUri : MapConfig.outdoorsStyleUri,
              );
            },
          ),
          // Recentre GPS
          IconButton(
            icon: const Icon(Icons.my_location, color: Colors.white),
            tooltip: 'My Location',
            onPressed: () async {
              final pos = await LocationService.instance.getCurrentPosition();
              if (pos != null) {
                _moveCameraTo(pos.latitude, pos.longitude, zoom: MapConfig.defaultZoom);
              }
            },
          ),
        ],
      ),
      body: Stack(
        children: [
          // 1. Real Mapbox Interactive Map
          mapbox.MapWidget(
            key: const ValueKey('farm_mapbox_widget'),
            styleUri: _isSatellite ? MapConfig.satelliteStyleUri : MapConfig.outdoorsStyleUri,
            onMapCreated: _onMapCreated,
            // ignore: deprecated_member_use
            onTapListener: (context) {
              _handleMapTap(
                context.point.coordinates.lat.toDouble(),
                context.point.coordinates.lng.toDouble(),
              );
            },
          ),

          // 2. Navigation HUD (When Navigating)
          if (_interactionMode == MapInteractionMode.navigating && _navProgress != null)
            Positioned(
              top: 12,
              left: 16,
              right: 16,
              child: NavigationHud(
                progress: _navProgress!,
                onStop: _stopNavigation,
              ),
            ),

          // 3. Farm Marking Toolbar (When Marking Boundary)
          if (_interactionMode == MapInteractionMode.markingFarm)
            Positioned(
              top: 12,
              left: 16,
              right: 16,
              child: _buildFarmMarkingHeader(),
            ),

          // 4. Floating GPS Accuracy & Farm Info Badge
          if (_interactionMode == MapInteractionMode.normal)
            Positioned(
              top: 12,
              left: 16,
              child: _buildGpsAndFarmBadge(),
            ),

          // 5. Normal Bottom Actions (Mark Farm / Fit Farm / Scans Summary)
          if (_interactionMode == MapInteractionMode.normal)
            Positioned(
              bottom: 24,
              left: 16,
              right: 16,
              child: _buildNormalBottomBar(),
            ),

          // 6. Farm Marking Bottom Action Buttons
          if (_interactionMode == MapInteractionMode.markingFarm)
            Positioned(
              bottom: 24,
              left: 16,
              right: 16,
              child: _buildFarmMarkingBottomBar(),
            ),
        ],
      ),
    );
  }

  Widget _buildGpsAndFarmBadge() {
    Color badgeColor = Colors.grey;
    String statusText = 'Acquiring GPS';

    switch (_locationQuality) {
      case LocationQualityLevel.high:
        badgeColor = const Color(0xFF4CAF50);
        statusText = 'GPS ±${_currentLocation?.accuracyMeters?.toStringAsFixed(1) ?? "0"}m';
        break;
      case LocationQualityLevel.acceptable:
        badgeColor = const Color(0xFFFF9800);
        statusText = 'GPS ±${_currentLocation?.accuracyMeters?.toStringAsFixed(1) ?? "0"}m';
        break;
      case LocationQualityLevel.poor:
        badgeColor = const Color(0xFFF44336);
        statusText = 'Weak GPS (±${_currentLocation?.accuracyMeters?.toStringAsFixed(0) ?? "0"}m)';
        break;
      case LocationQualityLevel.unavailable:
        badgeColor = Colors.grey;
        statusText = 'No GPS Signal';
        break;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // GPS Accuracy Badge
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.75),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: badgeColor, width: 1.2),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircleAvatar(radius: 4, backgroundColor: badgeColor),
              const SizedBox(width: 6),
              Text(
                statusText,
                style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),

        // Active Farm Badge
        if (_activeFarm != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: const Color(0xFF27421D).withValues(alpha: 0.85),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.agriculture, color: Color(0xFF81C784), size: 14),
                const SizedBox(width: 6),
                Text(
                  '${_activeFarm!.name} (${_activeFarm!.formattedArea})',
                  style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildNormalBottomBar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFFF3F5EA),
        borderRadius: BorderRadius.circular(24),
        boxShadow: const [
          BoxShadow(color: Colors.black26, blurRadius: 10, offset: Offset(0, 4)),
        ],
      ),
      child: Row(
        children: [
          // Disease scan count
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _activeFarm != null ? _activeFarm!.name : 'No Farm Saved',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Color(0xFF27421D)),
                ),
                Text(
                  '${_detections.length} geotagged scans',
                  style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                ),
              ],
            ),
          ),

          // Fit Farm to Screen
          if (_activeFarm != null) ...[
            IconButton.filledTonal(
              icon: const Icon(Icons.crop_free, size: 20),
              tooltip: 'Fit Farm',
              onPressed: () => _fitCameraToFarm(_activeFarm!),
            ),
            const SizedBox(width: 8),
          ],

          // Mark My Farm Button
          FilledButton.icon(
            onPressed: _startMarkingFarm,
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF27421D),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
            ),
            icon: Icon(_activeFarm == null ? Icons.add_location_alt : Icons.edit_location_alt, size: 18),
            label: Text(_activeFarm == null ? 'Mark My Farm' : 'Edit Farm'),
          ),
        ],
      ),
    );
  }

  Widget _buildFarmMarkingHeader() {
    final area = GeometryService.calculateGeodesicPolygonArea(_markingPoints);
    final formattedArea = (area / 10000.0).toStringAsFixed(2);

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.8),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Icon(Icons.touch_app, color: Color(0xFFFFB74D), size: 18),
              const SizedBox(width: 8),
              Text(
                'Points: ${_markingPoints.length} | Area: $formattedArea ha',
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
              ),
            ],
          ),
          if (_markingValidationError != null) ...[
            const SizedBox(height: 4),
            Text(
              _markingValidationError!,
              style: const TextStyle(color: Color(0xFFFF8A80), fontSize: 11),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildFarmMarkingBottomBar() {
    final bool canSave = _markingPoints.length >= 3 && _markingValidationError == null;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFF3F5EA),
        borderRadius: BorderRadius.circular(24),
        boxShadow: const [
          BoxShadow(color: Colors.black26, blurRadius: 10, offset: Offset(0, 4)),
        ],
      ),
      child: Row(
        children: [
          // Cancel
          TextButton(
            onPressed: _cancelMarkingFarm,
            child: const Text('Cancel', style: TextStyle(color: Colors.black54)),
          ),
          const Spacer(),

          // Undo Point
          IconButton.outlined(
            icon: const Icon(Icons.undo, size: 20),
            tooltip: 'Undo Last Point',
            onPressed: _markingPoints.isNotEmpty ? _undoLastMarkingPoint : null,
          ),
          const SizedBox(width: 8),

          // Save Boundary
          FilledButton.icon(
            onPressed: canSave ? _saveFarmBoundary : null,
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF27421D),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
            ),
            icon: const Icon(Icons.check, size: 18),
            label: const Text('Save Boundary'),
          ),
        ],
      ),
    );
  }
}
