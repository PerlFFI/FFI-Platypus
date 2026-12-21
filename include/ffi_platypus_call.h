
/*
 * Philosophy: FFI dispatch should be as fast as possible considering
 * reasonable trade offs.
 *
 *  - don't allocate memory for small things using `malloc`, instead use
 *    alloca on platforms that allow it (most modern platforms do).
 *  - don't make function calls.  You shouldn't have to make a function
 *    calls to call a function.  Exceptions are for custom types and
 *    some of the more esoteric types.
 *  - one way we avoid making function calls is by putting the FFI dispatch
 *    in this header file so that it can be "called" twice without an
 *    extra function call.  (`$ffi->function(...)->call(...)` and
 *    `$ffi->attach(foo => ...); foo(...)`).  This is obviously absurd.
 *
 * Maybe each of these weird trade offs each save only a few ms on
 * each call, but in the end the can add up.  As a result of this
 * priority set, FFI::Platypus does seem to perform considerably better
 * than any other FFI implementations available in Perl ( see
 * https://github.com/perl5-FFI/FFI-Performance ) and is even competitive
 * with XS tbh.
 */

#ifndef FFI_PL_XSRETURN_TARG_NV
/*
 * return a numeric value through the XSUB's target SV (as with dXSTARG
 * and PUSHn / PUSHi / PUSHu) rather than allocating a new mortal SV on
 * every call.
 */
#define FFI_PL_XSRETURN_TARG_NV(v) STMT_START { dXSTARG; sv_setnv(TARG, (NV)(v)); SvSETMAGIC(TARG); ST(0) = TARG; XSRETURN(1); } STMT_END
#define FFI_PL_XSRETURN_TARG_IV(v) STMT_START { dXSTARG; sv_setiv(TARG, (IV)(v)); SvSETMAGIC(TARG); ST(0) = TARG; XSRETURN(1); } STMT_END
#define FFI_PL_XSRETURN_TARG_UV(v) STMT_START { dXSTARG; sv_setuv(TARG, (UV)(v)); SvSETMAGIC(TARG); ST(0) = TARG; XSRETURN(1); } STMT_END
#endif

    ffi_pl_heap_list *heap = NULL;
    SSize_t *argument_elements;
    SV **argument_arrays;
    /*
     * the values returned by custom type perl_to_native handlers for
     * this call (see below), created with the first one
     */
    AV *custom_keepers = NULL;
#ifdef FFI_PL_TEMP_STACK
    char *temp_stack = NULL;
    size_t temp_stack_used = 0;
#endif

#if FFI_PL_CALL_NO_RECORD_VALUE
#define RESULT &result
    ffi_pl_result result;
#elif FFI_PL_CALL_RET_NO_NORMAL
#define RESULT result_ptr
    void *result_ptr;
    Newx_or_alloca(result_ptr, self->return_type->extra[0].record.size, char);
#else
#define RESULT result_ptr
    ffi_pl_result result;
    void *result_ptr;
    if(self->return_type->type_code == FFI_PL_TYPE_RECORD_VALUE
    || self->return_type->type_code == (FFI_PL_TYPE_RECORD_VALUE | FFI_PL_SHAPE_CUSTOM_PERL))
    {
      Newx_or_alloca(result_ptr, self->return_type->extra[0].record.size, char);
    }
    else
    {
      result_ptr = &result;
    }
#endif

    {
      /* buffer contains the memory required for the arguments structure */
      char *buffer;
      size_t buffer_size = sizeof(ffi_pl_argument) * self->ffi_cif.nargs +
                    sizeof(void*) * self->ffi_cif.nargs +
                    sizeof(SSize_t) * self->ffi_cif.nargs +
                    sizeof(SV*) * self->ffi_cif.nargs +
                    sizeof(ffi_pl_arguments);
      Newx_or_alloca(buffer, buffer_size, char);
      arguments = (ffi_pl_arguments*) buffer;
    }

    arguments->count = self->ffi_cif.nargs;
    argument_pointers = (void**) &arguments->slot[arguments->count];
    /*
     * the number of elements in the native buffer of each pointer or
     * array argument, so that no more than that are written back.  The
     * array (or the reference to it) may be changed by Perl code that
     * runs between the buffer being filled and written back: magic,
     * overloading or a tied element as the arguments are converted, or
     * a closure during the call.
     */
    argument_elements = (SSize_t*) &argument_pointers[arguments->count];
    /*
     * the array, if any, that each pointer or array argument was converted
     * from, which is held until the caller frees its temps (see below)
     */
    argument_arrays = (SV**) &argument_elements[arguments->count];

/*
 * ARGUMENT IN
 */

    for(i=0, perl_arg_index=(EXTRA_ARGS); i < self->ffi_cif.nargs; i++, perl_arg_index++)
    {
      int type_code = self->argument_types[i]->type_code;
      argument_pointers[i] = (void*) &arguments->slot[i];

      arg = perl_arg_index < items ? ST(perl_arg_index) : &PL_sv_undef;

      int custom_flag = (type_code & FFI_PL_SHAPE_MASK) == FFI_PL_SHAPE_CUSTOM_PERL;
      if(custom_flag)
      {
        arg = ffi_pl_custom_perl(
          self->argument_types[i]->extra[0].custom_perl.perl_to_native,
          arg, i,
          &MY_CXT.current_argv, arguments
        );
        if(arg == NULL)
        {
          int max = self->argument_types[i]->extra[0].custom_perl.argument_count;
          for(n=0; n < max; n++)
          {
            i++;
            argument_pointers[i] = &arguments->slot[i];
          }
          continue;
        }
        /*
         * The converted value (and so any string or pointer taken from
         * it) has to live through the native call and the
         * perl_to_native_post handlers.  The reference that
         * ffi_pl_custom_perl returned is given to an array owned by
         * this call, created with the first such value.  The array is
         * emptied once the arguments have been handled after the native
         * call.  The array itself is freed, with anything still in it,
         * when the scope the call was made in is left, also if an
         * exception unwinds past this call.  Either way each value is
         * freed once, and a nested call (from a handler or a closure)
         * only ever frees its own.
         *
         * This call does not open a scope of its own for this, as the
         * call's heap list (see ffi_platypus.h) may be created after
         * this and must not be freed when such a scope is left.  Calls
         * without custom argument types never create the array.
         */
        if(custom_keepers == NULL)
        {
          custom_keepers = newAV();
          SAVEFREESV(custom_keepers);
        }
        av_push(custom_keepers, arg);
        type_code ^= FFI_PL_SHAPE_CUSTOM_PERL;
      }

      switch(type_code)
      {

/*
 * ARGUMENT IN - SCALAR TYPES
 */

        case FFI_PL_TYPE_UINT8:
          ffi_pl_arguments_set_uint8(arguments, i, SvOK(arg) ? SvUV(arg) : 0);
          break;
        case FFI_PL_TYPE_SINT8:
          ffi_pl_arguments_set_sint8(arguments, i, SvOK(arg) ? SvIV(arg) : 0);
          break;
        case FFI_PL_TYPE_UINT16:
          ffi_pl_arguments_set_uint16(arguments, i, SvOK(arg) ? SvUV(arg) : 0);
          break;
        case FFI_PL_TYPE_SINT16:
          ffi_pl_arguments_set_sint16(arguments, i, SvOK(arg) ? SvIV(arg) : 0);
          break;
        case FFI_PL_TYPE_UINT32:
          ffi_pl_arguments_set_uint32(arguments, i, SvOK(arg) ? SvUV(arg) : 0);
          break;
        case FFI_PL_TYPE_SINT32:
          ffi_pl_arguments_set_sint32(arguments, i, SvOK(arg) ? SvIV(arg) : 0);
          break;
        case FFI_PL_TYPE_UINT64:
          ffi_pl_arguments_set_uint64(arguments, i, SvOK(arg) ? SvU64(arg) : 0);
          break;
        case FFI_PL_TYPE_SINT64:
          ffi_pl_arguments_set_sint64(arguments, i, SvOK(arg) ? SvI64(arg) : 0);
          break;
        case FFI_PL_TYPE_FLOAT:
          ffi_pl_arguments_set_float(arguments, i, SvOK(arg) ? SvNV(arg) : 0.0);
          break;
        case FFI_PL_TYPE_DOUBLE:
          ffi_pl_arguments_set_double(arguments, i, SvOK(arg) ? SvNV(arg) : 0.0);
          break;
        case FFI_PL_TYPE_OPAQUE:
          ffi_pl_arguments_set_pointer(arguments, i, SvOK(arg) ? INT2PTR(void*, SvIV(arg)) : NULL);
          break;
        case FFI_PL_TYPE_STRING:
          ffi_pl_arguments_set_string(arguments, i, SvOK(arg) ? SvPV_nolen(arg) : NULL);
          break;
#ifdef FFI_PL_PROBE_LONGDOUBLE
        case FFI_PL_TYPE_LONG_DOUBLE:
          {
            long double *ptr;
            Newx_or_alloca(ptr, 1, long double);
            argument_pointers[i] = ptr;
            ffi_pl_perl_to_long_double(arg, ptr);
          }
          break;
#endif
#ifdef FFI_PL_PROBE_COMPLEX
        case FFI_PL_TYPE_COMPLEX_FLOAT:
          {
            float *ptr;
            Newx_or_alloca(ptr, 2, float);
            argument_pointers[i] = ptr;
            ffi_pl_perl_to_complex_float(arg, ptr);
          }
          break;
        case FFI_PL_TYPE_COMPLEX_DOUBLE:
          {
            double *ptr;
            Newx_or_alloca(ptr, 2, double);
            argument_pointers[i] = ptr;
            ffi_pl_perl_to_complex_double(arg, ptr);
          }
          break;
#endif
        case FFI_PL_TYPE_RECORD:
          {
            void *ptr;
            STRLEN size;
            int expected;
            expected = self->argument_types[i]->extra[0].record.size;
            if(SvROK(arg))
            {
              SV *arg2 = SvRV(arg);
              ptr = SvOK(arg2) ? SvPV(arg2, size) : NULL;
            }
            else
            {
              ptr = SvOK(arg) ? SvPV(arg, size) : NULL;
            }
            if(ptr != NULL && expected != 0 && size != expected)
              warn("record argument %d has wrong size (is %d, expected %d)", i, (int)size, expected);
            ffi_pl_arguments_set_pointer(arguments, i, ptr);
          }
          break;
        case FFI_PL_TYPE_RECORD_VALUE:
          {
            const char *record_class = self->argument_types[i]->extra[0].record.class;
            /* TODO if object is read-onyl ? */
            if(sv_isobject(arg) && sv_derived_from(arg, record_class))
            {
              argument_pointers[i] = SvPV_nolen(SvRV(arg));
            }
            else
            {
              ffi_pl_croak("argument %d is not an instance of %s", i, record_class);
            }
          }
          break;
        case FFI_PL_TYPE_CLOSURE:
          {
            if(!SvROK(arg))
            {
              ffi_pl_arguments_set_pointer(arguments, i, SvOK(arg) ? INT2PTR(void*, SvIV(arg)) : NULL);
            }
            else
            {
              ffi_pl_closure *closure;
              ffi_status ffi_status;

              /*
               * the closure data is kept in the closure object's hash, so
               * make sure it is one before treating it as a hash.
               */
              if(SvTYPE(SvRV(arg)) != SVt_PVHV)
              {
                ffi_pl_croak("Closure argument %d must be an FFI::Platypus::Closure object", i);
              }

              SvREFCNT_inc(arg);
              SvREFCNT_inc(SvRV(arg));

              closure = ffi_pl_closure_get_data(arg, self->argument_types[i]);
              if(closure != NULL)
              {
                ffi_pl_arguments_set_pointer(arguments, i, closure->function_pointer);
              }
              else
              {
                Newx(closure, 1, ffi_pl_closure);
                closure->ffi_closure = ffi_closure_alloc(sizeof(ffi_closure), &closure->function_pointer);
                if(closure->ffi_closure == NULL)
                {
                  Safefree(closure);
                  ffi_pl_arguments_set_pointer(arguments, i, NULL);
                  warn("unable to allocate memory for closure");
                }
                else
                {
                  closure->type = self->argument_types[i];
#ifdef FFI_PL_HAVE_THREAD_ID
                  closure->thread = ffi_pl_thread_self();
#endif

                  ffi_status = ffi_prep_closure_loc(
                    closure->ffi_closure,
                    &self->argument_types[i]->extra[0].closure.ffi_cif,
                    ffi_pl_closure_call,
                    closure,
                    closure->function_pointer
                  );
                  if(ffi_status != FFI_OK)
                  {
                    ffi_closure_free(closure->ffi_closure);
                    Safefree(closure);
                    ffi_pl_arguments_set_pointer(arguments, i, NULL);
                    warn("unable to create closure");
                  }
                  else
                  {
                    SV **svp;
                    svp = hv_fetch((HV *)SvRV(arg), "code", 4, 0);
                    if(svp != NULL)
                    {
                      closure->coderef = *svp;
                      SvREFCNT_inc(closure->coderef);
                      ffi_pl_closure_add_data(arg, closure);
                      ffi_pl_arguments_set_pointer(arguments, i, closure->function_pointer);
                    }
                    else
                    {
                      ffi_closure_free(closure->ffi_closure);
                      Safefree(closure);
                      ffi_pl_arguments_set_pointer(arguments, i, NULL);
                      warn("closure has no coderef");
                    }
                  }
                }
              }
            }
          }
          break;
        default:

          switch(type_code & FFI_PL_SHAPE_MASK)
          {

/*
 * ARGUMENT IN - POINTER & ARRAY TYPES
 */

            case FFI_PL_SHAPE_POINTER:
            case FFI_PL_SHAPE_ARRAY:
              {
                void *ptr = NULL;
                SSize_t count = 0;
                SSize_t elements = 0;
                argument_arrays[i] = NULL;
                int is_pointer = (type_code & FFI_PL_SHAPE_MASK) == FFI_PL_SHAPE_POINTER;
                int is_bad = 0;
                if(SvROK(arg))
                {
                  SV *arg2 = SvRV(arg);
                  if(SvTYPE(arg2) < SVt_PVAV && is_pointer)
                  {
                    /* the value of a tied scalar, see ffi_pl_sv_fetched */
                    arg2 = ffi_pl_sv_fetched(arg2);
                    switch(type_code & (FFI_PL_BASE_MASK|FFI_PL_SIZE_MASK))
                    {
                      case FFI_PL_TYPE_UINT8:
                        Newx_or_alloca(ptr, 1, uint8_t);
                        *((uint8_t*)ptr) = SvOK(arg2) ? SvUV(arg2) : 0;
                        break;
                      case FFI_PL_TYPE_SINT8:
                        Newx_or_alloca(ptr, 1, int8_t);
                        *((int8_t*)ptr) = SvOK(arg2) ? SvIV(arg2) : 0;
                        break;
                      case FFI_PL_TYPE_UINT16:
                        Newx_or_alloca(ptr, 1, uint16_t);
                        *((uint16_t*)ptr) = SvOK(arg2) ? SvUV(arg2) : 0;
                        break;
                      case FFI_PL_TYPE_SINT16:
                        Newx_or_alloca(ptr, 1, int16_t);
                        *((int16_t*)ptr) = SvOK(arg2) ? SvIV(arg2) : 0;
                        break;
                      case FFI_PL_TYPE_UINT32:
                        Newx_or_alloca(ptr, 1, uint32_t);
                        *((uint32_t*)ptr) = SvOK(arg2) ? SvUV(arg2) : 0;
                        break;
                      case FFI_PL_TYPE_SINT32:
                        Newx_or_alloca(ptr, 1, int32_t);
                        *((int32_t*)ptr) = SvOK(arg2) ? SvIV(arg2) : 0;
                        break;
                      case FFI_PL_TYPE_UINT64:
                        Newx_or_alloca(ptr, 1, uint64_t);
                        *((uint64_t*)ptr) = SvOK(arg2) ? SvU64(arg2) : 0;
                        break;
                      case FFI_PL_TYPE_SINT64:
                        Newx_or_alloca(ptr, 1, int64_t);
                        *((int64_t*)ptr) = SvOK(arg2) ? SvI64(arg2) : 0;
                        break;
                      case FFI_PL_TYPE_FLOAT:
                        Newx_or_alloca(ptr, 1, float);
                        *((float*)ptr) = SvOK(arg2) ? SvNV(arg2) : 0.0;
                        break;
                      case FFI_PL_TYPE_DOUBLE:
                        Newx_or_alloca(ptr, 1, double);
                        *((double*)ptr) = SvOK(arg2) ? SvNV(arg2) : 0.0;
                        break;
                      case FFI_PL_TYPE_OPAQUE:
                        Newx_or_alloca(ptr, 1, void*);
                        *((void**)ptr) = SvOK(arg2) ? INT2PTR(void *, SvIV(arg2)) : NULL;
                        break;
#ifdef FFI_PL_PROBE_LONGDOUBLE
                      case FFI_PL_TYPE_LONG_DOUBLE:
                        Newx_or_alloca(ptr, 1, long double);
                        ffi_pl_perl_to_long_double(arg2, (long double*)ptr);
                        break;
#endif
#ifdef FFI_PL_PROBE_COMPLEX
                      case FFI_PL_TYPE_COMPLEX_FLOAT:
                        Newx_or_alloca(ptr, 1, float complex);
                        ffi_pl_perl_to_complex_float(arg2, (float *)ptr);
                        break;
                      case FFI_PL_TYPE_COMPLEX_DOUBLE:
                        Newx_or_alloca(ptr, 1, double complex);
                        ffi_pl_perl_to_complex_double(arg2, (double *)ptr);
                        break;
#endif
                      case FFI_PL_TYPE_STRING:
                        Newx_or_alloca(ptr, 1, char *);
                        if(SvOK(arg2))
                        {
                          char *pv;
                          STRLEN len;
                          char *str;
                          pv = SvPV(arg2, len);
                          ffi_pl_temp_alloc(str, len+1, char);
                          memcpy(str, pv, len+1);
                          *((char**)ptr) = str;
                        }
                        else
                        {
                          *((char**)ptr) = NULL;
                        }
                        break;
                      default:
                        warn("argument type not supported (%d)", i);
                        Newx_or_alloca(ptr, 1, void*);
                        *((void**)ptr) = NULL;
                        break;
                    }
                    elements = 1;
                  }
                  else if(SvTYPE(arg2) == SVt_PVAV && (!is_pointer || self->platypus_api >= 2))
                  {
                    AV *av = (AV*) arg2;
                    /*
                     * converting an element can run Perl code (overloading,
                     * a tied element) that drops the last reference to the
                     * array, so hold one until the caller frees its temps,
                     * which also happens if the call dies.
                     */
                    ffi_pl_hold_sv(arg2);
                    argument_arrays[i] = arg2;
                    if(!is_pointer)
                    {
                      count = self->argument_types[i]->extra[0].array.element_count;
                    }
                    if(count == 0)
                    {
                      count = av_len(av)+1;
                    }
                    switch(type_code & (FFI_PL_BASE_MASK|FFI_PL_SIZE_MASK))
                    {
                      case FFI_PL_TYPE_UINT8:
                        ffi_pl_temp_alloc(ptr, count, uint8_t);
                        for(n=0; n<count; n++)
                        {
                          SV *sv = ffi_pl_av_elem(av, n);
                          ((uint8_t*)ptr)[n] = ffi_pl_sv_uv(sv);
                        }
                        break;
                      case FFI_PL_TYPE_SINT8:
                        ffi_pl_temp_alloc(ptr, count, int8_t);
                        for(n=0; n<count; n++)
                        {
                          ((int8_t*)ptr)[n] = SvIV(ffi_pl_av_elem(av, n));
                        }
                        break;
                      case FFI_PL_TYPE_UINT16:
                        ffi_pl_temp_alloc(ptr, count, uint16_t);
                        for(n=0; n<count; n++)
                        {
                          SV *sv = ffi_pl_av_elem(av, n);
                          ((uint16_t*)ptr)[n] = ffi_pl_sv_uv(sv);
                        }
                        break;
                      case FFI_PL_TYPE_SINT16:
                        ffi_pl_temp_alloc(ptr, count, int16_t);
                        for(n=0; n<count; n++)
                        {
                          ((int16_t*)ptr)[n] = SvIV(ffi_pl_av_elem(av, n));
                        }
                        break;
                      case FFI_PL_TYPE_UINT32:
                        ffi_pl_temp_alloc(ptr, count, uint32_t);
                        for(n=0; n<count; n++)
                        {
                          SV *sv = ffi_pl_av_elem(av, n);
                          ((uint32_t*)ptr)[n] = ffi_pl_sv_uv(sv);
                        }
                        break;
                      case FFI_PL_TYPE_SINT32:
                        ffi_pl_temp_alloc(ptr, count, int32_t);
                        for(n=0; n<count; n++)
                        {
                          ((int32_t*)ptr)[n] = SvIV(ffi_pl_av_elem(av, n));
                        }
                        break;
                      case FFI_PL_TYPE_UINT64:
                        ffi_pl_temp_alloc(ptr, count, uint64_t);
                        for(n=0; n<count; n++)
                        {
                          SV *sv = ffi_pl_av_elem(av, n);
                          ((uint64_t*)ptr)[n] = ffi_pl_sv_u64(sv);
                        }
                        break;
                      case FFI_PL_TYPE_SINT64:
                        ffi_pl_temp_alloc(ptr, count, int64_t);
                        for(n=0; n<count; n++)
                        {
                          ((int64_t*)ptr)[n] = SvI64(ffi_pl_av_elem(av, n));
                        }
                        break;
                      case FFI_PL_TYPE_FLOAT:
                        ffi_pl_temp_alloc(ptr, count, float);
                        for(n=0; n<count; n++)
                        {
                          ((float*)ptr)[n] = SvNV(ffi_pl_av_elem(av, n));
                        }
                        break;
                      case FFI_PL_TYPE_DOUBLE:
                        ffi_pl_temp_alloc(ptr, count, double);
                        for(n=0; n<count; n++)
                        {
                          ((double*)ptr)[n] = SvNV(ffi_pl_av_elem(av, n));
                        }
                        break;
                      case FFI_PL_TYPE_OPAQUE:
                        ffi_pl_temp_alloc(ptr, count, void*);
                        for(n=0; n<count; n++)
                        {
                          SV *sv = ffi_pl_av_elem(av, n);
                          sv = ffi_pl_sv_fetched(sv);
                          ((void**)ptr)[n] = SvOK(sv) ? INT2PTR(void*, SvIV(sv)) : NULL;
                        }
                        break;
#ifdef FFI_PL_PROBE_LONGDOUBLE
                      case FFI_PL_TYPE_LONG_DOUBLE:
                        /* gh#236: lets hope the compiler is smart enough to opitmize this */
                        if(sizeof(long double) >= 16)
                        {
                          ffi_pl_temp_alloc(ptr, count, long double);
                        }
                        else
                        {
                          ffi_pl_temp_alloc(ptr, count, ffi_pl_long_double_slot);
                        }
                        for(n=0; n<count; n++)
                        {
                          SV *sv = ffi_pl_av_elem(av, n);
                          ffi_pl_perl_to_long_double(sv, &((long double*)ptr)[n]);
                        }
                        break;
#endif
#ifdef FFI_PL_PROBE_COMPLEX
                      case FFI_PL_TYPE_COMPLEX_FLOAT:
                        ffi_pl_temp_alloc(ptr, count, float complex);
                        for(n=0; n<count; n++)
                        {
                          SV *sv = ffi_pl_av_elem(av, n);
                          ffi_pl_perl_to_complex_float(sv, &((float*)ptr)[n*2]);
                        }
                        break;
                      case FFI_PL_TYPE_COMPLEX_DOUBLE:
                        ffi_pl_temp_alloc(ptr, count, double complex);
                        for(n=0; n<count; n++)
                        {
                          SV *sv = ffi_pl_av_elem(av, n);
                          ffi_pl_perl_to_complex_double(sv, &((double*)ptr)[n*2]);
                        }
                        break;
#endif
                      case FFI_PL_TYPE_STRING:
                        ffi_pl_temp_alloc(ptr, count, char *);
                        for(n=0; n<count; n++)
                        {
                          SV *sv = ffi_pl_av_elem(av, n);
                          sv = ffi_pl_sv_fetched(sv);
                          if(SvOK(sv))
                          {
                            char *str;
                            char *pv;
                            STRLEN len;
                            pv = SvPV(sv, len);
                            ffi_pl_temp_alloc(str, len+1, char);
                            memcpy(str, pv, len+1);
                            ((char**)ptr)[n] = str;
                          }
                          else
                          {
                            ((char**)ptr)[n] = NULL;
                          }
                        }
                        break;
                      default:
                        Newxz(ptr, count*(1 << ((type_code & FFI_PL_SIZE_MASK)-1)), char);
                        ffi_pl_heap_add_ptr(ptr);
                        warn("argument type not supported (%d)", i);
                        break;
                    }
                    elements = count;
                  }
                  else
                  {
                    is_bad = 1;
                  }
                }
                else
                {
                  if(is_pointer)
                  {
                    ptr = NULL;
                  }
                  else
                  {
                    is_bad = 1;
                  }
                }
                if(is_bad)
                {
                  if(is_pointer)
                  {
                    if(self->platypus_api >= 2)
                    {
                      warn("argument type not a reference to scalar or array (%d)", i);
                    }
                    else
                    {
                      warn("argument type not a reference to scalar (%d)", i);
                    }
                  }
                  else
                  {
                    warn("passing non array reference into ffi/platypus array argument type");
                    count = self->argument_types[i]->extra[0].array.element_count;
                    Newxz(ptr, count*(1 << ((type_code & FFI_PL_SIZE_MASK)-1)), char);
                    ffi_pl_heap_add_ptr(ptr);
                    elements = count;
                  }
                }
                ffi_pl_arguments_set_pointer(arguments, i, ptr);
                argument_elements[i] = elements;
              }
              break;

/*
 * ARGUMENT IN - OBJECT
 */

            case FFI_PL_SHAPE_OBJECT:
              {
                if(sv_isobject(arg) && sv_derived_from(arg, self->argument_types[i]->extra[0].object.class))
                {
                  SV *arg2 = SvRV(arg);
                  switch(type_code)
                  {
                    case FFI_PL_TYPE_UINT8 | FFI_PL_SHAPE_OBJECT:
                      ffi_pl_arguments_set_uint8(arguments, i, SvUV(arg2) );
                      break;
                    case FFI_PL_TYPE_SINT8 | FFI_PL_SHAPE_OBJECT:
                      ffi_pl_arguments_set_sint8(arguments, i, SvIV(arg2) );
                      break;
                    case FFI_PL_TYPE_UINT16 | FFI_PL_SHAPE_OBJECT:
                      ffi_pl_arguments_set_uint16(arguments, i, SvUV(arg2) );
                      break;
                    case FFI_PL_TYPE_SINT16 | FFI_PL_SHAPE_OBJECT:
                      ffi_pl_arguments_set_sint16(arguments, i, SvIV(arg2) );
                      break;
                    case FFI_PL_TYPE_UINT32 | FFI_PL_SHAPE_OBJECT:
                      ffi_pl_arguments_set_uint32(arguments, i, SvUV(arg2) );
                      break;
                    case FFI_PL_TYPE_SINT32 | FFI_PL_SHAPE_OBJECT:
                      ffi_pl_arguments_set_sint32(arguments, i, SvIV(arg2) );
                      break;
                    case FFI_PL_TYPE_UINT64 | FFI_PL_SHAPE_OBJECT:
                      ffi_pl_arguments_set_uint64(arguments, i, SvU64(arg2) );
                      break;
                    case FFI_PL_TYPE_SINT64 | FFI_PL_SHAPE_OBJECT:
                      ffi_pl_arguments_set_sint64(arguments, i, SvI64(arg2) );
                      break;
                    case FFI_PL_TYPE_OPAQUE | FFI_PL_SHAPE_OBJECT:
                      ffi_pl_arguments_set_pointer(arguments, i, SvOK(arg2) ? INT2PTR(void*, SvIV(arg2)) : NULL);
                      break;
                    default:
                      ffi_pl_croak("Object argument %d type not supported %d", i, type_code);
                  }
                }
                else
                {
                  ffi_pl_croak("Object argument %d must be an object of class %s", i, self->argument_types[i]->extra[0].object.class);
                }
              }
              break;

/*
 * ARGUMENT IN - UNSUPPORTED
 */

            default:
              warn("FFI::Platypus: argument %d type not supported (%04x)", i, type_code);
              break;
          }
      }

      if(custom_flag)
      {
        int max = self->argument_types[i]->extra[0].custom_perl.argument_count;
        for(n=0; n < max; n++)
        {
          i++;
          argument_pointers[i] = &arguments->slot[i];
        }
      }
    }

    /*
     * CALL
     */

#if 0
    fprintf(stderr, "# ===[%p]===\n", self->address);
    for(i=0; i < self->ffi_cif.nargs; i++)
    {
      fprintf(stderr, "# [%d] <%04x> %p %p",
        i,
        self->argument_types[i]->type_code,
        argument_pointers[i],
        &arguments->slot[i]
      );
      switch(self->argument_types[i]->type_code)
      {
        case FFI_PL_TYPE_LONG_DOUBLE:
          fprintf(stderr, " %Lg", *((long double*)argument_pointers[i]));
          break;
        case FFI_PL_TYPE_COMPLEX_FLOAT:
          fprintf(stderr, " %g + %g * i",
            crealf(*((float complex*)argument_pointers[i])),
            cimagf(*((float complex*)argument_pointers[i]))
          );
          break;
        case FFI_PL_TYPE_COMPLEX_DOUBLE:
          fprintf(stderr, " %g + %g * i",
            creal(*((double complex*)argument_pointers[i])),
            cimag(*((double complex*)argument_pointers[i]))
          );
          break;
        default:
          fprintf(stderr, "%016llx", ffi_pl_arguments_get_uint64(arguments, i));
          break;
      }
      fprintf(stderr, "\n");
    }
    fprintf(stderr, "# === ===\n");
    fflush(stderr);
#endif

    /*
     * If this call was made from inside a custom type handler, that
     * handler's arguments are reachable through current_argv.  Hide
     * them from anything the native function calls back into (such as
     * a closure) for the duration of the native call, and put them back
     * afterwards, also if an exception unwinds through here.  Ordinary
     * calls (current_argv == NULL) pay only for the test.
     */
    if(MY_CXT.current_argv != NULL)
    {
      ENTER;
      SAVEVPTR(MY_CXT.current_argv);
      MY_CXT.current_argv = NULL;
      FFI_PL_CALL(self, RESULT, ffi_pl_arguments_pointers(arguments));
      LEAVE;
    }
    else
    {
      FFI_PL_CALL(self, RESULT, ffi_pl_arguments_pointers(arguments));
    }

/*
 * ARGUMENT OUT
 */

    /*
     * Only some argument types need work after the native call (see
     * has_argument_out in Function.xs); skip the walk if none do.
     */
    if(self->has_argument_out)
    {
      for(i=self->ffi_cif.nargs-1,perl_arg_index--; i >= 0; i--, perl_arg_index--)
      {
        int type_code = self->argument_types[i]->type_code;

        switch(type_code)
        {

/*
 * ARGUMENT OUT - SCALAR TYPES
 */

          case FFI_PL_TYPE_CLOSURE:
            {
              arg = perl_arg_index < items ? ST(perl_arg_index) : &PL_sv_undef;
              if(SvROK(arg))
              {
                SvREFCNT_dec(arg);
                SvREFCNT_dec(SvRV(arg));
              }
            }
            break;

          default:
            switch(type_code & FFI_PL_SHAPE_MASK)
            {

/*
 * ARGUMENT OUT - POINTER & ARRAY TYPES
 *
 * Values are set with ffi_pl_sv_set_mg (or followed by SvSETMAGIC), which
 * runs set magic as an assignment would, so that STORE is called for a tied
 * array, a tied element or a tied scalar (gh#448).  STORE can run any
 * Perl code, which can change, resize or drop the array: it is held
 * until the call is done, and each element is fetched afresh.
 */

              case FFI_PL_SHAPE_POINTER:
              case FFI_PL_SHAPE_ARRAY:
                {
                  void *ptr = ffi_pl_arguments_get_pointer(arguments, i);
                  arg = perl_arg_index < items ? ST(perl_arg_index) : &PL_sv_undef;
                  if(ptr != NULL && SvOK(arg))
                  {
                    SV *arg2 = SvROK(arg) ? SvRV(arg) : &PL_sv_undef;
                    if(SvTYPE(arg2) == SVt_PVAV)
                    {
                      SSize_t count = 0;
                      AV *av = (AV*)arg2;
                      /*
                       * as above: replacing an element can run a destructor
                       * that drops the last reference to the array.  The
                       * array that was converted is already held, but the
                       * reference may now be to a different one.
                       */
                      if(arg2 != argument_arrays[i])
                        ffi_pl_hold_sv(arg2);
                      if((type_code & FFI_PL_SHAPE_MASK) == FFI_PL_SHAPE_ARRAY)
                      {
                        count = self->argument_types[i]->extra[0].array.element_count;
                      }
                      if(count == 0)
                      {
                        count = av_len(av)+1;
                      }
                      if(count > argument_elements[i])
                      {
                        count = argument_elements[i];
                      }
                      switch(type_code & (FFI_PL_BASE_MASK|FFI_PL_SIZE_MASK))
                      {
                        case FFI_PL_TYPE_UINT8:
                          for(n=0; n<count; n++)
                          {
                            ffi_pl_sv_set_mg(sv_setiv, ffi_pl_av_elem(av, n), ((uint8_t*)ptr)[n]); /* always fits, see sv_setuv */
                          }
                          break;
                        case FFI_PL_TYPE_SINT8:
                          for(n=0; n<count; n++)
                          {
                            ffi_pl_sv_set_mg(sv_setiv, ffi_pl_av_elem(av, n), ((int8_t*)ptr)[n]);
                          }
                          break;
                        case FFI_PL_TYPE_UINT16:
                          for(n=0; n<count; n++)
                          {
                            ffi_pl_sv_set_mg(sv_setiv, ffi_pl_av_elem(av, n), ((uint16_t*)ptr)[n]); /* always fits, see sv_setuv */
                          }
                          break;
                        case FFI_PL_TYPE_SINT16:
                          for(n=0; n<count; n++)
                          {
                            ffi_pl_sv_set_mg(sv_setiv, ffi_pl_av_elem(av, n), ((int16_t*)ptr)[n]);
                          }
                          break;
                        case FFI_PL_TYPE_UINT32:
                          for(n=0; n<count; n++)
                          {
#if IVSIZE >= 8
                            ffi_pl_sv_set_mg(sv_setiv, ffi_pl_av_elem(av, n), ((uint32_t*)ptr)[n]); /* always fits, see sv_setuv */
#else
                            ffi_pl_sv_set_mg(sv_setuv, ffi_pl_av_elem(av, n), ((uint32_t*)ptr)[n]);
#endif
                          }
                          break;
                        case FFI_PL_TYPE_SINT32:
                          for(n=0; n<count; n++)
                          {
                            ffi_pl_sv_set_mg(sv_setiv, ffi_pl_av_elem(av, n), ((int32_t*)ptr)[n]);
                          }
                          break;
                        case FFI_PL_TYPE_UINT64:
                          for(n=0; n<count; n++)
                          {
                            ffi_pl_sv_setu64_mg(ffi_pl_av_elem(av, n), ((uint64_t*)ptr)[n]);
                          }
                          break;
                        case FFI_PL_TYPE_SINT64:
                          for(n=0; n<count; n++)
                          {
                            ffi_pl_sv_seti64_mg(ffi_pl_av_elem(av, n), ((int64_t*)ptr)[n]);
                          }
                          break;
                        case FFI_PL_TYPE_FLOAT:
                          for(n=0; n<count; n++)
                          {
                            ffi_pl_sv_set_mg(sv_setnv, ffi_pl_av_elem(av, n), ((float*)ptr)[n]);
                          }
                          break;
                        case FFI_PL_TYPE_OPAQUE:
                        case FFI_PL_TYPE_STRING:
                          for(n=0; n<count; n++)
                          {
                            if( ((void**)ptr)[n] == NULL)
                            {
                              /*
                               * set to undef rather than replaced with
                               * &PL_sv_undef, which is read-only, and
                               * which a tied array cannot store (gh#448)
                               */
                              ffi_pl_sv_set_mg(sv_setsv, ffi_pl_av_elem(av, n), &PL_sv_undef);
                            }
                            /*
                             * for an array, or (with api 2) an array
                             * reference passed as a pointer (gh#448)
                             */
                            else if((type_code & (FFI_PL_BASE_MASK|FFI_PL_SIZE_MASK)) == FFI_PL_TYPE_OPAQUE)
                            {
                              ffi_pl_sv_set_mg(sv_setiv, ffi_pl_av_elem(av, n), PTR2IV( ((void**)ptr)[n]) );
                            }
                            else
                            {
                              ffi_pl_sv_set_mg(sv_setpv, ffi_pl_av_elem(av, n), ((char**)ptr)[n] );
                            }
                          }
                          break;
                        case FFI_PL_TYPE_DOUBLE:
                          for(n=0; n<count; n++)
                          {
                            ffi_pl_sv_set_mg(sv_setnv, ffi_pl_av_elem(av, n), ((double*)ptr)[n]);
                          }
                          break;
#ifdef FFI_PL_PROBE_LONGDOUBLE
                        case FFI_PL_TYPE_LONG_DOUBLE:
                          for(n=0; n<count; n++)
                          {
                            SV *sv;
                            sv = ffi_pl_av_elem(av, n);
                            ffi_pl_long_double_to_perl(sv, &((long double*)ptr)[n]);
                            SvSETMAGIC(sv);
                          }
                          break;
#endif
#ifdef FFI_PL_PROBE_COMPLEX
                        case FFI_PL_TYPE_COMPLEX_DOUBLE:
                          for(n=0; n<count; n++)
                          {
                            SV *sv;
                            sv = ffi_pl_av_elem(av, n);
                            ffi_pl_complex_double_to_perl(sv, &((double*)ptr)[n*2]);
                            SvSETMAGIC(sv);
                          }
                          break;
                        case FFI_PL_TYPE_COMPLEX_FLOAT:
                          for(n=0; n<count; n++)
                          {
                            SV *sv;
                            sv = ffi_pl_av_elem(av, n);
                            ffi_pl_complex_float_to_perl(sv, &((float*)ptr)[n*2]);
                            SvSETMAGIC(sv);
                          }
                          break;
#endif
                      }
                    }
                    else if(SvTYPE(arg2) < SVt_PVAV && !SvREADONLY(arg2) && argument_elements[i] >= 1)
                    {
                      switch(type_code & (FFI_PL_BASE_MASK|FFI_PL_SIZE_MASK))
                      {
                        case FFI_PL_TYPE_UINT8:
                          ffi_pl_sv_set_mg(sv_setuv, arg2, *((uint8_t*)ptr));
                          break;
                        case FFI_PL_TYPE_SINT8:
                          ffi_pl_sv_set_mg(sv_setiv, arg2, *((int8_t*)ptr));
                          break;
                        case FFI_PL_TYPE_UINT16:
                          ffi_pl_sv_set_mg(sv_setuv, arg2, *((uint16_t*)ptr));
                          break;
                        case FFI_PL_TYPE_SINT16:
                          ffi_pl_sv_set_mg(sv_setiv, arg2, *((int16_t*)ptr));
                          break;
                        case FFI_PL_TYPE_UINT32:
                          ffi_pl_sv_set_mg(sv_setuv, arg2, *((uint32_t*)ptr));
                          break;
                        case FFI_PL_TYPE_SINT32:
                          ffi_pl_sv_set_mg(sv_setiv, arg2, *((int32_t*)ptr));
                          break;
                        case FFI_PL_TYPE_UINT64:
                          ffi_pl_sv_setu64_mg(arg2, *((uint64_t*)ptr));
                          break;
                        case FFI_PL_TYPE_SINT64:
                          ffi_pl_sv_seti64_mg(arg2, *((int64_t*)ptr));
                          break;
                        case FFI_PL_TYPE_FLOAT:
                          ffi_pl_sv_set_mg(sv_setnv, arg2, *((float*)ptr));
                          break;
                        case FFI_PL_TYPE_OPAQUE:
                          if( *((void**)ptr) == NULL)
                            ffi_pl_sv_set_mg(sv_setsv, arg2, &PL_sv_undef);
                          else
                            ffi_pl_sv_set_mg(sv_setiv, arg2, PTR2IV(*((void**)ptr)));
                          break;
                        case FFI_PL_TYPE_DOUBLE:
                          ffi_pl_sv_set_mg(sv_setnv, arg2, *((double*)ptr));
                          break;
#ifdef FFI_PL_PROBE_LONGDOUBLE
                        case FFI_PL_TYPE_LONG_DOUBLE:
                          ffi_pl_long_double_to_perl(arg2,(long double*)ptr);
                          SvSETMAGIC(arg2);
                          break;
#endif
#ifdef FFI_PL_PROBE_COMPLEX
                        case FFI_PL_TYPE_COMPLEX_FLOAT:
                          ffi_pl_complex_float_to_perl(arg2, (float *)ptr);
                          SvSETMAGIC(arg2);
                          break;
                        case FFI_PL_TYPE_COMPLEX_DOUBLE:
                          ffi_pl_complex_double_to_perl(arg2, (double *)ptr);
                          SvSETMAGIC(arg2);
                          break;
#endif
                        case FFI_PL_TYPE_STRING:
                          {
                            char **pv = ptr;
                            if(*pv == NULL)
                            {
                              ffi_pl_sv_set_mg(sv_setsv, arg2, &PL_sv_undef);
                            }
                            else
                            {
                              ffi_pl_sv_set_mg(sv_setpv, arg2, *pv);
                            }
                          }
                          break;
                      }
                    }
                  }
                }
                break;

/*
 * ARGUMENT OUT - CUSTOM TYPE
 */

              case FFI_PL_SHAPE_CUSTOM_PERL:
                {
                  /* FIXME: need to fill out argument_types for skipping */
                  i -= self->argument_types[i]->extra[0].custom_perl.argument_count;
                  {
                    SV *coderef = self->argument_types[i]->extra[0].custom_perl.perl_to_native_post;
                    if(coderef != NULL)
                    {
                      arg = perl_arg_index < items ? ST(perl_arg_index) : &PL_sv_undef;
                      ffi_pl_custom_perl_cb(coderef, arg, i, &MY_CXT.current_argv, arguments);
                    }
                  }
                }
                break;

              default:
                break;
            }
        }
      }
    }

    /* free the values held for custom argument types (see above) */
    if(custom_keepers != NULL)
      av_clear(custom_keepers);

    {

      int type_code = self->return_type->type_code;

      /*
       * Free the temporary heap buffers now unless the return value is
       * read through a pointer, which could point into one of them (as
       * when a function returns the string, or a part of the array, it
       * was passed), or is given to Perl code that may look at the
       * arguments.  Then they are freed only once the return value has
       * been converted.
       */
      if((type_code & FFI_PL_SHAPE_MASK) != FFI_PL_SHAPE_CUSTOM_PERL
      && (type_code & FFI_PL_SHAPE_MASK) != FFI_PL_SHAPE_POINTER
      && (type_code & FFI_PL_SHAPE_MASK) != FFI_PL_SHAPE_ARRAY
      &&  type_code != FFI_PL_TYPE_RECORD_VALUE
      &&  type_code != FFI_PL_TYPE_RECORD
      &&  type_code != FFI_PL_TYPE_STRING)
        ffi_pl_heap_free();

/*
 * RETURN VALUE
 */

      switch(type_code)
      {

/*
 * RETURN VALUE - TYPE SCALAR
 */


#if ! FFI_PL_CALL_NO_RECORD_VALUE
        case FFI_PL_TYPE_RECORD_VALUE:
          {
            SV *value, *ref;
            value = newSV(0);
            sv_setpvn(value, result_ptr, self->return_type->extra[0].record.size);
            ref = ST(0) = sv_2mortal(newRV_noinc(value));
            sv_bless(ref, gv_stashpv(self->return_type->extra[0].record.class, GV_ADD));
            ffi_pl_heap_free();
            XSRETURN(1);
          }
          break;
        case FFI_PL_TYPE_RECORD_VALUE | FFI_PL_SHAPE_CUSTOM_PERL:
          {
            SV *value, *ref;
            value = newSV(0);
            sv_setpvn(value, result_ptr, self->return_type->extra[0].record.size);
            ref = sv_2mortal(newRV_noinc(value));
            sv_bless(ref, gv_stashpv(self->return_type->extra[0].record.class, GV_ADD));

            ST(0) = ffi_pl_custom_perl(
              self->return_type->extra[0].custom_perl.native_to_perl,
              ref,
              -1,
              &MY_CXT.current_argv, arguments
            );

            ffi_pl_heap_free();
            XSRETURN(1);
          }
          break;
#endif
#if ! FFI_PL_CALL_RET_NO_NORMAL
        case FFI_PL_TYPE_VOID:
          XSRETURN_EMPTY;
          break;
        case FFI_PL_TYPE_UINT8:
#if defined FFI_PL_PROBE_BIGENDIAN
          FFI_PL_XSRETURN_TARG_UV(result.uint8_array[3]);
#elif defined FFI_PL_PROBE_BIGENDIAN64
          FFI_PL_XSRETURN_TARG_UV(result.uint8_array[7]);
#else
          FFI_PL_XSRETURN_TARG_UV(result.uint8);
#endif
          break;
        case FFI_PL_TYPE_SINT8:
#if defined FFI_PL_PROBE_BIGENDIAN
          FFI_PL_XSRETURN_TARG_IV(result.sint8_array[3]);
#elif defined FFI_PL_PROBE_BIGENDIAN64
          FFI_PL_XSRETURN_TARG_IV(result.sint8_array[7]);
#else
          FFI_PL_XSRETURN_TARG_IV(result.sint8);
#endif
          break;
        case FFI_PL_TYPE_UINT16:
#if defined FFI_PL_PROBE_BIGENDIAN
          FFI_PL_XSRETURN_TARG_UV(result.uint16_array[1]);
#elif defined FFI_PL_PROBE_BIGENDIAN64
          FFI_PL_XSRETURN_TARG_UV(result.uint16_array[3]);
#else
          FFI_PL_XSRETURN_TARG_UV(result.uint16);
#endif
          break;
        case FFI_PL_TYPE_SINT16:
#if defined FFI_PL_PROBE_BIGENDIAN
          FFI_PL_XSRETURN_TARG_IV(result.sint16_array[1]);
#elif defined FFI_PL_PROBE_BIGENDIAN64
          FFI_PL_XSRETURN_TARG_IV(result.sint16_array[3]);
#else
          FFI_PL_XSRETURN_TARG_IV(result.sint16);
#endif
          break;
        case FFI_PL_TYPE_UINT32:
#if defined FFI_PL_PROBE_BIGENDIAN64
          FFI_PL_XSRETURN_TARG_UV(result.uint32_array[1]);
#else
          FFI_PL_XSRETURN_TARG_UV(result.uint32);
#endif
          break;
        case FFI_PL_TYPE_SINT32:
#if defined FFI_PL_PROBE_BIGENDIAN64
          FFI_PL_XSRETURN_TARG_IV(result.sint32_array[1]);
#else
          FFI_PL_XSRETURN_TARG_IV(result.sint32);
#endif
          break;
        case FFI_PL_TYPE_UINT64:
#ifdef HAVE_IV_IS_64
          FFI_PL_XSRETURN_TARG_UV(result.uint64);
#else
          XSRETURN_U64(result.uint64);
#endif
          break;
        case FFI_PL_TYPE_SINT64:
#ifdef HAVE_IV_IS_64
          FFI_PL_XSRETURN_TARG_IV(result.sint64);
#else
          XSRETURN_I64(result.sint64);
#endif
          break;
        case FFI_PL_TYPE_FLOAT:
          FFI_PL_XSRETURN_TARG_NV(result.xfloat);
          break;
        case FFI_PL_TYPE_DOUBLE:
          FFI_PL_XSRETURN_TARG_NV(result.xdouble);
          break;
        case FFI_PL_TYPE_OPAQUE:
        case FFI_PL_TYPE_STRING:
          if(result.pointer == NULL)
          {
            ffi_pl_heap_free();
            if(self->platypus_api >= 2)
            {
              XSRETURN_UNDEF;
            }
            else
            {
              XSRETURN_EMPTY;
            }
          }
          else
          {
            /*
             * Unlike the numeric types, these return a new mortal SV rather
             * than the target SV.  When the result is returned out of an
             * enclosing Perl sub (as in most bindings), a mortal can be
             * passed on as it is, but the target has to be copied, string
             * buffer included.  Using the target was faster only when the
             * result was assigned directly, and slower through a sub (by
             * up to 20% for strings), so it was not worth it (gh#430).
             */
            switch(type_code)
            {
              case FFI_PL_TYPE_OPAQUE:
                XSRETURN_IV(PTR2IV(result.pointer));
                break;
              case FFI_PL_TYPE_STRING:
                ST(0) = sv_2mortal(newSVpv(result.pointer, 0));
                ffi_pl_heap_free();
                XSRETURN(1);
                break;
            }
          }
          break;
#ifdef FFI_PL_PROBE_LONGDOUBLE
        case FFI_PL_TYPE_LONG_DOUBLE:
        {
#if !(defined(USE_LONG_DOUBLE) && defined(HAS_LONG_DOUBLE))
          if(MY_CXT.loaded_math_longdouble == 1)
          {
            SV *sv;
            long double *ptr;
            Newx(ptr, 1, long double);
            *ptr = result.longdouble;
            sv = sv_newmortal();
            sv_setref_pv(sv, "Math::LongDouble", (void*)ptr);
            ST(0) = sv;
            XSRETURN(1);
          }
          else
          {
#endif
            XSRETURN_NV((NV) result.longdouble);
#if !(defined(USE_LONG_DOUBLE) && defined(HAS_LONG_DOUBLE))
          }
#endif
        }
#endif
#ifdef FFI_PL_PROBE_COMPLEX
        case FFI_PL_TYPE_COMPLEX_FLOAT:
          {
            SV *c[2];
            AV *av;

            c[0] = sv_2mortal(newSVnv( ((float*)&result.complex_float)[0]) );
            c[1] = sv_2mortal(newSVnv( ((float*)&result.complex_float)[1]) );
            av = av_make(2,c);
            ST(0) = sv_2mortal(newRV_noinc((SV*) av));
            XSRETURN(1);
          }
          break;
        case FFI_PL_TYPE_COMPLEX_DOUBLE:
          {
            SV *c[2];
            AV *av;

            c[0] = sv_2mortal(newSVnv( ((double*)&result.complex_double)[0]) );
            c[1] = sv_2mortal(newSVnv( ((double*)&result.complex_double)[1]) );
            av = av_make(2,c);
            ST(0) = sv_2mortal(newRV_noinc((SV*) av));
            XSRETURN(1);
          }
          break;
#endif
        case FFI_PL_TYPE_RECORD:
        case FFI_PL_TYPE_RECORD | FFI_PL_SHAPE_CUSTOM_PERL:
          if(result.pointer == NULL)
          {
            if((type_code & FFI_PL_SHAPE_MASK) == FFI_PL_SHAPE_CUSTOM_PERL)
            {
              ST(0) = ffi_pl_custom_perl(
                self->return_type->extra[0].custom_perl.native_to_perl,
                &PL_sv_undef,
                -1,
                &MY_CXT.current_argv, arguments
              );

              ffi_pl_heap_free();
              XSRETURN(1);
            }
            ffi_pl_heap_free();
            if(self->platypus_api >= 2)
            {
              XSRETURN_UNDEF;
            }
            else
            {
              XSRETURN_EMPTY;
            }
          }
          else
          {
            SV *ref;
            SV *value = newSV(0);
            sv_setpvn(value, result.pointer, self->return_type->extra[0].record.size);
            if(self->return_type->extra[0].record.class != NULL)
            {
              ref = sv_2mortal(newRV_noinc(value));
              sv_bless(ref, gv_stashpv(self->return_type->extra[0].record.class, GV_ADD));
            }
            else
            {
              ref = sv_2mortal(value);
            }

            if((type_code & FFI_PL_SHAPE_MASK) == FFI_PL_SHAPE_CUSTOM_PERL)
            {
              ST(0) = ffi_pl_custom_perl(
                self->return_type->extra[0].custom_perl.native_to_perl,
                ref,
                -1,
                &MY_CXT.current_argv, arguments
              );

            }
            else
            {
              ST(0) = ref;
            }

            ffi_pl_heap_free();
            XSRETURN(1);
          }
          break;
        case FFI_PL_SHAPE_OBJECT | FFI_PL_TYPE_OPAQUE:
          if(result.pointer == NULL)
          {
            if(self->platypus_api >= 2)
            {
              XSRETURN_UNDEF;
            }
            else
            {
              XSRETURN_EMPTY;
            }
          }
          else
          {
            SV *ref;
            SV *value = newSV(0);
            sv_setiv(value, PTR2IV(((void*)result.pointer)));
            ref = ST(0) = sv_2mortal(newRV_noinc(value));
            sv_bless(ref, gv_stashpv(self->return_type->extra[0].object.class, GV_ADD));
            XSRETURN(1);
          }
          break;
        default:

          switch(type_code & FFI_PL_SHAPE_MASK)
          {

/*
 * RETURN VALUE - TYPE POINTER
 */

            case FFI_PL_SHAPE_POINTER:
              if(result.pointer == NULL)
              {
                ffi_pl_heap_free();
                if(self->platypus_api >= 2)
                {
                  XSRETURN_UNDEF;
                }
                else
                {
                  XSRETURN_EMPTY;
                }
              }
              else
              {
                SV *value;
                switch(type_code)
                {
                  case FFI_PL_TYPE_UINT8 | FFI_PL_SHAPE_POINTER:
                    value = newSV(0);
                    sv_setuv(value, *((uint8_t*) result.pointer));
                    break;
                  case FFI_PL_TYPE_SINT8 | FFI_PL_SHAPE_POINTER:
                    value = newSV(0);
                    sv_setiv(value, *((int8_t*) result.pointer));
                    break;
                  case FFI_PL_TYPE_UINT16 | FFI_PL_SHAPE_POINTER:
                    value = newSV(0);
                    sv_setuv(value, *((uint16_t*) result.pointer));
                    break;
                  case FFI_PL_TYPE_SINT16 | FFI_PL_SHAPE_POINTER:
                    value = newSV(0);
                    sv_setiv(value, *((int16_t*) result.pointer));
                    break;
                  case FFI_PL_TYPE_UINT32 | FFI_PL_SHAPE_POINTER:
                    value = newSV(0);
                    sv_setuv(value, *((uint32_t*) result.pointer));
                    break;
                  case FFI_PL_TYPE_SINT32 | FFI_PL_SHAPE_POINTER:
                    value = newSV(0);
                    sv_setiv(value, *((int32_t*) result.pointer));
                    break;
                  case FFI_PL_TYPE_UINT64 | FFI_PL_SHAPE_POINTER:
                    value = newSV(0);
                    sv_setu64(value, *((uint64_t*) result.pointer));
                    break;
                  case FFI_PL_TYPE_SINT64 | FFI_PL_SHAPE_POINTER:
                    value = newSV(0);
                    sv_seti64(value, *((int64_t*) result.pointer));
                    break;
                  case FFI_PL_TYPE_FLOAT | FFI_PL_SHAPE_POINTER:
                    value = newSV(0);
                    sv_setnv(value, *((float*) result.pointer));
                    break;
                  case FFI_PL_TYPE_DOUBLE | FFI_PL_SHAPE_POINTER:
                    value = newSV(0);
                    sv_setnv(value, *((double*) result.pointer));
                    break;
                  case FFI_PL_TYPE_OPAQUE | FFI_PL_SHAPE_POINTER:
                    if( *((void**)result.pointer) == NULL )
                      value = &PL_sv_undef;
                    else
                    {
                      value = newSV(0);
                      sv_setiv(value, PTR2IV(*((void**)result.pointer)));
                    }
                    break;
#ifdef FFI_PL_PROBE_LONGDOUBLE
                  case FFI_PL_TYPE_LONG_DOUBLE | FFI_PL_SHAPE_POINTER:
                    value = newSV(0);
                    ffi_pl_long_double_to_perl(value, (long double*)result.pointer);
                    break;
#endif
#ifdef FFI_PL_PROBE_COMPLEX
                  case FFI_PL_TYPE_COMPLEX_FLOAT | FFI_PL_SHAPE_POINTER:
                    {
                      SV *c[2];
                      AV *av;
                      c[0] = sv_2mortal(newSVnv( ((float*)result.pointer)[0] ));
                      c[1] = sv_2mortal(newSVnv( ((float*)result.pointer)[1] ));
                      av = av_make(2, c);
                      value = newRV_noinc((SV*)av);
                    }
                    break;
                  case FFI_PL_TYPE_COMPLEX_DOUBLE | FFI_PL_SHAPE_POINTER:
                    {
                      SV *c[2];
                      AV *av;
                      c[0] = sv_2mortal(newSVnv( ((double*)result.pointer)[0] ));
                      c[1] = sv_2mortal(newSVnv( ((double*)result.pointer)[1] ));
                      av = av_make(2, c);
                      value = newRV_noinc((SV*)av);
                    }
                    break;
#endif
                  case FFI_PL_TYPE_STRING | FFI_PL_SHAPE_POINTER:
                    value = newSV(0);
                    if( *((void**)result.pointer) == NULL )
                      value = &PL_sv_undef;
                    else
                      sv_setpv(value, (char*) result.pointer);
                    break;
                  default:
                    ffi_pl_heap_free();
                    warn("return type not supported");
                    XSRETURN_EMPTY;
                }
                ST(0) = sv_2mortal(newRV_noinc(value));
                ffi_pl_heap_free();
                XSRETURN(1);
              }
              break;

/*
 * RETURN VALUE - TYPE ARRAY
 */

            case FFI_PL_SHAPE_ARRAY:
              if(result.pointer == NULL)
              {
                ffi_pl_heap_free();
                if(self->platypus_api >= 2)
                {
                  XSRETURN_UNDEF;
                }
                else
                {
                  XSRETURN_EMPTY;
                }
              }
              else
              {
                int count = self->return_type->extra[0].array.element_count;
                if(count == 0 && type_code & FFI_PL_TYPE_OPAQUE)
                {
                  while(((void**)result.pointer)[count] != NULL)
                    count++;
                }
                AV *av;
                SV *rv;
                /*
                 * Build the array in place, already owned by a mortal
                 * reference, so that if anything throws while the elements
                 * are converted the partial array is freed with the rest
                 * of the scope; there is no temporary buffer to leak.
                 */
                av = newAV();
                rv = sv_2mortal(newRV_noinc((SV*)av));
                if(count > 0)
                  av_extend(av, count-1);
                switch(type_code)
                {
                  case FFI_PL_TYPE_UINT8 | FFI_PL_SHAPE_ARRAY:
                    for(i=0; i<count; i++)
                    {
                      av_store(av, i, newSVuv( ((uint8_t*)result.pointer)[i] ));
                    }
                    break;
                  case FFI_PL_TYPE_SINT8 | FFI_PL_SHAPE_ARRAY:
                    for(i=0; i<count; i++)
                    {
                      av_store(av, i, newSViv( ((int8_t*)result.pointer)[i] ));
                    }
                    break;
                  case FFI_PL_TYPE_UINT16 | FFI_PL_SHAPE_ARRAY:
                    for(i=0; i<count; i++)
                    {
                      av_store(av, i, newSVuv( ((uint16_t*)result.pointer)[i] ));
                    }
                    break;
                  case FFI_PL_TYPE_SINT16 | FFI_PL_SHAPE_ARRAY:
                    for(i=0; i<count; i++)
                    {
                      av_store(av, i, newSViv( ((int16_t*)result.pointer)[i] ));
                    }
                    break;
                  case FFI_PL_TYPE_UINT32 | FFI_PL_SHAPE_ARRAY:
                    for(i=0; i<count; i++)
                    {
                      av_store(av, i, newSVuv( ((uint32_t*)result.pointer)[i] ));
                    }
                    break;
                  case FFI_PL_TYPE_SINT32 | FFI_PL_SHAPE_ARRAY:
                    for(i=0; i<count; i++)
                    {
                      av_store(av, i, newSViv( ((int32_t*)result.pointer)[i] ));
                    }
                    break;
                  case FFI_PL_TYPE_UINT64 | FFI_PL_SHAPE_ARRAY:
                    for(i=0; i<count; i++)
                    {
                      av_store(av, i, newSVu64( ((uint64_t*)result.pointer)[i] ));
                    }
                    break;
                  case FFI_PL_TYPE_SINT64 | FFI_PL_SHAPE_ARRAY:
                    for(i=0; i<count; i++)
                    {
                      av_store(av, i, newSVi64( ((int64_t*)result.pointer)[i] ));
                    }
                    break;
                  case FFI_PL_TYPE_FLOAT | FFI_PL_SHAPE_ARRAY:
                    for(i=0; i<count; i++)
                    {
                      av_store(av, i, newSVnv( ((float*)result.pointer)[i] ));
                    }
                    break;
                  case FFI_PL_TYPE_DOUBLE | FFI_PL_SHAPE_ARRAY:
                    for(i=0; i<count; i++)
                    {
                      av_store(av, i, newSVnv( ((double*)result.pointer)[i] ));
                    }
                    break;
                  case FFI_PL_TYPE_STRING | FFI_PL_SHAPE_ARRAY:
                  case FFI_PL_TYPE_OPAQUE | FFI_PL_SHAPE_ARRAY:
                    for(i=0; i<count; i++)
                    {
                      if( ((void**)result.pointer)[i] == NULL)
                      {
                        av_store(av, i, newSV(0));
                      }
                      else
                      {
                        switch(type_code) {
                          case FFI_PL_TYPE_STRING | FFI_PL_SHAPE_ARRAY:
                            av_store(av, i, newSVpv( ((char**)result.pointer)[i], 0 ));
                            break;
                          case FFI_PL_TYPE_OPAQUE | FFI_PL_SHAPE_ARRAY:
                            av_store(av, i, newSViv( PTR2IV( ((void**)result.pointer)[i] )));
                            break;
                        }
                      }
                    }
                    break;
#ifdef FFI_PL_PROBE_LONGDOUBLE
                  case FFI_PL_TYPE_LONG_DOUBLE | FFI_PL_SHAPE_ARRAY:
                    for(i=0; i<count; i++)
                    {
                      SV *value = newSV(0);
                      av_store(av, i, value);
                      ffi_pl_long_double_to_perl(value, &((long double*)result.pointer)[i]);
                    }
                    break;
#endif
#ifdef FFI_PL_PROBE_COMPLEX
                  case FFI_PL_TYPE_COMPLEX_FLOAT | FFI_PL_SHAPE_ARRAY:
                    for(i=0; i<count; i++)
                    {
                      SV *c[2];
                      c[0] = sv_2mortal(newSVnv(((float*)result.pointer)[i*2]));
                      c[1] = sv_2mortal(newSVnv(((float*)result.pointer)[i*2+1]));
                      av_store(av, i, newRV_noinc((SV*)av_make(2, c)));
                    }
                    break;
                  case FFI_PL_TYPE_COMPLEX_DOUBLE | FFI_PL_SHAPE_ARRAY:
                    for(i=0; i<count; i++)
                    {
                      SV *c[2];
                      c[0] = sv_2mortal(newSVnv(((double*)result.pointer)[i*2]));
                      c[1] = sv_2mortal(newSVnv(((double*)result.pointer)[i*2+1]));
                      av_store(av, i, newRV_noinc((SV*)av_make(2, c)));
                    }
                    break;
#endif
                  default:
                    ffi_pl_heap_free();
                    warn("return type not supported");
                    XSRETURN_EMPTY;
                }
                ST(0) = rv;
                ffi_pl_heap_free();
                XSRETURN(1);
              }
              break;

/*
 * RETURN VALUE - CUSTOM PERL
 */

            case FFI_PL_SHAPE_CUSTOM_PERL:
              {
                SV *ret_in=NULL, *ret_out;
                switch(type_code)
                {
                  /* TODO: FFI_PL_BASE_VOID, FFI_PL_BASE_COMPLEX, FFI_PL_BASE_STRING, FFI_PL_BASE_CLOSURE, FFI_PL_BASE_RECORD */
                  case FFI_PL_TYPE_UINT8 | FFI_PL_SHAPE_CUSTOM_PERL:
#if defined FFI_PL_PROBE_BIGENDIAN
                    ret_in = newSVuv(result.uint8_array[3]);
#elif defined FFI_PL_PROBE_BIGENDIAN64
                    ret_in = newSVuv(result.uint8_array[7]);
#else
                    ret_in = newSVuv(result.uint8);
#endif
                    break;
                  case FFI_PL_TYPE_SINT8 | FFI_PL_SHAPE_CUSTOM_PERL:
#if defined FFI_PL_PROBE_BIGENDIAN
                    ret_in = newSViv(result.sint8_array[3]);
#elif defined FFI_PL_PROBE_BIGENDIAN64
                    ret_in = newSViv(result.sint8_array[7]);
#else
                    ret_in = newSViv(result.sint8);
#endif
                    break;
                  case FFI_PL_TYPE_UINT16 | FFI_PL_SHAPE_CUSTOM_PERL:
#if defined FFI_PL_PROBE_BIGENDIAN
                    ret_in = newSVuv(result.uint16_array[1]);
#elif defined FFI_PL_PROBE_BIGENDIAN64
                    ret_in = newSVuv(result.uint16_array[3]);
#else
                    ret_in = newSVuv(result.uint16);
#endif
                    break;
                  case FFI_PL_TYPE_SINT16 | FFI_PL_SHAPE_CUSTOM_PERL:
#if defined FFI_PL_PROBE_BIGENDIAN
                    ret_in = newSViv(result.sint16_array[1]);
#elif defined FFI_PL_PROBE_BIGENDIAN64
                    ret_in = newSViv(result.sint16_array[3]);
#else
                    ret_in = newSViv(result.sint16);
#endif
                    break;
                  case FFI_PL_TYPE_UINT32 | FFI_PL_SHAPE_CUSTOM_PERL:
#if defined FFI_PL_PROBE_BIGENDIAN64
                    ret_in = newSVuv(result.uint32_array[1]);
#else
                    ret_in = newSVuv(result.uint32);
#endif
                    break;
                  case FFI_PL_TYPE_SINT32 | FFI_PL_SHAPE_CUSTOM_PERL:
#if defined FFI_PL_PROBE_BIGENDIAN64
                    ret_in = newSViv(result.sint32_array[1]);
#else
                    ret_in = newSViv(result.sint32);
#endif
                    break;
                  case FFI_PL_TYPE_UINT64 | FFI_PL_SHAPE_CUSTOM_PERL:
                    ret_in = newSVu64(result.uint64);
                    break;
                  case FFI_PL_TYPE_SINT64 | FFI_PL_SHAPE_CUSTOM_PERL:
                    ret_in = newSVi64(result.sint64);
                    break;
                  case FFI_PL_TYPE_FLOAT | FFI_PL_SHAPE_CUSTOM_PERL:
                    ret_in = newSVnv(result.xfloat);
                    break;
                  case FFI_PL_TYPE_DOUBLE | FFI_PL_SHAPE_CUSTOM_PERL:
                    ret_in = newSVnv(result.xdouble);
                    break;
                  case FFI_PL_TYPE_OPAQUE | FFI_PL_SHAPE_CUSTOM_PERL:
                    if(result.pointer != NULL)
                      ret_in = newSViv(PTR2IV(result.pointer));
                    break;
                  default:
                    ffi_pl_heap_free();
                    warn("return type not supported");
                    XSRETURN_EMPTY;
                }

                ret_out = ffi_pl_custom_perl(
                  self->return_type->extra[0].custom_perl.native_to_perl,
                  ret_in != NULL ? ret_in : &PL_sv_undef,
                  -1,
                  &MY_CXT.current_argv, arguments
                );

                ffi_pl_heap_free();

                if(ret_in != NULL)
                {
                  SvREFCNT_dec(ret_in);
                }

                if(ret_out == NULL)
                {
                  if(self->platypus_api >= 2)
                  {
                    XSRETURN_UNDEF;
                  }
                  else
                  {
                    XSRETURN_EMPTY;
                  }
                }
                else
                {
                  ST(0) = sv_2mortal(ret_out);
                  XSRETURN(1);
                }

              }
              break;

            case FFI_PL_SHAPE_OBJECT:
              {
                SV *ref;
                SV *value = newSV(0);
                switch(type_code)
                {
                  case FFI_PL_TYPE_SINT8 | FFI_PL_SHAPE_OBJECT:
#if defined FFI_PL_PROBE_BIGENDIAN
                    sv_setiv(value, result.sint8_array[3]);
#elif defined FFI_PL_PROBE_BIGENDIAN64
                    sv_setiv(value, result.sint8_array[7]);
#else
                    sv_setiv(value, result.sint8);
#endif
                    break;
                  case FFI_PL_TYPE_UINT8 | FFI_PL_SHAPE_OBJECT:
#if defined FFI_PL_PROBE_BIGENDIAN
                    sv_setuv(value, result.uint8_array[3]);
#elif defined FFI_PL_PROBE_BIGENDIAN64
                    sv_setuv(value, result.uint8_array[7]);
#else
                    sv_setuv(value, result.uint8);
#endif
                    break;
                  case FFI_PL_TYPE_SINT16 | FFI_PL_SHAPE_OBJECT:
#if defined FFI_PL_PROBE_BIGENDIAN
                    sv_setiv(value, result.sint16_array[1]);
#elif defined FFI_PL_PROBE_BIGENDIAN64
                    sv_setiv(value, result.sint16_array[3]);
#else
                    sv_setiv(value, result.sint16);
#endif
                    break;
                  case FFI_PL_TYPE_UINT16 | FFI_PL_SHAPE_OBJECT:
#if defined FFI_PL_PROBE_BIGENDIAN
                    sv_setiv(value, result.uint16_array[1]);
#elif defined FFI_PL_PROBE_BIGENDIAN64
                    sv_setuv(value, result.uint16_array[3]);
#else
                    sv_setuv(value, result.uint16);
#endif
                    break;
                  case FFI_PL_TYPE_SINT32 | FFI_PL_SHAPE_OBJECT:
#if defined FFI_PL_PROBE_BIGENDIAN64
                    sv_setiv(value, result.sint32_array[1]);
#else
                    sv_setiv(value, result.sint32);
#endif
                    break;
                  case FFI_PL_TYPE_UINT32 | FFI_PL_SHAPE_OBJECT:
#if defined FFI_PL_PROBE_BIGENDIAN64
                    sv_setuv(value, result.uint32_array[1]);
#else
                    sv_setuv(value, result.uint32);
#endif
                    break;
                  case FFI_PL_TYPE_SINT64 | FFI_PL_SHAPE_OBJECT:
                    sv_seti64(value, result.sint64);
                    break;
                  case FFI_PL_TYPE_UINT64 | FFI_PL_SHAPE_OBJECT:
                    sv_setu64(value, result.uint64);
                    break;
                  default:
                    break;
                }
                ref = ST(0) = sv_2mortal(newRV_noinc(value));
                sv_bless(ref, gv_stashpv(self->return_type->extra[0].object.class, GV_ADD));
                XSRETURN(1);
              }
              break;

            default:
              warn("return type not supported");
              XSRETURN_EMPTY;
              break;
          }
#endif
      }
    }

    warn("return type not supported");
    XSRETURN_EMPTY;

#undef EXTRA_ARGS
#undef FFI_PL_CALL_NO_RECORD_VALUE
#undef FFI_PL_CALL_RET_NO_NORMAL
#undef RESULT
