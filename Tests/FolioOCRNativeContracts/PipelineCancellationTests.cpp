#include "../../Vendor/PaddleOCR/Native/include/FolioPaddleOCR.h"
#include <cassert>
#include <cstring>
#include <iostream>

#ifdef NDEBUG
#error "Cancellation contracts require active assertions."
#endif

int main() {
  int checks = 0;
  const auto cancelledAfterInputError = [](void* state) -> int {
    return ++*static_cast<int*>(state) > 1;
  };
  auto* result = FOPaddleRecognize(nullptr,0,0,0,0,nullptr,nullptr,nullptr,
    cancelledAfterInputError,&checks);
  assert(result && checks == 2);
  assert(FOPaddleResultError(result) && std::strcmp(FOPaddleResultError(result),"OCR cancelled.") == 0);
  assert(FOPaddleResultCount(result) == 0);
  FOPaddleResultDelete(result);
  std::cout << "PASS: late cancellation replaces prior native error detail and publishes no observations\n";
}
