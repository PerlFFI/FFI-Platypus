#ifndef FFI_PLATYPUS_H
#define FFI_PLATYPUS_H

#include <ffi.h>
#include "ffi_platypus_config.h"

#ifdef HAVE_DLFCN_H
#ifndef PERL_OS_WINDOWS
#include <dlfcn.h>
#endif
#endif
#ifdef HAVE_UNISTD_H
#include <unistd.h>
#endif
#ifdef HAVE_STDLIB_H
#include <stdlib.h>
#endif
#ifdef HAVE_STDDEF_H
#include <stddef.h>
#endif
#ifdef HAVE_STDINT_H
#include <stdint.h>
#endif
#ifdef HAVE_INTTYPES_H
#include <inttypes.h>
#endif
#ifdef HAVE_ALLOCA_H
#include <alloca.h>
#endif
#ifdef HAVE_STRING_H
#include <string.h>
#endif
#ifdef HAVE_COMPLEX_H
#include <complex.h>
#endif

/*
 * Identity of a native thread, used to make sure that a closure is only
 * called from the thread that created it.  The address of a thread local
 * variable is preferred, since it does not depend on the thread library
 * in use.
 */
#if defined FFI_PL_PROBE_TLS_C11 || defined FFI_PL_PROBE_TLS_GNU || defined FFI_PL_PROBE_TLS_MSVC
#define FFI_PL_THREAD_ID_TLS 1
typedef const void *ffi_pl_thread_id;
#elif defined _WIN32
#define FFI_PL_THREAD_ID_WIN32 1
typedef unsigned long ffi_pl_thread_id; /* DWORD */
#elif defined FFI_PL_PROBE_PTHREAD
#include <pthread.h>
#define FFI_PL_THREAD_ID_PTHREAD 1
typedef pthread_t ffi_pl_thread_id;
#endif

#if defined FFI_PL_THREAD_ID_TLS || defined FFI_PL_THREAD_ID_WIN32 || defined FFI_PL_THREAD_ID_PTHREAD
#define FFI_PL_HAVE_THREAD_ID 1
#endif

#ifdef __cplusplus
extern "C" {
#endif

#ifdef PERL_OS_WINDOWS

void *windlopen(const char *, int);
const char *windlerror(void);
void *windlsym(void *, const char *);
int windlclose(void *);

#define dlopen(filename, flag) windlopen(filename, flag)
#define dlerror() windlerror()
#define dlsym(handle, symbol) windlsym(handle, symbol)
#define dlclose(handle) windlclose(handle)

#endif

typedef enum _ffi_pl_type_code {

  /*
   * the first three bits represent the
   * native unit size for each type.
   */
  FFI_PL_SIZE_0        = 0x0000,
  FFI_PL_SIZE_8        = 0x0001,
  FFI_PL_SIZE_16       = 0x0002,
  FFI_PL_SIZE_32       = 0x0003,
  FFI_PL_SIZE_64       = 0x0004,
  FFI_PL_SIZE_128      = 0x0005,
  FFI_PL_SIZE_256      = 0x0006,
  FFI_PL_SIZE_512      = 0x0007,
#if SIZEOF_VOIDP == 4
  FFI_PL_SIZE_PTR      = FFI_PL_SIZE_32,
#elif SIZEOF_VOIDP == 8
  FFI_PL_SIZE_PTR      = FFI_PL_SIZE_64,
#else
#error "strange pointer size"
#endif
  FFI_PL_SIZE_MASK     = 0x0007,

  /*
   * The next nine bits represent the type:
   * basics: void, integer, float, complex
   *
   * opaque is a pointer to something, a void*
   *
   * string is a pointer to a null terminated string
   * (a c string, basically)
   *
   * closure is a pointer to a function, usually a
   * Perl function, enclosed within a FFI::Platypus::Closure
   *
   * record is a fixed bitmap, could be either a struct,
   * or a fixed length string.
   */
  FFI_PL_BASE_VOID     = 0x0008,
  FFI_PL_BASE_SINT     = 0x0010,
  FFI_PL_BASE_UINT     = 0x0020,
  FFI_PL_BASE_FLOAT    = 0x0040,
  FFI_PL_BASE_COMPLEX  = 0x0080,
  FFI_PL_BASE_OPAQUE   = 0x0100,
  FFI_PL_BASE_STRING   = 0x0200,
  FFI_PL_BASE_CLOSURE  = 0x0400,
  FFI_PL_BASE_RECORD   = 0x0800,
  FFI_PL_BASE_MASK     = 0x0ff8,

  /*
   * The shape describes how the data is organized.
   * sclar is a simple value, pointer is usually used
   * for pass by reference, array is a list of objects
   * and custom types allow users to create their own
   * custom types.
   */
  FFI_PL_SHAPE_SCALAR        = 0x0000,
  FFI_PL_SHAPE_POINTER       = 0x1000,
  FFI_PL_SHAPE_ARRAY         = 0x2000,
  FFI_PL_SHAPE_CUSTOM_PERL   = 0x3000,
  FFI_PL_SHAPE_OBJECT        = 0x4000,
  FFI_PL_SHAPE_MASK          = 0xf000,

  /*
   * You can or together the different bit fields above to
   * describe a type.  An int for example (usually signed 32 bit integer)
   * is `FFI_PL_SIZE_32 | FFI_PL_BASE_SINT`.  Not all combinations
   * have meaning, for example `FFI_PL_SIZE_8 | FFI_PL_BASE_FLOAT`
   * is gibberish
   */
  FFI_PL_TYPE_VOID           = FFI_PL_SIZE_0   | FFI_PL_BASE_VOID,
  FFI_PL_TYPE_SINT8          = FFI_PL_SIZE_8   | FFI_PL_BASE_SINT,
  FFI_PL_TYPE_SINT16         = FFI_PL_SIZE_16  | FFI_PL_BASE_SINT,
  FFI_PL_TYPE_SINT32         = FFI_PL_SIZE_32  | FFI_PL_BASE_SINT,
  FFI_PL_TYPE_SINT64         = FFI_PL_SIZE_64  | FFI_PL_BASE_SINT,
  FFI_PL_TYPE_UINT8          = FFI_PL_SIZE_8   | FFI_PL_BASE_UINT,
  FFI_PL_TYPE_UINT16         = FFI_PL_SIZE_16  | FFI_PL_BASE_UINT,
  FFI_PL_TYPE_UINT32         = FFI_PL_SIZE_32  | FFI_PL_BASE_UINT,
  FFI_PL_TYPE_UINT64         = FFI_PL_SIZE_64  | FFI_PL_BASE_UINT,
  FFI_PL_TYPE_FLOAT          = FFI_PL_SIZE_32  | FFI_PL_BASE_FLOAT,
  FFI_PL_TYPE_DOUBLE         = FFI_PL_SIZE_64  | FFI_PL_BASE_FLOAT,
  FFI_PL_TYPE_LONG_DOUBLE    = FFI_PL_SIZE_128 | FFI_PL_BASE_FLOAT,
  FFI_PL_TYPE_COMPLEX_FLOAT  = FFI_PL_SIZE_64  | FFI_PL_BASE_COMPLEX,
  FFI_PL_TYPE_COMPLEX_DOUBLE = FFI_PL_SIZE_128 | FFI_PL_BASE_COMPLEX,

  FFI_PL_TYPE_OPAQUE         = FFI_PL_SIZE_PTR | FFI_PL_BASE_OPAQUE,

  /*
   * These types are passed as pointers, and act like opaque types
   * in terms of sizeof, alignof, etc, but get passed differently.
   */
  FFI_PL_TYPE_STRING         = FFI_PL_TYPE_OPAQUE | FFI_PL_BASE_STRING,
  FFI_PL_TYPE_CLOSURE        = FFI_PL_TYPE_OPAQUE | FFI_PL_BASE_CLOSURE,
  FFI_PL_TYPE_RECORD         = FFI_PL_TYPE_OPAQUE | FFI_PL_BASE_RECORD,
  FFI_PL_TYPE_RECORD_VALUE   = FFI_PL_BASE_RECORD,
} ffi_pl_type_code;

typedef enum _platypus_string_type {
  FFI_PL_TYPE_STRING_RO = 0,
  FFI_PL_TYPE_STRING_RW = 1
} platypus_string_type;

typedef struct _ffi_pl_type_extra_object {
  char *class; /* base class */
} ffi_pl_type_extra_object;

typedef struct _ffi_pl_record_meta_t {
  ffi_type ffi_type;
  int  can_return_from_closure;
  ffi_type *elements[0];
} ffi_pl_record_meta_t;

typedef struct _ffi_pl_type_extra_record {
  size_t size;
  char *class; /* base class */
  ffi_pl_record_meta_t *meta;
} ffi_pl_type_extra_record;

typedef struct _ffi_pl_type_extra_custom_perl {
  union {
    ffi_pl_type_extra_record record;
  } ox;
  void *perl_to_native;
  void *native_to_perl;
  void *perl_to_native_post;
  int argument_count;
} ffi_pl_type_extra_custom_perl;

typedef struct _ffi_pl_type_extra_array {
  int element_count;
} ffi_pl_type_extra_array;

struct _ffi_pl_type;

typedef struct _ffi_pl_type_extra_closure {
  ffi_cif ffi_cif;
  int flags;
  struct _ffi_pl_type *return_type;
  struct _ffi_pl_type *argument_types[0];
} ffi_pl_type_extra_closure;

typedef union _ffi_pl_type_extra {
  ffi_pl_type_extra_custom_perl  custom_perl;
  ffi_pl_type_extra_array        array;
  ffi_pl_type_extra_closure      closure;
  ffi_pl_type_extra_record       record;
  ffi_pl_type_extra_object       object;
} ffi_pl_type_extra;

typedef struct _ffi_pl_type {
  unsigned short type_code;
  unsigned short sub_type;
  ffi_pl_type_extra extra[0];
} ffi_pl_type;

typedef struct _ffi_pl_function {
  void *address;
  void *platypus_sv;  /* really a Perl SV* */
  int platypus_api;
  /*
   * true if any argument needs work after the native call (writing
   * back pointers and arrays, releasing closures, custom type post
   * handlers and keepers); otherwise the argument-out loop is skipped
   */
  int has_argument_out;
  /* the specialized XSUB to attach, or 0 for none, see ffi_platypus_fast.h */
  int fast_call;
  ffi_cif ffi_cif;
#ifdef FFI_PL_PROBE_CALLPLAN
  /* a reusable libffi call plan for ffi_cif, or NULL to use ffi_call */
  ffi_call_plan *call_plan;
#endif
  ffi_pl_type *return_type;
#ifdef USE_ITHREADS
  UV owner;       /* id of the interpreter that created this function, see ffi_pl_interpreter_id */
  int uses_perl;  /* has a custom type, whose handlers are SVs owned by owner */
#endif
  ffi_pl_type *argument_types[0];
} ffi_pl_function;

/*
 * Calls the function self with libffi: through its call plan if it has
 * one, which on targets where libffi accelerates plans skips the work
 * ffi_call repeats on every call to place the arguments, and otherwise
 * with ffi_call.
 */
#ifdef FFI_PL_PROBE_CALLPLAN
#define FFI_PL_CALL(self, rvalue, avalue)                                  \
  STMT_START {                                                             \
    if((self)->call_plan != NULL)                                          \
      ffi_call_plan_invoke((self)->call_plan, (self)->address, rvalue, avalue); \
    else                                                                   \
      ffi_call(&(self)->ffi_cif, (self)->address, rvalue, avalue);         \
  } STMT_END
#else
#define FFI_PL_CALL(self, rvalue, avalue)                                  \
  ffi_call(&(self)->ffi_cif, (self)->address, rvalue, avalue)
#endif

/*
 * Under ithreads an attached function can be called from a child thread,
 * but if it has custom types it would use SVs owned by the interpreter
 * that created it, so refuse.  The owner is a process-wide unique id
 * (never reused, unlike the address of the interpreter), so it is still
 * correct if the creator has exited.  An attached function and what it
 * depends on are never freed by the creating interpreter's destruction
 * (see DESTROY in xs/Type.xs and FFI::Platypus), so reading its fields
 * from a child is safe.  (Function and type objects
 * themselves are not cloned into a child, see CLONE_SKIP in
 * FFI::Platypus::Function and FFI::Platypus::Type.)  Without ithreads
 * this compiles to nothing.
 */
/*
 * Class names are used by attached functions, which are never freed, so
 * they are not freed while an interpreter is being destroyed, just as the
 * types that hold them are not.  In global destruction perl destroys the
 * remaining objects in no particular order, so the type that holds a
 * class name may be destroyed before an object whose DESTROY calls such a
 * function (an attached DESTROY that takes an object(Class) argument, or
 * FFI::Platypus::Record::Meta, gh#441).  Under ithreads a child thread may
 * also still call them after the interpreter that made them has exited.
 * They are allocated with FFI_PL_Newx.
 */
#define FFI_PL_FREE_CLASS(p) STMT_START { if(!PL_dirty) FFI_PL_Safefree(p); } STMT_END

#ifdef USE_ITHREADS
#define FFI_PL_CHECK_FUNCTION_OWNER(f) \
  STMT_START { \
    if((f)->uses_perl && (f)->owner != ffi_pl_interpreter_id(aTHX)) \
      croak("function with custom types was created in another thread and cannot be called from this one"); \
  } STMT_END
#else
#define FFI_PL_CHECK_FUNCTION_OWNER(f)
#endif

/*
 * Memory for what a function that has been attached depends on (the function,
 * its types and their libffi data).  Under ithreads a thread descended from
 * the one that made them can still use them after that has exited, and some
 * platforms (Windows) give each interpreter its own heap that goes away with
 * it, so there they use perl's shared heap, which every interpreter can use
 * and which lasts as long as the process.  (Plain malloc is not enough: with
 * PERL_IMPLICIT_SYS, as on Windows, XSUB.h makes malloc and free use the
 * interpreter's own heap too, see gh#439.)  Elsewhere PerlMemShared_malloc is
 * malloc.  Without ithreads this is Newx and Safefree.
 */
#ifdef USE_ITHREADS
#define FFI_PL_Newx(ptr, count, type) \
  STMT_START { \
    (ptr) = (type*) PerlMemShared_malloc(sizeof(type) * (count)); \
    if((ptr) == NULL) \
      croak("out of memory"); \
  } STMT_END
#define FFI_PL_Safefree(ptr) PerlMemShared_free(ptr)
#else
#define FFI_PL_Newx(ptr, count, type) Newx(ptr, count, type)
#define FFI_PL_Safefree(ptr) Safefree(ptr)
#endif

typedef struct _ffi_pl_closure {
  ffi_closure *ffi_closure;
  void *function_pointer; /* C function pointer */
  void *coderef;          /* Perl HV* pointing to FFI::Platypus::Closure object */
  ffi_pl_type *type;
#ifdef FFI_PL_HAVE_THREAD_ID
  ffi_pl_thread_id thread; /* native thread that created the closure */
#endif
} ffi_pl_closure;

#ifdef FFI_PL_HAVE_THREAD_ID
ffi_pl_thread_id ffi_pl_thread_self(void);
int ffi_pl_thread_equal(ffi_pl_thread_id, ffi_pl_thread_id);
#endif

typedef const char *ffi_pl_string;

typedef union _ffi_pl_result {
  void       *pointer;
  const char *string;
  int8_t     sint8;
  uint8_t    uint8;
#if defined FFI_PL_PROBE_BIGENDIAN
  int8_t     sint8_array[4];
  uint8_t    uint8_array[4];
#elif defined FFI_PL_PROBE_BIGENDIAN64
  int8_t     sint8_array[8];
  uint8_t    uint8_array[8];
#endif
  int16_t    sint16;
  uint16_t   uint16;
#if defined FFI_PL_PROBE_BIGENDIAN
  int16_t    sint16_array[2];
  uint16_t   uint16_array[2];
#elif defined FFI_PL_PROBE_BIGENDIAN64
  int16_t    sint16_array[4];
  uint16_t   uint16_array[4];
#endif
  int32_t    sint32;
  uint32_t   uint32;
#if defined FFI_PL_PROBE_BIGENDIAN64
  uint32_t   uint32_array[2];
  int32_t    sint32_array[2];
#endif
  int64_t    sint64;
  uint64_t   uint64;
  float      xfloat;
  double     xdouble;
#ifdef FFI_PL_PROBE_LONGDOUBLE
  long double longdouble;
#endif
#ifdef FFI_TARGET_HAS_COMPLEX_TYPE
#ifdef SIZEOF_FLOAT_COMPLEX
  float complex complex_float;
#endif
#ifdef SIZEOF_DOUBLE_COMPLEX
  double complex complex_double;
#endif
#endif
} ffi_pl_result;

typedef union _ffi_pl_argument {
  void       *pointer;
  const char *string;
  int8_t     sint8;
  uint8_t    uint8;
  int16_t    sint16;
  uint16_t   uint16;
  int32_t    sint32;
  uint32_t   uint32;
  int64_t    sint64;
  uint64_t   uint64;
  float      xfloat;
  double     xdouble;
} ffi_pl_argument;

typedef struct _ffi_pl_arguments {
  int count;
  int reserved;
  ffi_pl_argument slot[0];
} ffi_pl_arguments;

typedef struct _ffi_pl_record_member {
  int offset;
  int count;
} ffi_pl_record_member;

#define ffi_pl_arguments_count(arguments)                 (arguments->count)
#define ffi_pl_arguments_set_pointer(arguments, i, value) (arguments->slot[i].pointer = value)
#define ffi_pl_arguments_get_pointer(arguments, i)        (arguments->slot[i].pointer)
#define ffi_pl_arguments_set_string(arguments, i, value)  (arguments->slot[i].string  = value)
#define ffi_pl_arguments_get_string(arguments, i)         (arguments->slot[i].string)

#define ffi_pl_arguments_set_sint8(arguments, i, value)   (arguments->slot[i].sint8   = value)
#define ffi_pl_arguments_get_sint8(arguments, i)          (arguments->slot[i].sint8)
#define ffi_pl_arguments_set_uint8(arguments, i, value)   (arguments->slot[i].uint8   = value)
#define ffi_pl_arguments_get_uint8(arguments, i)          (arguments->slot[i].uint8)
#define ffi_pl_arguments_set_sint16(arguments, i, value)  (arguments->slot[i].sint16  = value)
#define ffi_pl_arguments_get_sint16(arguments, i)         (arguments->slot[i].sint16)
#define ffi_pl_arguments_set_uint16(arguments, i, value)  (arguments->slot[i].uint16  = value)
#define ffi_pl_arguments_get_uint16(arguments, i)         (arguments->slot[i].uint16)
#define ffi_pl_arguments_set_sint32(arguments, i, value)  (arguments->slot[i].sint32  = value)
#define ffi_pl_arguments_get_sint32(arguments, i)         (arguments->slot[i].sint32)
#define ffi_pl_arguments_set_uint32(arguments, i, value)  (arguments->slot[i].uint32  = value)
#define ffi_pl_arguments_get_uint32(arguments, i)         (arguments->slot[i].uint32)
#define ffi_pl_arguments_set_sint64(arguments, i, value)  (arguments->slot[i].sint64  = value)
#define ffi_pl_arguments_get_sint64(arguments, i)         (arguments->slot[i].sint64)
#define ffi_pl_arguments_set_uint64(arguments, i, value)  (arguments->slot[i].uint64  = value)
#define ffi_pl_arguments_get_uint64(arguments, i)         (arguments->slot[i].uint64)

#define ffi_pl_arguments_set_float(arguments, i, value)  (arguments->slot[i].xfloat  = value)
#define ffi_pl_arguments_get_float(arguments, i)         (arguments->slot[i].xfloat)
#define ffi_pl_arguments_set_double(arguments, i, value)  (arguments->slot[i].xdouble  = value)
#define ffi_pl_arguments_get_double(arguments, i)         (arguments->slot[i].xdouble)

#define ffi_pl_arguments_pointers(arguments) ((void**)&arguments->slot[arguments->count])

/*
 * Temporary heap allocations made while dispatching one call (argument
 * arrays, and everything Newx_or_alloca allocates when alloca is not
 * available) are kept on a list owned by that call.  The list is
 * created on the first allocation, and a destructor that frees whatever
 * is still on it is put on the savestack, so that the allocations are
 * released even if a Perl exception unwinds through the call (from
 * argument conversion, magic, overloading or a custom type handler).
 * On the normal path ffi_pl_heap_free() releases the allocations
 * eagerly, and the destructor later finds the list empty.  Calls that
 * make no heap allocations (the usual case with alloca) pay nothing.
 *
 * The dispatch code in ffi_platypus_call.h declares
 *
 *   ffi_pl_heap_list *heap = NULL;
 *
 * and the functions used here are defined in lib/FFI/Platypus.xs.
 */

typedef struct _ffi_pl_heap {
  void *_this;
  struct _ffi_pl_heap *_next;
} ffi_pl_heap;

typedef struct _ffi_pl_heap_list {
  ffi_pl_heap *head;
  /* the first node lives here, so a call with just one allocation does not need another */
  ffi_pl_heap first;
} ffi_pl_heap_list;

#define ffi_pl_heap_add_ptr(ptr) STMT_START {                 \
  heap = ffi_pl_heap_list_push(aTHX_ heap, (void*)(ptr));     \
} STMT_END

/*
 * register the allocation before anything that might die can run.  The
 * size is checked explicitly, as not every supported perl's Newx checks
 * that count * sizeof(type) does not wrap.
 */
#define ffi_pl_heap_add(ptr, count, type) STMT_START {        \
  if((size_t)(count) > ((size_t)-1) / sizeof(type))           \
    croak("FFI::Platypus: temporary buffer is too large");    \
  Newx(ptr, count, type);                                     \
  ffi_pl_heap_add_ptr(ptr);                                   \
} STMT_END

#define ffi_pl_heap_free() STMT_START {                       \
  if(heap != NULL)                                            \
    ffi_pl_heap_list_clear(aTHX_ heap);                       \
} STMT_END

#define ffi_pl_croak                        \
  ffi_pl_heap_free();                       \
  croak

#if defined(_MSC_VER)
#define FFI_PL_HAVE_ALLOCA 1
#define ffi_pl_alloca(size) _alloca(size)
#elif defined(FFI_PL_PROBE_ALLOCA)
#define FFI_PL_HAVE_ALLOCA 1
#define ffi_pl_alloca(size) alloca(size)
#endif

/*
 * Newx_or_alloca is only for allocations whose size is bounded by the
 * function's signature (the argument buffer, scalar pointer targets and
 * so on).  Anything whose size depends on the data passed in, such as
 * arrays and copies of strings, must use ffi_pl_temp_alloc instead.
 */
#ifdef FFI_PL_HAVE_ALLOCA
#define Newx_or_alloca(ptr, count, type) ptr = ffi_pl_alloca(sizeof(type)*count)
#else
#define Newx_or_alloca(ptr, count, type) ffi_pl_heap_add(ptr, count, type)
#endif

/*
 * Temporary buffers whose size depends on the arguments (native arrays,
 * copies of strings) are put in a per call stack scratch area while it
 * has room, and on the heap list above otherwise: large buffers,
 * buffers once the scratch area is full, empty buffers (so that a zero
 * length array is still passed as a valid, unique pointer, as before),
 * and every buffer when alloca is not available.
 *
 * The scratch area is FFI_PL_TEMP_STACK_BUDGET bytes, allocated with a
 * single alloca the first time a call needs it and aligned to
 * FFI_PL_TEMP_ALIGN_MAX bytes.  Buffers are carved out of it in order,
 * each aligned for its type, so the stack used for these buffers by
 * one call is bounded by the budget (plus the alignment slack of that
 * one alloca) however many of them there are, and the space lost to
 * alignment is counted against the budget.  Calls nested through
 * closures or custom types each have their own area.  Memory from
 * alloca stays valid until the XSUB returns, so it outlives the return
 * conversion and write back, and is released by the C stack unwinding
 * if a Perl exception is thrown.
 *
 * The tests are written so that they cannot overflow however large
 * count is.  Build with -DFFI_PL_TEMP_STACK_BUDGET=0 to put all of these
 * buffers on the heap.
 *
 * When FFI_PL_TEMP_STACK is defined the dispatch code in
 * ffi_platypus_call.h declares
 *
 *   char *temp_stack = NULL;
 *   size_t temp_stack_used = 0;
 */
#ifndef FFI_PL_TEMP_STACK_BUDGET
#define FFI_PL_TEMP_STACK_BUDGET 1024
#endif

#define FFI_PL_TEMP_ALIGN_MAX 16

/*
 * The alignment used for a buffer of the given type: its size rounded
 * down to a power of two, at most FFI_PL_TEMP_ALIGN_MAX.  A type's
 * alignment is a power of two that divides its size, so this is always
 * a multiple of it.  t/ffi_platypus_temp_stack.t knows this rule.
 */
#define FFI_PL_TEMP_ALIGN(type)                                       \
  ( sizeof(type) >= 16 ? 16                                           \
  : sizeof(type) >= 8  ? 8                                            \
  : sizeof(type) >= 4  ? 4                                            \
  : sizeof(type) >= 2  ? 2                                            \
  : 1 )

/*
 * Array elements of long double are given 16 bytes each even where
 * long double is smaller (gh#236).
 */
typedef struct _ffi_pl_long_double_slot {
  char slot[16];
} ffi_pl_long_double_slot;

#if defined(FFI_PL_HAVE_ALLOCA) && FFI_PL_TEMP_STACK_BUDGET > 0
#define FFI_PL_TEMP_STACK 1
#define ffi_pl_temp_alloc(ptr, count, type) STMT_START {                  \
  size_t ffi_pl_temp_count_ = (size_t)(count);                            \
  size_t ffi_pl_temp_off_ = (temp_stack_used + FFI_PL_TEMP_ALIGN(type) - 1) \
                          & ~((size_t)FFI_PL_TEMP_ALIGN(type) - 1);       \
  if(ffi_pl_temp_count_ > 0                                               \
  && ffi_pl_temp_off_ < FFI_PL_TEMP_STACK_BUDGET                          \
  && ffi_pl_temp_count_ <= (FFI_PL_TEMP_STACK_BUDGET - ffi_pl_temp_off_) / sizeof(type)) \
  {                                                                       \
    if(temp_stack == NULL)                                                \
      temp_stack = INT2PTR(char *,                                        \
        (PTR2nat(ffi_pl_alloca(FFI_PL_TEMP_STACK_BUDGET + FFI_PL_TEMP_ALIGN_MAX - 1)) \
          + FFI_PL_TEMP_ALIGN_MAX - 1) & ~((PTRV)FFI_PL_TEMP_ALIGN_MAX - 1)); \
    ptr = (void *)(temp_stack + ffi_pl_temp_off_);                        \
    temp_stack_used = ffi_pl_temp_off_ + ffi_pl_temp_count_ * sizeof(type); \
  }                                                                       \
  else                                                                    \
  {                                                                       \
    ffi_pl_heap_add(ptr, count, type);                                    \
  }                                                                       \
} STMT_END
#else
#define ffi_pl_temp_alloc(ptr, count, type) ffi_pl_heap_add(ptr, count, type)
#endif

/*
 * Element n of an array passed as an argument, for reading or writing,
 * as *av_fetch(av, n, 1) gives it (creating it if it does not exist).
 *
 * For an ordinary array (not tied or otherwise magical, and not one
 * like @_ that may hold freed elements) whose element n exists, it is
 * taken straight from the array's storage, saving a function call per
 * element.  Everything else goes through av_fetch, so it behaves just
 * as before: magical arrays, holes and elements past the end (which
 * av_fetch creates), and &PL_sv_undef, which older perls treat as a
 * hole.
 *
 * The array is looked at afresh for each element, never cached, as
 * converting the previous element may have run Perl code (magic,
 * overloading, a tied element) that changed or reallocated it.
 */
#define ffi_pl_av_elem(av, n)                                         \
  ( ( !SvRMAGICAL(av)                                                 \
   && !AvREIFY(av)                                                    \
   && (SSize_t)(n) <= AvFILLp(av)                                     \
   && AvARRAY(av)[n] != NULL                                          \
   && AvARRAY(av)[n] != &PL_sv_undef )                                \
    ? AvARRAY(av)[n]                                                  \
    : *av_fetch(av, n, 1) )

/*
 * The value of sv, for code that checks whether it is defined (SvOK)
 * before converting it.  SvOK does not run get magic, so for a scalar
 * with get magic (a tied scalar, or an element of a tied array, which
 * has no value until FETCH is called) it would look at a stale value.
 * Such a scalar is copied, which runs FETCH once, and the copy is
 * checked and converted; others are used as they are, for the cost of
 * a flag test.  The copy is freed with the call's temps (gh#448).  sv
 * is evaluated more than once.
 */
#define ffi_pl_sv_fetched(sv) (SvGMAGICAL(sv) ? sv_mortalcopy(sv) : (sv))

/*
 * Sets sv with setter(sv, value), and then runs its set magic, as an
 * assignment would: for a tied scalar, or a tied array element, this
 * calls STORE (gh#448).  This is what sv_setiv_mg and friends do, but
 * those are an extra function call, which costs more than the check of
 * the flags, here, for a scalar without set magic.
 */
#define ffi_pl_sv_set_mg(setter, sv, value)                           \
  STMT_START {                                                        \
    SV *ffi_pl_set_sv_ = (sv);                                        \
    setter(ffi_pl_set_sv_, value);                                    \
    SvSETMAGIC(ffi_pl_set_sv_);                                       \
  } STMT_END

/*
 * The same for a 64 bit integer.  Where IVs are not 64 bits sv_seti64
 * and sv_setu64 (from perl_math_int64.h) already run set magic, and it
 * must not be run twice, as for a tied variable that would call STORE
 * twice.
 */
#ifdef HAVE_IV_IS_64
#define ffi_pl_sv_seti64_mg(sv, i64) ffi_pl_sv_set_mg(sv_setiv, sv, i64)
#define ffi_pl_sv_setu64_mg(sv, u64) ffi_pl_sv_set_mg(sv_setuv, sv, u64)
#else
#define ffi_pl_sv_seti64_mg(sv, i64) sv_seti64(sv, i64)
#define ffi_pl_sv_setu64_mg(sv, u64) sv_setu64(sv, u64)
#endif

/*
 * Holds a reference to sv until the caller frees its temps (which it
 * also does if the call dies), as sv_2mortal(SvREFCNT_inc(sv)) would,
 * but without the function call.  Unlike sv_2mortal it does not set
 * SvTEMP, which says that a scalar's buffer may be taken by whatever it
 * is copied to; FREETMPS does not need it.  sv is evaluated more than
 * once.
 */
#define ffi_pl_hold_sv(sv)                                            \
  STMT_START {                                                        \
    EXTEND_MORTAL(1);                                                 \
    PL_tmps_stack[++PL_tmps_ix] = SvREFCNT_inc_simple_NN(sv);         \
  } STMT_END

/*
 * SvUV without a function call for a plain integer.  Since perl 5.10,
 * SvUV calls sv_2uv for any value without the IsUV flag, which is to
 * say any ordinary non-negative integer, and for one that has the IOK
 * flag and no get magic sv_2uv just gives (UV) SvIVX, so this is the
 * same.  (SvIV has no such problem: it gives SvIVX itself.)  sv is
 * evaluated more than once.
 */
#define ffi_pl_sv_uv(sv)                                              \
  ( (SvIOK(sv) && !SvGMAGICAL(sv))                                    \
    ? (SvIsUV(sv) ? SvUVX(sv) : (UV) SvIVX(sv))                       \
    : SvUV(sv) )

#ifdef HAVE_IV_IS_64
#define ffi_pl_sv_u64(sv) ffi_pl_sv_uv(sv)
#else
#define ffi_pl_sv_u64(sv) SvU64(sv)
#endif

ffi_type *ffi_pl_type_to_libffi_type(ffi_pl_type *type);
ffi_pl_type *ffi_pl_type_new(size_t size);

#if SIZEOF_VOIDP == 4 && !defined(__hppa__)
uint64_t cast0(void);
#else
void *cast0(void);
#endif

#if SIZEOF_VOIDP == 4 && !defined(__hppa__)
uint64_t cast1(uint64_t value);
#else
void *cast1(void *value);
#endif

#ifdef __cplusplus
}
#endif

#endif
