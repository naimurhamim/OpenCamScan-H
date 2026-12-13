# OpenCamScan-H

Free, open-source, lightweight, 100% offline document scanner for Android built with Flutter and OpenCV (`opencv_dart`).

## Features

- **100% Offline & Private**: Zero `INTERNET` permission in the Android manifest, no cloud uploads, no ads, no analytics.
- **Custom OpenCV Pipeline**:
  - Multi-candidate edge detection (auto-threshold Canny, adaptive threshold, HSV saturation channel) with geometric quadrilateral scoring and Hough-line intersection fallback.
  - Temporal live quad smoothing with auto-capture stability trigger.
  - Capture-time high-resolution corner refinement.
  - Interactive manual corner & edge-midpoint adjustment with a live magnifier loupe.
  - Cubic perspective warp (`warpPerspective`).
  - Document filters: Original, Magic Color (shadow illumination division + contrast + unsharp), Grayscale (CLAHE), B&W (shadow removal + adaptive threshold), and Lighten.
- **Multi-page Documents & Export**: Reorder, rotate, re-crop, filter, and export to PDF (A4, Letter, or Fit Image with Small/Medium/Best quality) or JPG.
- **Glassmorphism UI**: Light & Dark frosted glass surfaces with bundled offline `Manrope` typography.

## Build Steps

1. Install Flutter (3.38+ / Dart 3.10+ for Native Assets hooks) and Android SDK with NDK + CMake.
2. Fetch dependencies:
   ```sh
   flutter pub get
   ```
3. Build release split APKs (the first build compiles OpenCV from source for `core`, `imgproc`, and `imgcodecs`):
   ```sh
   flutter build apk --release --split-per-abi --target-platform android-arm64,android-arm
   ```

## Open-Source Credits & Licenses

- **OpenCamScan-H**: MIT License (Copyright 2026 Naimur Hamim).
- **OpenCV / `opencv_dart` (`dartcv4`)**: Apache License 2.0 (<https://opencv.org/>, <https://github.com/rainyl/opencv_dart>).
- **Manrope Font**: SIL Open Font License 1.1 (`assets/fonts/OFL.txt`).
