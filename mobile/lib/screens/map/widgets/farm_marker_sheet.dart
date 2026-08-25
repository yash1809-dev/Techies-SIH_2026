import 'dart:io';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../../models/detection_record.dart';
import '../../../models/farm_model.dart';
import '../../../services/geometry_service.dart';

/// Modal bottom sheet displaying detailed dynamic metrics for a tapped disease scan marker.
class FarmMarkerSheet extends StatelessWidget {
  final DetectionRecord scan;
  final GeoCoordinate? currentLocation;
  final VoidCallback onNavigate;

  const FarmMarkerSheet({
    super.key,
    required this.scan,
    this.currentLocation,
    required this.onNavigate,
  });

  @override
  Widget build(BuildContext context) {
    final double? distanceMeters = (currentLocation != null && scan.latitude != null && scan.longitude != null)
        ? GeometryService.calculateHaversineDistance(
            currentLocation!,
            GeoCoordinate(latitude: scan.latitude!, longitude: scan.longitude!),
          )
        : null;

    final formattedDate = DateFormat('MMM dd, yyyy • hh:mm a').format(scan.createdAt);

    return Container(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
      decoration: const BoxDecoration(
        color: Color(0xFFFAFCF5),
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        boxShadow: [
          BoxShadow(color: Colors.black26, blurRadius: 16, offset: Offset(0, -4)),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Drag handle
          Center(
            child: Container(
              width: 40,
              height: 4,
              margin: const EdgeInsets.only(bottom: 16),
              decoration: BoxDecoration(
                color: const Color(0xFFC4D1B5),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),

          // Header: Condition & Crop Title + Status badge
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      scan.displayTitle,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF27421D),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      formattedDate,
                      style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: scan.statusColor.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: scan.statusColor, width: 1.2),
                ),
                child: Text(
                  scan.confidencePercentage,
                  style: TextStyle(
                    color: scan.statusColor,
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Details Grid (GPS Coordinates, Accuracy, Distance)
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFF3F5EA),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Coordinates:', style: TextStyle(fontSize: 12, color: Colors.black54)),
                    Text(
                      '${scan.latitude?.toStringAsFixed(5) ?? "N/A"}, ${scan.longitude?.toStringAsFixed(5) ?? "N/A"}',
                      style: const TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.bold, fontSize: 12),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('GPS Accuracy:', style: TextStyle(fontSize: 12, color: Colors.black54)),
                    Text(
                      '±${scan.accuracyMeters?.toStringAsFixed(1) ?? "N/A"} m',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                    ),
                  ],
                ),
                if (distanceMeters != null) ...[
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Distance From You:', style: TextStyle(fontSize: 12, color: Colors.black54)),
                      Text(
                        distanceMeters < 1000
                            ? '${distanceMeters.toStringAsFixed(0)} m'
                            : '${(distanceMeters / 1000).toStringAsFixed(2)} km',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF2E7D32),
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Image preview if local file exists
          if (scan.imageUrl != null && File(scan.imageUrl!).existsSync())
            Container(
              height: 110,
              margin: const EdgeInsets.only(bottom: 16),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                image: DecorationImage(
                  image: FileImage(File(scan.imageUrl!)),
                  fit: BoxFit.cover,
                ),
              ),
            ),

          // Action Buttons: Navigate Here & Consult Assistant
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: onNavigate,
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF27421D),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  ),
                  icon: const Icon(Icons.navigation, size: 18),
                  label: const Text('Navigate Here', style: TextStyle(fontWeight: FontWeight.bold)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
