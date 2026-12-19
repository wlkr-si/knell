#pragma once

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
  uint64_t clicks;
  uint32_t state;
} KnellProgress;

bool knell_start(uint32_t value, bool milliseconds, uint64_t limit, uint32_t (*emit)(uint64_t));
KnellProgress knell_poll(void);
KnellProgress knell_stop(void);

#ifdef __cplusplus
}
#endif
