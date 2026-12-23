// See CEars.h. Built by scripts/build_ears.sh into build/ears/libchefears.a, together with llama.cpp.
#include "CEars.h"
#include "llama.h"
#include "mtmd.h"
#include "mtmd-helper.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <string>
#include <vector>

static llama_context * talk = nullptr;
static mtmd_context * ears = nullptr;
static const llama_vocab * words = nullptr;

static void quiet(ggml_log_level level, const char * text, void *) {
    if (level == GGML_LOG_LEVEL_ERROR) fputs(text, stderr);
}

int32_t chef_ears_built_in(void) { return 1; }

int32_t chef_ears_load(const char * model_path, const char * projector_path) {
    llama_log_set(quiet, nullptr);
    mtmd_helper_log_set(quiet, nullptr);
    llama_backend_init();

    auto model_params = llama_model_default_params();
    model_params.n_gpu_layers = 999;
    auto * model = llama_model_load_from_file(model_path, model_params);
    if (!model) return 1;
    words = llama_model_get_vocab(model);

    auto params = llama_context_default_params();
    // 35 seconds are some 455 pieces of sound, and 331 of words at most.
    params.n_ctx = 1024;
    params.n_batch = params.n_ubatch = 512;
    talk = llama_init_from_model(model, params);
    if (!talk) return 2;

    auto sound_params = mtmd_context_params_default();
    sound_params.use_gpu = true;
    sound_params.print_timings = false;
    sound_params.warmup = false;
    ears = mtmd_init_from_file(projector_path, model, sound_params);
    if (!ears || !mtmd_support_audio(ears) || mtmd_get_audio_sample_rate(ears) != 16000) return 3;

    // The first run sets up the graphics chip.
    std::vector<float> silence(16000, 0.0f);
    char text[256];
    double sure = 0;
    return chef_ears_hear(silence.data(), (int32_t) silence.size(), nullptr, text, sizeof text, &sure) < 0 ? 4 : 0;
}

/// The likeliest next piece, and the logarithm of how likely it is.
static llama_token likeliest(double & chance) {
    const float * scores = llama_get_logits_ith(talk, -1);
    const int count = llama_vocab_n_tokens(words);
    const auto best = std::max_element(scores, scores + count) - scores;
    double sum = 0;
    for (int i = 0; i < count; i++) sum += std::exp((double) scores[i] - scores[best]);
    chance = -std::log(sum);
    return (llama_token) best;
}

int32_t chef_ears_hear(const float * samples, int32_t count, const char * language, char * text, int32_t room, double * sure) {
    if (!talk || !ears || count <= 0 || room <= 0) return -1;
    std::vector<float> sound(samples, samples + count);
    if (sound.size() < 8000) sound.resize(8000, 0.0f);

    std::string ask = std::string("<|im_start|>system\n<|im_end|>\n<|im_start|>user\n") + mtmd_default_marker() + "<|im_end|>\n<|im_start|>assistant\n";
    if (language) ask += std::string("language ") + language + "<asr_text>";

    auto * bitmap = mtmd_bitmap_init_from_audio(sound.size(), sound.data());
    auto * chunks = mtmd_input_chunks_init();
    const mtmd_input_text input = { ask.c_str(), ask.size(), false, true };
    const mtmd_bitmap * bitmaps[] = { bitmap };
    llama_memory_clear(llama_get_memory(talk), true);
    llama_pos at = 0;
    const bool heard = mtmd_tokenize(ears, chunks, &input, bitmaps, 1) == 0
        && mtmd_helper_eval_chunks(ears, talk, chunks, 0, 0, 512, true, &at) == 0;
    mtmd_input_chunks_free(chunks);
    mtmd_bitmap_free(bitmap);
    if (!heard) return -1;

    std::string said;
    double chances = 0;
    int pieces = 0;
    // Nobody says more than some eight pieces of words a second; without an end it would go round in circles.
    const int most = 16 + 9 * (int) (sound.size() / 16000.0);
    for (int i = 0; i < most; i++) {
        double chance = 0;
        llama_token next = likeliest(chance);
        if (llama_vocab_is_eog(words, next)) break;
        chances += chance;
        pieces++;
        char piece[256];
        const int length = llama_token_to_piece(words, next, piece, sizeof piece, 0, true);
        if (length > 0) said.append(piece, length);
        if (llama_decode(talk, llama_batch_get_one(&next, 1)) != 0) return -1;
    }
    *sure = pieces ? std::exp(chances / pieces) : 0;

    // Without a language it tells the language first: "language Arabic<asr_text>...".
    const auto tag = said.find("<asr_text>");
    if (tag != std::string::npos) said = said.substr(tag + strlen("<asr_text>"));
    else if (!language && said.rfind("language ", 0) == 0) said.clear();
    if ((int32_t) said.size() >= room) return -1;
    memcpy(text, said.c_str(), said.size() + 1);
    return (int32_t) said.size();
}
