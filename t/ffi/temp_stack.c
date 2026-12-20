#include "libtest.h"
#include <string.h>

typedef int32_t (*temp_stack_closure_t)(int32_t);

static uint32_t
temp_stack_checksum(const int32_t *list, const char **strings, int32_t n)
{
  uint32_t sum = 0;
  int32_t i;
  const char *p;
  for(i=0; i < n; i++)
  {
    sum = sum * 31 + (uint32_t) list[i];
    for(p = strings[i]; p != NULL && *p != '\0'; p++)
      sum = sum * 31 + (unsigned char) *p;
  }
  return sum;
}

/*
 * Calls back into Perl while the arrays passed to it are still in use,
 * and checks that they are unchanged after the callback returns.  The
 * callback is expected to call this function again, with arrays of its
 * own, for depth - 1.  Returns the sum of the integers, plus the total
 * length of the strings, plus what the callback returned, or -1 if
 * the arrays changed here or at any deeper level.
 */
EXTERN int32_t
temp_stack_nested(const int32_t *list, int32_t n, const char **strings, int32_t depth, temp_stack_closure_t cb)
{
  uint32_t before;
  int32_t inner = 0;
  int32_t total = 0;
  int32_t i;

  before = temp_stack_checksum(list, strings, n);

  if(depth > 0)
  {
    inner = cb(depth - 1);
    if(inner < 0)
      return -1;
  }

  if(temp_stack_checksum(list, strings, n) != before)
    return -1;

  for(i=0; i < n; i++)
  {
    total += list[i];
    if(strings[i] != NULL)
      total += (int32_t) strlen(strings[i]);
  }

  return total + inner;
}
