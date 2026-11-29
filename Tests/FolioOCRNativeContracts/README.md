# Native OCR contracts

These four synthetic assertion groups compile the production CTC decoder directly. They verify decoding, byte ranges, observed time-column geometry and rejection paths; they do not run an OCR model or establish recognition quality. Assertions must remain active. From the repository root on an arm64 Mac, create a temporary output directory:

```sh
ocr_check_dir=$(mktemp -d "${TMPDIR:-/tmp}/folio-ocr.XXXXXX")
env -u SDKROOT DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun clang++ -std=c++17 Vendor/PaddleOCR/Native/CTCDecoder.cpp Tests/FolioOCRNativeContracts/CTCDecoderTests.cpp -o "$ocr_check_dir/ctc-contracts" && "$ocr_check_dir/ctc-contracts"
```

The geometry executable has exactly three assertion groups and uses the actual production postprocessor:

- A synthetic diamond probability map passes through DB contour/score/unclip/corner ordering and rectification; all four corners must remain distinct and the crop invertible.
- An axis-aligned crop preserves sampled horizontal source pixels and exact word bounds.
- A vertical crop preserves its sampled pixels and the complete counterclockwise inverse, including the pixel-edge width convention.

It uses OpenCV and Clipper without loading either OCR model. It does not establish recognition accuracy. From the repository root on an arm64 Mac:

```sh
env -u SDKROOT DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun clang++ -std=c++17 -I Vendor/PaddleOCR/Runtime/FolioOCRRuntime.xcframework/macos-arm64/Headers Vendor/PaddleOCR/Native/PaddlePostprocess.cpp Vendor/PaddleOCR/ThirdParty/clipper.cpp Tests/FolioOCRNativeContracts/PaddleGeometryTests.cpp Vendor/PaddleOCR/Runtime/FolioOCRRuntime.xcframework/macos-arm64/libFolioOCRRuntime.a -lz -o "$ocr_check_dir/paddle-geometry-contracts" && "$ocr_check_dir/paddle-geometry-contracts"
```

The one late-cancellation group calls the production C ABI without models or image data. It verifies that cancellation replaces an earlier input-error detail and publishes no observations.

```sh
env -u SDKROOT DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun clang++ -std=c++17 -I Vendor/PaddleOCR/Runtime/FolioOCRRuntime.xcframework/macos-arm64/Headers Vendor/PaddleOCR/Native/Pipeline.cpp Vendor/PaddleOCR/Native/Model.cpp Vendor/PaddleOCR/Native/PaddlePostprocess.cpp Vendor/PaddleOCR/Native/CTCDecoder.cpp Vendor/PaddleOCR/ThirdParty/clipper.cpp Tests/FolioOCRNativeContracts/PipelineCancellationTests.cpp Vendor/PaddleOCR/Runtime/FolioOCRRuntime.xcframework/macos-arm64/libFolioOCRRuntime.a -lz -o "$ocr_check_dir/cancellation-contract"
"$ocr_check_dir/cancellation-contract"
```
