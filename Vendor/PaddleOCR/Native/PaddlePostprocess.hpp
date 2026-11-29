// Copyright (c) 2020-2026 PaddlePaddle Authors. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0
// Adapted from PaddleOCR dab3fe35379033fdcb2d0e9572fac0b36c9a9ebf:
// deploy/cpp_infer/src/modules/text_detection/processors.cc,
// deploy/cpp_infer/src/modules/text_recognition/processors.cc,
// ppocr/data/imaug/operators.py, tools/infer/predict_system.py,
// tools/infer/utility.py. See PaddlePostprocess.cpp for the adaptation boundary.
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// https://www.apache.org/licenses/LICENSE-2.0
// Unless required by applicable law or agreed to in writing, software distributed
// under the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR
// CONDITIONS OF ANY KIND, either express or implied. See the License for the
// specific language governing permissions and limitations under the License.
#pragma once

#include <array>
#include <vector>
#include <opencv2/core.hpp>

namespace folio_paddle {
using Quad = std::array<cv::Point2f, 4>;

struct ImageTensor {
  std::vector<float> values;
  int width = 0;
  int height = 0;
  int resizedWidth = 0;
};

struct RectifiedCrop {
  cv::Mat pixels;
  /// Maps continuous crop pixel bounds (including optional CCW rotation) back
  /// to the original image. Pixel rectangle edges range from 0 to width/height.
  cv::Mat toImage;
  bool rotated = false;
};

ImageTensor detectionTensor(const cv::Mat& gray);
std::vector<Quad> detectionBoxes(const float* probabilities, int mapWidth,
                                 int mapHeight, int originalWidth, int originalHeight);
RectifiedCrop rectify(const cv::Mat& gray, const Quad& box);
ImageTensor recognitionTensor(const cv::Mat& gray);
std::array<double, 4> imageBounds(const std::vector<cv::Point2d>& points,
                                 int imageWidth, int imageHeight);
std::array<double, 4> cropWordBounds(const RectifiedCrop& crop, double left,
                                    double right, int imageWidth, int imageHeight);
} // namespace folio_paddle
