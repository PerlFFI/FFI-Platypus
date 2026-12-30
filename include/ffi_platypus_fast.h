/*
 * Specialized XSUBs for some common, simple signatures (gh#421).
 *
 * An attached function (or sub_ref) with one of the signatures listed in
 * ffi_platypus_fast_list.h gets an XSUB made for just that signature.  It
 * calls the native function through a C function pointer of the right type,
 * instead of through libffi, and does not have to look at the types of the
 * arguments on each call.  Any other function uses ffi_pl_sub_call.
 *
 * Only plain scalar types, with the default ABI, are supported, and not
 * variadic functions, which can be called differently.
 *
 * These have to behave exactly as ffi_pl_sub_call does, so a change to how
 * one of these types is converted in ffi_platypus_call.h has to be made
 * here too.  t/ffi_platypus_fast_call.t compares the two.
 *
 * This is included by lib/FFI/Platypus.xs, after ffi_platypus_call.h, which
 * defines the FFI_PL_XSRETURN_TARG macros.
 */

#ifndef FFI_PLATYPUS_FAST_H
#define FFI_PLATYPUS_FAST_H

/*
 * The FFI types say how a function is called, but not what its prototype
 * in C is: an opaque could be a pointer to anything.  That makes no
 * difference to the ABI, but some instrumentation of indirect calls checks
 * that the prototype is the same, and reports an error or aborts if it is
 * not.  libffi does not have that problem, so builds with such
 * instrumentation do not have fast calls.  Clang says so here for
 * -fsanitize=function (which old versions only report as some kind of
 * -fsanitize=undefined) and -fsanitize=kcfi, but not for -fsanitize=cfi, so
 * inc/My/Config.pm looks for that and defines FFI_PL_NO_FAST_CALL.
 */
#if !defined(FFI_PL_NO_FAST_CALL) && defined(__has_feature)
#if __has_feature(undefined_behavior_sanitizer) || __has_feature(kcfi)
#define FFI_PL_NO_FAST_CALL 1
#endif
#endif

#ifndef FFI_PL_NO_FAST_CALL

/* the C type for each type */

#define FFI_PL_FAST_CTYPE_void   void
#define FFI_PL_FAST_CTYPE_sint32 int32_t
#define FFI_PL_FAST_CTYPE_uint32 uint32_t
#define FFI_PL_FAST_CTYPE_uint64 uint64_t
#define FFI_PL_FAST_CTYPE_double double
#define FFI_PL_FAST_CTYPE_opaque void *
#define FFI_PL_FAST_CTYPE_string const char *

#define FFI_PL_FAST_CODE_void    FFI_PL_TYPE_VOID
#define FFI_PL_FAST_CODE_sint32  FFI_PL_TYPE_SINT32
#define FFI_PL_FAST_CODE_uint32  FFI_PL_TYPE_UINT32
#define FFI_PL_FAST_CODE_uint64  FFI_PL_TYPE_UINT64
#define FFI_PL_FAST_CODE_double  FFI_PL_TYPE_DOUBLE
#define FFI_PL_FAST_CODE_opaque  FFI_PL_TYPE_OPAQUE
#define FFI_PL_FAST_CODE_string  FFI_PL_TYPE_STRING

/* converts an argument from Perl, as in "ARGUMENT IN - SCALAR TYPES" */

#define FFI_PL_FAST_IN_sint32(sv) (SvOK(sv) ? (int32_t) SvIV(sv) : 0)
#define FFI_PL_FAST_IN_uint32(sv) (SvOK(sv) ? (uint32_t) SvUV(sv) : 0)
#define FFI_PL_FAST_IN_uint64(sv) (SvOK(sv) ? (uint64_t) SvU64(sv) : 0)
#define FFI_PL_FAST_IN_double(sv) (SvOK(sv) ? (double) SvNV(sv) : 0.0)
#define FFI_PL_FAST_IN_opaque(sv) (SvOK(sv) ? INT2PTR(void*, SvIV(sv)) : NULL)
#define FFI_PL_FAST_IN_string(sv) (SvOK(sv) ? SvPV_nolen(sv) : NULL)

/* returns the result to Perl, as in "RETURN VALUE - TYPE SCALAR" */

#define FFI_PL_FAST_RETURN_NULL                                       \
  STMT_START {                                                        \
    if(self->platypus_api >= 2)                                       \
      XSRETURN_UNDEF;                                                 \
    else                                                              \
      XSRETURN_EMPTY;                                                 \
  } STMT_END

#define FFI_PL_FAST_OUT_sint32 FFI_PL_XSRETURN_TARG_IV(result)
#define FFI_PL_FAST_OUT_uint32 FFI_PL_XSRETURN_TARG_UV(result)
#ifdef HAVE_IV_IS_64
#define FFI_PL_FAST_OUT_uint64 FFI_PL_XSRETURN_TARG_UV(result)
#else
#define FFI_PL_FAST_OUT_uint64 XSRETURN_U64(result)
#endif
#define FFI_PL_FAST_OUT_double FFI_PL_XSRETURN_TARG_NV(result)
#define FFI_PL_FAST_OUT_opaque                                        \
  STMT_START {                                                        \
    if(result == NULL)                                                \
      FFI_PL_FAST_RETURN_NULL;                                        \
    XSRETURN_IV(PTR2IV(result));                                      \
  } STMT_END
#define FFI_PL_FAST_OUT_string                                        \
  STMT_START {                                                        \
    if(result == NULL)                                                \
      FFI_PL_FAST_RETURN_NULL;                                        \
    ST(0) = sv_2mortal(newSVpv(result, 0));                           \
    XSRETURN(1);                                                      \
  } STMT_END

/*
 * Does the native call.  If this was called from a custom type handler,
 * that handler's arguments are hidden during the call, for the reason
 * given at the same place in ffi_platypus_call.h.
 */

#define FFI_PL_FAST_CALL(call)                                        \
  STMT_START {                                                        \
    if(MY_CXT.current_argv != NULL)                                   \
    {                                                                 \
      ENTER;                                                          \
      SAVEVPTR(MY_CXT.current_argv);                                  \
      MY_CXT.current_argv = NULL;                                     \
      call;                                                           \
      LEAVE;                                                          \
    }                                                                 \
    else                                                              \
    {                                                                 \
      call;                                                           \
    }                                                                 \
  } STMT_END

/* calls the function and returns its result (void does not have one) */

#define FFI_PL_FAST_BODY(ret, params, args)                           \
  {                                                                   \
    FFI_PL_FAST_CTYPE_ ## ret result;                                 \
    FFI_PL_FAST_CALL(result = ((FFI_PL_FAST_CTYPE_ ## ret (*)params) self->address)args); \
    FFI_PL_FAST_OUT_ ## ret;                                          \
  }
#define FFI_PL_FAST_BODY_void(params, args)                           \
  {                                                                   \
    FFI_PL_FAST_CALL(((void (*)params) self->address)args);           \
    XSRETURN_EMPTY;                                                   \
  }
#define FFI_PL_FAST_BODY_sint32(params, args) FFI_PL_FAST_BODY(sint32, params, args)
#define FFI_PL_FAST_BODY_uint32(params, args) FFI_PL_FAST_BODY(uint32, params, args)
#define FFI_PL_FAST_BODY_uint64(params, args) FFI_PL_FAST_BODY(uint64, params, args)
#define FFI_PL_FAST_BODY_double(params, args) FFI_PL_FAST_BODY(double, params, args)
#define FFI_PL_FAST_BODY_opaque(params, args) FFI_PL_FAST_BODY(opaque, params, args)
#define FFI_PL_FAST_BODY_string(params, args) FFI_PL_FAST_BODY(string, params, args)

/*
 * There is no FFI_PL_CHECK_FUNCTION_OWNER, as that is only for functions
 * with custom types, which never get here.
 */

#define FFI_PL_FAST_START                                             \
  dVAR; dXSARGS;                                                      \
  dMY_CXT;                                                            \
  ffi_pl_function *self = (ffi_pl_function*) CvXSUBANY(cv).any_ptr;   \
  PERL_UNUSED_VAR(items)

/* a missing argument is the same as undef */

#define FFI_PL_FAST_ARG(type, n)                                      \
  STMT_START {                                                        \
    SV *arg = n < items ? ST(n) : &PL_sv_undef;                       \
    a ## n = FFI_PL_FAST_IN_ ## type(arg);                            \
  } STMT_END

/* the XSUBs */

#define FAST0(ret)                                                    \
XS(ffi_pl_fast_ ## ret)                                               \
{                                                                     \
  FFI_PL_FAST_START;                                                  \
  FFI_PL_FAST_BODY_ ## ret((void), ())                                \
}

#define FAST1(ret, t0)                                                \
XS(ffi_pl_fast_ ## ret ## _ ## t0)                                    \
{                                                                     \
  FFI_PL_FAST_START;                                                  \
  FFI_PL_FAST_CTYPE_ ## t0 a0;                                        \
  FFI_PL_FAST_ARG(t0, 0);                                             \
  FFI_PL_FAST_BODY_ ## ret((FFI_PL_FAST_CTYPE_ ## t0), (a0))          \
}

#define FAST2(ret, t0, t1)                                            \
XS(ffi_pl_fast_ ## ret ## _ ## t0 ## _ ## t1)                         \
{                                                                     \
  FFI_PL_FAST_START;                                                  \
  FFI_PL_FAST_CTYPE_ ## t0 a0;                                        \
  FFI_PL_FAST_CTYPE_ ## t1 a1;                                        \
  FFI_PL_FAST_ARG(t0, 0);                                             \
  FFI_PL_FAST_ARG(t1, 1);                                             \
  FFI_PL_FAST_BODY_ ## ret((FFI_PL_FAST_CTYPE_ ## t0, FFI_PL_FAST_CTYPE_ ## t1), (a0, a1)) \
}

#define FAST3(ret, t0, t1, t2)                                        \
XS(ffi_pl_fast_ ## ret ## _ ## t0 ## _ ## t1 ## _ ## t2)              \
{                                                                     \
  FFI_PL_FAST_START;                                                  \
  FFI_PL_FAST_CTYPE_ ## t0 a0;                                        \
  FFI_PL_FAST_CTYPE_ ## t1 a1;                                        \
  FFI_PL_FAST_CTYPE_ ## t2 a2;                                        \
  FFI_PL_FAST_ARG(t0, 0);                                             \
  FFI_PL_FAST_ARG(t1, 1);                                             \
  FFI_PL_FAST_ARG(t2, 2);                                             \
  FFI_PL_FAST_BODY_ ## ret((FFI_PL_FAST_CTYPE_ ## t0, FFI_PL_FAST_CTYPE_ ## t1, FFI_PL_FAST_CTYPE_ ## t2), (a0, a1, a2)) \
}

#define FAST4(ret, t0, t1, t2, t3)                                    \
XS(ffi_pl_fast_ ## ret ## _ ## t0 ## _ ## t1 ## _ ## t2 ## _ ## t3)   \
{                                                                     \
  FFI_PL_FAST_START;                                                  \
  FFI_PL_FAST_CTYPE_ ## t0 a0;                                        \
  FFI_PL_FAST_CTYPE_ ## t1 a1;                                        \
  FFI_PL_FAST_CTYPE_ ## t2 a2;                                        \
  FFI_PL_FAST_CTYPE_ ## t3 a3;                                        \
  FFI_PL_FAST_ARG(t0, 0);                                             \
  FFI_PL_FAST_ARG(t1, 1);                                             \
  FFI_PL_FAST_ARG(t2, 2);                                             \
  FFI_PL_FAST_ARG(t3, 3);                                             \
  FFI_PL_FAST_BODY_ ## ret((FFI_PL_FAST_CTYPE_ ## t0, FFI_PL_FAST_CTYPE_ ## t1, FFI_PL_FAST_CTYPE_ ## t2, FFI_PL_FAST_CTYPE_ ## t3), (a0, a1, a2, a3)) \
}

#include "ffi_platypus_fast_list.h"

#undef FAST0
#undef FAST1
#undef FAST2
#undef FAST3
#undef FAST4

/* the table used to find the XSUB for a signature */

#define FFI_PL_FAST_MAX_ARGS 4

typedef struct _ffi_pl_fast_entry {
  XSUBADDR_t xsub;
  int return_type;
  int count;
  int argument_types[FFI_PL_FAST_MAX_ARGS];
} ffi_pl_fast_entry;

#define FAST0(ret)                                                    \
  { ffi_pl_fast_ ## ret,                                              \
    FFI_PL_FAST_CODE_ ## ret, 0, { 0 } },
#define FAST1(ret, t0)                                                \
  { ffi_pl_fast_ ## ret ## _ ## t0,                                   \
    FFI_PL_FAST_CODE_ ## ret, 1, { FFI_PL_FAST_CODE_ ## t0 } },
#define FAST2(ret, t0, t1)                                            \
  { ffi_pl_fast_ ## ret ## _ ## t0 ## _ ## t1,                        \
    FFI_PL_FAST_CODE_ ## ret, 2, { FFI_PL_FAST_CODE_ ## t0, FFI_PL_FAST_CODE_ ## t1 } },
#define FAST3(ret, t0, t1, t2)                                        \
  { ffi_pl_fast_ ## ret ## _ ## t0 ## _ ## t1 ## _ ## t2,             \
    FFI_PL_FAST_CODE_ ## ret, 3, { FFI_PL_FAST_CODE_ ## t0, FFI_PL_FAST_CODE_ ## t1, FFI_PL_FAST_CODE_ ## t2 } },
#define FAST4(ret, t0, t1, t2, t3)                                    \
  { ffi_pl_fast_ ## ret ## _ ## t0 ## _ ## t1 ## _ ## t2 ## _ ## t3,  \
    FFI_PL_FAST_CODE_ ## ret, 4, { FFI_PL_FAST_CODE_ ## t0, FFI_PL_FAST_CODE_ ## t1, FFI_PL_FAST_CODE_ ## t2, FFI_PL_FAST_CODE_ ## t3 } },

static const ffi_pl_fast_entry ffi_pl_fast_table[] = {
#include "ffi_platypus_fast_list.h"
  { NULL, 0, 0, { 0 } }
};

#undef FAST0
#undef FAST1
#undef FAST2
#undef FAST3
#undef FAST4

/*
 * The fast_call of a function that is being created: which entry of the
 * table to use, counting from one, or 0 if there is not one for it.
 *
 * The experimental FFI_PLATYPUS_DEBUG_NO_FAST_CALL turns these off, so that
 * the two ways to make a call can be compared on the same build.  It is
 * read once, when this module is loaded, and not here: a function can be
 * created in a CLONE hook, and on Windows perl itself crashes if a variable
 * that is not set is looked up there, with either getenv or %ENV.
 */
static int
ffi_pl_fast_find(pTHX_ const ffi_pl_function *self, int is_variadic)
{
  int count = self->ffi_cif.nargs;
  int i, n;
  dMY_CXT;

  if(MY_CXT.no_fast_call)
    return 0;

  if(is_variadic || self->ffi_cif.abi != FFI_DEFAULT_ABI)
    return 0;

  /*
   * cast and attach_cast call these with whatever types they are given, so
   * the C prototype would usually be the wrong one, and on 32-bit platforms
   * even its size differs
   */
  if(self->address == (void*) cast0 || self->address == (void*) cast1)
    return 0;

  for(i=0; ffi_pl_fast_table[i].xsub != NULL; i++)
  {
    const ffi_pl_fast_entry *entry = &ffi_pl_fast_table[i];
    if(entry->count != count || entry->return_type != self->return_type->type_code)
      continue;
    for(n=0; n<count; n++)
    {
      if(entry->argument_types[n] != self->argument_types[n]->type_code)
        break;
    }
    if(n == count)
      return i+1;
  }

  return 0;
}

#endif

#endif
