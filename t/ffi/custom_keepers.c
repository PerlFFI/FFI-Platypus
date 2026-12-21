#include "libtest.h"

/*
 * a + b + the sum of the n elements of list.  Used to put an array
 * between two custom type arguments, see t/ffi_platypus_custom_keepers.t.
 */
EXTERN int32_t
custom_keepers_sum(int32_t a, int32_t *list, size_t n, int32_t b)
{
  int32_t total = a + b;
  size_t i;
  for(i=0; i < n; i++)
    total += list[i];
  return total;
}
