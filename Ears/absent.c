// Stands in for ears.cpp in a build without the runtime (see Package.swift).
#include "CEars.h"

#ifndef CHEF_EARS
int32_t chef_ears_built_in(void) { return 0; }
int32_t chef_ears_load(const char * model, const char * projector) { (void) model; (void) projector; return -1; }
int32_t chef_ears_hear(const float * samples, int32_t count, const char * language, char * text, int32_t room, double * sure) {
    (void) samples; (void) count; (void) language; (void) text; (void) room; (void) sure;
    return -1;
}
#endif
