package FFI::Platypus::Type::PointerSizeBuffer;

use strict;
use warnings;
use 5.008004;
use FFI::Platypus;
use FFI::Platypus::API qw(
  arguments_get_pointer
  arguments_get_uint32
  arguments_get_uint64
  arguments_set_pointer
  arguments_set_uint32
  arguments_set_uint64
);
use FFI::Platypus::Buffer qw( scalar_to_buffer );
use FFI::Platypus::Buffer qw( buffer_to_scalar );

# ABSTRACT: Convert string scalar to a buffer as a pointer / size_t combination
# VERSION

=head1 SYNOPSIS

In your C code:

 void
 function_with_buffer(void *pointer, size_t size)
 {
   ...
 }

In your Platypus::FFI code:

 use FFI::Platypus 2.00;
 
 my $ffi = FFI::Platypus->new( api => 2 );
 $ffi->load_custom_type('::PointerSizeBuffer' => 'buffer');
 
 $ffi->attach(function_with_buffer => ['buffer'] => 'void');
 my $string = "content of buffer";
 function_with_buffer($string);

=head1 DESCRIPTION

A common pattern in C code is to pass in a region of memory as a buffer,
consisting of a pointer and a size of the memory region.  In Perl,
string scalars also point to a contiguous series of bytes that has a
size, so when interfacing with C libraries it is handy to be able to
pass in a string scalar as a pointer / size buffer pair.

=cut

my $size_t_size = FFI::Platypus->new( api => 2 )->sizeof('size_t');

*arguments_set_size_t
  = $size_t_size == 4
  ? \&arguments_set_uint32
  : \&arguments_set_uint64;

*arguments_get_size_t
  = $size_t_size == 4
  ? \&arguments_get_uint32
  : \&arguments_get_uint64;

# undef is passed as NULL, with a size of zero.  It is not given to
# scalar_to_buffer, as on older perls (before 5.12) taking the length of
# undef warns.

sub perl_to_native
{
  my($pointer, $size) = defined $_[0] ? scalar_to_buffer($_[0]) : (0, 0);
  arguments_set_pointer $_[1], $pointer;
  arguments_set_size_t($_[1]+1, $size);
}

# Pointers come back from FFI::Platypus::API as signed integers, and
# from scalar_to_buffer as unsigned ones, so where IVs are 32 bits the
# same address can be negative in one and positive in the other.
# Compare them as the native, unsigned, pointer sized bytes instead.

sub _same_pointer
{
  my($p1, $p2) = @_;
  my $incantation = FFI::Platypus::Buffer::_incantation();
  return pack($incantation, $p1) eq pack($incantation, $p2);
}

# The pointer and size are read back from the call's own arguments,
# rather than kept between the two handlers, so that nothing is left
# behind for a later call to pick up if this one dies before it gets
# here, or if calls are nested.
#
# The native function wrote to the scalar's own buffer.  If the scalar
# no longer has that buffer (because it was passed for more than one
# argument and the handler for another one has already assigned to it,
# for example), the pointer may have been freed, and the scalar already
# has its new value, so it is left alone.  For a plain scalar this means
# that only its current buffer is read.  Getting the scalar's buffer and
# size can run magic, though (a tied FETCH, for example), which could
# change the buffer again, so this cannot be guaranteed for magical
# scalars; see CAVEATS.
#
# A NULL pointer (from undef, or a missing argument) has nothing to copy
# back, and the scalar may be read-only.

sub perl_to_native_post
{
  my $pointer = arguments_get_pointer $_[1];
  return unless $pointer;
  return unless defined $_[0];
  my $size = arguments_get_size_t($_[1]+1);
  my($current_pointer, $current_size) = scalar_to_buffer($_[0]);
  return unless $current_pointer
             && _same_pointer($current_pointer, $pointer)
             && $current_size == $size;
  $_[0] = buffer_to_scalar($pointer, $size);
}

sub ffi_custom_type_api_1
{
  {
    native_type         => 'opaque',
    perl_to_native      => \&perl_to_native,
    perl_to_native_post => \&perl_to_native_post,
    argument_count      => 2,
  }
}

1;

=head1 CAVEATS

The scalar should be a plain string scalar.  Its buffer and size are
looked up both before and after the call, and for a magical scalar
(a tied one, for example) that may run its magic, which can give it a
different buffer, so magical scalars are not supported.

[version 2.17]

An undefined scalar is passed as a C<NULL> pointer with a size of zero,
and is left unchanged by the call.

=head1 SEE ALSO

=over 4

=item L<FFI::Platypus>

Main Platypus documentation.

=item L<FFI::Platypus::Type>

Platypus types documentation.

=back

=cut
