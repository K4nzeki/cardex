# Automatic Scanning and Search Plan

## Objective
Implement an automatic "Snap, Scan, and Search" flow where the app automatically captures a frame, extracts the Name and Collector Number, and performs a search in the local catalog.

## Phase 1: Automation Flow
- [ ] Implement an auto-trigger mechanism in `ScannerScreen` that periodically checks for "stable" frames (using `ScanLockDetector` and the existing sharpness evaluation).
- [ ] Once a stable frame is detected, auto-trigger the "snap" (stop the image stream).
- [ ] Directly trigger the Name and Collector Number extraction pipeline on the snapped image.
- [ ] Immediately pass the results to the local catalog search logic.

## Phase 2: Performance Optimization
- [ ] Bypass all UI-feedback delays to make the transition from stream to result as fast as possible.
- [ ] Ensure the catalog search runs immediately upon parsing the name and collector number.

## Phase 3: Validation
- [ ] Verify that the auto-snap mechanism behaves reliably under different lighting conditions.
- [ ] Ensure no unnecessary UI states (like loading spinners or intermediate confirmations) block the fast path.
