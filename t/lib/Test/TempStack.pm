package Test::TempStack;

use strict;
use warnings;
use Exporter qw( import );
use FFI::Platypus;
use FFI::Platypus::Internal;

our @EXPORT = qw( temp_stack_budget temp_heap_count );

# The temporary buffers that depend on the arguments of a call (arrays
# and copies of strings) are put in a per call stack scratch area of
# this many bytes while it has room, and on the heap otherwise.  It is
# zero when they always go on the heap.

sub temp_stack_budget
{
  return FFI::Platypus::Internal::_temp_stack_budget();
}

# Given the buffers one call allocates, in order, as [ count, element
# size ] pairs, return how many of them go on the heap.  This follows
# ffi_pl_temp_alloc in include/ffi_platypus.h: each buffer is aligned to
# its element size rounded down to a power of two, at most 16, and the
# alignment padding uses up the budget too.  Empty buffers always go on
# the heap.

sub temp_heap_count
{
  my(@buffers) = @_;
  my $budget = temp_stack_budget();
  my $used = 0;
  my $heap = 0;
  foreach my $buffer (@buffers)
  {
    my($count, $size) = @$buffer;
    my $align = $size >= 16 ? 16 : $size >= 8 ? 8 : $size >= 4 ? 4 : $size >= 2 ? 2 : 1;
    my $offset = int(($used + $align - 1) / $align) * $align;
    if($count > 0 && $offset < $budget && $count * $size <= $budget - $offset)
    {
      $used = $offset + $count * $size;
    }
    else
    {
      $heap++;
    }
  }
  return $heap;
}

1;
