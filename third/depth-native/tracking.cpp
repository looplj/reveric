// Local SAM 2.1 Tiny video segmentation. The five CPU graphs share the signed
// depth runtime. Only a fixed-size history of feature vectors is kept in RAM.
#include <onnxruntime_cxx_api.h>
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <deque>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <map>
#include <stdexcept>
#include <string>
#include <vector>

namespace {
namespace fs = std::filesystem;
constexpr int side = 512, pixels = side * side, spatial = 1024 * 64;
using Floats = std::vector<float>;
using Values = std::vector<Ort::Value>;
using Names = std::initializer_list<const char*>;
struct Prompt {
    Floats coords;
    std::vector<int32_t> labels;
};
struct Memory {
    int frame;
    Floats tokens, position, pointer;
};

void require(bool ok) {
    if (!ok) { throw std::runtime_error("Invalid SAM input, output shape or file"); }
}

template<typename T>
Ort::Value tensor(std::vector<T>& data, std::initializer_list<int64_t> shape) {
    static auto cpu = Ort::MemoryInfo::CreateCpu(OrtArenaAllocator, OrtMemTypeDefault);
    return Ort::Value::CreateTensor<T>(cpu, data.data(), data.size(), shape.begin(), shape.size());
}

template<typename... Args>
Values infer(Ort::Session& model, Names inputs, Names outputs, Args... args) {
    std::array<Ort::Value, sizeof...(args)> values{std::move(args)...};
    require(values.size() == inputs.size());
    return model.Run(Ort::RunOptions{nullptr}, inputs.begin(), values.data(), values.size(),
                     outputs.begin(), outputs.size());
}

const float* floats(const Ort::Value& value, size_t count) {
    auto info = value.GetTensorTypeAndShapeInfo();
    require(info.GetElementType() == ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT && info.GetElementCount() == count);
    return value.GetTensorData<float>();
}

Floats copy(const Ort::Value& value, size_t count) {
    const auto* ptr = floats(value, count);
    return Floats(ptr, ptr + count);
}

void sequence(const Ort::Value& value, Floats& out) {
    const auto* data = floats(value, 1024 * 256);
    for (int i = 0; i < 1024; ++i) {
        for (int j = 0; j < 256; ++j) {
            out[256 * i + j] = data[1024 * j + i];
        }
    }
}

struct Tracker {
    Ort::Session encoder, decoder, memorize, attention, temporal;
    Floats bias;
    Memory anchor;
    std::deque<Memory> history;
    // Each call overwrites all entries before the synchronous attention run.
    Floats memory = Floats(7232 * 64), position = Floats(7232 * 64);
    Floats image = Floats(1024 * 256), pos = Floats(1024 * 256);

    // The position table is indexed from oldest to newest. Missing
    // references reuse the selection frame, including on reverse passes.
    Ort::Value condition(const Values& features, int step) {
        auto previous = [&](size_t age) -> const Memory& {
            return age == 0 || age > history.size() ? anchor : history[age - 1];
        };
        Floats deltas(16);
        for (int i = 0; i < 7; ++i) {
            auto& entry = previous(i == 0 ? 0 : 7 - i);
            std::copy(entry.tokens.begin(), entry.tokens.end(), memory.begin() + i * spatial);
            for (int j = 0; j < spatial; ++j) {
                position[i * spatial + j] = entry.position[j] + bias[(6 - i) * 64 + j % 64];
            }
        }
        for (int i = 0; i < 16; ++i) {
            auto& entry = previous(i);
            deltas[i] = (step - entry.frame) / 15.f;
            std::copy(entry.pointer.begin(), entry.pointer.end(), memory.begin() + spatial * 7 + 256 * i);
        }
        auto temporalOutput = infer(temporal, {"normalized_diffs"}, {"pointer_pos"}, tensor(deltas, {16}));
        const auto* relative = floats(temporalOutput.front(), 16 * 64);
        for (int i = 0; i < 16 * 256; ++i) {
            position[spatial * 7 + i] = relative[(i / 256) * 64 + i % 64];
        }
        sequence(features[2], image);
        sequence(features[4], pos);
        auto output = infer(attention, {"current_vision_features", "current_vision_position_embeddings",
                                       "memory", "memory_pos"}, {"conditioned_feats"},
                            tensor(image, {1024, 1, 256}), tensor(pos, {1024, 1, 256}),
                            tensor(memory, {7232, 1, 64}), tensor(position, {7232, 1, 64}));
        return std::move(output.front());
    }

    void frame(Floats& input, int step, Prompt& prompt, const fs::path& folder, int index) {
        auto features = infer(encoder, {"pixel_values"},
            {"feats0", "feats1", "feats2", "feats2_no_mem", "vision_pos_embed"},
            tensor(input, {1, 3, side, side}));
        const auto n = static_cast<int64_t>(prompt.labels.size());
        auto decoded = infer(decoder, {"feats0", "feats1", "feats2_cond", "input_points", "input_labels"},
            {"high_res_mask", "object_score_logits", "object_pointer"},
            std::move(features[0]), std::move(features[1]),
            step ? condition(features, step) : std::move(features[3]),
            tensor(prompt.coords, {1, 1, n, 2}), tensor(prompt.labels, {1, 1, n}));
        const auto* mask = floats(decoded[0], pixels);
        std::vector<uint8_t> alpha(pixels);
        int left = side, top = side, right = 0, bottom = 0;
        for (int i = 0; i < pixels; ++i) {
            if (mask[i] > 0) {
                alpha[i] = 255;
                left = std::min(left, i % side);
                top = std::min(top, i / side);
                right = std::max(right, i % side + 1);
                bottom = std::max(bottom, i / side + 1);
            }
        }
        std::ofstream file(folder / (std::to_string(index) + ".pgm"), std::ios::binary);
        file << "P5\n512 512\n255\n";
        file.write(reinterpret_cast<const char*>(alpha.data()), pixels);
        file.close();
        require(file.good());
        std::cout << index << ' ' << left << ' ' << top << ' ' << right << ' ' << bottom << std::endl;

        Floats score = copy(decoded[1], 1), binary{step ? 0.f : 1.f};
        auto mem = infer(memorize, {"feats2", "high_res_mask", "object_score_logits", "binarize"},
            {"memory_tokens", "memory_pos"}, std::move(features[2]), std::move(decoded[0]),
            tensor(score, {1, 1}), tensor(binary, {}));
        Memory latest{step, copy(mem[0], spatial), copy(mem[1], spatial), copy(decoded[2], 256)};
        if (step == 0) {
            anchor = latest;
            history.clear();
        }
        history.push_front(std::move(latest));
        if (history.size() > 15) { history.pop_back(); }
    }
};
}

int track(const char* model_dir, const char* job_dir) {
    try {
        const auto folder = fs::u8path(job_dir);
        std::ifstream config(folder / "job.txt");
        int frames, count;
        require((config >> frames >> count) && frames > 0 && count >= 1 && count <= 512);
        Floats bias(7 * 64);
        for (float& x : bias) { require((config >> x) && std::isfinite(x)); }
        std::map<int, Prompt> keys;
        for (int i = 0; i < count; ++i) {
            int frame, points;
            require((config >> frame >> points) && frame >= 0 && frame < frames &&
                    !keys.count(frame) && points >= 1 && points <= 66);
            auto& prompt = keys[frame];
            for (int j = 0; j < points; ++j) {
                float x, y;
                int label;
                require((config >> x >> y >> label) && x >= 0 && y >= 0 && x <= 1 && y <= 1 &&
                        label >= 0 && label <= 3);
                prompt.coords.push_back(x * side);
                prompt.coords.push_back(y * side);
                prompt.labels.push_back(label);
            }
        }
        std::ifstream video(folder / "input.rgb", std::ios::binary);
        Ort::Env env(ORT_LOGGING_LEVEL_ERROR, "reveric-tracking");
        Ort::SessionOptions options;
        options.SetGraphOptimizationLevel(ORT_ENABLE_BASIC);
        options.SetIntraOpNumThreads(4);
        options.AddConfigEntry("session.intra_op.allow_spinning", "0");
        auto model = [&](const char* name) {
            return Ort::Session(env, (fs::u8path(model_dir) / name).c_str(), options);
        };
        Tracker tracker{model("vision_encoder.onnx"), model("mask_decoder.onnx"),
                        model("memory_encoder.onnx"), model("memory_attention.onnx"),
                        model("pointer_tpos.onnx"), std::move(bias), {}, {}};
        std::vector<uint8_t> rgb(pixels * 3);
        Floats input(pixels * 3);
        Prompt absent{{0, 0}, {-1}};
        auto process = [&](int index, int step) {
            video.seekg(static_cast<std::streamoff>(index) * pixels * 3);
            require(static_cast<bool>(video.read(reinterpret_cast<char*>(rgb.data()), rgb.size())));
            constexpr float mean[]{0.485f, 0.456f, 0.406f}, deviation[]{0.229f, 0.224f, 0.225f};
            for (int c = 0; c < 3; ++c) {
                for (int i = 0; i < pixels; ++i) {
                    input[c * pixels + i] = (rgb[i * 3 + c] / 255.f - mean[c]) / deviation[c];
                }
            }
            tracker.frame(input, step, step ? absent : keys.at(index), folder, index);
        };
        const int first = keys.begin()->first;
        process(first, 0);
        if (first > 0) {
            for (int i = first - 1; i >= 0; --i) { process(i, first - i); }
            // Forward propagation starts with only the selection frame in memory.
            tracker.history.assign(1, tracker.anchor);
        }
        int start = first;
        for (int i = first + 1; i < frames; ++i) {
            if (keys.count(i)) { start = i; }
            process(i, i - start);
        }
        return 0;
    } catch (const std::exception& e) {
        std::cerr << e.what() << std::endl;
        return 1;
    }
}
