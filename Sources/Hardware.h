#pragma once
#include <net/if_mib.h>
#include <stdbool.h>
#include <stdint.h>
#include <sys/types.h>

/// Reads a numeric SMC key such as "F0Ac". Returns false if the key is missing.
bool smcRead(const char *key, double *value);
/// Key at an index, for discovery. `out` needs 5 bytes.
bool smcKeyAtIndex(uint32_t index, char *out);
uint32_t smcKeyCount(void);
