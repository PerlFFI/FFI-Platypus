#include "libtest.h"
#include <string.h>

/*
 * Fills the first buffer with the byte c, and then the second buffer
 * with c + 1, and returns the total size of the two.  If the two are
 * the same buffer, it ends up filled with c + 1.
 */
EXTERN size_t
pointer_size_buffer_fill2(unsigned char *a, size_t na, unsigned char *b, size_t nb, int c)
{
  memset(a, c, na);
  memset(b, c + 1, nb);
  return na + nb;
}
