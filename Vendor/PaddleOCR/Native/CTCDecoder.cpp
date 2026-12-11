// Copyright (c) 2020 PaddlePaddle Authors. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0
//
// Adapted from PaddleOCR CTCLabelDecode/selection and valid_col decoding:
// https://github.com/PaddlePaddle/PaddleOCR/blob/dab3fe35379033fdcb2d0e9572fac0b36c9a9ebf/ppocr/postprocess/rec_postprocess.py
// Folio changes (2026): checked C++ tensor/UTF-8 inputs, original CTC run extents,
// UTF-8 byte ranges and whitespace grouping that retains mathematical symbols.
// Spatial estimates use observed time columns, never the decoded character count.
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy at https://www.apache.org/licenses/LICENSE-2.0
// Unless required by applicable law or agreed to in writing, software distributed
// under the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR
// CONDITIONS OF ANY KIND, either express or implied. See the License for the
// specific language governing permissions and limitations under the License.

#include "CTCDecoder.hpp"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <limits>
#include <stdexcept>

namespace folio_paddle {
namespace {

bool isWhitespace(std::uint32_t scalar) {
  return (scalar >= 0x09 && scalar <= 0x0D) || scalar == 0x20 || scalar == 0x85 ||
         scalar == 0xA0 || scalar == 0x1680 || (scalar >= 0x2000 && scalar <= 0x200A) ||
         scalar == 0x2028 || scalar == 0x2029 || scalar == 0x202F || scalar == 0x205F ||
         scalar == 0x3000;
}

std::uint32_t singleScalar(const std::string& token) {
  if (token.empty() || token.size() > 4) {
    throw std::runtime_error("OCR dictionary tokens must each contain one UTF-8 scalar.");
  }
  const auto first = static_cast<unsigned char>(token[0]);
  std::size_t length = 0;
  std::uint32_t scalar = 0;
  std::uint32_t minimum = 0;
  if (first <= 0x7F) {
    length = 1; scalar = first;
  } else if (first >= 0xC2 && first <= 0xDF) {
    length = 2; scalar = first & 0x1F; minimum = 0x80;
  } else if (first >= 0xE0 && first <= 0xEF) {
    length = 3; scalar = first & 0x0F; minimum = 0x800;
  } else if (first >= 0xF0 && first <= 0xF4) {
    length = 4; scalar = first & 0x07; minimum = 0x10000;
  } else {
    throw std::runtime_error("OCR dictionary contains invalid UTF-8.");
  }
  if (token.size() != length) {
    throw std::runtime_error("OCR dictionary tokens must each contain one UTF-8 scalar.");
  }
  for (std::size_t i = 1; i < length; ++i) {
    const auto next = static_cast<unsigned char>(token[i]);
    if ((next & 0xC0) != 0x80) {
      throw std::runtime_error("OCR dictionary contains invalid UTF-8.");
    }
    scalar = (scalar << 6) | (next & 0x3F);
  }
  if (scalar < minimum || scalar > 0x10FFFF || (scalar >= 0xD800 && scalar <= 0xDFFF)) {
    throw std::runtime_error("OCR dictionary contains invalid UTF-8.");
  }
  return scalar;
}

struct Run {
  int label;
  int first;
  int end;
  float score;
};

}  // namespace

CTCDecoded decodeCTC(const float* logits, std::size_t count, int timeSteps, int classes,
                     const std::vector<std::string>& dictionary, int resizedWidth,
                     int paddedWidth, int rectifiedWidth) {
  if (!logits || timeSteps <= 0 || classes <= 2 || dictionary.empty() ||
      dictionary.size() > static_cast<std::size_t>(std::numeric_limits<int>::max() - 2) ||
      static_cast<std::size_t>(classes) != dictionary.size() + 2 || resizedWidth <= 0 ||
      paddedWidth <= 0 || resizedWidth > paddedWidth || rectifiedWidth <= 0) {
    throw std::runtime_error("OCR CTC tensor, dictionary or resize geometry is invalid.");
  }
  const auto steps = static_cast<std::size_t>(timeSteps);
  const auto channels = static_cast<std::size_t>(classes);
  if (steps > std::numeric_limits<std::size_t>::max() / channels || count != steps * channels) {
    throw std::runtime_error("OCR CTC tensor element count does not match its shape.");
  }
  for (const auto& token : dictionary) {
    const auto scalar = singleScalar(token);
    // The pinned dictionary contains no whitespace. Space is one explicit final
    // class; rejecting other whitespace also prevents hidden token remapping.
    if (scalar == 0 || isWhitespace(scalar)) {
      throw std::runtime_error("OCR dictionary must exclude NUL and the separate space class.");
    }
  }

  std::vector<Run> runs;
  runs.reserve(steps);
  int previous = 0;
  for (int t = 0; t < timeSteps; ++t) {
    const auto* row = logits + static_cast<std::size_t>(t) * channels;
    int label = 0;
    float score = -1;
    for (int c = 0; c < classes; ++c) {
      const float candidate = row[c];
      if (!std::isfinite(candidate) || candidate < 0 || candidate > 1) {
        throw std::runtime_error("OCR CTC output must contain finite Softmax probabilities.");
      }
      // First maximum wins, matching NumPy argmax. No confidence cutoff or
      // second Softmax is introduced here.
      if (candidate > score) { label = c; score = candidate; }
    }
    if (label != 0) {
      if (label != previous) {
        runs.push_back({label, t, t + 1, score});
      } else {
        runs.back().end = t + 1;
      }
    }
    previous = label;
  }

  CTCDecoded decoded;
  const int space = classes - 1;
  const auto validExtent = static_cast<std::uint64_t>(timeSteps) *
                           static_cast<std::uint64_t>(resizedWidth);
  CTCWord word;
  bool hasWord = false;
  double confidenceSum = 0;
  std::size_t retainedRuns = 0;
  auto flush = [&] {
    if (hasWord) { decoded.words.push_back(word); }
    hasWord = false;
  };
  for (const auto& run : runs) {
    const auto first = static_cast<std::uint64_t>(run.first) *
                       static_cast<std::uint64_t>(paddedWidth);
    // Padding has no source pixels. Discard its hallucinated characters before
    // adding them to the transcript, while preserving located words.
    if (run.label != space && first >= validExtent) continue;
    confidenceSum += run.score;
    ++retainedRuns;
    const auto begin = decoded.text.size();
    decoded.text += run.label == space ? std::string(" ") : dictionary[static_cast<std::size_t>(run.label - 1)];
    if (run.label == space) { flush(); continue; }

    const auto end = static_cast<std::uint64_t>(run.end) *
                     static_cast<std::uint64_t>(paddedWidth);
    // Equivalent to t/T * paddedWidth/resizedWidth * rectifiedWidth. Integer
    // products decide whether a run is in padding without a floating tolerance.
    // A run crossing the physical crop edge is intersected with that crop.
    const double left = static_cast<double>(rectifiedWidth) * static_cast<double>(first) /
                        static_cast<double>(validExtent);
    const double right = static_cast<double>(rectifiedWidth) *
                         static_cast<double>(std::min(end, validExtent)) /
                         static_cast<double>(validExtent);
    if (!std::isfinite(left) || !std::isfinite(right) || left < 0 || right <= left ||
        right > static_cast<double>(rectifiedWidth)) {
      throw std::runtime_error("OCR CTC word cannot be located in the rectified crop.");
    }
    if (!hasWord) {
      word = {begin, decoded.text.size(), left, right};
      hasWord = true;
    } else {
      word.utf8End = decoded.text.size();
      word.left = std::min(word.left, left);
      word.right = std::max(word.right, right);
    }
  }
  flush();
  if (retainedRuns != 0) { decoded.confidence = confidenceSum / static_cast<double>(retainedRuns); }
  return decoded;
}

}  // namespace folio_paddle
