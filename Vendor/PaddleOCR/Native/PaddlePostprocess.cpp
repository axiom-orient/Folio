// Copyright (c) 2020-2026 PaddlePaddle Authors. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0
//
// Adapted from the following pinned PaddleOCR implementation, with the original
// DB contour/min-area-box/score/unclip, normalization and crop calculations:
// https://github.com/PaddlePaddle/PaddleOCR/tree/dab3fe35379033fdcb2d0e9572fac0b36c9a9ebf
//   deploy/cpp_infer/src/modules/text_detection/processors.cc
//   deploy/cpp_infer/src/modules/text_recognition/processors.cc
//   ppocr/postprocess/db_postprocess.py
//   ppocr/data/imaug/operators.py
//   tools/infer/predict_system.py
//   tools/infer/utility.py
// Folio changes: omit Paddle/absl/logging/batch/config machinery; fixed qualified
// thresholds/type0 max960/batch1/48h/max3200; grayscale input without three full
// RGB copies; read-only probability view; explicit finite/count/contour-budget
// rejection; Python ties-even scale/resize and width/height crop destinations;
// retain the exact inverse homography including CCW crop rotation. Source text
// length is never used to interpolate a word's position.
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// https://www.apache.org/licenses/LICENSE-2.0
// Unless required by applicable law or agreed to in writing, software distributed
// under the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR
// CONDITIONS OF ANY KIND, either express or implied. See the License for the
// specific language governing permissions and limitations under the License.

#include "PaddlePostprocess.hpp"
#include "../ThirdParty/clipper.hpp"
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <limits>
#include <stdexcept>
#include <utility>
#include <opencv2/imgproc.hpp>
#include <opencv2/geometry.hpp>

namespace folio_paddle {
namespace {
constexpr int maximumDetectorSide = 960;
constexpr int recognitionHeight = 48;
constexpr int minimumRecognitionWidth = 320;
constexpr int maximumRecognitionWidth = 3200;
constexpr std::size_t maximumContours = 1000;

int tiesEven(double value) {
  if (!std::isfinite(value) || value < std::numeric_limits<int>::min() ||
      value > std::numeric_limits<int>::max()) throw std::runtime_error("Invalid pixel scale.");
  const double lower = std::floor(value);
  const double fraction = value - lower;
  if (fraction < 0.5) return static_cast<int>(lower);
  if (fraction > 0.5) return static_cast<int>(lower + 1.0);
  const int integer = static_cast<int>(lower);
  return integer % 2 == 0 ? integer : integer + 1;
}

void requireGray(const cv::Mat& image) {
  if (image.empty() || image.type() != CV_8UC1 || image.rows < 1 || image.cols < 1)
    throw std::runtime_error("Invalid grayscale image.");
}

// DBPostProcess::GetMiniBoxes, stable x sort as in the Python counterpart.
std::pair<Quad, float> miniBox(const std::vector<cv::Point2f>& contour) {
  const cv::RotatedRect rectangle = cv::minAreaRect(contour);
  Quad points;
  rectangle.points(points.data());
  std::stable_sort(points.begin(), points.end(),
    [](const cv::Point2f& a, const cv::Point2f& b) { return a.x < b.x; });
  int first, second, third, fourth;
  if (points[1].y > points[0].y) { first = 0; fourth = 1; }
  else { first = 1; fourth = 0; }
  if (points[3].y > points[2].y) { second = 2; third = 3; }
  else { second = 3; third = 2; }
  return {{points[first], points[second], points[third], points[fourth]},
           std::min(rectangle.size.width, rectangle.size.height)};
}

// DBPostProcess::BoxScoreFast: mean probability under its actual quadrilateral.
double boxScore(const cv::Mat& bitmap, const Quad& box) {
  float lowX = box[0].x, highX = box[0].x, lowY = box[0].y, highY = box[0].y;
  for (const auto& point : box) {
    lowX = std::min(lowX, point.x); highX = std::max(highX, point.x);
    lowY = std::min(lowY, point.y); highY = std::max(highY, point.y);
  }
  const int xmin = std::clamp(static_cast<int>(std::floor(lowX)), 0, bitmap.cols - 1);
  const int xmax = std::clamp(static_cast<int>(std::ceil(highX)), 0, bitmap.cols - 1);
  const int ymin = std::clamp(static_cast<int>(std::floor(lowY)), 0, bitmap.rows - 1);
  const int ymax = std::clamp(static_cast<int>(std::ceil(highY)), 0, bitmap.rows - 1);
  if (xmax < xmin || ymax < ymin) throw std::runtime_error("Invalid probability region.");
  cv::Mat mask = cv::Mat::zeros(ymax - ymin + 1, xmax - xmin + 1, CV_8UC1);
  std::vector<cv::Point> polygon;
  polygon.reserve(4);
  for (const auto& point : box) polygon.emplace_back(static_cast<int>(point.x - xmin), static_cast<int>(point.y - ymin));
  cv::fillPoly(mask, std::vector<std::vector<cv::Point>>{polygon}, cv::Scalar(1));
  return cv::mean(bitmap(cv::Rect(xmin, ymin, xmax - xmin + 1, ymax - ymin + 1)), mask)[0];
}

// DBPostProcess::Unclip, retaining Python's rejection of multiple output rings.
std::vector<cv::Point2f> unclip(const Quad& box) {
  const std::vector<cv::Point2f> polygon(box.begin(), box.end());
  const double area = cv::contourArea(polygon);
  const double length = cv::arcLength(polygon, true);
  if (!std::isfinite(area) || !std::isfinite(length) || area <= 0 || length <= 0) return {};
  const double distance = area * 1.5 / length;
  ClipperLib::Path path;
  for (const auto& point : box) path.emplace_back(static_cast<ClipperLib::cInt>(point.x), static_cast<ClipperLib::cInt>(point.y));
  ClipperLib::ClipperOffset offset(2.0, 0.25);
  offset.AddPath(path, ClipperLib::jtRound, ClipperLib::etClosedPolygon);
  ClipperLib::Paths solution;
  offset.Execute(solution, distance);
  if (solution.size() != 1) return {};
  std::vector<cv::Point2f> result;
  result.reserve(solution[0].size());
  for (const auto& point : solution[0]) result.emplace_back(static_cast<float>(point.X), static_cast<float>(point.Y));
  return result;
}

// Reuse Paddle's mini-box x-sort/y-pair corner ordering after integer scaling.
// Unlike independent sum/difference argmin/argmax, the two pairs always consume
// four different input indices, including exact 45-degree diamonds with ties.
Quad clockwise(const Quad& input) {
  Quad points = input;
  std::stable_sort(points.begin(),points.end(),
    [](const cv::Point2f& a,const cv::Point2f& b) { return a.x < b.x; });
  const int first = points[1].y > points[0].y ? 0 : 1;
  const int fourth = first == 0 ? 1 : 0;
  const int second = points[3].y > points[2].y ? 2 : 3;
  const int third = second == 2 ? 3 : 2;
  return {points[first],points[second],points[third],points[fourth]};
}
} // namespace

ImageTensor detectionTensor(const cv::Mat& gray) {
  requireGray(gray);
  // DetResizeForTest.__call__ pads a very small image before type0 resize.
  // Retain that branch rather than silently stretching different source pixels.
  cv::Mat source = gray;
  if (gray.rows + gray.cols < 64) {
    source = cv::Mat::zeros(std::max(32,gray.rows),std::max(32,gray.cols),CV_8UC1);
    gray.copyTo(source(cv::Rect(0,0,gray.cols,gray.rows)));
  }
  // DetResizeForTest type0, limit_type=max, max_side_limit=960. Python applies
  // integer truncation before its multiple-of-32 ties-even rounding.
  const double ratio = std::min(1.0, static_cast<double>(maximumDetectorSide) / std::max(source.rows, source.cols));
  const int rawHeight = static_cast<int>(source.rows * ratio);
  const int rawWidth = static_cast<int>(source.cols * ratio);
  const int height = std::max(tiesEven(rawHeight / 32.0) * 32, 32);
  const int width = std::max(tiesEven(rawWidth / 32.0) * 32, 32);
  if (height > maximumDetectorSide || width > maximumDetectorSide) throw std::runtime_error("Detector size limit exceeded.");
  cv::Mat resized;
  cv::resize(source, resized, cv::Size(width, height), 0, 0, cv::INTER_LINEAR);
  ImageTensor tensor;
  tensor.width = width; tensor.height = height; tensor.resizedWidth = width;
  const std::size_t plane = static_cast<std::size_t>(width) * height;
  tensor.values.resize(3 * plane);
  const float means[3] = {0.485f,0.456f,0.406f};
  const float deviations[3] = {0.229f,0.224f,0.225f};
  const float scale = 1.0f / 255.0f;
  for (int y = 0; y < height; ++y) {
    const auto* pixels = resized.ptr<std::uint8_t>(y);
    for (int x = 0; x < width; ++x) {
      const float value = static_cast<float>(pixels[x]) * scale;
      for (int channel = 0; channel < 3; ++channel)
        tensor.values[static_cast<std::size_t>(channel) * plane + static_cast<std::size_t>(y) * width + x] = (value - means[channel]) / deviations[channel];
    }
  }
  return tensor;
}

std::vector<Quad> detectionBoxes(const float* probabilities, int mapWidth,
                                 int mapHeight, int originalWidth, int originalHeight) {
  if (!probabilities || mapWidth < 1 || mapHeight < 1 || mapWidth > maximumDetectorSide || mapHeight > maximumDetectorSide)
    throw std::runtime_error("Invalid detector map.");
  const std::size_t count = static_cast<std::size_t>(mapWidth) * mapHeight;
  for (std::size_t i = 0; i < count; ++i) {
    if (!std::isfinite(probabilities[i]) || probabilities[i] < 0 || probabilities[i] > 1)
      throw std::runtime_error("Invalid detector probability.");
  }
  // The borrowed probability tensor is never modified or copied to another
  // full float map. Only the binary contour mask is separately allocated.
  const cv::Mat map(mapHeight, mapWidth, CV_32FC1, const_cast<float*>(probabilities));
  cv::Mat bitmap = map > 0.3f;
  std::vector<std::vector<cv::Point>> contours;
  cv::findContours(bitmap, contours, cv::RETR_LIST, cv::CHAIN_APPROX_SIMPLE);
  if (contours.size() > maximumContours) throw std::runtime_error("Detector contour limit exceeded.");
  std::vector<Quad> boxes;
  for (const auto& contour : contours) {
    if (contour.empty()) continue;
    std::vector<cv::Point2f> floatContour;
    floatContour.reserve(contour.size());
    for (const auto& point : contour) floatContour.emplace_back(static_cast<float>(point.x), static_cast<float>(point.y));
    auto initial = miniBox(floatContour);
    if (initial.second < 3) continue;
    if (boxScore(map, initial.first) < 0.6) continue;
    auto expanded = unclip(initial.first);
    if (expanded.empty()) continue;
    auto candidate = miniBox(expanded);
    if (candidate.second < 5) continue;
    Quad scaled = candidate.first;
    for (auto& point : scaled) {
      // Preserve float32 divide-then-multiply order of Python's np.round.
      const float x = point.x / mapWidth * originalWidth;
      const float y = point.y / mapHeight * originalHeight;
      point.x = static_cast<float>(std::clamp(tiesEven(x), 0, originalWidth));
      point.y = static_cast<float>(std::clamp(tiesEven(y), 0, originalHeight));
    }
    scaled = clockwise(scaled);
    for (auto& point : scaled) {
      point.x = std::clamp(point.x,0.0f,static_cast<float>(originalWidth - 1));
      point.y = std::clamp(point.y,0.0f,static_cast<float>(originalHeight - 1));
    }
    if (static_cast<int>(cv::norm(scaled[0] - scaled[1])) <= 3 ||
        static_cast<int>(cv::norm(scaled[0] - scaled[3])) <= 3) continue;
    boxes.push_back(scaled);
  }
  // tools/infer/predict_system.py::sorted_boxes, preserving source order for ties.
  std::stable_sort(boxes.begin(), boxes.end(), [](const Quad& a, const Quad& b) {
    return a[0].y != b[0].y ? a[0].y < b[0].y : a[0].x < b[0].x;
  });
  for (std::size_t i = 1; i < boxes.size(); ++i) {
    for (std::size_t j = i; j > 0; --j) {
      if (std::abs(boxes[j][0].y - boxes[j-1][0].y) < 10 && boxes[j][0].x < boxes[j-1][0].x)
        std::swap(boxes[j], boxes[j-1]);
      else break;
    }
  }
  return boxes;
}

RectifiedCrop rectify(const cv::Mat& gray, const Quad& box) {
  requireGray(gray);
  // tools/infer/utility.py::get_rotate_crop_image: destinations are width and
  // height, not the differing width-1/height-1 C++ helper convention.
  const int width = static_cast<int>(std::max(cv::norm(box[0] - box[1]), cv::norm(box[2] - box[3])));
  const int height = static_cast<int>(std::max(cv::norm(box[0] - box[3]), cv::norm(box[1] - box[2])));
  if (width < 1 || height < 1 || width > 3200 || height > 3200) throw std::runtime_error("Invalid rectified image size.");
  const Quad destination = {cv::Point2f(0,0),cv::Point2f(static_cast<float>(width),0),
    cv::Point2f(static_cast<float>(width),static_cast<float>(height)),cv::Point2f(0,static_cast<float>(height))};
  cv::Mat toCrop = cv::getPerspectiveTransform(box.data(), destination.data());
  cv::Mat inverse;
  if (cv::invert(toCrop,inverse,cv::DECOMP_LU) == 0 || !cv::checkRange(inverse))
    throw std::runtime_error("Noninvertible crop transform.");
  RectifiedCrop crop;
  cv::warpPerspective(gray, crop.pixels, toCrop, cv::Size(width,height), cv::INTER_CUBIC, cv::BORDER_REPLICATE);
  if (static_cast<double>(height) / width >= 1.5) {
    cv::rotate(crop.pixels,crop.pixels,cv::ROTATE_90_COUNTERCLOCKWISE);
    // Continuous pixel-edge coordinates: inverse CCW maps (x,y) to
    // (width-y,x). The metadata includes rotation, not only perspective warp.
    const cv::Mat inverseRotation(cv::Matx33d(0,-1,width, 1,0,0, 0,0,1));
    inverse = inverse * inverseRotation;
    crop.rotated = true;
  }
  crop.toImage = inverse;
  return crop;
}

ImageTensor recognitionTensor(const cv::Mat& gray) {
  requireGray(gray);
  // OCRReisizeNormImg::ResizeNormImg / TextRecognizer.resize_norm_img, batch1.
  const double ratio = static_cast<double>(gray.cols) / gray.rows;
  const double maximumRatio = std::max(static_cast<double>(minimumRecognitionWidth) / recognitionHeight, ratio);
  int paddedWidth = static_cast<int>(recognitionHeight * maximumRatio);
  paddedWidth = std::clamp(paddedWidth, minimumRecognitionWidth, maximumRecognitionWidth);
  const int resizedWidth = std::min(static_cast<int>(std::ceil(recognitionHeight * ratio)), paddedWidth);
  if (resizedWidth < 1) throw std::runtime_error("Invalid recognition image width.");
  cv::Mat resized;
  cv::resize(gray,resized,cv::Size(resizedWidth,recognitionHeight),0,0,cv::INTER_LINEAR);
  ImageTensor tensor;
  tensor.width = paddedWidth; tensor.height = recognitionHeight; tensor.resizedWidth = resizedWidth;
  const std::size_t plane = static_cast<std::size_t>(paddedWidth) * recognitionHeight;
  tensor.values.assign(3 * plane, 0);
  for (int y = 0; y < recognitionHeight; ++y) {
    const auto* pixels = resized.ptr<std::uint8_t>(y);
    for (int x = 0; x < resizedWidth; ++x) {
      // Separate operations match upstream float32 /255, -.5, /.5 order.
      float value = static_cast<float>(pixels[x]) / 255.0f;
      value -= 0.5f; value /= 0.5f;
      for (int channel = 0; channel < 3; ++channel)
        tensor.values[static_cast<std::size_t>(channel) * plane + static_cast<std::size_t>(y) * paddedWidth + x] = value;
    }
  }
  return tensor;
}

std::array<double,4> imageBounds(const std::vector<cv::Point2d>& points,
                                int imageWidth, int imageHeight) {
  if (points.empty() || imageWidth < 1 || imageHeight < 1) throw std::runtime_error("Missing image bounds.");
  double left=points[0].x, right=left, top=points[0].y, bottom=top;
  for (const auto& point : points) {
    if (!std::isfinite(point.x) || !std::isfinite(point.y)) throw std::runtime_error("Invalid image bounds.");
    left=std::min(left,point.x); right=std::max(right,point.x);
    top=std::min(top,point.y); bottom=std::max(bottom,point.y);
  }
  // Keep only actual input pixels, as Folio's existing raster inverse clips to
  // the original selected area. No numeric tolerance or fabricated fallback box.
  left=std::max(0.0,left); right=std::min(static_cast<double>(imageWidth),right);
  top=std::max(0.0,top); bottom=std::min(static_cast<double>(imageHeight),bottom);
  if (!(left < right && top < bottom)) throw std::runtime_error("Empty image bounds.");
  return {left,top,right-left,bottom-top};
}

std::array<double,4> cropWordBounds(const RectifiedCrop& crop, double left,
                                    double right, int imageWidth, int imageHeight) {
  if (!std::isfinite(left) || !std::isfinite(right) || left < 0 ||
      right > crop.pixels.cols || !(left < right)) throw std::runtime_error("Invalid CTC word bounds.");
  const std::vector<cv::Point2d> corners = {{left,0},{right,0},
    {right,static_cast<double>(crop.pixels.rows)},{left,static_cast<double>(crop.pixels.rows)}};
  std::vector<cv::Point2d> original;
  cv::perspectiveTransform(corners,original,crop.toImage);
  return imageBounds(original,imageWidth,imageHeight);
}
} // namespace folio_paddle
