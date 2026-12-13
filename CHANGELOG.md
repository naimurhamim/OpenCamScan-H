# Changelog

All notable user-facing changes to **OpenCamScan-H** will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

---

## [1.0.2] - 2026-12-13

### Added
- **One-Tap In-App Update Installer:** Downloads GitHub Release APKs right inside the app with a live progress dialog and opens Android's native Package Installer without leaving the app.
- **ID Cards Dual-Sided Scan Layout:** Guided Front & Back ID card capture that auto-crops both sides and arranges them cleanly onto one print-ready white A4 page.
- **Custom Signatures (`Sign`):** Smoothly draw signatures with finger (Black, Blue, or Red ink, adjustable stroke thickness) or scan a paper signature with automatic transparent background extraction, save reusable signatures offline, and drag/resize/rotate them anywhere on a document page.
- **User-Defined Watermarks (`Add Watermark`):** Add customizable single or tiled diagonal text watermarks with live preview (adjustable text, color, opacity, font size, angle, and **Apply to all pages**).
- **Universal Android Package + Instant Dart Updates:** Switched to a single Universal APK for simpler installs across all Android devices.

## [1.0.1] - 2026-12-13

### Added
- **Automatic Hidden Update Prompt:** Silently checks GitHub Releases on app launch and automatically opens the Update dialog showing release notes with **Update Now** and **Later** actions.
- **ABI-Matched Split APK Downloads:** Automatically selects the matching Android architecture APK (`arm64-v8a`, `armeabi-v7a`, or `x86_64`) during in-app updates.
- **Star on GitHub Support Card:** Added a repository link and Star prompt at the bottom of **Me** settings.
- **Permanent Release Signing:** Signed release APKs with a permanent release key so future updates install cleanly without losing saved documents.

## [1.0.0] - 2026-12-13

### Added
- **100% Offline Android Document Scanner:** Scan single or multi-page documents on-device with zero ads, watermarks, telemetry, or account requirements.
- **Familiar 4-Tab Interface (`Home`, `Files`, `Tools`, `Me`):** Frosted Glassmorphism UI supporting Light and Dark themes with quick search, List/Grid toggle, local folders, move-to-folder, and batch delete.
- **CamScanner-Style Capture Flow:**
  - Clean, uncropped `4:3` camera viewfinder with **Single** mode (instant review) and **Batch** mode (bottom-right stacked thumbnail dock with count badge, fly-to-thumbnail animation, and left Undo).
  - Anti-shake steady capture to prevent blurry photos, plus native shutter sound, haptic feedback, tap-to-focus, and flash modes (`Off` / `Auto` / `Torch`).
- **Dark Studio Review & Edit Carousel:** Horizontal page carousel with inline editable title, **Compare** (original vs enhanced), per-page **Retake**, **Rotate Left**, **Crop**, **Delete**, scan-line processing animation, and **Apply filter to all pages**.
- **Precision Edge Detection & Manual Crop:** Outer paper edge detection that ignores drawn inner notebook boxes, plus manual 4-corner and edge-midpoint handles with a magnifier loupe.
- **Non-Destructive Enhancement Filters:** `Original`, `Magic Color`, `Grayscale`, `B&W`, and `Lighten`, along with `Brightness` and `Contrast` controls.
- **Watermark-Free Export & Sharing:** Export multi-page PDFs (`A4`, `Letter`, `Fit Image` across `Small`, `Medium`, `Best` quality) or crisp JPG images.
- **CamScanner Migration:** Import existing PDFs and image batches via bulk import or Android Share-to-App while preserving original document titles and timestamps.
- **GitHub Update Checker:** Check for new app releases directly from `Me → Check for Updates` or top update banner.
