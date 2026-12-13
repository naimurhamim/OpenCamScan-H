# Contributing to OpenCamScan-H

Thank you for your interest in contributing to **OpenCamScan-H**! We welcome bug reports, feature suggestions, UI/UX refinements, documentation improvements, and code pull requests.

By participating in this project, you agree to abide by our [Code of Conduct](CODE_OF_CONDUCT.md).

---

## Core Project Principles

Any contribution should respect the core goals of OpenCamScan-H:

1. **100% Free & Ad-Free:** Never introduce ads, paywalls, tracking SDKs, or locked premium tiers.
2. **Offline-First & Private:** Document detection, enhancement, local storage, and PDF/JPG export must work completely offline without uploading user files. Network access is strictly limited to explicit release update checks (and any future strictly opt-in user-owned backup).
3. **Lightweight & Fast:** Keep APK size, memory usage, and capture latency as low as practical.
4. **Clean, Intuitive UX:** Keep workflows simple and familiar without clutter.

---

## Ways to Contribute

- **Report Bugs:** Found a crash, edge-detection miss, or UI glitch? Open a [Bug Report](.github/ISSUE_TEMPLATE/bug_report.md).
- **Suggest Features:** Have an idea for a new offline tool or workflow improvement? Open a [Feature Request](.github/ISSUE_TEMPLATE/feature_request.md).
- **Improve Documentation:** Fix typos, clarify guides, or improve screenshots.
- **Submit Code & Tests:** Pick up an open issue or propose an enhancement via a Pull Request.

---

## Reporting Issues

Before opening a new issue:

1. Check existing open and closed issues to avoid duplicates.
2. Include your **device model**, **Android version**, and **OpenCamScan-H app version** (shown in **Me → OpenCamScan-H**).
3. For scan/edge issues, describe the lighting/background conditions or attach a sample screenshot if possible.

---

## Development Setup

Developers contributing code will need:

- **Flutter SDK** (`3.38+` / Dart `3.10+` for Native Assets hooks)
- **Android SDK** with **NDK** and **CMake** (first build compiles native OpenCV modules `core`, `imgproc`, and `imgcodecs` via `dartcv4`)

### 1. Fork & Clone

```bash
git clone https://github.com/<your-username>/OpenCamScan-H.git
cd OpenCamScan-H
flutter pub get
```

### 2. Run Analysis & Tests

Before pushing changes, verify everything builds and passes cleanly:

```bash
flutter analyze
flutter test
```

### 3. Build Release APK

```bash
flutter build apk --release --split-per-abi --target-platform android-arm64
```

To build both `arm64-v8a` and `armeabi-v7a`:

```bash
flutter build apk --release --split-per-abi --target-platform android-arm64,android-arm
```

---

## Pull Request Process

1. Create a focused branch from `master` (e.g., `fix/edge-detection-contrast` or `feat/id-card-layout`).
2. Write clear, focused commits without bundling unrelated edits.
3. Preserve existing docstrings/comments unrelated to your change and add concise tests for new behavior or bug fixes.
4. Ensure `flutter analyze` reports **no issues** and all `flutter test` suites pass.
5. Update `CHANGELOG.md` under `[Unreleased]` for user-visible changes, and include screenshots or screen recordings for UI updates.
6. Fill out the [Pull Request Template](.github/PULL_REQUEST_TEMPLATE.md) clearly when submitting.

---

## Questions?

Feel free to open a GitHub issue for questions, or reach out to the maintainer at [rashidn290@gmail.com](mailto:rashidn290@gmail.com).
