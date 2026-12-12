// Copyright (c) 2026 Folio contributors.
// Uses the adapted Apache-2.0 PaddleOCR pipeline helpers declared in
// PaddlePostprocess.hpp and CTCDecoder.hpp. Original notices and pins are kept
// with those files and Vendor/PaddleOCR provenance. This file owns only local
// model input/output and the C ABI result lifetime, never source-file writes.

#include "include/FolioPaddleOCR.h"
#include "Model.hpp"
#include "CTCDecoder.hpp"
#include "PaddlePostprocess.hpp"
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <fstream>
#include <limits>
#include <memory>
#include <mutex>
#include <new>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

namespace {
std::once_flag openCVThreadPolicy;

struct Observation {
  std::string text;
  FOPaddleBounds bounds{};
  double confidence = 0;
  std::vector<FOPaddleWord> words;
};
struct Cancelled {};

void checkCancellation(FOPaddleCancel callback, void* context) {
  if (callback && callback(context)) throw Cancelled{};
}

FOPaddleBounds bounds(const std::array<double,4>& value) {
  return {value[0],value[1],value[2],value[3]};
}

std::vector<std::string> dictionary(const char* path) {
  if (!path || !*path) throw std::runtime_error("Missing dictionary.");
  std::ifstream stream(path,std::ios::binary);
  if (!stream) throw std::runtime_error("Cannot open dictionary.");
  stream.seekg(0,std::ios::end);
  const auto bytes = stream.tellg();
  if (bytes <= 0 || bytes > 128 * 1024) throw std::runtime_error("Invalid dictionary size.");
  stream.seekg(0,std::ios::beg);
  std::vector<std::string> result;
  result.reserve(11945);
  std::string line;
  while (std::getline(stream,line)) {
    if (line.empty() || line.size() > 4 || result.size() == 11945)
      throw std::runtime_error("Invalid dictionary vocabulary.");
    result.push_back(line);
  }
  if (!stream.eof() || result.size() != 11945) throw std::runtime_error("Invalid dictionary count.");
  return result;
}

bool boundary(const std::string& text, std::size_t index) {
  return index == text.size() || (index < text.size() &&
    (static_cast<unsigned char>(text[index]) & 0xC0) != 0x80);
}

bool validTensor(const folio_paddle::TensorOutput& output) {
  if (!output.data || !output.owner || output.shape.empty()) return false;
  std::size_t expected = 1;
  for (int dimension : output.shape) {
    if (dimension < 1 || expected > std::numeric_limits<std::size_t>::max() / static_cast<std::size_t>(dimension)) return false;
    expected *= static_cast<std::size_t>(dimension);
  }
  return expected == output.count;
}
} // namespace

struct FOPaddleResult {
  std::vector<Observation> observations;
  const char* error = nullptr;
  char detail[512]{};
};

extern "C" {
const char* FOPaddleRuntimeVersion(void) {
  try { return folio_paddle::Model::runtimeVersion(); }
  catch (...) { return nullptr; }
}

FOPaddleResult* FOPaddleRecognize(const std::uint8_t* gray, std::size_t byteCount,
  int width, int height, int stride, const char* detectorPath, const char* recognizerPath,
  const char* dictionaryPath, FOPaddleCancel isCancelled, void* context) {
  std::unique_ptr<FOPaddleResult> result(new(std::nothrow) FOPaddleResult);
  if (!result) return nullptr;
  const char* stageError = "OCR input is invalid.";
  try {
    checkCancellation(isCancelled,context);
    if (!gray || width < 1 || height < 1 || width > 2200 || height > 2200 || stride < width ||
        static_cast<std::size_t>(stride) > std::numeric_limits<std::size_t>::max() / static_cast<std::size_t>(height) ||
        byteCount < static_cast<std::size_t>(stride) * height || !detectorPath || !*detectorPath ||
        !recognizerPath || !*recognizerPath) throw std::runtime_error("Invalid image or model input.");
    // OpenCV's Apple build may use GCD even without an optional thread backend.
    // Set the library's global thread policy once, before this pipeline starts
    // any OpenCV work; changing it during a concurrent region is not safe.
    std::call_once(openCVThreadPolicy,[] { cv::setNumThreads(1); });
    stageError = "OCR dictionary could not be read.";
    const auto characters = dictionary(dictionaryPath);
    checkCancellation(isCancelled,context);
    // Borrow read-only raw pixels. Neither OpenCV nor the model owns or mutates
    // the caller's original image buffer; all resize/crop destinations are local.
    const cv::Mat image(height,width,CV_8UC1,const_cast<std::uint8_t*>(gray),static_cast<std::size_t>(stride));
    std::vector<folio_paddle::Quad> boxes;
    stageError = "OCR text detection failed.";
    {
      auto input = folio_paddle::detectionTensor(image);
      checkCancellation(isCancelled,context);
      folio_paddle::Model detector(detectorPath);
      checkCancellation(isCancelled,context);
      const auto output = detector.run(input.values,{1,3,input.height,input.width});
      checkCancellation(isCancelled,context);
      if (!validTensor(output) || output.shape.size() != 4 || output.shape[0] != 1 ||
          output.shape[1] != 1 || output.shape[2] != input.height || output.shape[3] != input.width)
        throw std::runtime_error("Invalid detection output shape.");
      boxes = folio_paddle::detectionBoxes(output.data,output.shape[3],output.shape[2],width,height);
    }
    // Detector session, input, and its retained float probability map have all
    // ended before creating the recognition session. No idle global model cache.
    checkCancellation(isCancelled,context);
    if (boxes.empty()) return result.release();
    stageError = "OCR text recognition failed.";
    folio_paddle::Model recognizer(recognizerPath);
    checkCancellation(isCancelled,context);
    std::vector<Observation> observations;
    observations.reserve(boxes.size());
    for (const auto& box : boxes) {
      checkCancellation(isCancelled,context);
      auto crop = folio_paddle::rectify(image,box);
      auto input = folio_paddle::recognitionTensor(crop.pixels);
      checkCancellation(isCancelled,context);
      const auto output = recognizer.run(input.values,{1,3,input.height,input.width});
      checkCancellation(isCancelled,context);
      if (!validTensor(output) || output.shape.size() != 3 || output.shape[0] != 1 || output.shape[2] != 11947)
        throw std::runtime_error("Invalid recognition output shape.");
      auto decoded = folio_paddle::decodeCTC(output.data,output.count,output.shape[1],output.shape[2],
        characters,input.resizedWidth,input.width,crop.pixels.cols);
      if (decoded.text.empty()) continue;
      if (!std::isfinite(decoded.confidence) || decoded.confidence < 0 || decoded.confidence > 1)
        throw std::runtime_error("Invalid recognition probability.");
      if (decoded.words.empty()) {
        // A valid CTC result may contain only its explicit space class. It has
        // no searchable quotation; never manufacture a bounding box for it.
        if (decoded.text.find_first_not_of(' ') == std::string::npos) continue;
        throw std::runtime_error("Recognition text has no located words.");
      }
      std::vector<cv::Point2d> points;
      points.reserve(4);
      for (const auto& point : box) points.emplace_back(point.x,point.y);
      Observation observation;
      observation.text = std::move(decoded.text);
      observation.bounds = bounds(folio_paddle::imageBounds(points,width,height));
      observation.confidence = decoded.confidence;
      observation.words.reserve(decoded.words.size());
      std::size_t lastEnd = 0;
      for (const auto& word : decoded.words) {
        if (word.utf8Begin < lastEnd || word.utf8Begin >= word.utf8End ||
            word.utf8End > observation.text.size() || !boundary(observation.text,word.utf8Begin) ||
            !boundary(observation.text,word.utf8End)) throw std::runtime_error("Invalid recognition word range.");
        const auto wordBounds = folio_paddle::cropWordBounds(crop,word.left,word.right,width,height);
        observation.words.push_back({word.utf8Begin,word.utf8End,bounds(wordBounds)});
        lastEnd = word.utf8End;
      }
      observations.push_back(std::move(observation));
    }
    checkCancellation(isCancelled,context);
    result->observations = std::move(observations);
  } catch (const Cancelled&) {
    result->error = "OCR cancelled.";
  } catch (const std::bad_alloc&) {
    result->error = "OCR could not allocate working memory.";
  } catch (const std::exception& failure) {
    result->error = stageError;
    // Keep the native cause for local diagnostics. Swift presents a generic
    // message and retains this only as an underlying error, never a source URL
    // or quotation. Fixed storage keeps error handling allocation-free.
    std::snprintf(result->detail,sizeof(result->detail),"%s %s",stageError,failure.what());
  } catch (...) {
    // Raw text and paths are never embedded in a cross-language exception.
    result->error = stageError;
  }
  if (isCancelled && isCancelled(context)) {
    result->error = "OCR cancelled.";
    result->detail[0] = '\0';
  }
  if (result->error) result->observations.clear();
  return result.release();
}

const char* FOPaddleResultError(const FOPaddleResult* result) {
  return result ? (result->error ? (result->detail[0] ? result->detail : result->error) : nullptr)
    : "OCR result is unavailable.";
}
std::size_t FOPaddleResultCount(const FOPaddleResult* result) {
  return result && !result->error ? result->observations.size() : 0;
}
const char* FOPaddleResultText(const FOPaddleResult* result, std::size_t observation) {
  return result && !result->error && observation < result->observations.size()
    ? result->observations[observation].text.c_str() : nullptr;
}
FOPaddleBounds FOPaddleResultBounds(const FOPaddleResult* result, std::size_t observation) {
  return result && !result->error && observation < result->observations.size()
    ? result->observations[observation].bounds : FOPaddleBounds{};
}
double FOPaddleResultConfidence(const FOPaddleResult* result, std::size_t observation) {
  return result && !result->error && observation < result->observations.size()
    ? result->observations[observation].confidence : -1.0;
}
std::size_t FOPaddleResultWordCount(const FOPaddleResult* result, std::size_t observation) {
  return result && !result->error && observation < result->observations.size()
    ? result->observations[observation].words.size() : 0;
}
FOPaddleWord FOPaddleResultWord(const FOPaddleResult* result, std::size_t observation, std::size_t word) {
  return result && !result->error && observation < result->observations.size() &&
      word < result->observations[observation].words.size()
    ? result->observations[observation].words[word] : FOPaddleWord{};
}
void FOPaddleResultDelete(FOPaddleResult* result) { delete result; }
} // extern C
