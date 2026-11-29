#pragma once
#include <cstddef>
#include <memory>
#include <string>
#include <vector>

namespace folio_paddle {
struct TensorOutput {
  std::vector<int> shape;
  const float *data = nullptr;
  std::size_t count = 0;
  std::shared_ptr<void> owner;
};

/// One explicitly CPU/FP32/one-thread model session. Outputs retain their host
/// tensor; no Swift Float array or batch copy is required for CTC decoding.
class Model final {
public:
  explicit Model(const std::string &path);
  static const char *runtimeVersion();
  ~Model();
  Model(const Model &) = delete;
  Model &operator=(const Model &) = delete;
  TensorOutput run(const std::vector<float> &input, const std::vector<int> &shape);
private:
  struct Impl;
  std::unique_ptr<Impl> impl_;
};
} // namespace folio_paddle
