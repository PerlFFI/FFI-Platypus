use Test2::V0 -no_srand => 1;
use Cwd qw( abs_path );
use FFI::Platypus;
use FFI::Platypus::API;
use FFI::CheckLib;

# After the native call Platypus walks the arguments again to write back
# pointers and arrays, release closures, run custom type post handlers
# and release custom type keepers.  Functions whose arguments need none
# of that skip the walk, so check that each kind of argument still gets
# its post-call work, alone and mixed with plain scalars, and that plain
# scalar functions still work.

my $libtest = find_lib lib => 'test', symbol => 'f0', libpath => abs_path('t/ffi');
my $ffi = FFI::Platypus->new( api => 2, lib => [$libtest] );

my $post_count = 0;
$ffi->custom_type( post_t => {
  native_type         => 'sint32',
  perl_to_native      => sub { $_[0] },
  perl_to_native_post => sub { $post_count++ },
});

# the value returned by perl_to_native is kept alive until after the
# call, and must be released afterwards
my $destroyed = 0;
{
  package Keeper;
  use overload
    '0+'     => sub { ${$_[0]} },
    'bool'   => sub { !!${$_[0]} },
    fallback => 1;
  sub DESTROY { $destroyed++ }
}
$ffi->custom_type( keeper_t => {
  native_type    => 'sint32',
  perl_to_native => sub { my $value = $_[0]; bless \$value, 'Keeper' },
});

# one Perl argument fills two native arguments; the post handler records
# the Perl value, the starting native argument index and both native values
my @pair_post;
$ffi->custom_type( pair_t => {
  native_type    => 'sint32',
  argument_count => 2,
  perl_to_native => sub {
    my($value, $i) = @_;
    arguments_set_sint32($i, $value);
    arguments_set_sint32($i+1, $value * 10);
    return;
  },
  perl_to_native_post => sub {
    my($value, $i) = @_;
    push @pair_post, [ $value, $i, arguments_get_sint32($i), arguments_get_sint32($i+1) ];
  },
});

my %f = (
  add          => $ffi->function( sint32_add       => [ 'sint32', 'sint32' ]   => 'sint32' ),
  inc          => $ffi->function( sint32_inc       => [ 'sint32*', 'sint32' ]  => 'sint32*' ),
  array_inc    => $ffi->function( sint32_array_inc => [ 'sint32[10]' ]         => 'void' ),
  set_closure  => $ffi->function( sint32_set_closure  => [ '(sint32)->sint32' ] => 'void' ),
  call_closure => $ffi->function( sint32_call_closure => [ 'sint32' ]           => 'sint32' ),
  add_post     => $ffi->function( sint32_add       => [ 'sint32', 'post_t' ]   => 'sint32' ),
  add_keeper   => $ffi->function( sint32_add       => [ 'keeper_t', 'sint32' ] => 'sint32' ),
  add_pair     => $ffi->function( sint32_add       => [ 'pair_t' ]             => 'sint32' ),
);

my %attached = map { $_ => $f{$_}->sub_ref } keys %f;

foreach my $how ('call', 'attach')
{
  subtest $how => sub {

    my %c = map {
      my $name = $_;
      $name => $how eq 'call'
        ? sub { $f{$name}->call(@_) }
        : $attached{$name}
    } keys %f;

    subtest 'scalars only' => sub {
      is $c{add}->(1, 2), 3, 'both arguments';
      is $c{add}->(1), 1, 'omitted argument is undef';
      is $c{add}->(), 0, 'all arguments omitted';
    };

    subtest 'pointer write back' => sub {
      my $x = 1;
      $c{inc}->(\$x, 2);
      is $x, 3, 'written back';
    };

    subtest 'array write back' => sub {
      my @list = (1..10);
      $c{array_inc}->(\@list);
      is \@list, [2..11], 'written back';
    };

    subtest 'closure references released' => sub {
      my $closure = $ffi->closure(sub { $_[0] * 2 });
      my $before = $closure->_svrefcnt;
      $c{set_closure}->($closure);
      is $closure->_svrefcnt, $before, 'reference count restored';
      is $c{call_closure}->(21), 42, 'closure called';
    };

    subtest 'custom post handler' => sub {
      $post_count = 0;
      is $c{add_post}->(1, 2), 3, 'value';
      is $post_count, 1, 'post handler ran once';
    };

    subtest 'custom keeper released' => sub {
      $destroyed = 0;
      is $c{add_keeper}->(1, 2), 3, 'value';
      is $destroyed, 1, 'keeper released after the call';
    };

    subtest 'custom type with two native arguments' => sub {
      @pair_post = ();
      is $c{add_pair}->(3), 33, 'value';
      is \@pair_post, [ [ 3, 0, 3, 30 ] ], 'post handler ran once, with the first index and both values';
      @pair_post = ();
      is $c{add_pair}->(4), 44, 'second value';
      is \@pair_post, [ [ 4, 0, 4, 40 ] ], 'post handler ran once again';
      is $c{add}->(4, 5), 9, 'later scalar call';
    };

    subtest 'nested calls in a callback' => sub {
      my $x = 0;
      $post_count = 0;
      my $closure = $ffi->closure(sub {
        $c{inc}->(\$x, $_[0]);
        $c{add_post}->($_[0], 1);
      });
      my $before = $closure->_svrefcnt;
      $c{set_closure}->($closure);
      is $c{call_closure}->(5), 6, 'value through a scalar-only outer call';
      is $x, 5, 'inner pointer written back';
      is $post_count, 1, 'inner post handler ran';
      is $closure->_svrefcnt, $before, 'outer closure references released';
    };
  };
}

subtest 'variadic' => sub {
  skip_all 'test requires variadic function support'
    unless eval { $ffi->function('variadic_return_arg' => ['int'] => ['int'] => 'int') };

  my $scalars = $ffi->function( variadic_return_arg => ['int'] => ['int','int'] => 'int' );
  my $post    = $ffi->function( variadic_return_arg => ['int'] => ['int','post_t'] => 'int' );

  is $scalars->call(2, 10, 20), 20, 'scalars only';

  $post_count = 0;
  is $post->call(2, 10, 20), 20, 'custom type in the variadic arguments';
  is $post_count, 1, 'post handler ran once';

  # here the two native arguments of pair_t start at index 1
  my $pair = $ffi->function( variadic_return_arg => ['int'] => ['pair_t'] => 'int' );
  @pair_post = ();
  is $pair->call(2, 7), 70, 'two native arguments in the variadic arguments';
  is \@pair_post, [ [ 7, 1, 7, 70 ] ], 'post handler ran once, with the first index and both values';
};

done_testing;
