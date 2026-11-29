# Simulator UI checks

The default `FolioOCRChecks` plan uses synthetic temporary originals and runs independently. `FolioOCRMigrationChecks` exercises the actual migration screens in a dedicated Simulator. Its setup creates a new synthetic local library and selects it; it does not reset or replace existing sources. Run setup before the UI target:

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
simulator_id="YOUR_SIMULATOR_UDID"
folio_ui_build_dir=$(mktemp -d "${TMPDIR:-/tmp}/folio-ui.XXXXXX")
common=(-project Folio.xcodeproj -scheme FolioIOS -configuration Debug
  -testPlan FolioOCRMigrationChecks
  -destination "platform=iOS Simulator,id=$simulator_id"
  -derivedDataPath "$folio_ui_build_dir"
  CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=
  FOLIO_IOS_INFO_PLIST=Apps/IOSLocalInfo.plist)
xcodebuild test "${common[@]}" \
  -only-testing:FolioRuntimeChecks/FolioOCRCitationMigrationSetup/testCreateIsolatedLegacyCitationLibrary
xcodebuild test "${common[@]}" \
  -only-testing:FolioDeviceUITests/FolioOCRCitationMigrationUITests/testCompareApproveAndReopenAfterRelaunch
```

Use a Simulator destination. Neither command requires a physical device, cloud account or product test hook. The migration UI check compares stored/new text and positions, approves, relaunches, and waits for the newly verified preview before capturing completion. If several synthetic review libraries exist, pass `TEST_RUNNER_FOLIO_REVIEW_WORKSPACE_ID=<workspaceID from setup>` to the migration UI command. The runner selects that exact library through the normal library picker before each launch; it does not reset earlier records.

The same plan also includes `FolioSimpleKnowledgeFlowTests/testDirectSearchOriginalAndSingleCitationSave`, which checks direct library search, saving exactly the reviewed quotation from its original even when several results exist, read-only reopening with the same material name/page, and inline PDF reading over the synthetic library selected above.

`FolioDeviceChecks` retains only the earlier local knowledge-flow regression. It skips unless its designated local review library is already present. It is not the default plan. Historical personal-cloud/device maintenance scripts are not part of this test target.
