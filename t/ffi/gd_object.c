#include "libtest.h"
#include <stdio.h>
#include <stdlib.h>

/*
 * A native object whose destructor says that it ran, see
 * t/ffi_platypus_global_destruction.t.  It writes to stdout itself, as
 * it may run while perl is being destroyed.
 */

typedef struct {
  int id;
} gd_object_t;

EXTERN gd_object_t *
gd_object_new(int id)
{
  gd_object_t *self = malloc(sizeof(gd_object_t));
  self->id = id;
  return self;
}

EXTERN int
gd_object_id(gd_object_t *self)
{
  return self->id;
}

EXTERN void
gd_object_free(gd_object_t *self)
{
  printf("freed %d\n", self->id);
  fflush(stdout);
  free(self);
}
