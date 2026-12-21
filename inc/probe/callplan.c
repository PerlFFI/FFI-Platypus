#include <ffi.h>
#include <stdint.h>

/*
 * Checks that libffi's reusable call plans (ffi_call_plan_alloc,
 * ffi_call_plan_invoke and ffi_call_plan_free) can be compiled, linked
 * and called, and give the same results as ffi_call.
 *
 * libffi provides the plan API on every target, but only speeds calls up
 * with it on x86-64 SysV.  Elsewhere a plan just calls ffi_call, so it
 * would only add a little work to each call, and this probe fails so
 * that plans are not used.  (libffi builds its generic plans on any
 * target other than __x86_64__ without __ILP32__, and on Windows x86-64,
 * which has its own backend.)
 */

#if !defined(__x86_64__) || defined(__ILP32__) || defined(_WIN64) || defined(__CYGWIN__)
#error "libffi only accelerates call plans on x86-64 SysV"
#endif

static int32_t
add3(int32_t a, int32_t b, int32_t c)
{
  return a + b + c;
}

static double
mixed(int8_t a, double b, uint16_t c, float d, int64_t e, double f, int32_t g, int32_t h, int32_t i, int32_t j, int32_t k)
{
  return a + b + c + d + e + f + g + h + i + j + k;
}

static int32_t called = 0;

static void
set_called(int32_t value)
{
  called = value;
}

/* calls fn through cif with ffi_call and with a plan, and compares the results */
static int
check(ffi_cif *cif, void (*fn)(void), void **args, void *result1, void *result2, size_t size)
{
  ffi_call_plan *plan;
  size_t i;

  ffi_call(cif, fn, result1, args);

  plan = ffi_call_plan_alloc(cif);
  if(plan == NULL)
    return 1;
  ffi_call_plan_invoke(plan, fn, result2, args);
  ffi_call_plan_invoke(plan, fn, result2, args);
  ffi_call_plan_free(plan);

  for(i=0; i < size; i++)
  {
    if(((unsigned char*)result1)[i] != ((unsigned char*)result2)[i])
      return 1;
  }
  return 0;
}

int
dlmain(int argc, char *argv[])
{
  ffi_cif cif;

  {
    ffi_type *types[3] = { &ffi_type_sint32, &ffi_type_sint32, &ffi_type_sint32 };
    int32_t a = 1, b = -20, c = 300;
    void *args[3] = { &a, &b, &c };
    ffi_arg r1 = 0, r2 = 0;
    if(ffi_prep_cif(&cif, FFI_DEFAULT_ABI, 3, &ffi_type_sint32, types) != FFI_OK)
      return 2;
    if(check(&cif, (void (*)(void)) add3, args, &r1, &r2, sizeof(ffi_arg)))
      return 2;
    if((int32_t) r2 != 281)
      return 2;
  }

  {
    /* more arguments than there are registers, of mixed types */
    ffi_type *types[11] = {
      &ffi_type_sint8, &ffi_type_double, &ffi_type_uint16, &ffi_type_float,
      &ffi_type_sint64, &ffi_type_double, &ffi_type_sint32, &ffi_type_sint32,
      &ffi_type_sint32, &ffi_type_sint32, &ffi_type_sint32
    };
    int8_t a = -1;
    double b = 0.5;
    uint16_t c = 2;
    float d = 0.25;
    int64_t e = 4;
    double f = 8;
    int32_t g = 16, h = 32, i = 64, j = 128, k = 256;
    void *args[11] = { &a, &b, &c, &d, &e, &f, &g, &h, &i, &j, &k };
    double r1 = 0, r2 = 0;
    if(ffi_prep_cif(&cif, FFI_DEFAULT_ABI, 11, &ffi_type_double, types) != FFI_OK)
      return 2;
    if(check(&cif, (void (*)(void)) mixed, args, &r1, &r2, sizeof(double)))
      return 2;
    if(r2 != 509.75)
      return 2;
  }

  {
    ffi_type *types[1] = { &ffi_type_sint32 };
    int32_t a = 42;
    void *args[1] = { &a };
    ffi_arg r1 = 0, r2 = 0;
    ffi_call_plan *plan;
    if(ffi_prep_cif(&cif, FFI_DEFAULT_ABI, 1, &ffi_type_void, types) != FFI_OK)
      return 2;
    plan = ffi_call_plan_alloc(&cif);
    if(plan == NULL)
      return 2;
    ffi_call_plan_invoke(plan, (void (*)(void)) set_called, &r2, args);
    ffi_call_plan_free(plan);
    if(called != 42)
      return 2;
    (void) r1;
  }

  return 0;
}
