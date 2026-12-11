// Copyright (c) 2020 PaddlePaddle Authors. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0
//
// Adapted from PaddleOCR's CTCLabelDecode/selection and valid_col decoding:
// https://github.com/PaddlePaddle/PaddleOCR/blob/dab3fe35379033fdcb2d0e9572fac0b36c9a9ebf/ppocr/postprocess/rec_postprocess.py
// Folio changes: standard C++ implementation, explicit tensor/UTF-8 validation,
// actual CTC run extents and crop geometry, and complete non-whitespace words.
// No character-count interpolation, language correction or recognition retry.
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy at https://www.apache.org/licenses/LICENSE-2.0
// Unless required by applicable law or agreed to in writing, software distributed
// under the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR
// CONDITIONS OF ANY KIND, either express or implied. See the License for the
// specific language governing permissions and limitations under the License.

#pragma once

#include <cstddef>
#include <string>
#include <vector>

namespace folio_paddle {

struct CTCWord {
  std::size_t utf8Begin = 0;
  std::size_t utf8End = 0;
  double left = 0;
  double right = 0;
};

struct CTCDecoded {
  std::string text;
  std::vector<CTCWord> words;
  double confidence = 0;
};

// Input is the exported recognizer's row-major [timeSteps, classes] Softmax
// probabilities, not unnormalized logits. dictionary excludes blank and space:
// class 0 is blank, classes 1...dictionary.size() are its unchanged UTF-8 tokens,
// and the final class is space. Production validates the pinned Korean model's
// 11945 dictionary entries / 11947 classes before calling this generic decoder.
// Word left/right are pixel x positions in the rectified recognition crop.
// Non-whitespace tokens wholly in right padding are discarded before decoding
// the transcript. Invalid tensors, dictionaries or source geometry still throw
// std::runtime_error without publishing a substitute position.
CTCDecoded decodeCTC(const float* logits, std::size_t count, int timeSteps, int classes,
                     const std::vector<std::string>& dictionary, int resizedWidth,
                     int paddedWidth, int rectifiedWidth);

}  // namespace folio_paddle
