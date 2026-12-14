# Cardex Implementation Plan

This plan outlines the steps to build the full card catalog, theme, and search functionality for the Cardex app.

## User Review Required

- This plan involves significant data handling and UI changes.
- I will be implementing the requested jobs in strict order.
- The full card catalog download (~500MB) will be handled with a resume-able script.

## Open Questions

- None at this time.

## Proposed Changes

### Job 1: Theme (`AppTheme`)
- [MODIFY] [app_theme.dart](/home/chachie/StudioProjects/cardex/lib/core/app_theme.dart): Add new color constants and `typeStyle` helper.
- [NEW] [app_theme_test.dart](/home/chachie/StudioProjects/cardex/test/app_theme_test.dart): Verify palette values.

### Job 2: Browse Screen
- [MODIFY] [browse_screen.dart](/home/chachie/StudioProjects/cardex/lib/screens/browse_screen.dart): Implement lazy grid UI, integrate `AppTheme` and `DatabaseService.searchCardsPaged`.
- [MODIFY] [card_model.dart](/home/chachie/StudioProjects/cardex/lib/models/card_model.dart): Add `types` field.
- [MODIFY] [database_service.dart](/home/chachie/StudioProjects/cardex/lib/database/database_service.dart): Bump version, add migration, update `upsertCard`.

### Job 3: Data Download
- [NEW] [download_cards.py](/home/chachie/StudioProjects/cardex/tools/download_cards.py): Python script for downloading images (WebP) and card data.
- [MODIFY] [card_face.dart](/home/chachie/StudioProjects/cardex/lib/widgets/card_face.dart): Update to load WebP files.

### Job 4: Photo Verification
- [NEW] [verify_assets.py](/home/chachie/StudioProjects/cardex/tools/verify_assets.py): Asset verification script.

### Job 5: Data Accuracy and Search
- [NEW] [verify_data.py](/home/chachie/StudioProjects/cardex/tools/verify_data.py): Data accuracy script.
- [MODIFY] [query_parser.dart](/home/chachie/StudioProjects/cardex/lib/core/query_parser.dart) and [database_service.dart](/home/chachie/StudioProjects/cardex/lib/database/database_service.dart): Improve search logic.
- [NEW] [search_test.dart](/home/chachie/StudioProjects/cardex/test/search_test.dart): Unit tests for search functionality.

## Verification Plan

### Automated Tests
- Run `flutter analyze` after every job.
- Run `flutter test` after relevant jobs.
- Execute verify scripts (`download_cards.py`, `verify_assets.py`, `verify_data.py`).

### Manual Verification
- Manually scroll through the browse screen to confirm correct theming and image loading.
