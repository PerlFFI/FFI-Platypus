#include <ffi.h>

/*
 * Checks for ffi_call_plan_size, which reports how much memory libffi
 * allocated for a call plan.  It was added after the rest of the call
 * plan API (libffi 3.7.0 does not have it), and Platypus only uses it
 * for diagnostics, so it is probed separately from the plans themselves.
 */

int
dlmain(int argc, char *argv[])
{
  ffi_cif cif;
  ffi_type *types[1] = { &ffi_type_sint32 };
  ffi_call_plan *plan;
  size_t size;

  if(ffi_prep_cif(&cif, FFI_DEFAULT_ABI, 1, &ffi_type_sint32, types) != FFI_OK)
    return 2;
  plan = ffi_call_plan_alloc(&cif);
  if(plan == NULL)
    return 2;
  size = ffi_call_plan_size(plan);
  ffi_call_plan_free(plan);
  if(size == 0 || ffi_call_plan_size(NULL) != 0)
    return 2;
  return 0;
}
