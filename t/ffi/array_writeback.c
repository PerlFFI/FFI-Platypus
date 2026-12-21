#include "libtest.h"

typedef void (*array_writeback_cb_t)(void);

/*
 * Calls cb (if it is not NULL), and then sets a[i] to i + 1 for each of
 * the first n elements.  The callback can change the Perl array that a
 * was made from while the native function is running.
 */
EXTERN void
array_writeback_fill(int32_t *a, size_t n, array_writeback_cb_t cb)
{
  size_t i;
  if(cb != NULL)
    cb();
  for(i=0; i < n; i += 1)
    a[i] = (int32_t)(i + 1);
}

/*
 * Calls cb (if it is not NULL), and then sets the first n pointers to
 * NULL.
 */
EXTERN void
array_writeback_null(void **a, size_t n, array_writeback_cb_t cb)
{
  size_t i;
  if(cb != NULL)
    cb();
  for(i=0; i < n; i += 1)
    a[i] = NULL;
}

/*
 * Sets the first n strings to "zero", "one", "two" and so on (up to
 * "three", and again from "zero").
 */
EXTERN void
array_writeback_strings(const char **a, size_t n)
{
  static const char *names[] = { "zero", "one", "two", "three" };
  size_t i;
  for(i=0; i < n; i += 1)
    a[i] = names[i % 4];
}

/*
 * Sets the first n pointers to 1, 2, 3 and so on.
 */
EXTERN void
array_writeback_pointers(void **a, size_t n)
{
  size_t i;
  for(i=0; i < n; i += 1)
    a[i] = (void*)(i + 1);
}

/*
 * Returns how many of the first n pointers are not NULL.
 */
EXTERN int
array_writeback_count(void **a, size_t n)
{
  size_t i;
  int count = 0;
  for(i=0; i < n; i += 1)
    if(a[i] != NULL)
      count += 1;
  return count;
}

/*
 * Returns the total length of the first n strings, skipping NULLs.
 */
EXTERN int
array_writeback_strlen(const char **a, size_t n)
{
  size_t i;
  int total = 0;
  for(i=0; i < n; i += 1)
    if(a[i] != NULL)
      total += (int)strlen(a[i]);
  return total;
}
