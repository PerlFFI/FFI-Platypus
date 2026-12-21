use Test2::V0 -no_srand => 1;
use Cwd qw( abs_path );
use FFI::Platypus;
use FFI::Platypus::ShareConfig;
use FFI::CheckLib;
use Scalar::Util qw( weaken );

# Where libffi speeds them up, functions are called through a reusable
# libffi call plan, made when the function is created.  The experimental
# FFI_PLATYPUS_DEBUG_NO_CALL_PLAN turns them off, so that the two can be
# compared.  Functions with and without a plan should give the same
# results.

my $libtest = find_lib lib => 'test', symbol => 'f0', libpath => abs_path('t/ffi');
my $ffi = FFI::Platypus->new( api => 2, lib => [$libtest] );

my $probe = FFI::Platypus::ShareConfig->get('probe');
my $built = $probe->{callplan} ? 1 : 0;
my $off = $ENV{FFI_PLATYPUS_DEBUG_NO_CALL_PLAN} ? 1 : 0;
note "built with call plans: $built";
note "built with ffi_call_plan_size: @{[ $probe->{callplan_size} ? 1 : 0 ]}";
note "call plans turned off: $off";

# a function created with plans turned off
sub without_plan
{
  local $ENV{FFI_PLATYPUS_DEBUG_NO_CALL_PLAN} = 1;
  $ffi->function(@_);
}

# CI sets this for the builds that are meant to have plans, so that they
# fail if plans are not found, rather than quietly test only ffi_call
if($ENV{FFI_PLATYPUS_TEST_REQUIRE_CALL_PLAN})
{
  ok $built, 'built with call plans, as FFI_PLATYPUS_TEST_REQUIRE_CALL_PLAN requires';
}

subtest 'plan or not' => sub {
  my $f = $ffi->function( sint32_add => [ 'sint32', 'sint32' ] => 'sint32' );
  is $f->_has_call_plan, !$built ? -1 : $off ? 0 : 1, 'function made normally';

  my $g = without_plan( sint32_add => [ 'sint32', 'sint32' ] => 'sint32' );
  is $g->_has_call_plan, $built ? 0 : -1, 'no plan with FFI_PLATYPUS_DEBUG_NO_CALL_PLAN';
  is $f->_has_call_plan, !$built ? -1 : $off ? 0 : 1, 'other functions keep theirs';
};

subtest 'plan size' => sub {
  my $f = $ffi->function( sint32_add => [ 'sint32', 'sint32' ] => 'sint32' );
  my $g = without_plan( sint32_add => [ 'sint32', 'sint32' ] => 'sint32' );
  if($built && $probe->{callplan_size})
  {
    if($off)
    {
      is $f->_call_plan_size, 0, 'no plan';
    }
    else
    {
      cmp_ok $f->_call_plan_size, '>', 0, 'plan size';
    }
    is $g->_call_plan_size, 0, 'no plan';
  }
  else
  {
    is $f->_call_plan_size, undef, 'size not known';
    is $g->_call_plan_size, undef, 'size not known';
  }
};

# each is: name, argument types, return type, arguments, expected result
my @cases = (
  [ sint32_add  => [ 'sint32', 'sint32' ] => 'sint32', [ -7, 3 ], -4 ],
  [ uint8_add   => [ 'uint8', 'uint8' ]   => 'uint8',  [ 200, 100 ], 44 ],
  [ sint8_add   => [ 'sint8', 'sint8' ]   => 'sint8',  [ -100, -20 ], -120 ],
  [ sint64_add  => [ 'sint64', 'sint64' ] => 'sint64', [ -5, 3 ], -2 ],
  [ uint64_add  => [ 'uint64', 'uint64' ] => 'uint64', [ 1, 2 ], 3 ],
  [ float_add   => [ 'float', 'float' ]   => 'float',  [ 1.5, 0.25 ], 1.75 ],
  [ double_add  => [ 'double', 'double' ] => 'double', [ 1.5, -0.25 ], 1.25 ],
  [ my_atoi     => [ 'string' ]           => 'int',    [ '42' ], 42 ],
  [ pointer_is_null => [ 'opaque' ]       => 'int',    [ undef ], 1 ],
  [ pointer_is_null => [ 'opaque' ]       => 'int',    [ 1234 ], 0 ],
  [ call_plan_mixed => [ qw( sint8 double uint16 float sint64 double sint32 sint32 sint32 sint32 sint32 ) ] => 'double',
                       [ -1, 0.5, 2, 0.25, 4, 8, 16, 32, 64, 128, 256 ], 509.75 ],
  [ call_plan_many  => [ ('sint64') x 10, qw( sint32 uint8 sint16 uint32 ) ] => 'sint64',
                       [ 1..10, -11, 255, -13, 4294967295 ], 55 - 11 + 255 - 13 + 4294967295 ],
  [ sint32_sum  => [ 'sint32[10]' ]       => 'sint32', [ [1..10] ], 55 ],
  [ sint32_sum2 => [ 'sint32*', 'size_t' ] => 'sint32', [ [1..20], 20 ], 210 ],
  [ double_sum2 => [ 'double*', 'size_t' ] => 'double', [ [ map { $_ / 2 } 1..10 ], 10 ], 27.5 ],
);

foreach my $how ('call', 'attach')
{
  subtest $how => sub {
    foreach my $case (@cases)
    {
      my($name, $args, $ret, $values, $expected) = @$case;
      my @f = ($ffi->function($name => $args => $ret), without_plan($name => $args => $ret));
      my @r = $how eq 'call'
        ? map { $_->call(@$values) } @f
        : map { $_->sub_ref->(@$values) } @f;
      is $r[0], $expected, "$name";
      is $r[1], $expected, "$name without a plan";
    }
  };
}

subtest 'many array elements' => sub {
  my $sum = $ffi->function( sint64_sum2 => [ 'sint64*', 'size_t' ] => 'sint64' );
  is $sum->call([ map { -$_ } 1..30 ], 30), -465, 'array of 30';
};

subtest 'variadic' => sub {
  skip_all 'test requires variadic function support'
    unless eval { $ffi->function('variadic_return_arg' => ['int'] => ['int'] => 'int') };
  foreach my $n (1..9)
  {
    my @types = ('int') x 9;
    my $f = $ffi->function( variadic_return_arg => [ 'int' ] => \@types => 'int' );
    my $g = without_plan( variadic_return_arg => [ 'int' ] => \@types => 'int' );
    is $f->call($n, map { $_ * 10 } 1..9), $n * 10, "argument $n";
    is $g->call($n, map { $_ * 10 } 1..9), $n * 10, "argument $n without a plan";
  }
};

subtest 'record passed by value' => sub {
  # libffi has no fast path for structs passed by value, so the plan
  # falls back to ffi_call
  skip_all 'test requires record passed by value support'
    unless $probe->{recordvalue};
  {
    package
      Foo;
    use FFI::Platypus::Record;
    record_layout_1( 'string(16)' => 'name', 'sint32' => 'value' );
  }
  my $f = $ffi->function( foo_value_get_value => [ 'record(Foo)' ] => 'sint32' );
  my $g = without_plan( foo_value_get_value => [ 'record(Foo)' ] => 'sint32' );
  my $foo = Foo->new( name => 'hello', value => 47 );
  is $f->call($foo), 47, 'value';
  is $g->call($foo), 47, 'value without a plan';
};

subtest 'closure' => sub {
  my $set  = $ffi->function( closure_set_closure2 => [ '(int)->int' ] => 'void' );
  my $call = $ffi->function( closure_call_closure2 => [ 'int' ] => 'int' );
  my $inner = $ffi->function( sint32_add => [ 'sint32', 'sint32' ] => 'sint32' );
  my $closure = $ffi->closure(sub { $inner->call($_[0], 100) });
  $set->call($closure);
  is $call->call(5), 105, 'nested call through a plan from a closure';
  $set->call(undef);
};

subtest 'free' => sub {
  # functions and their plans are freed (ASan also checks for leaks and
  # double frees); call only, as attach and sub_ref keep the function
  my @kept;
  for my $n (1..1000)
  {
    my($weak_ffi, $weak_f);
    {
      my $ffi = FFI::Platypus->new( api => 2, lib => [$libtest] );
      my $f = $ffi->function( sint32_add => [ 'sint32', 'sint32' ] => 'sint32' );
      push @kept, "$n: wrong result" unless $f->call($n, 2) == $n + 2;
      weaken($weak_ffi = $ffi);
      weaken($weak_f = $f);
    }
    push @kept, "$n: function" if defined $weak_f;
    push @kept, "$n: platypus" if defined $weak_ffi;
  }
  is \@kept, [], 'all freed';
};

done_testing;
