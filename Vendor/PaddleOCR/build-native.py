#!/usr/bin/env python3
"""Build pinned upstream CPU-only MNN/OpenCV for Apple arm64 SDKs.

Run on an Apple Silicon Mac with Xcode. No device, package-manager installation,
source patch, model conversion or network service is required. Downloaded source
archives and models are verified before extraction/use. Only this script's own
temporary object directories are removed after preserving archives and logs.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tarfile
import urllib.request

HERE = Path(__file__).resolve().parent
MNN_COMMIT = "7e3c6fb5225d3ccf22807ee641332669df34650d"
CV_COMMIT = "e4f78fbcf1a773fbed69e14500e8b734963eb585"
PADDLE_COMMIT = "dab3fe35379033fdcb2d0e9572fac0b36c9a9ebf"
PADDLE_PIPELINE_SOURCES = [
    "deploy/cpp_infer/src/modules/text_detection/processors.cc",
    "deploy/cpp_infer/src/modules/text_recognition/processors.cc",
    "ppocr/data/imaug/operators.py", "ppocr/postprocess/db_postprocess.py",
    "ppocr/postprocess/rec_postprocess.py", "tools/infer/predict_det.py",
    "tools/infer/predict_system.py", "tools/infer/utility.py",
]
ASSETS = [
    ("MNN-3.6.2.tar.gz", f"https://codeload.github.com/alibaba/MNN/tar.gz/{MNN_COMMIT}", 95647854, "01dcdce39072b70188079a1dca0600e782c8dd0fcf2ad77f610bab264166a0cf"),
    ("opencv-5.1.0.tar.gz", f"https://codeload.github.com/opencv/opencv/tar.gz/{CV_COMMIT}", 83223825, "9f8a6cdd7de86cd2ec48bb45e34e2347e8c5ad6e56f264003de69542838fd33e"),
    ("det.mnn", "https://www.modelscope.cn/models/RapidAI/RapidOCR/resolve/v3.10.0/mnn/PP-OCRv5/det/ch_PP-OCRv5_det_mobile.mnn", 4739056, "945745e4ee741fca2cce057c1f900132516425120b6d62e2d76a8e7fda0d8018"),
    ("rec.mnn", "https://www.modelscope.cn/models/RapidAI/RapidOCR/resolve/v3.10.0/mnn/PP-OCRv5/rec/korean_PP-OCRv5_rec_mobile.mnn", 13440256, "c55ecd24f787a9fdcb33c3987ba220d291370c4691503a822f742d625422a830"),
    ("ppocrv5_korean_dict.txt", "https://www.modelscope.cn/models/RapidAI/RapidOCR/resolve/v3.10.0/paddle/PP-OCRv5/rec/korean_PP-OCRv5_rec_mobile/ppocrv5_korean_dict.txt", 47451, "a88071c68c01707489baa79ebe0405b7beb5cca229f4fc94cc3ef992328802d7"),
]
CMAKE_ASSET = ("cmake-4.5.1-macos-universal.tar.gz", "https://github.com/Kitware/CMake/releases/download/v4.5.1/cmake-4.5.1-macos-universal.tar.gz", 92792874, "e1fb288543e4eb2a410e385ecebc64323bda51f0205782f2b094ccd5d572ca2d")
LICENSE_ASSETS = [
    ("PaddleOCR-Apache-2.0.txt", "https://raw.githubusercontent.com/PaddlePaddle/PaddleOCR/dab3fe35379033fdcb2d0e9572fac0b36c9a9ebf/LICENSE", 11376, "3840c5c0c61c294264d2dd77b8777be6ddd90121ef4e0e64abcd22edea581d6e"),
    ("RapidOCR-Apache-2.0.txt", "https://raw.githubusercontent.com/RapidAI/RapidOCR/e1e8eef04b72c89dd5c0ccd6f2a0101493918f30/LICENSE", 11422, "3e0af25fdd06aa9586ae97adb00ea927ebe5a3805ac77d2d3a81ce5f55693333"),
]
MNN_OFF = """MNN_BUILD_SHARED_LIBS MNN_OPENMP MNN_USE_THREAD_POOL MNN_BUILD_TRAIN
MNN_BUILD_DEMO MNN_BUILD_TOOLS MNN_BUILD_QUANTOOLS MNN_EVALUATION MNN_BUILD_CONVERTER
MNN_REDUCE_SIZE MNN_DEBUG_MEMORY MNN_DEBUG_TENSOR_SIZE MNN_GPU_TRACE MNN_SUPPORT_RENDER
MNN_SUPPORT_TRANSFORMER_FUSE MNN_SEP_BUILD MNN_AAPL_FMWK MNN_WITH_PLUGIN
MNN_SKIPBUILD_GEOMETRY MNN_BUILD_MINI MNN_BUILD_CODEGEN MNN_BUILD_PROTOBUFFER
MNN_BUILD_OPENCV MNN_BUILD_LLM MNN_BUILD_LLM_OMNI MNN_BUILD_DIFFUSION MNN_INTERNAL
MNN_JNI MNN_SUPPORT_BF16 MNN_LOW_MEMORY MNN_BUILD_AUDIO MNN_SME2 MNN_METAL_TENSOR
MNN_METAL MNN_METAL_OP_PROFILE MNN_OPENCL MNN_OPENGL MNN_VULKAN MNN_ARM82
MNN_SUPPORT_FP16_ARMV7 MNN_KLEIDIAI MNN_KLEIDIAI_DEFAULT_ON MNN_ONEDNN MNN_USE_SSE
MNN_AVX2 MNN_AVX512 MNN_CUDA MNN_MUSA MNN_TENSORRT MNN_COREML MNN_NNAPI MNN_NPU
MNN_QNN MNN_RKNN MNN_HEXAGON MNN_BUILD_BENCHMARK MNN_BUILD_TEST""".split()
CV_OFF = """BUILD_SHARED_LIBS BUILD_opencv_apps BUILD_DOCS BUILD_TESTS BUILD_PERF_TESTS
BUILD_EXAMPLES BUILD_JAVA BUILD_opencv_python3 BUILD_PACKAGE BUILD_ZLIB BUILD_HARFBUZZ
WITH_EIGEN WITH_LAPACK WITH_IPP WITH_OPENMP WITH_PTHREADS_PF WITH_ITT WITH_TBB
WITH_PROTOBUF WITH_OPENCL WITH_ONNXRUNTIME WITH_FLATBUFFERS WITH_AVFOUNDATION
WITH_FFMPEG WITH_GSTREAMER WITH_GTK WITH_QT WITH_VTK WITH_JPEG WITH_PNG WITH_TIFF
WITH_WEBP WITH_OPENEXR WITH_JASPER WITH_OPENJPEG WITH_KLEIDICV WITH_CAROTENE WITH_JPEGXL WITH_AVIF WITH_IMGCODEC_GIF
WITH_IMGCODEC_HDR WITH_IMGCODEC_SUNRASTER WITH_IMGCODEC_PXM WITH_IMGCODEC_PFM
WITH_HARFBUZZ CV_TRACE ENABLE_FAST_MATH""".split()
SLICES = [("macos-arm64", "macosx", "Darwin", "14.0"),
          ("ios-arm64", "iphoneos", "iOS", "16.0"),
          ("ios-arm64-simulator", "iphonesimulator", "iOS", "16.0")]


def digest(path):
    h = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def download(asset, downloads):
    name, url, size, sha = asset
    destination = downloads / name
    if not destination.exists():
        temporary = destination.with_suffix(destination.suffix + ".partial")
        with urllib.request.urlopen(url, timeout=90) as response, temporary.open("wb") as stream:
            shutil.copyfileobj(response, stream)
        temporary.replace(destination)
    if destination.stat().st_size != size or digest(destination) != sha:
        raise RuntimeError(f"Pinned download mismatch: {destination}")
    return destination


def extract(archive, destination):
    destination = destination.resolve()
    with tarfile.open(archive) as source:
        # Xcode's Python 3.9 predates tarfile's extraction filters. The archive
        # has a pinned SHA; still reject traversal, escaping links and devices.
        for member in source.getmembers():
            path = (destination / member.name).resolve()
            if not path.is_relative_to(destination):
                raise RuntimeError(f"Archive path escapes destination: {member.name}")
            if member.issym() or member.islnk():
                link = (path.parent if member.issym() else destination) / member.linkname
                if not link.resolve().is_relative_to(destination):
                    raise RuntimeError(f"Archive link escapes destination: {member.name}")
            elif not (member.isfile() or member.isdir()):
                raise RuntimeError(f"Archive contains a special file: {member.name}")
        source.extractall(destination)


def run(command, log, env):
    print(" ".join(map(str, command)), flush=True)
    with log.open("a") as stream:
        stream.write("\n$ " + " ".join(map(str, command)) + "\n")
        stream.flush()
        subprocess.run(list(map(str, command)), check=True, env=env,
                       stdout=stream, stderr=subprocess.STDOUT)


def copy_licenses(mnn, cv):
    licenses = HERE / "Licenses"
    licenses.mkdir(exist_ok=True)
    shutil.copy2(mnn / "LICENSE.txt", licenses / "MNN-Apache-2.0.txt")
    shutil.copy2(cv / "LICENSE", licenses / "OpenCV-Apache-2.0.txt")
    shutil.copy2(cv / "modules/core/3rdparty/SoftFloat/COPYING.txt", licenses / "SoftFloat.txt")
    flann = (cv / "modules/flann/include/opencv2/flann/general.h").read_text()
    (licenses / "FLANN-BSD.txt").write_text(flann[:flann.index("*/") + 2] + "\n")
    for source in (mnn / "3rd_party").rglob("*"):
        if source.is_file() and ("license" in source.name.lower() or source.name.lower() in {"copying", "copyright", "notice", "copying.txt"}):
            target = licenses / "MNN-ThirdParty" / source.relative_to(mnn / "3rd_party")
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(source, target)
    clipper = HERE / "ThirdParty/clipper.LICENSE.txt"
    if clipper.exists():
        shutil.copy2(clipper, licenses / "Clipper-BSL-1.0.txt")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--work-dir", type=Path, required=True)
    parser.add_argument("--cmake", type=Path)
    parser.add_argument("--jobs", type=int, default=2, choices=[1, 2])
    parser.add_argument("--keep-objects", action="store_true")
    parser.add_argument("--prepare-only", action="store_true")
    args = parser.parse_args()
    work = args.work_dir.resolve()
    for directory in ["downloads", "sources", "logs", "package", "build"]:
        (work / directory).mkdir(parents=True, exist_ok=True)
    env = os.environ.copy()
    for variable in ["SDKROOT", "MACOSX_DEPLOYMENT_TARGET", "IPHONEOS_DEPLOYMENT_TARGET"]:
        env.pop(variable, None)
    env["DEVELOPER_DIR"] = "/Applications/Xcode.app/Contents/Developer"
    env["ZERO_AR_DATE"] = "1"
    for asset in ASSETS:
        download(asset, work / "downloads")
    mnn = work / "sources" / f"MNN-{MNN_COMMIT}"
    cv = work / "sources" / f"opencv-{CV_COMMIT}"
    for source, asset in [(mnn, ASSETS[0]), (cv, ASSETS[1])]:
        if not source.exists():
            extract(work / "downloads" / asset[0], work / "sources")
    cmake = args.cmake
    if not cmake:
        cmake = work / "cmake-4.5.1-macos-universal/CMake.app/Contents/bin/cmake"
        if not cmake.exists():
            extract(download(CMAKE_ASSET, work / "downloads"), work)
    cmake = cmake.resolve()
    cmake_version = subprocess.check_output([str(cmake), "--version"], env=env, text=True).splitlines()[0]
    if cmake_version != "cmake version 4.5.1":
        raise RuntimeError(f"Expected pinned CMake 4.5.1, got {cmake_version}")
    resources = HERE / "Resources"
    resources.mkdir(exist_ok=True)
    for asset in ASSETS[2:]:
        shutil.copy2(work / "downloads" / asset[0], resources / asset[0])
    copy_licenses(mnn, cv)
    for asset in LICENSE_ASSETS:
        shutil.copy2(download(asset, work / "downloads"), HERE / "Licenses" / asset[0])
    source_info = {"modelPublisher": "PaddlePaddle/PaddleOCR", "distribution": "RapidAI/RapidOCR v3.10.0",
                   "modelScopeFileRevision": "1975202f1dcba8edb918378de609dabb12db7010",
                   "assets": [dict(zip(["file", "url", "bytes", "sha256"], a)) for a in ASSETS[2:]]}
    (resources / "SOURCE.json").write_text(json.dumps(source_info, indent=2) + "\n")
    if args.prepare_only:
        return
    for name, sdk, system, minimum in SLICES:
        sdkpath = subprocess.check_output(["/usr/bin/xcrun", "--sdk", sdk, "--show-sdk-path"], env=env, text=True).strip()
        package = work / "package" / name
        package.mkdir(parents=True, exist_ok=True)
        common = ["-G", "Unix Makefiles", "-DCMAKE_BUILD_TYPE=Release", "-DCMAKE_CXX_STANDARD=17",
                  "-DCMAKE_OSX_ARCHITECTURES=arm64", "-DCMAKE_SYSTEM_PROCESSOR=arm64",
                  f"-DCMAKE_SYSTEM_NAME={system}", f"-DCMAKE_OSX_SYSROOT={sdkpath}",
                  f"-DCMAKE_OSX_DEPLOYMENT_TARGET={minimum}", "-DCMAKE_EXPORT_COMPILE_COMMANDS=ON"]
        for project, source, target, flags, library in [
            ("MNN", mnn, "MNN", [f"-D{x}=OFF" for x in MNN_OFF] + ["-DMNN_FORBID_MULTI_THREAD=ON"], "FolioOCRRuntime"),
            ("OpenCV", cv, "opencv_imgproc", [f"-D{x}=OFF" for x in CV_OFF] + ["-DBUILD_LIST=core,imgproc", "-DOPENCV_DISABLE_THREAD_SUPPORT=OFF", "-DCPU_BASELINE=NEON", "-DCPU_DISPATCH="], "FolioOCRVision"),
        ]:
            build = work / "build" / f"{name}-{project}"
            log = work / "logs" / f"{name}-{project}.log"
            install = work / "install" / f"{name}-{project}"
            saved_cache = work / "logs" / f"{name}-{project}-CMakeCache.txt"
            final = package / f"lib{library}.a"
            if final.is_file() and saved_cache.is_file():
                values = {}
                for line in saved_cache.read_text().splitlines():
                    if ":" in line and "=" in line and not line.startswith(("//", "#")):
                        key, rest = line.split(":", 1)
                        values[key] = rest.split("=", 1)[1]
                requested = [option[2:].split("=", 1) for option in [*common, *flags] if option.startswith("-D")]
                if all(values.get(key) == value for key, value in requested):
                    print(f"Using completed, matching {name}/{project} archive", flush=True)
                    continue
            log_offset = len(log.read_text()) if log.exists() else 0
            run([cmake, "-S", source, "-B", build, *common, f"-DCMAKE_INSTALL_PREFIX={install}", *flags], log, env)
            if "Manually-specified variables were not used" in log.read_text()[log_offset:]:
                raise RuntimeError(f"Review unused CMake options in {log} before building")
            run([cmake, "--build", build, "--target", target, "--parallel", args.jobs], log, env)
            headers = package / library / "Headers"
            headers.mkdir(parents=True, exist_ok=True)
            if project == "MNN":
                archives = [build / "libMNN.a"]
                shutil.copytree(mnn / "include/MNN", headers / "MNN", dirs_exist_ok=True)
                umbrella = "MNN"
            else:
                run([cmake, "--install", build], log, env)
                archives = [build / "lib" / f"libopencv_{module}.a" for module in ["core", "flann", "geometry", "imgproc"]]
                installed = next((install / "include").glob("opencv*/opencv2"))
                shutil.copytree(installed, headers / "opencv2", dirs_exist_ok=True)
                installed_licenses = install / "share/licenses/opencv5"
                if installed_licenses.exists():
                    shutil.copytree(installed_licenses, HERE / "Licenses/OpenCV-ThirdParty", dirs_exist_ok=True)
                umbrella = "opencv2"
            if not all(a.is_file() for a in archives):
                raise RuntimeError(f"Missing compiled archives for {name}/{project}: {archives}")
            run(["/usr/bin/xcrun", "libtool", "-static", "-o", final, *archives], log, env)
            (headers / "module.modulemap").write_text(f'module {library} {{\n  requires cplusplus\n  umbrella "{umbrella}"\n  export *\n  link "c++"\n' + ('  link "z"\n' if project == "OpenCV" else '') + '}\n')
            shutil.copy2(build / "CMakeCache.txt", work / "logs" / f"{name}-{project}-CMakeCache.txt")
            shutil.copy2(build / "compile_commands.json", work / "logs" / f"{name}-{project}-compile_commands.json")
            if not args.keep_objects:
                shutil.rmtree(build)
    if all((work / "package" / name / "libFolioOCRRuntime.a").exists() and (work / "package" / name / "libFolioOCRVision.a").exists() for name, *_ in SLICES):
        runtime = HERE / "Runtime"
        runtime.mkdir(exist_ok=True)
        # SwiftPM copies static XCFramework public headers into one include
        # directory. Two independent module.modulemap files collide there, so
        # publish one archive and one C++ module containing both upstreams.
        command = ["/usr/bin/xcodebuild", "-create-xcframework"]
        for name, *_ in SLICES:
            package = work / "package" / name
            combined = package / "Combined"
            headers = combined / "Headers"
            headers.mkdir(parents=True, exist_ok=True)
            shutil.copytree(package / "FolioOCRRuntime/Headers/MNN", headers / "MNN", dirs_exist_ok=True)
            shutil.copytree(package / "FolioOCRVision/Headers/opencv2", headers / "opencv2", dirs_exist_ok=True)
            (headers / "module.modulemap").write_text('module FolioOCRRuntime {\n  requires cplusplus\n  umbrella "."\n  export *\n  link "c++"\n  link "z"\n}\n')
            archive = combined / "libFolioOCRRuntime.a"
            run(["/usr/bin/xcrun", "libtool", "-static", "-o", archive,
                 package / "libFolioOCRRuntime.a", package / "libFolioOCRVision.a"],
                work / "logs" / "xcframework.log", env)
            command += ["-library", archive, "-headers", headers]
        output = runtime / "FolioOCRRuntime.xcframework"
        for obsolete in [output, runtime / "FolioOCRVision.xcframework"]:
            if obsolete.exists():
                shutil.rmtree(obsolete)
        run(command + ["-output", output], work / "logs" / "xcframework.log", env)
        provenance = {"schemaVersion": 1, "MNN": {"version": "3.6.2", "commit": MNN_COMMIT, "backend": "CPU", "precision": "Precision_High", "threads": 1},
                      "OpenCV": {"version": "5.1.0", "commit": CV_COMMIT, "modules": ["core", "flann", "geometry", "imgproc"], "threads": 1, "threadPolicy": "cv::setNumThreads(1); upstream GCD compiled but not used for parallel_for"},
                      "compiledRuntimeSourcesPatched": False, "modelConvertedLocally": False,
                      "PaddleOCR": {"commit": PADDLE_COMMIT, "adaptedPipelineSources": PADDLE_PIPELINE_SOURCES},
                      "downloads": [dict(zip(["file", "url", "bytes", "sha256"], a)) for a in ASSETS],
                      "cmake": dict(zip(["file", "url", "bytes", "sha256"], CMAKE_ASSET)),
                      "cmakeVersion": cmake_version,
                      "buildScriptSha256": digest(Path(__file__)),
                      "licenseSources": [dict(zip(["file", "url", "bytes", "sha256"], a)) for a in LICENSE_ASSETS],
                      "slices": [dict(zip(["name", "sdk", "system", "minimumOS"], s)) for s in SLICES],
                      "buildOptions": {"MNN": {**{x: "OFF" for x in MNN_OFF}, "MNN_FORBID_MULTI_THREAD": "ON"},
                                       "OpenCV": {**{x: "OFF" for x in CV_OFF}, "BUILD_LIST": "core,imgproc", "OPENCV_DISABLE_THREAD_SUPPORT": "OFF", "CPU_BASELINE": "NEON", "CPU_DISPATCH": ""}},
                      "compiler": subprocess.check_output(["/usr/bin/xcrun", "clang", "--version"], env=env, text=True).strip(),
                      "verification": "SDK compilation only; OCR parity and application tests are recorded separately.",
                      "artifacts": []}
        for path in sorted(runtime.rglob("*")):
            if path.is_file():
                provenance["artifacts"].append({"file": str(path.relative_to(HERE)), "bytes": path.stat().st_size, "sha256": digest(path)})
        provenance["adapterSources"] = []
        for directory in ["Native", "Swift", "ThirdParty"]:
            for path in sorted((HERE / directory).rglob("*")):
                if path.is_file():
                    provenance["adapterSources"].append({"file": str(path.relative_to(HERE)), "bytes": path.stat().st_size, "sha256": digest(path)})
        (HERE / "PROVENANCE.json").write_text(json.dumps(provenance, indent=2) + "\n")


if __name__ == "__main__":
    main()
