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

/*
 * Fills the buffer with the byte c.  Returns -1 for a NULL buffer with a
 * size of zero, -2 for a NULL buffer with any other size (which should
 * not happen), and otherwise the size.
 */
EXTERN int
pointer_size_buffer_fill1(unsigned char *a, size_t na, int c)
{
  if(a == NULL)
    return na == 0 ? -1 : -2;
  memset(a, c, na);
  return (int) na;
}
