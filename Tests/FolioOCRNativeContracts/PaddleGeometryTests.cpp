#include "../../Vendor/PaddleOCR/Native/PaddlePostprocess.hpp"

#include <cassert>
#include <cmath>
#include <cstdint>
#include <iostream>
#include <vector>
#include <opencv2/imgproc.hpp>
#include <opencv2/geometry.hpp>

#ifdef NDEBUG
#error "Paddle geometry contract checks require active assertions."
#endif

namespace {
using folio_paddle::Quad;

void diamondDetectionPreservesFourCorners() {
  constexpr int side = 192;
  constexpr int center = side / 2;
  constexpr int radius = 40;
  std::vector<float> probabilities(side * side,0);
  for (int y = 0; y < side; ++y) {
    for (int x = 0; x < side; ++x) {
      if (std::abs(x-center) + std::abs(y-center) <= radius)
        probabilities[static_cast<std::size_t>(y) * side + x] = 1;
    }
  }
  // Run actual contour, mini-box, score, unclip and final ordering. Exact
  // diagonals make the old sum/difference extrema select the same corner twice.
  const auto boxes = folio_paddle::detectionBoxes(probabilities.data(),side,side,side,side);
  assert(boxes.size() == 1 && "The synthetic diamond must remain one detected region.");
  const auto& box = boxes.front();
  for (std::size_t i = 0; i < box.size(); ++i) {
    for (std::size_t j = i + 1; j < box.size(); ++j) {
      assert(box[i] != box[j] && "Corner ties must never duplicate a valid quadrilateral point.");
    }
  }
  const std::vector<cv::Point2f> polygon(box.begin(),box.end());
  assert(std::abs(cv::contourArea(polygon)) > 0 && "Ordered corners must enclose real image area.");
  const cv::Mat gray(side,side,CV_8UC1,cv::Scalar(255));
  const auto crop = folio_paddle::rectify(gray,box);
  assert(!crop.pixels.empty() && "The detected diamond must have an invertible crop transform.");
  const auto bounds = folio_paddle::cropWordBounds(crop,0,crop.pixels.cols,side,side);
  assert(bounds[0] <= center && bounds[1] <= center &&
         bounds[0]+bounds[2] >= center && bounds[1]+bounds[3] >= center &&
         "The inverse crop must still identify the original central diamond.");
}

void axisAlignedWordGeometryIsUnchanged() {
  cv::Mat gray(128,128,CV_8UC1);
  for (int y = 0; y < gray.rows; ++y)
    for (int x = 0; x < gray.cols; ++x) gray.at<std::uint8_t>(y,x) = static_cast<std::uint8_t>(x);
  const Quad box = {cv::Point2f(16,32),cv::Point2f(112,32),cv::Point2f(112,64),cv::Point2f(16,64)};
  const auto crop = folio_paddle::rectify(gray,box);
  assert(!crop.rotated && crop.pixels.cols == 96 && crop.pixels.rows == 32);
  assert(crop.pixels.at<std::uint8_t>(0,16) == 32 && crop.pixels.at<std::uint8_t>(31,47) == 63 &&
         "Actual sampled pixels must agree with the original horizontal source.");
  const auto word = folio_paddle::cropWordBounds(crop,16,48,128,128);
  assert(word[0] == 32 && word[1] == 32 && word[2] == 32 && word[3] == 32 &&
         "An axis-aligned word must retain its exact original source bounds.");
}

void verticalCropIncludesTheActualCounterclockwiseRotation() {
  cv::Mat gray(128,128,CV_8UC1);
  for (int y = 0; y < gray.rows; ++y)
    for (int x = 0; x < gray.cols; ++x) gray.at<std::uint8_t>(y,x) = static_cast<std::uint8_t>(y);
  const Quad box = {cv::Point2f(16,8),cv::Point2f(32,8),cv::Point2f(32,104),cv::Point2f(16,104)};
  const auto crop = folio_paddle::rectify(gray,box);
  assert(crop.rotated && crop.pixels.cols == 96 && crop.pixels.rows == 16);
  assert(crop.pixels.at<std::uint8_t>(0,16) == 24 && crop.pixels.at<std::uint8_t>(15,47) == 55 &&
         "The rotated recognition pixels must follow the original source's vertical direction.");
  const auto word = folio_paddle::cropWordBounds(crop,16,48,128,128);
  assert(word[0] == 16 && word[1] == 24 && word[2] == 16 && word[3] == 32 &&
         "CTC x spans must map back along source y after a counterclockwise crop rotation.");
  const auto whole = folio_paddle::cropWordBounds(crop,0,crop.pixels.cols,128,128);
  assert(whole[0] == 16 && whole[1] == 8 && whole[2] == 16 && whole[3] == 96 &&
         "Pixel-edge inversion must use width, not a width-minus-one shift.");
}
} // namespace

int main() {
  diamondDetectionPreservesFourCorners();
  std::cout << "PASS: diamond DB detection preserves four invertible corners\n";
  axisAlignedWordGeometryIsUnchanged();
  std::cout << "PASS: unchanged horizontal source pixels and exact word bounds\n";
  verticalCropIncludesTheActualCounterclockwiseRotation();
  std::cout << "PASS: vertical crop pixels and complete counterclockwise inverse\n";
}
