#include "libtest.h"

/*
 * More arguments than there are argument registers, of mixed integer and
 * floating point types, so that some are passed on the stack.
 */
EXTERN double
call_plan_mixed(int8_t a, double b, uint16_t c, float d, int64_t e, double f,
                int32_t g, int32_t h, int32_t i, int32_t j, int32_t k)
{
  return a + b + c + d + e + f + g + h + i + j + k;
}

/*
 * Fourteen integer arguments, more than fit in registers.
 */
EXTERN int64_t
call_plan_many(int64_t a1, int64_t a2, int64_t a3, int64_t a4, int64_t a5,
               int64_t a6, int64_t a7, int64_t a8, int64_t a9, int64_t a10,
               int32_t a11, uint8_t a12, int16_t a13, uint32_t a14)
{
  return a1 + a2 + a3 + a4 + a5 + a6 + a7 + a8 + a9 + a10 + a11 + a12 + a13 + a14;
}
