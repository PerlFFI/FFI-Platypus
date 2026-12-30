#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"
#include "ppport.h"
#include "ffi_platypus.h"
#include "ffi_platypus_guts.h"
#include "perl_math_int64.h"

#define MY_CXT_KEY "FFI::Platypus::_guts" XS_VERSION

typedef struct {
  ffi_pl_arguments *current_argv;
  /*
   *  0 not loaded
   *  1 loaded ok
   *  2 attempted load, but errored
   */
  int loaded_math_longdouble;
  /*
   * number of temporary heap allocations (see ffi_pl_heap_list in
   * ffi_platypus.h) and lists of them that have not yet been freed.
   * Used by the test suite to check that nothing leaks.
   */
  IV heap_live;
  IV heap_lists_live;
  int no_fast_call;  /* see ffi_pl_fast_find */
#ifdef USE_ITHREADS
  void *exit_record;  /* see ffi_pl_interpreter_enter */
  void *id_interpreter; /* the interpreter that id is the id of, see ffi_pl_interpreter_id */
  UV id;
#endif
} my_cxt_t;

START_MY_CXT

#ifdef USE_ITHREADS

/*
 * A process-wide unique id for the interpreter running the code, assigned on
 * first use and never reused.  (The address of an interpreter is reused once
 * the interpreter has been destroyed, which is not good enough for an
 * ownership tag that can outlive its interpreter.)  It is kept as a blessed
 * reference in PL_modglobal.  FFI::Platypus::_Interp has CLONE_SKIP, so a
 * new interpreter gets a placeholder that is not an object instead of a copy
 * and assigns its own id when it is first asked.  That does not depend on
 * the order in which CLONE hooks run.
 */
static UV ffi_pl_next_interpreter_id = 0;

static UV
ffi_pl_interpreter_id(pTHX)
{
  dMY_CXT;
  SV **svp = hv_fetch(PL_modglobal, "FFI::Platypus::_interpreter", 27, 1);
  if(svp == NULL)
    croak("unable to identify the interpreter");
  /*
   * The id is cached in MY_CXT once this interpreter has set that up (in
   * BOOT or CLONE, as until then MY_CXT can still be the one of the
   * interpreter that this one is a copy of), because perl takes the
   * references to objects apart while an interpreter is destroyed.
   */
  if(MY_CXT.id_interpreter == (void*)aTHX)
    return MY_CXT.id;
  if(!(SvROK(*svp) && SvOBJECT(SvRV(*svp))))
  {
    UV id;
    SV *rv;
    OP_REFCNT_LOCK;
    id = ++ffi_pl_next_interpreter_id;
    OP_REFCNT_UNLOCK;
    rv = sv_bless(newRV_noinc(newSVuv(id)), gv_stashpv("FFI::Platypus::_Interp", GV_ADD));
    sv_setsv(*svp, rv);
    SvREFCNT_dec(rv);
  }
  return SvUV(SvRV(*svp));
}

/*
 * The number of interpreters in this process that have loaded this module
 * and have not yet been destroyed.  A function attached by one interpreter
 * can be called by a thread descended from it even after it has exited, so
 * while some other interpreter is alive an interpreter that is being
 * destroyed must not tear down anything that its attached functions use
 * (class names, record metadata, libraries, bundle finalizers).  Every
 * descendant has been counted by the time its creator can be destroyed,
 * because the CLONE hook runs inside threads->create.  When the count
 * says that no other interpreter exists everything is cleaned up as usual.
 */
static IV ffi_pl_live_interpreters = 0;

typedef struct {
  void *interpreter;
  int done;
} ffi_pl_exit_record;

static void
ffi_pl_interpreter_exit(pTHX_ void *ptr)
{
  ffi_pl_exit_record *rec = (ffi_pl_exit_record*) ptr;
  /*
   * A new interpreter is given a copy of the list of these handlers of the
   * one it was cloned from.  Those are for the other interpreter (the
   * address of one that has gone can be reused, hence done), so do nothing
   * for them.  The records are not freed, as copies of them can exist.
   */
  OP_REFCNT_LOCK;
  if(rec->interpreter == (void*)aTHX && !rec->done)
  {
    rec->done = 1;
    ffi_pl_live_interpreters--;
  }
  OP_REFCNT_UNLOCK;
}

static void
ffi_pl_interpreter_enter(pTHX)
{
  ffi_pl_exit_record *rec;
  dMY_CXT;
  MY_CXT.id = ffi_pl_interpreter_id(aTHX);
  MY_CXT.id_interpreter = (void*)aTHX;
  /*
   * not Newx, or calloc (which is the interpreter's own heap on Windows, see
   * FFI_PL_Newx): this outlives the interpreter, and others use it
   */
  rec = PerlMemShared_calloc(1, sizeof(ffi_pl_exit_record));
  if(rec == NULL)
    croak("out of memory");
  rec->interpreter = (void*)aTHX;
  MY_CXT.exit_record = rec;
  OP_REFCNT_LOCK;
  ffi_pl_live_interpreters++;
  OP_REFCNT_UNLOCK;
  /* runs while this interpreter is being destroyed, before its objects are */
  call_atexit(ffi_pl_interpreter_exit, rec);
}

/* is this interpreter being destroyed while another one is still alive? */
static int
ffi_pl_dying_with_others(pTHX)
{
  dMY_CXT;
  ffi_pl_exit_record *rec = (ffi_pl_exit_record*) MY_CXT.exit_record;
  IV others;
  if(!PL_dirty)
    return 0;
  OP_REFCNT_LOCK;
  /* this interpreter may or may not have been taken off the count yet */
  others = ffi_pl_live_interpreters - ((rec != NULL && !rec->done) ? 1 : 0);
  OP_REFCNT_UNLOCK;
  return others > 0;
}

#endif

static void
ffi_pl_heap_list_clear(pTHX_ ffi_pl_heap_list *list)
{
  dMY_CXT;
  while(list->head != NULL)
  {
    ffi_pl_heap *old = list->head;
    list->head = old->_next;
    Safefree(old->_this);
    if(old != &list->first)
      Safefree(old);
    MY_CXT.heap_live--;
  }
}

/*
 * Runs when the scope the call was made in is left, whether normally
 * or because an exception is unwinding it.
 */
static void
ffi_pl_heap_list_destroy(pTHX_ void *ptr)
{
  dMY_CXT;
  ffi_pl_heap_list *list = (ffi_pl_heap_list*) ptr;
  ffi_pl_heap_list_clear(aTHX_ list);
  Safefree(list);
  MY_CXT.heap_lists_live--;
}

static ffi_pl_heap_list *
ffi_pl_heap_list_push(pTHX_ ffi_pl_heap_list *list, void *ptr)
{
  dMY_CXT;
  ffi_pl_heap *n;
  if(list == NULL)
  {
    Newx(list, 1, ffi_pl_heap_list);
    list->head = NULL;
    MY_CXT.heap_lists_live++;
    SAVEDESTRUCTOR_X(ffi_pl_heap_list_destroy, list);
    n = &list->first;
  }
  else
  {
    Newx(n, 1, ffi_pl_heap);
  }
  n->_this = ptr;
  n->_next = list->head;
  list->head = n;
  MY_CXT.heap_live++;
  return list;
}

#ifdef FFI_PL_PROBE_CALLPLAN
/*
 * Whether a function being created should get a libffi call plan.  The
 * experimental, undocumented FFI_PLATYPUS_DEBUG_NO_CALL_PLAN turns them
 * off, so that calls with and without plans can be compared on the same
 * build and libffi.  It is read when a function is created, not on each
 * call.
 */
static int
ffi_pl_use_call_plan(pTHX)
{
  const char *value = PerlEnv_getenv("FFI_PLATYPUS_DEBUG_NO_CALL_PLAN");
  PERL_UNUSED_CONTEXT;
  return value == NULL || *value == '\0' || strEQ(value, "0");
}
#endif

/*
 * On DragonFly BSD dlclose lets go of the runtime linker's lock while it runs
 * the fini functions of a library that is about to be unloaded.  If another
 * thread opens the same library in the meantime the runtime linker fails an
 * assertion, and aborts the process (gh#464).  So there only one thread at a
 * time may open or close a library.  The lock is recursive, because the
 * library's own init and fini functions can end up back here.
 */
#if defined(__DragonFly__) && defined(USE_ITHREADS)
#include <pthread.h>

static pthread_mutex_t ffi_pl_dl_mutex;
static pthread_once_t ffi_pl_dl_once = PTHREAD_ONCE_INIT;
/* the error from creating the lock, which only the first caller tries to do */
static int ffi_pl_dl_mutex_error = 0;

static void
ffi_pl_dl_mutex_init(void)
{
  pthread_mutexattr_t attr;
  int error = pthread_mutexattr_init(&attr);
  if(error == 0)
  {
    error = pthread_mutexattr_settype(&attr, PTHREAD_MUTEX_RECURSIVE);
    if(error == 0)
      error = pthread_mutex_init(&ffi_pl_dl_mutex, &attr);
    pthread_mutexattr_destroy(&attr);
  }
  ffi_pl_dl_mutex_error = error;
}

/* pthread functions return the error, and do not have to set errno */
static void
ffi_pl_dl_lock(pTHX)
{
  int error = pthread_once(&ffi_pl_dl_once, ffi_pl_dl_mutex_init);
  if(error == 0)
    error = ffi_pl_dl_mutex_error;
  if(error != 0)
    croak("unable to create the lock for opening and closing libraries (error %d)", error);
  error = pthread_mutex_lock(&ffi_pl_dl_mutex);
  if(error != 0)
    croak("unable to lock for opening or closing a library (error %d)", error);
}

#define FFI_PL_DL_LOCK   ffi_pl_dl_lock(aTHX)
#define FFI_PL_DL_UNLOCK pthread_mutex_unlock(&ffi_pl_dl_mutex)
#else
#define FFI_PL_DL_LOCK   NOOP
#define FFI_PL_DL_UNLOCK NOOP
#endif

XS(ffi_pl_sub_call)
{
  ffi_pl_function *self;
  int i,n, perl_arg_index;
  SV *arg;
  ffi_pl_arguments *arguments;
  void **argument_pointers;

  dMY_CXT;
  dVAR; dXSARGS;

  self = (ffi_pl_function*) CvXSUBANY(cv).any_ptr;
  FFI_PL_CHECK_FUNCTION_OWNER(self);

  {
#define EXTRA_ARGS 0
#define FFI_PL_CALL_NO_RECORD_VALUE 1
#include "ffi_platypus_call.h"
  }
}

XS(ffi_pl_sub_call_rv)
{
  ffi_pl_function *self;
  int i,n, perl_arg_index;
  SV *arg;
  ffi_pl_arguments *arguments;
  void **argument_pointers;

  dMY_CXT;
  dVAR; dXSARGS;

  self = (ffi_pl_function*) CvXSUBANY(cv).any_ptr;
  FFI_PL_CHECK_FUNCTION_OWNER(self);

  {
#define EXTRA_ARGS 0
#define FFI_PL_CALL_RET_NO_NORMAL 1
#include "ffi_platypus_call.h"
  }
}

#include "ffi_platypus_fast.h"

/* the XSUB for a function that is attached, or has a sub_ref */
static XSUBADDR_t
ffi_pl_function_xsub(const ffi_pl_function *self)
{
#ifndef FFI_PL_NO_FAST_CALL
  if(self->fast_call)
    return ffi_pl_fast_table[self->fast_call-1].xsub;
#endif
  if(self->return_type->type_code == FFI_PL_TYPE_RECORD_VALUE
  || self->return_type->type_code == (FFI_PL_TYPE_RECORD_VALUE | FFI_PL_SHAPE_CUSTOM_PERL))
    return ffi_pl_sub_call_rv;
  return ffi_pl_sub_call;
}

MODULE = FFI::Platypus PACKAGE = FFI::Platypus

BOOT:
{
  HV *stash;
  const char *no_fast_call;
  MY_CXT_INIT;
  MY_CXT.current_argv           = NULL;
  MY_CXT.loaded_math_longdouble = 0;
  MY_CXT.heap_live              = 0;
  MY_CXT.heap_lists_live        = 0;
  no_fast_call = PerlEnv_getenv("FFI_PLATYPUS_DEBUG_NO_FAST_CALL");
  MY_CXT.no_fast_call           = no_fast_call != NULL && *no_fast_call != '\0' && strNE(no_fast_call, "0");
  PERL_MATH_INT64_LOAD_OR_CROAK;
#ifdef USE_ITHREADS
  ffi_pl_interpreter_enter(aTHX);
#endif

  stash = gv_stashpv("FFI::Platypus", TRUE);
  newCONSTSUB(stash, "_cast0", newSVuv(PTR2UV(cast0)));
  newCONSTSUB(stash, "_cast1", newSVuv(PTR2UV(cast1)));
}

void
_use_fast_call(on)
    int on
  PREINIT:
    dMY_CXT;
  CODE:
    /* for tests: whether functions created from now on can use fast calls */
    MY_CXT.no_fast_call = !on;

#ifdef USE_ITHREADS

UV
_interpreter()
  CODE:
    /* identifies the interpreter (thread) running this code; see FFI::Platypus::DESTROY */
    RETVAL = ffi_pl_interpreter_id(aTHX);
  OUTPUT:
    RETVAL

int
_dying_with_others()
  CODE:
    /* see ffi_pl_dying_with_others */
    RETVAL = ffi_pl_dying_with_others(aTHX);
  OUTPUT:
    RETVAL

#endif

void
CLONE(...)
  CODE:
    MY_CXT_CLONE;
#ifdef USE_ITHREADS
    MY_CXT.id_interpreter         = NULL;
    MY_CXT.exit_record            = NULL;
#endif
    MY_CXT.heap_live              = 0;
    MY_CXT.heap_lists_live        = 0;
#ifdef USE_ITHREADS
    ffi_pl_interpreter_enter(aTHX);
#endif

INCLUDE: ../../xs/DL.xs
INCLUDE: ../../xs/Internal.xs
INCLUDE: ../../xs/Type.xs
INCLUDE: ../../xs/TypeParser.xs
INCLUDE: ../../xs/Function.xs
INCLUDE: ../../xs/ClosureData.xs
INCLUDE: ../../xs/API.xs
INCLUDE: ../../xs/ABI.xs
INCLUDE: ../../xs/Record.xs
INCLUDE: ../../xs/Closure.xs
INCLUDE: ../../xs/Buffer.xs

