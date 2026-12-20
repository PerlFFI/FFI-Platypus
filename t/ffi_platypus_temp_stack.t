use Test2::V0 -no_srand => 1;
use lib 't/lib';
use Test::TempStack;
use Cwd qw( abs_path );
use FFI::Platypus;
use FFI::Platypus::Internal;
use FFI::Platypus::TypeParser;
use FFI::CheckLib;

# Temporary buffers whose size depends on the arguments (native arrays
# and copies of strings) go in a per call stack scratch area while it
# has room, and on the heap otherwise.  These tests check that the data
# is right on both sides of the limit, and, where the budget is not
# zero, which side of it each buffer ends up on (as worked out by
# Test::TempStack's temp_heap_count).

my $libtest = find_lib lib => 'test', symbol => 'f0', libpath => abs_path('t/ffi');

my $budget = temp_stack_budget();
note "temp stack budget: $budget";

sub live { (FFI::Platypus::Internal::_heap_live())[0] }

my $ffi = FFI::Platypus->new( api => 2, lib => [$libtest] );

# heap allocations in use, relative to before the call, when the last
# argument is converted
my $in_use;
my $base;

foreach my $type (qw( size_t int ))
{
  $ffi->custom_type( "probe_${type}_t" => {
    native_type    => $type,
    perl_to_native => sub { $in_use = live() - $base; $_[0] },
  });
}

# check the number of heap allocations seen by the probe, when the
# budget is not zero (when it is, everything is on the heap, and without
# alloca there are other heap allocations as well)
sub heap_count_is
{
  my($buffers, $name) = @_;
  return unless $budget;
  my $ctx = context();
  my $ok = is $in_use, temp_heap_count(@$buffers), $name;
  $ctx->release;
  $ok;
}

sub probed (&)
{
  my($code) = @_;
  undef $in_use;
  $base = live();
  my $ret = $code->();
  is live(), $base, 'nothing leaked';
  $ret;
}

my $sint32_size = $ffi->sizeof('sint32');
my $ptr_size    = $ffi->sizeof('opaque');

# the most sint32 that fit in the budget, but at least a few
my $fit = int($budget / $sint32_size);
$fit = 4 if $fit < 4;

subtest 'array sizes around the budget' => sub {
  my $sum = $ffi->function( sint32_sum2 => [ 'sint32[]', 'probe_size_t_t' ] => 'sint32' );

  foreach my $n (0, 1, 2, $fit-1, $fit, $fit+1, $fit*2+3)
  {
    my @list = map { $_ % 7 } 1..$n;
    my $expected = 0;
    $expected += $_ for @list;
    is probed { $sum->call(\@list, $n) }, $expected, "sum of $n";
    heap_count_is [ [ $n, $sint32_size ] ], "heap allocations for $n elements";
  }
};

subtest 'budget is cumulative over the call' => sub {
  my $cmp = $ffi->function( memcmp4 => [ 'uint8[]', 'size_t', 'uint8[]', 'probe_size_t_t' ] => 'int' );

  my @tests = ( [ 1, 1 ], [ $fit, $fit ], [ $fit*2, $fit*2 ] );
  push @tests, [ int($budget/2), int($budget/2) ], [ int($budget/2)+1, int($budget/2)+1 ], [ $budget, 1 ], [ $budget+1, 1 ]
    if $budget;

  foreach my $test (@tests)
  {
    my($n1, $n2) = @$test;
    my @a = map { $_ % 251 } 1..$n1;
    my @b = map { $_ % 251 } 1..$n2;
    my $is_same = $n1 == $n2 ? 0 : 1;
    is probed { $cmp->call(\@a, $n1, \@b, $n2) }, $is_same, "compare $n1 and $n2 bytes";
    heap_count_is [ [ $n1, 1 ], [ $n2, 1 ] ], "heap allocations for $n1 and $n2 bytes";
  }
};

subtest 'alignment padding counts against the budget' => sub {
  skip_all 'needs a budget of at least 64 bytes' unless $budget >= 64;

  # three sint32 take 12 bytes, so the table of three string pointers
  # after them has to start at 16 (on a 64 bit platform) or 12, and the
  # string copies come after that.  The copies are sized so that they
  # would just fit if the padding were not counted.
  my $f = $ffi->function( temp_stack_nested => [ 'sint32[]', 'sint32', 'string[]', 'probe_int_t', 'opaque' ] => 'sint32' );
  my $ints  = 3 * $sint32_size;
  my $table = int(($ints + $ptr_size - 1) / $ptr_size) * $ptr_size;
  my $pad   = $table - $ints;
  my $room  = $budget - $table - 3 * $ptr_size;   # left for the copies

  foreach my $over (0, 1)
  {
    # the copies (with their NULs) need $room + $over bytes
    my $last = 'z' x ($room + $over - 4 - 1);
    my @strings = ('a', 'b', $last);
    my $expected = 1 + 2 + 3 + 1 + 1 + length($last);
    is probed { $f->call([1,2,3], 3, \@strings, 0, undef) }, $expected, "copies need room + $over bytes";
    my @buffers = ( [ 3, $sint32_size ], [ 3, $ptr_size ], map { [ length($_)+1, 1 ] } @strings );
    heap_count_is \@buffers, "heap allocations for copies needing room + $over bytes";
    is temp_heap_count(@buffers), $over, 'last copy is on the heap only when it does not fit'
      if $pad;
  }
};

subtest 'fixed size arrays' => sub {
  my $sum = $ffi->function( sint32_sum => [ 'sint32[10]' ] => 'sint32' );
  my $inc = $ffi->function( sint32_array_inc => [ 'sint32[10]' ] => 'void' );
  is $sum->call([1..10]), 55, 'sum';
  my @list = (1..10);
  $inc->call(\@list);
  is \@list, [2..11], 'write back';
};

subtest 'array passed to a pointer argument' => sub {
  my $sum = $ffi->function( sint32_sum2 => [ 'sint32*', 'size_t' ] => 'sint32' );
  foreach my $n (1, $fit, $fit+1)
  {
    is $sum->call([ (2) x $n ], $n), 2*$n, "sum of $n";
  }
};

subtest 'strings' => sub {
  my $get_ptr   = $ffi->function( string_pointer_pointer_get => [ 'string*' ] => 'string' );
  # returns the first element itself (get_string_from_array copies it to a small buffer)
  my $get_first = $ffi->function( string_pointer_pointer_get => [ 'string[]' ] => 'string' );
  my $get_array = $ffi->function( get_string_from_array => [ 'string[]', 'int' ] => 'string' );

  my @sizes = (0, 1, 100);
  push @sizes, $budget-1, $budget, $budget+1 if $budget;
  # these were once copied to the stack however big they were
  push @sizes, 32*1024*1024;

  foreach my $size (@sizes)
  {
    my $str = 'x' x $size;
    is length($get_ptr->call(\$str)), $size, "string* of $size bytes";
    is length($get_first->call([ $str, 'a', 'b' ])), $size, "string[] element of $size bytes";
  }

  # many strings, so that the later ones go on the heap
  my @list = map { "string $_" } 1..($fit+10);
  is $get_array->call(\@list, $_), "string ".($_+1), "string[] element $_ of many"
    for 0, $fit, $fit+9;

  # many tiny copies use up the scratch area by their size and
  # alignment, not by the number of them
  my $probed = $ffi->function( get_string_from_array => [ 'string[]', 'probe_int_t' ] => 'string' );
  foreach my $n (10, $budget, $budget*2+5)
  {
    next unless $n;
    my @empty = ('') x $n;
    is probed { $probed->call(\@empty, $n-1) }, '', "$n empty strings";
    heap_count_is [ [ $n, $ptr_size ], ([ 1, 1 ]) x $n ], "heap allocations for $n empty strings";
    my @short = map { "s$_" } 1..$n;
    is probed { $probed->call(\@short, $n-1) }, "s$n", "$n short strings";
    heap_count_is [ [ $n, $ptr_size ], map { [ length($_)+1, 1 ] } @short ], "heap allocations for $n short strings";
  }
};

subtest 'return value read from an argument buffer' => sub {
  # memcpy returns its first argument, which is one of our buffers, and
  # string_pointer_pointer_get returns the first element of the array
  # it is given, so they must still be there when the return value is
  # converted.  Each return type frees the temporary buffers on its own
  # path, so each is tried with buffers on the stack and on the heap,
  # both attached and not.
  my $libc = FFI::Platypus->new( api => 2, lib => [undef] );

  foreach my $how ('call', 'attach')
  {
    my $make = sub {
      my($ffi, @sig) = @_;
      my $f = $ffi->function(@sig);
      $how eq 'call' ? sub { $f->call(@_) } : $f->sub_ref;
    };

    foreach my $n (2, $fit, $fit+1, $fit*4)
    {
      my @src = map { $_ * 3 } 1..$n;
      my $bytes = $n * $sint32_size;

      my $array = $make->($libc, memcpy => [ 'sint32[]', 'sint32[]', 'size_t' ] => "sint32[$n]" );
      is probed { $array->([ (0) x $n ], \@src, $bytes) }, \@src, "$how: sint32[$n] return";

      my $pointer = $make->($libc, memcpy => [ 'sint32[]', 'sint32[]', 'size_t' ] => 'sint32*' );
      is probed { $pointer->([ (0) x $n ], \@src, $bytes) }, \$src[0], "$how: sint32* return, array of $n";

      my $record = $make->($libc, memcpy => [ 'sint32[]', 'sint32[]', 'size_t' ] => 'record(8)*' );
      is probed { $record->([ (0) x $n ], \@src, $bytes) }, pack('l2', @src[0,1]), "$how: record(8)* return, array of $n";
    }

    my $first = $make->($ffi, string_pointer_pointer_get => [ 'string[]' ] => 'string' );
    foreach my $size (1, $fit*4)
    {
      my @list = map { chr(ord('a') + $_ % 26) x $size } 0..9;
      is probed { $first->(\@list) }, $list[0], "$how: string of $size from an array of 10";
    }

    my $from_ptr = $make->($ffi, string_pointer_pointer_get => [ 'string*' ] => 'string' );
    foreach my $size (1, $budget+1)
    {
      my $str = 'y' x $size;
      is probed { $from_ptr->(\$str) }, $str, "$how: string of $size from string*";
    }
  }
};

subtest 'long double arrays' => sub {
  skip_all 'test requires support for long double'
    unless FFI::Platypus::TypeParser->have_type('longdouble');

  my $f = $ffi->function( longdouble_array_test => [ 'longdouble[]', 'int' ] => 'int' );
  foreach my $n (3, int($budget/16), int($budget/16)+1, 100)
  {
    next if $n < 1;
    my @list = (100, (0) x ($n-1));
    is $f->call(\@list, $n), 1, "sum of $n";
    my @expected = 1..$n;
    is scalar(@list), $n, 'size';
    ok !(grep { $list[$_] != $expected[$_] } 0..$n-1), 'written back';
  }
};

subtest 'complex arrays' => sub {
  skip_all 'test requires support for complex'
    unless FFI::Platypus::TypeParser->have_type('complex_double');

  my $f = $ffi->function( complex_double_array_get => [ 'complex_double[]', 'int' ] => 'complex_double' );
  foreach my $n (2, int($budget/16), int($budget/16)+1, 100)
  {
    next if $n < 2;
    my @list = map { [ $_, -$_ ] } 1..$n;
    my $c = $f->call(\@list, $n-1);
    is [ $c->[0], $c->[1] ], [ $n, -$n ], "last of $n";
  }
};

subtest 'arrays stay live across nested calls from closures' => sub {
  # temp_stack_nested calls back into Perl while its arrays are in use,
  # and checks them when the callback returns.  The callback calls it
  # again, one level down, with arrays of its own, so that every level
  # has live arrays at the same time.
  my $depth = 20;

  foreach my $how ('call', 'attach')
  {
    foreach my $n (1, int($fit/4) || 1, $fit+1)
    {
      my $f = $ffi->function( temp_stack_nested => [ 'sint32[]', 'sint32', 'string[]', 'sint32', '(sint32)->sint32' ] => 'sint32' );
      my $nested = $how eq 'call' ? sub { $f->call(@_) } : $f->sub_ref;

      # the total for a level includes all of the levels below it
      my %expected;
      my $total = 0;
      foreach my $d (0..$depth)
      {
        $total += $d * 1000 + $_ for 1..$n;
        $total += length("level $d string $_") for 1..$n;
        $expected{$d} = $total;
      }

      my $closure;
      my $level = sub {
        my($d) = @_;
        my @list    = map { $d * 1000 + $_ } 1..$n;
        my @strings = map { "level $d string $_" } 1..$n;
        $nested->(\@list, $n, \@strings, $d, $closure);
      };
      $closure = $ffi->closure($level);

      is $level->($depth), $expected{$depth}, "$how: $depth levels of $n elements";
      undef $closure;
    }
  }
};

done_testing;
