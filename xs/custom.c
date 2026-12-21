#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"
#include "ppport.h"
#include "ffi_platypus.h"
#include "ffi_platypus_guts.h"

/*
 * The custom type handlers may use FFI::Platypus::API to access the
 * arguments of the call in progress.  current_argv is the interpreter's
 * pointer to those arguments; it is set only while a handler runs, and
 * like a Perl `local` it is restored when the handler's scope is left,
 * including when the handler (or anything it calls) dies.  This keeps
 * it from being left pointing at the argument buffer of a call that is
 * no longer running, which may live in that call's (now gone) stack
 * frame.
 */

SV*
ffi_pl_custom_perl(SV *subref, SV *in_arg, int i, ffi_pl_arguments **current_argv, ffi_pl_arguments *argv)
{
  if(subref == NULL)
  {
    return newSVsv(in_arg);
  }
  else
  {
    dSP;

    int count;
    SV *out_arg;

    ENTER;
    SAVETMPS;
    SAVEVPTR(*current_argv);
    *current_argv = argv;
    PUSHMARK(SP);
    XPUSHs(in_arg);
    XPUSHs(sv_2mortal(newSViv(i)));
    PUTBACK;

    count = call_sv(subref, G_ARRAY);

    SPAGAIN;

    if(count >= 1)
      out_arg = SvREFCNT_inc(POPs);
    else
      out_arg = NULL;

    PUTBACK;
    FREETMPS;
    LEAVE;

    return out_arg;
  }
}

void
ffi_pl_custom_perl_cb(SV *subref, SV *in_arg, int i, ffi_pl_arguments **current_argv, ffi_pl_arguments *argv)
{
  dSP;
  ENTER;
  SAVETMPS;
  SAVEVPTR(*current_argv);
  *current_argv = argv;
  PUSHMARK(SP);
  XPUSHs(in_arg);
  XPUSHs(sv_2mortal(newSViv(i)));
  PUTBACK;
  call_sv(subref, G_VOID|G_DISCARD);
  FREETMPS;
  LEAVE;
}

/*
 * The handler of a custom type, as the type keeps it: for a code reference
 * the code itself, and anything else (a sub name, or an object that
 * overloads &{}) as is, with a reference count taken; NULL if undef.
 *
 * In global destruction perl undefines the remaining references to
 * objects, in no particular order, before it destroys the objects, which
 * may still call an attached function that uses the type (from DESTROY,
 * gh#453).  A reference to a blessed code reference would be one of those,
 * but the code itself is not touched until the object is destroyed, and is
 * still callable afterwards.
 */
SV *
ffi_pl_custom_handler(SV *handler)
{
  if(!SvOK(handler))
    return NULL;
  if(SvROK(handler) && SvTYPE(SvRV(handler)) == SVt_PVCV)
    handler = SvRV(handler);
  return SvREFCNT_inc_simple_NN(handler);
}
