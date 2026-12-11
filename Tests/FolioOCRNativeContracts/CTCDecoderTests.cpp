#include "../../Vendor/PaddleOCR/Native/CTCDecoder.hpp"

#include <cassert>
#include <iostream>
#include <limits>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

#ifdef NDEBUG
#error "CTC contract checks require active assertions; compile without NDEBUG."
#endif

namespace {

using folio_paddle::CTCDecoded;
using folio_paddle::decodeCTC;

std::vector<float> oneHot(const std::vector<int>& labels, int classes) {
  std::vector<float> output(labels.size() * static_cast<std::size_t>(classes), 0);
  for (std::size_t t = 0; t < labels.size(); ++t) {
    assert(labels[t] >= 0 && labels[t] < classes && "Synthetic labels must fit the tensor.");
    output[t * static_cast<std::size_t>(classes) + static_cast<std::size_t>(labels[t])] = 1;
  }
  return output;
}

CTCDecoded decodePath(const std::vector<int>& labels, const std::vector<std::string>& dictionary,
                      int resizedWidth = 128, int paddedWidth = 128, int cropWidth = 128) {
  const int classes = static_cast<int>(dictionary.size()) + 2;
  const auto output = oneHot(labels, classes);
  return decodeCTC(output.data(), output.size(), static_cast<int>(labels.size()), classes,
                   dictionary, resizedWidth, paddedWidth, cropWidth);
}

template <typename Operation>
void expectRuntimeError(const std::string& reason, Operation operation) {
  bool rejected = false;
  try {
    operation();
  } catch (const std::runtime_error&) {
    rejected = true;
  }
  if (!rejected) { std::cerr << "Missing expected rejection: " << reason << '\n'; }
  assert(rejected && "Invalid CTC input must throw std::runtime_error; see the case above.");
}

void actualRunSpansAndBlankResets() {
  // One time cell is exactly 16 pixels. These boxes come from the class runs,
  // not equal-width division of the three decoded characters.
  const auto spaced = decodePath({0, 1, 1, 0, 3, 2, 2, 0}, {"A", "B"});
  assert(spaced.text == "A B" && "CTC spaces must remain in the unchanged transcript.");
  assert(spaced.words.size() == 2 && "Whitespace must separate word metadata.");
  assert(spaced.words[0].utf8Begin == 0 && spaced.words[0].utf8End == 1);
  assert(spaced.words[1].utf8Begin == 2 && spaced.words[1].utf8End == 3);
  assert(spaced.words[0].left == 16 && spaced.words[0].right == 48 &&
         "The first word must retain both columns of its observed run.");
  assert(spaced.words[1].left == 80 && spaced.words[1].right == 112 &&
         "The second word must use its later observed columns.");
  assert(spaced.confidence == 1 && "Confidence is the retained first-step probability mean.");

  const auto repeated = decodePath({1, 1, 0, 1, 0, 2, 2, 0}, {"A"});
  assert(repeated.text == "AA " && "A blank must allow the same class to emit again.");
  assert(repeated.words.size() == 1 && repeated.words[0].utf8End == 2);
  assert(repeated.words[0].left == 0 && repeated.words[0].right == 64);

  const auto blank = decodePath({0, 0, 0, 0, 0, 0, 0, 0}, {"A"});
  assert(blank.text.empty() && blank.words.empty() && blank.confidence == 0 &&
         "A valid all-blank tensor is distinct from a malformed tensor.");

  const std::vector<float> tiedBlank{0.5f, 0.5f, 0};
  const auto first = decodeCTC(tiedBlank.data(), tiedBlank.size(), 1, 3, {"A"}, 128, 128, 128);
  assert(first.text.empty() && "Argmax ties must select the first class, including blank.");
  const std::vector<float> tiedText{0, 0.5f, 0.5f};
  const auto text = decodeCTC(tiedText.data(), tiedText.size(), 1, 3, {"A"}, 128, 128, 128);
  assert(text.text == "A" && text.confidence == 0.5 &&
         "The decoder must not add a confidence cutoff or reapply Softmax.");
}

void utf8AndMathematicalSymbolsStayUnchanged() {
  const std::vector<std::string> dictionary{u8"가", "=", "^", "(", ")", "+", "-", "*", "/", "2"};
  const auto math = decodePath({1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 0, 0, 0, 0, 0, 0}, dictionary);
  assert(math.text == u8"가=^()+-*/2" && "Non-whitespace mathematical symbols must not disappear.");
  assert(math.text.size() == 12 && "UTF-8 ranges count bytes, not Unicode characters.");
  assert(math.words.size() == 1 && math.words[0].utf8Begin == 0 && math.words[0].utf8End == 12);
  assert(math.words[0].left == 0 && math.words[0].right == 80);

  const auto jamo = decodePath({1, 1, 2, 2, 0, 0, 0, 0}, {u8"ᄀ", u8"ᅡ"});
  assert(jamo.text == std::string(u8"ᄀ") + u8"ᅡ" && jamo.text.size() == 6 &&
         "Decomposed Hangul bytes must not be normalized or merged.");
  assert(jamo.text != u8"가" && jamo.words.size() == 1 && jamo.words[0].utf8End == 6);
  assert(jamo.words[0].left == 0 && jamo.words[0].right == 64);
}

void paddingCannotAcquireSourceAuthority() {
  // Only columns 0..<4 cover actual image content. A run beginning at column 3
  // intersects the crop even if its observed end extends into right padding.
  const auto crossing = decodePath({0, 0, 0, 1, 1, 1, 0, 0}, {"A"}, 64, 128, 128);
  assert(crossing.text == "A" && crossing.words.size() == 1);
  assert(crossing.words[0].left == 96 && crossing.words[0].right == 128 &&
         "A source-edge run is intersected with the physical crop.");
  const auto outside = decodePath({0, 0, 0, 0, 1, 1, 0, 0}, {"A"}, 64, 128, 128);
  assert(outside.text.empty() && outside.words.empty() && outside.confidence == 0);
  const auto noisy = decodePath({0, 1, 0, 0, 0, 2, 0, 0}, {"A", "B"}, 64, 128, 128);
  const auto clean = decodePath({0, 1, 0, 0, 0, 0, 0, 0}, {"A", "B"}, 64, 128, 128);
  assert(noisy.text == "A" && noisy.words.size() == 1);
  assert(noisy.words[0].utf8Begin == 0 && noisy.words[0].utf8End == 1 &&
         noisy.words[0].left == clean.words[0].left && noisy.words[0].right == clean.words[0].right &&
         noisy.confidence == clean.confidence);
  const auto space = decodePath({0, 0, 0, 0, 2, 2, 0, 0}, {"A"}, 64, 128, 128);
  assert(space.text == " " && space.words.empty() &&
         "Whitespace in padding does not invent a word position.");
}

void invalidSchemasFailBeforePublishingText() {
  const std::vector<std::string> dictionary{"A", "B"};
  const auto valid = oneHot({0, 1, 0, 2}, 4);
  expectRuntimeError("null tensor", [&] {
    decodeCTC(nullptr, valid.size(), 4, 4, dictionary, 128, 128, 128);
  });
  expectRuntimeError("element count mismatch", [&] {
    decodeCTC(valid.data(), valid.size() - 1, 4, 4, dictionary, 128, 128, 128);
  });
  for (int steps : {0, -1}) {
    expectRuntimeError("nonpositive timestep count", [&] {
      decodeCTC(valid.data(), valid.size(), steps, 4, dictionary, 128, 128, 128);
    });
  }
  for (int classes : {0, 2, 3, 5}) {
    expectRuntimeError("class count must match dictionary plus blank and space", [&] {
      decodeCTC(valid.data(), valid.size(), 4, classes, dictionary, 128, 128, 128);
    });
  }
  expectRuntimeError("empty dictionary", [&] {
    decodeCTC(valid.data(), valid.size(), 4, 4, {}, 128, 128, 128);
  });
  const std::vector<std::vector<int>> invalidGeometry{
    {0, 128, 128}, {-1, 128, 128}, {128, 0, 128}, {128, -1, 128},
    {128, 128, 0}, {128, 128, -1}, {129, 128, 128}
  };
  for (const auto& geometry : invalidGeometry) {
    expectRuntimeError("nonpositive or inconsistent resize/crop dimensions", [&] {
      decodeCTC(valid.data(), valid.size(), 4, 4, dictionary, geometry[0], geometry[1], geometry[2]);
    });
  }
  const std::vector<std::pair<std::string, float>> invalidScores{
    {"NaN", std::numeric_limits<float>::quiet_NaN()},
    {"positive infinity", std::numeric_limits<float>::infinity()},
    {"negative infinity", -std::numeric_limits<float>::infinity()},
    {"negative probability", -std::numeric_limits<float>::epsilon()},
    {"probability above one", 1 + std::numeric_limits<float>::epsilon()}
  };
  for (const auto& entry : invalidScores) {
    auto output = valid;
    output[0] = entry.second;
    expectRuntimeError(entry.first, [&] {
      decodeCTC(output.data(), output.size(), 4, 4, dictionary, 128, 128, 128);
    });
  }
  const std::vector<std::string> invalidTokens{
    "", "AB", std::string(1, '\0'), " ", "\n", u8"\u00A0", "\x80", "\xC0\xAF",
    "\xE0\x80\xAF", "\xED\xA0\x80", "\xF4\x90\x80\x80", "\xF0\x9F\x98"
  };
  for (const auto& token : invalidTokens) {
    const std::vector<std::string> malformed{token, "B"};
    expectRuntimeError("invalid, multi-scalar or whitespace dictionary entry", [&] {
      decodeCTC(valid.data(), valid.size(), 4, 4, malformed, 128, 128, 128);
    });
  }
}

}  // namespace

int main() {
  actualRunSpansAndBlankResets();
  std::cout << "PASS: actual CTC runs, blank resets and first-maximum confidence\n";
  utf8AndMathematicalSymbolsStayUnchanged();
  std::cout << "PASS: unchanged Hangul UTF-8 and complete mathematical symbols\n";
  paddingCannotAcquireSourceAuthority();
  std::cout << "PASS: physical crop intersection and padding-only text exclusion\n";
  invalidSchemasFailBeforePublishingText();
  std::cout << "PASS: malformed tensor, probability, geometry and dictionary rejection\n";
}
