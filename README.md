# Base Mobile Application

Initial base mobile application structure for SIH 2026 (Problem Statement 26131: Early detection and management of crop diseases and pest infestations).

This repository currently hosts the foundational Flutter mobile client with real device hardware integration (Camera and Foreground GPS Location) and an Assistant conversational interface shell. All advanced subsystems (ML/CV, Hybrid RAG, LLMs, advanced GIS algorithms, backend services) will be integrated in subsequent phases once developed by their respective owners.

---

## Current Scope & Capabilities

The application contains the mobile client foundation with bottom navigation across four core sections:

1. **Scan Screen (Real Camera Hardware)**:
   - Dynamic camera permission handling (granted, denied, permanently denied, unavailable).
   - Live hardware camera preview feed with pause/resume and front/rear lens switching.
   - High-resolution photograph capture stored locally.
   - Modular metadata extraction (file path, resolution, timestamp, file size, GPS geotagging hooks) designed for future ML consumers.
   - Clear diagnostic placeholder: *"ML analysis will be connected here."*

2. **Map Screen (Real GPS Location)**:
   - Dynamic location permission handling and device location services detection.
   - Real-time GPS coordinate acquisition (`Latitude: XX.XXXXXX`, `Longitude: XX.XXXXXX`).
   - Live movement tracking stream with distance filter updates (accuracy, altitude, speed).
   - Interactive location status and visual canvas marker presentation.
   - Recenter and field layer control hooks.

3. **Assistant Screen (Conversational UI Shell)**:
   - Header with clear conversation action.
   - Interactive chat message feed with user and assistant message bubbles.
   - Empty state prompt: *"Ask about your crop, disease, pest or field."*
   - Typing/thinking indicator state.
   - Modular mock response handler (*"AI assistant integration will be connected here."*) decoupled for future Hybrid RAG / Local LLM integration.

4. **Profile Screen**:
   - User avatar presentation.
   - Basic information placeholders (User Name, Location, Preferred Language, Registered Fields/Plots).

---

## Device Permissions Configured

### Android (`AndroidManifest.xml`)
- `android.permission.CAMERA`: Live viewfinder and photo capture.
- `android.permission.ACCESS_FINE_LOCATION`: High-accuracy GPS positioning.
- `android.permission.ACCESS_COARSE_LOCATION`: Approximate network-based location fallback.

### iOS (`Info.plist`)
- `NSCameraUsageDescription`: *"Camera permission is required to scan your crop."*
- `NSLocationWhenInUseUsageDescription`: *"Location permission is required to locate your field."*

---

## Future Integrations (Not Implemented in this Base Version)

The following components are **NOT** part of this base application and will be integrated in future development cycles:
- Machine Learning & Computer Vision pipelines (disease/pest classification, on-device inference engines)
- Hybrid RAG & LLM advisory systems
- GIS routing, walking boundary capture, and disease hotspot algorithms
- Multilingual translation/localization systems
- Environmental & risk assessment engines
- Backend services, authentication, and persistent cloud databases

---

## Prerequisites

- **Flutter SDK**: `>= 3.41.0` (Dart SDK `^3.11.0`)
- Connected physical device (e.g. Android phone) or emulator/simulator with camera/location support

---

## Getting Started

1. Navigate to the mobile project directory:
   ```bash
   cd mobile
   ```

2. Fetch dependencies:
   ```bash
   flutter pub get
   ```

3. Run static analysis:
   ```bash
   flutter analyze
   ```

4. Run tests:
   ```bash
   flutter test
   ```

5. Launch on connected device:
   ```bash
   # Run on default connected device
   flutter run

   # Or run on specific device
   flutter run -d <DEVICE_ID>
   ```

---

## Directory Structure

```
mobile/
├── android/                               # Android manifest & native configuration
├── ios/                                   # iOS Info.plist & native configuration
├── lib/
│   ├── main.dart                          # Application entry point
│   ├── app/
│   │   ├── app.dart                       # Root MaterialApp configuration
│   │   └── theme/
│   │       └── app_theme.dart             # Application theme definition
│   └── screens/
│       ├── main_navigation_screen.dart    # Shell with 4-Item Bottom Navigation Bar
│       ├── scan/
│       │   └── scan_screen.dart           # Real Camera preview & photo capture
│       ├── map/
│       │   └── map_screen.dart            # Real GPS location & live position stream
│       ├── assistant/
│       │   ├── assistant_screen.dart      # Chat UI shell & mock response handler
│       │   └── models/
│       │       └── chat_message.dart      # Minimal ChatMessage model
│       └── profile/
│           └── profile_screen.dart        # Profile & user info placeholders
└── test/
    └── widget_test.dart                   # Navigation and screen widget tests
```
