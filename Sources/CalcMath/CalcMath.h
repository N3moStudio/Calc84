#pragma once
#include <stddef.h>
#include <stdint.h>

// Input is borrowed UTF-8. No calculator data is stored across evaluations.
typedef struct {
    double value;
    int32_t status; // 0 success, 1 invalid expression, 2 non-finite result
} Calc84Result;

Calc84Result calc84_evaluate(const uint8_t *input, size_t length, uint8_t degrees);
