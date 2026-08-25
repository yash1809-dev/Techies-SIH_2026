import 'package:flutter_test/flutter_test.dart';
import 'package:app/models/farm_model.dart';
import 'package:app/models/detection_record.dart';
import 'package:app/models/navigation_models.dart';
import 'package:app/services/geometry_service.dart';
import 'package:app/services/location_service.dart';

void main() {
  group('GeometryService & Farm Polygon Tests', () {
    test('Valid non-intersecting quadrilateral polygon passes validation', () {
      // 4 corners of a farm in India (~20.0° N, 75.0° E)
      const points = [
        GeoCoordinate(latitude: 20.0000, longitude: 75.0000),
        GeoCoordinate(latitude: 20.0010, longitude: 75.0000),
        GeoCoordinate(latitude: 20.0010, longitude: 75.0010),
        GeoCoordinate(latitude: 20.0000, longitude: 75.0010),
      ];

      final result = GeometryService.validateFarmPolygon(points);
      expect(result.isValid, isTrue);
      expect(result.errorMessage, isNull);

      final area = GeometryService.calculateGeodesicPolygonArea(points);
      expect(area, greaterThan(1000.0)); // ~11,000 m² (~1.1 ha)

      final centroid = GeometryService.calculateCentroid(points);
      expect(centroid.latitude, closeTo(20.0005, 0.0001));
      expect(centroid.longitude, closeTo(75.0005, 0.0001));
    });

    test('Self-intersecting bowtie polygon fails validation with descriptive message', () {
      // Bowtie polygon: (0,0) -> (1,1) -> (0,1) -> (1,0)
      const selfIntersecting = [
        GeoCoordinate(latitude: 20.0000, longitude: 75.0000),
        GeoCoordinate(latitude: 20.0010, longitude: 75.0010),
        GeoCoordinate(latitude: 20.0000, longitude: 75.0010),
        GeoCoordinate(latitude: 20.0010, longitude: 75.0000),
      ];

      final result = GeometryService.validateFarmPolygon(selfIntersecting);
      expect(result.isValid, isFalse);
      expect(result.errorMessage, contains('self-intersect'));
    });

    test('Collinear points fail validation', () {
      const collinear = [
        GeoCoordinate(latitude: 20.0000, longitude: 75.0000),
        GeoCoordinate(latitude: 20.0010, longitude: 75.0000),
        GeoCoordinate(latitude: 20.0020, longitude: 75.0000),
      ];

      final result = GeometryService.validateFarmPolygon(collinear);
      expect(result.isValid, isFalse);
      expect(result.errorMessage, contains('straight line'));
    });

    test('Fewer than 3 points fail validation', () {
      const twoPoints = [
        GeoCoordinate(latitude: 20.0000, longitude: 75.0000),
        GeoCoordinate(latitude: 20.0010, longitude: 75.0000),
      ];

      final result = GeometryService.validateFarmPolygon(twoPoints);
      expect(result.isValid, isFalse);
      expect(result.errorMessage, contains('at least 3'));
    });

    test('Point-in-polygon correctly identifies interior and exterior coordinates', () {
      const farm = [
        GeoCoordinate(latitude: 20.0000, longitude: 75.0000),
        GeoCoordinate(latitude: 20.0020, longitude: 75.0000),
        GeoCoordinate(latitude: 20.0020, longitude: 75.0020),
        GeoCoordinate(latitude: 20.0000, longitude: 75.0020),
      ];

      const insidePoint = GeoCoordinate(latitude: 20.0010, longitude: 75.0010);
      const outsidePoint = GeoCoordinate(latitude: 20.0030, longitude: 75.0030);

      expect(GeometryService.isPointInsidePolygon(insidePoint, farm), isTrue);
      expect(GeometryService.isPointInsidePolygon(outsidePoint, farm), isFalse);
    });

    test('Haversine distance and bearing calculation produce accurate geospatial metrics', () {
      const p1 = GeoCoordinate(latitude: 20.0000, longitude: 75.0000);
      const p2 = GeoCoordinate(latitude: 20.0010, longitude: 75.0000);

      final distance = GeometryService.calculateHaversineDistance(p1, p2);
      // 0.001 degree of latitude is approximately 111.1 meters
      expect(distance, closeTo(111.2, 2.0));

      final bearing = GeometryService.calculateBearing(p1, p2);
      // Directly north is 0 degrees (or 360)
      expect(bearing, closeTo(0.0, 1.0));
    });
  });

  group('FarmModel & Geotagged DetectionRecord Serialization', () {
    test('FarmModel serializes to and from Map correctly', () {
      final now = DateTime.now();
      final farm = FarmModel(
        id: 'farm_123',
        userId: 'user_abc',
        name: 'South Field Plot',
        boundary: const [
          GeoCoordinate(latitude: 20.1, longitude: 75.1),
          GeoCoordinate(latitude: 20.2, longitude: 75.1),
          GeoCoordinate(latitude: 20.2, longitude: 75.2),
        ],
        center: const GeoCoordinate(latitude: 20.166, longitude: 75.133),
        areaSquareMeters: 45000.0,
        createdAt: now,
        updatedAt: now,
      );

      final map = farm.toMap();
      expect(map['id'], 'farm_123');
      expect(map['userId'], 'user_abc');
      expect((map['boundary'] as List).length, 3);
      expect(map['areaSquareMeters'], 45000.0);

      final restored = FarmModel.fromMap(map, 'farm_123');
      expect(restored.id, farm.id);
      expect(restored.name, 'South Field Plot');
      expect(restored.boundary.length, 3);
      expect(restored.center.latitude, closeTo(20.166, 0.001));
    });

    test('DetectionRecord serializes with GPS metadata and validates hasLocation', () {
      final now = DateTime.now();
      final record = DetectionRecord(
        id: 'scan_456',
        userId: 'user_abc',
        crop: 'Soybean',
        prediction: 'soybean_whitefly',
        condition: 'Whitefly',
        confidence: 0.962,
        status: 'validTarget',
        latitude: 20.12345,
        longitude: 75.67890,
        accuracyMeters: 3.8,
        farmId: 'farm_123',
        createdAt: now,
      );

      expect(record.hasLocation, isTrue);
      expect(record.confidencePercentage, '96.2%');

      final map = record.toMap();
      expect(map['latitude'], 20.12345);
      expect(map['longitude'], 75.67890);
      expect(map['accuracyMeters'], 3.8);
      expect(map['farmId'], 'farm_123');

      final restored = DetectionRecord.fromMap(map, 'scan_456');
      expect(restored.latitude, 20.12345);
      expect(restored.longitude, 75.67890);
      expect(restored.accuracyMeters, 3.8);
      expect(restored.hasLocation, isTrue);
    });

    test('LocationService accurately evaluates GPS quality levels', () {
      expect(LocationService.evaluateQuality(3.0), LocationQualityLevel.high);
      expect(LocationService.evaluateQuality(15.0), LocationQualityLevel.acceptable);
      expect(LocationService.evaluateQuality(35.0), LocationQualityLevel.poor);
      expect(LocationService.evaluateQuality(null), LocationQualityLevel.unavailable);
    });
  });

  group('NavigationModels & Dynamic Progress Calculations', () {
    test('NavigationProgress formats remaining distance and ETA cleanly', () {
      const origin = GeoCoordinate(latitude: 20.000, longitude: 75.000);
      const dest = GeoCoordinate(latitude: 20.001, longitude: 75.001);

      const nav = NavigationProgress(
        status: NavigationStatus.navigating,
        currentPosition: origin,
        destination: dest,
        routeCoordinates: [origin, dest],
        distanceRemainingMeters: 45.0,
        estimatedSeconds: 38,
        bearingDegrees: 45.0,
        hasArrived: false,
        isFarmLocalRoute: true,
      );

      expect(nav.formattedDistance, '45 m');
      expect(nav.formattedEta, '38 sec');
      expect(nav.hasArrived, isFalse);
    });
  });
}
