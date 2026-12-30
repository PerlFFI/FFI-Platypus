#include "libtest.h"

/*
 * A function for each of the signatures that have a specialized XSUB,
 * made from the same list, so that all of them are tested.  Each one
 * records the arguments that it is called with, and returns the value
 * that was asked for with fast_call_return.
 */

static char recorded[1024];
static int which;

static void
record(const char *text)
{
  size_t used = strlen(recorded);
  size_t size = strlen(text);
  if(used + size < sizeof(recorded))
    memcpy(&recorded[used], text, size + 1);
}

/* the bytes of a value, as any type can be recorded this way */
static void
record_bytes(const void *ptr, size_t size)
{
  const unsigned char *bytes = ptr;
  char hex[3];
  size_t i;
  for(i=0; i<size; i += 1)
  {
    sprintf(hex, "%02x", bytes[i]);
    record(hex);
  }
  record(";");
}

static void
record_string(const char *value)
{
  record(value == NULL ? "NULL" : "'");
  if(value != NULL)
  {
    record(value);
    record("'");
  }
  record(";");
}

EXTERN const char *
fast_call_recorded(void)
{
  return recorded;
}

/* chooses the value to return, from 0 to 3, and forgets what is recorded */
EXTERN void
fast_call_return(int value)
{
  which = value;
  recorded[0] = '\0';
}

static const int32_t   values_sint32[] = { 0, 42, -1, -2147483647 };
static const uint32_t  values_uint32[] = { 0, 42, 2147483648U, 4294967295U };
static const uint64_t  values_uint64[] = { 0, 42, (uint64_t) 1 << 40, ~(uint64_t) 0 };
static const double    values_double[] = { 0.0, 1.5, -2.25, 1e300 };
static const char     *values_string[] = { NULL, "", "hello", "\xe2\x98\xba" };
static void           *values_opaque[] = { NULL, &recorded[0], &recorded[1], (void*) ~(size_t) 0 };

#define TYPE_void   void
#define TYPE_sint32 int32_t
#define TYPE_uint32 uint32_t
#define TYPE_uint64 uint64_t
#define TYPE_double double
#define TYPE_opaque void *
#define TYPE_string const char *

#define RECORD_sint32(value) record_bytes(&value, sizeof(value))
#define RECORD_uint32(value) record_bytes(&value, sizeof(value))
#define RECORD_uint64(value) record_bytes(&value, sizeof(value))
#define RECORD_double(value) record_bytes(&value, sizeof(value))
#define RECORD_opaque(value) record_bytes(&value, sizeof(value))
#define RECORD_string(value) record_string(value)

#define RETURN_void   return
#define RETURN_sint32 return values_sint32[which]
#define RETURN_uint32 return values_uint32[which]
#define RETURN_uint64 return values_uint64[which]
#define RETURN_double return values_double[which]
#define RETURN_opaque return values_opaque[which]
#define RETURN_string return values_string[which]

#define FAST0(ret) \
  EXTERN TYPE_ ## ret fast_call_ ## ret(void) \
  { record("called;"); RETURN_ ## ret; }
#define FAST1(ret, t0) \
  EXTERN TYPE_ ## ret fast_call_ ## ret ## _ ## t0(TYPE_ ## t0 a0) \
  { RECORD_ ## t0(a0); RETURN_ ## ret; }
#define FAST2(ret, t0, t1) \
  EXTERN TYPE_ ## ret fast_call_ ## ret ## _ ## t0 ## _ ## t1(TYPE_ ## t0 a0, TYPE_ ## t1 a1) \
  { RECORD_ ## t0(a0); RECORD_ ## t1(a1); RETURN_ ## ret; }
#define FAST3(ret, t0, t1, t2) \
  EXTERN TYPE_ ## ret fast_call_ ## ret ## _ ## t0 ## _ ## t1 ## _ ## t2(TYPE_ ## t0 a0, TYPE_ ## t1 a1, TYPE_ ## t2 a2) \
  { RECORD_ ## t0(a0); RECORD_ ## t1(a1); RECORD_ ## t2(a2); RETURN_ ## ret; }
#define FAST4(ret, t0, t1, t2, t3) \
  EXTERN TYPE_ ## ret fast_call_ ## ret ## _ ## t0 ## _ ## t1 ## _ ## t2 ## _ ## t3(TYPE_ ## t0 a0, TYPE_ ## t1 a1, TYPE_ ## t2 a2, TYPE_ ## t3 a3) \
  { RECORD_ ## t0(a0); RECORD_ ## t1(a1); RECORD_ ## t2(a2); RECORD_ ## t3(a3); RETURN_ ## ret; }

#include "ffi_platypus_fast_list.h"

#undef FAST0
#undef FAST1
#undef FAST2
#undef FAST3
#undef FAST4

/* the return type and the argument types of each, ending with NULL */

#define FAST0(ret)                 #ret,
#define FAST1(ret, t0)             #ret " " #t0,
#define FAST2(ret, t0, t1)         #ret " " #t0 " " #t1,
#define FAST3(ret, t0, t1, t2)     #ret " " #t0 " " #t1 " " #t2,
#define FAST4(ret, t0, t1, t2, t3) #ret " " #t0 " " #t1 " " #t2 " " #t3,

static const char *signatures[] = {
#include "ffi_platypus_fast_list.h"
  NULL
};

EXTERN const char *
fast_call_signature(int i)
{
  return signatures[i];
}
