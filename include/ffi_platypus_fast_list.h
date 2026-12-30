/*
 * The signatures that have a specialized XSUB, see ffi_platypus_fast.h.
 *
 * There is no include guard: whoever includes this defines FAST0 to FAST4,
 * according to what is needed for each signature, and undefines them again
 * afterwards.  The number is how many arguments there are, and the first
 * type is the return type.  t/ffi/fast_call.c includes this too, so every
 * signature here is tested by t/ffi_platypus_fast_call.t.
 *
 * The types that can be used are sint32, uint32, uint64, double,
 * opaque and string, and void for the return type only.
 *
 * Each one costs about 1 KB, so this is not every combination.  These are
 * the 30 that were the most common in a survey of the bindings on CPAN
 * (gh#421), most common first, and then two that ZMQ::FFI calls for every
 * message.
 */

FAST1(sint32, opaque)
FAST1(opaque, opaque)
FAST1(void,   opaque)
FAST1(string, opaque)
FAST0(void)
FAST2(sint32, opaque, string)
FAST2(sint32, opaque, opaque)
FAST0(sint32)
FAST1(sint32, sint32)
FAST1(uint64, opaque)
FAST0(string)
FAST2(void,   opaque, opaque)
FAST2(void,   opaque, string)
FAST2(opaque, opaque, opaque)
FAST2(sint32, opaque, sint32)
FAST0(opaque)
FAST2(opaque, opaque, string)
FAST2(opaque, opaque, uint64)
FAST1(opaque, string)
FAST1(sint32, string)
FAST1(uint32, opaque)
FAST2(opaque, opaque, sint32)
FAST1(string, sint32)
FAST3(sint32, opaque, string, string)
FAST2(void,   opaque, sint32)
FAST3(sint32, opaque, opaque, opaque)
FAST1(void,   sint32)
FAST1(double, double)
FAST0(uint32)
FAST2(sint32, opaque, uint32)

FAST4(sint32, opaque, string, uint64, sint32)
FAST3(sint32, opaque, opaque, sint32)
