use Test2::V0 -no_srand => 1;
use Cwd qw( abs_path );
use FFI::Platypus;
use FFI::Platypus::Internal;
use FFI::Platypus::TypeParser;
use FFI::CheckLib;

# Temporary buffers whose size depends on the arguments (native arrays
# and copies of strings) go on the stack until the call's stack budget
# is used up, and on the heap otherwise.  These tests check that the
# data is right on both sides of the limit, and, where the budget is
# not zero, which side of it each buffer ends up on.

my $libtest = find_lib lib => 'test', symbol => 'f0', libpath => abs_path('t/ffi');

my $budget = FFI::Platypus::Internal::_temp_stack_budget();
note "temp stack budget: $budget";

sub live { (FFI::Platypus::Internal::_heap_live())[0] }

my $ffi = FFI::Platypus->new( api => 2, lib => [$libtest] );

# heap allocations in use, relative to before the call, when the last
# argument is converted
my $in_use;
my $base;

$ffi->custom_type( probe_t => {
  native_type    => 'size_t',
  perl_to_native => sub { $in_use = live() - $base; $_[0] },
});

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
  my $sum = $ffi->function( sint32_sum2 => [ 'sint32[]', 'probe_t' ] => 'sint32' );

  foreach my $n (0, 1, 2, $fit-1, $fit, $fit+1, $fit*2+3)
  {
    my @list = map { $_ % 7 } 1..$n;
    my $expected = 0;
    $expected += $_ for @list;
    is probed { $sum->call(\@list, $n) }, $expected, "sum of $n";

    if($budget)
    {
      my $bytes = $n * $sint32_size;
      my $heap = ($n == 0 || $bytes > $budget) ? 1 : 0;
      is $in_use, $heap, "heap allocations for $n elements ($bytes bytes)";
    }
  }
};

subtest 'budget is cumulative over the call' => sub {
  my $cmp = $ffi->function( memcmp4 => [ 'uint8[]', 'size_t', 'uint8[]', 'probe_t' ] => 'int' );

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

    if($budget)
    {
      my $left = $budget;
      my $heap = 0;
      foreach my $n ($n1, $n2)
      {
        if($n <= $left) { $left -= $n } else { $heap++ }
      }
      is $in_use, $heap, "heap allocations for $n1 and $n2 bytes";
    }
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
};

subtest 'return value read from an argument buffer' => sub {
  # memcpy returns its first argument, which is one of our buffers,
  # so they must still be there when the return value is converted
  my $libc = FFI::Platypus->new( api => 2, lib => [undef] );
  foreach my $n (1, $fit, $fit+1, $fit*4)
  {
    my $copy = $libc->function( memcpy => [ 'sint32[]', 'sint32[]', 'size_t' ] => "sint32[$n]" );
    my @src = map { $_ * 3 } 1..$n;
    is probed { $copy->call([ (0) x $n ], \@src, $n * $sint32_size) }, \@src, "array of $n";
  }

  my $first = $ffi->function( string_pointer_pointer_get => [ 'string[]' ] => 'string' );
  foreach my $size (1, $fit*4)
  {
    my @list = map { chr(ord('a') + $_ % 26) x $size } 0..9;
    is probed { $first->call(\@list) }, $list[0], "string of $size from an array of 10";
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

subtest 'nested calls from closures' => sub {
  my $sum  = $ffi->function( sint32_sum2 => [ 'sint32[]', 'size_t' ] => 'sint32' );
  my $set  = $ffi->function( sint32_set_closure => [ '(sint32)->sint32' ] => 'void' );
  my $call = $ffi->function( sint32_call_closure => [ 'sint32' ] => 'sint32' );

  my @list = (1) x $fit;
  my $closure = $ffi->closure(sub {
    my($depth) = @_;
    my $here = $sum->call(\@list, scalar @list);
    $depth > 0 ? $here + $call->call($depth-1) : $here;
  });
  $set->call($closure);

  is $call->call(50), 51*$fit, 'every level has its own arrays';
  $set->call(undef);
};

done_testing;
