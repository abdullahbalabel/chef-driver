// QwenCleo-ASR (Egyptian Arabic, Apache-2.0) through llama.cpp (MIT): sound in, words out, on this Mac only.
#ifndef CHEF_EARS_H
#define CHEF_EARS_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

/// 1 when the runtime is part of this build.
int32_t chef_ears_built_in(void);

/// Loads the model and runs it once. Returns 0 when it is ready.
int32_t chef_ears_load(const char * model, const char * projector);

/// The words in `count` samples (16,000 a second), and how sure the model is of them (0 to 1). `language` is a name
/// such as "Arabic", or null to let the model tell. Returns the length of `text`, or -1.
int32_t chef_ears_hear(const float * samples, int32_t count, const char * language, char * text, int32_t room, double * sure);

#ifdef __cplusplus
}
#endif
#endif
