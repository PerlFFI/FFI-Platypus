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
  for(i=0; i < n; i++)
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
  for(i=0; i < n; i++)
    a[i] = NULL;
}
