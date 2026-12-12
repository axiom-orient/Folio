#ifndef FOLIO_PADDLE_OCR_H
#define FOLIO_PADDLE_OCR_H
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct FOPaddleResult FOPaddleResult;
/// Original input image pixels, top-left origin. These are model observations,
/// not a certification of glyph boundaries or mathematical interpretation.
typedef struct { double x, y, width, height; } FOPaddleBounds;
typedef struct {
  size_t utf8Begin, utf8End;
  FOPaddleBounds bounds;
} FOPaddleWord;
typedef int (*FOPaddleCancel)(void *context);
const char *FOPaddleRuntimeVersion(void);

/// One fixed preprocessing/recognition policy, with no backend fallback
/// or recognition retry. Source URLs and write capabilities never enter here.
FOPaddleResult *FOPaddleRecognize(const uint8_t *gray, size_t byteCount,
  int width, int height, int stride,
  const char *detectorPath, const char *recognizerPath, const char *dictionaryPath,
  FOPaddleCancel isCancelled, void *context);
const char *FOPaddleResultError(const FOPaddleResult *result);
size_t FOPaddleResultCount(const FOPaddleResult *result);
const char *FOPaddleResultText(const FOPaddleResult *result, size_t observation);
FOPaddleBounds FOPaddleResultBounds(const FOPaddleResult *result, size_t observation);
double FOPaddleResultConfidence(const FOPaddleResult *result, size_t observation);
size_t FOPaddleResultWordCount(const FOPaddleResult *result, size_t observation);
FOPaddleWord FOPaddleResultWord(const FOPaddleResult *result, size_t observation, size_t word);
void FOPaddleResultDelete(FOPaddleResult *result);

#ifdef __cplusplus
}
#endif
#endif
