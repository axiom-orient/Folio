#include "Model.hpp"

#include <MNN/Interpreter.hpp>
#include <MNN/Tensor.hpp>
#include <limits>
#include <stdexcept>

namespace folio_paddle {
namespace {
std::size_t elements(const std::vector<int> &shape) {
    if (shape.empty()) throw std::runtime_error("OCR tensor has no dimensions");
    std::size_t count = 1;
    for (const int dimension : shape) {
        if (dimension <= 0 || count > std::numeric_limits<std::size_t>::max() / static_cast<std::size_t>(dimension))
            throw std::runtime_error("OCR tensor dimensions are invalid");
        count *= static_cast<std::size_t>(dimension);
    }
    return count;
}
bool isFloat32(const MNN::Tensor &tensor) {
    const auto type = tensor.getType();
    return type.code == halide_type_float && type.bits == 32 && type.lanes == 1;
}
}

struct Model::Impl {
    MNN::Interpreter *interpreter = nullptr;
    MNN::Session *session = nullptr;
    MNN::BackendConfig backend;

    ~Impl() {
        if (interpreter) {
            if (session) interpreter->releaseSession(session);
            MNN::Interpreter::destroy(interpreter);
        }
    }
};

const char *Model::runtimeVersion() { return MNN::getVersion(); }

Model::Model(const std::string &path) : impl_(std::make_unique<Impl>()) {
    impl_->interpreter = MNN::Interpreter::createFromFile(path.c_str());
    if (!impl_->interpreter) throw std::runtime_error("Cannot open OCR model");
    impl_->interpreter->setSessionMode(MNN::Interpreter::Session_Release);
    impl_->interpreter->setSessionMode(MNN::Interpreter::Session_Resize_Defer);
    impl_->interpreter->setSessionHint(MNN::Interpreter::INIT_THREAD_NUMBER, 1);
    impl_->backend.precision = MNN::BackendConfig::Precision_High;
    MNN::ScheduleConfig configuration;
    configuration.type = MNN_FORWARD_CPU;
    configuration.numThread = 1;
    configuration.backendConfig = &impl_->backend;
    impl_->session = impl_->interpreter->createSession(configuration);
    if (!impl_->session) throw std::runtime_error("Cannot create CPU OCR session");
    if (impl_->interpreter->getSessionInputAll(impl_->session).size() != 1 ||
        impl_->interpreter->getSessionOutputAll(impl_->session).size() != 1)
        throw std::runtime_error("OCR model must have one input and one output");
}

Model::~Model() = default;

TensorOutput Model::run(const std::vector<float> &input, const std::vector<int> &shape) {
    if (elements(shape) != input.size()) throw std::runtime_error("OCR input dimensions do not match pixels");
    auto *tensor = impl_->interpreter->getSessionInput(impl_->session, nullptr);
    if (!tensor || !isFloat32(*tensor)) throw std::runtime_error("OCR model input must be Float32");
    impl_->interpreter->resizeTensor(tensor, shape);
    impl_->interpreter->resizeSession(impl_->session);
    int resizeStatus = -1;
    int threads = 0;
    if (!impl_->interpreter->getSessionInfo(impl_->session, MNN::Interpreter::RESIZE_STATUS, &resizeStatus) || resizeStatus != 0 ||
        !impl_->interpreter->getSessionInfo(impl_->session, MNN::Interpreter::THREAD_NUMBER, &threads) || threads != 1)
        throw std::runtime_error("OCR CPU session could not initialize, resize=" + std::to_string(resizeStatus) + ", threads=" + std::to_string(threads));
    // The caller owns NCHW pixels until this synchronous run returns.
    std::unique_ptr<MNN::Tensor> hostInput(MNN::Tensor::create<float>(shape, const_cast<float *>(input.data()), MNN::Tensor::CAFFE));
    if (!hostInput || !tensor->copyFromHostTensor(hostInput.get())) throw std::runtime_error("Cannot transfer OCR pixels");
    const auto status = impl_->interpreter->runSession(impl_->session);
    if (status != MNN::NO_ERROR) throw std::runtime_error("OCR CPU inference failed, status=" + std::to_string(static_cast<int>(status)));
    auto *output = impl_->interpreter->getSessionOutput(impl_->session, nullptr);
    if (!output || !isFloat32(*output)) throw std::runtime_error("OCR model output must be Float32");
    // In pinned MNN 3.6.2 getDimensionType() returns only CAFFE/TENSORFLOW:
    // NC4HW4 storage is reported as CAFFE, so this explicitly unpacks C4.
    // Preserve the logical axes (including rank-3 NTC) rather than coercing
    // TENSORFLOW output to CAFFE, which would transpose the recognizer axes.
    // This one owned host copy survives model/session destruction without a
    // second vector copy, so detection weights can be released before recognition.
    auto host = std::make_shared<MNN::Tensor>(output, output->getDimensionType());
    if (!output->copyToHostTensor(host.get())) throw std::runtime_error("Cannot transfer OCR output");
    TensorOutput result;
    result.shape = host->shape();
    result.count = elements(result.shape);
    if (result.count != static_cast<std::size_t>(host->elementSize()) || !host->host<float>())
        throw std::runtime_error("OCR model output dimensions are invalid");
    result.data = host->host<float>();
    result.owner = std::move(host);
    return result;
}
}
