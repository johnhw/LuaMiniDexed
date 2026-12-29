#pragma once
#include <stdint.h>
#include <stddef.h>
#include <assert.h>
typedef uint8_t u8; typedef uint16_t u16; typedef uint32_t u32; typedef uint64_t u64;
typedef int16_t s16; typedef int32_t s32; typedef int64_t s64; typedef uintptr_t uintptr;
typedef bool boolean;
#define TRUE true
#define FALSE false
#define ASSERT_STATIC(expr)	static_assert (expr, "")
