use Test2::V0 -no_srand => 1;
use Cwd qw( abs_path );
use FFI::Platypus;
use FFI::Platypus::API;
use FFI::CheckLib;

# The FFI::Platypus::API argument accessors work on the argument buffer
# of the call in progress.  That buffer may live in the stack frame of
# the dispatching XSUB, so after an exception unwinds out of a call the
# accessors must not be able to reach it.

my $libtest = find_lib lib => 'test', symbol => 'f0', libpath => abs_path('t/ffi');

sub outside_handler_ok
{
  my($name) = @_;
  like dies { arguments_count() },          qr/^Not in custom type handler/, "$name: arguments_count rejected";
  like dies { arguments_get_sint32(0) },    qr/^Not in custom type handler/, "$name: arguments_get_sint32 rejected";
  like dies { arguments_set_sint32(0, 42) }, qr/^Not in custom type handler/, "$name: arguments_set_sint32 rejected";
}

my $ffi = FFI::Platypus->new( api => 2, lib => [$libtest] );

# one Perl argument fills both native arguments of sint32_add
$ffi->custom_type( pair_t => {
  native_type    => 'sint32',
  argument_count => 2,
  perl_to_native => sub {
    my($value, $i) = @_;
    die "die in perl_to_native\n" if $value eq 'die';
    arguments_set_sint32($i, $value);
    arguments_set_sint32($i+1, $value * 10);
    return;
  },
});

$ffi->custom_type( arg_t => {
  native_type    => 'sint32',
  perl_to_native => sub {
    my($value, $i) = @_;
    die "die in perl_to_native\n" if $value eq 'die';
    $value eq 'die_post' ? 0 : $value;
  },
  perl_to_native_post => sub {
    my($value, $i) = @_;
    die "die in perl_to_native_post\n" if $value eq 'die_post';
  },
});

$ffi->custom_type( ret_t => {
  native_type    => 'sint32',
  native_to_perl => sub {
    my($value) = @_;
    die "die in native_to_perl\n" if $value == 666;
    $value;
  },
});

my %f = (
  pair => $ffi->function( sint32_add => [ 'pair_t' ] => 'sint32' ),
  args => $ffi->function( sint32_add => [ 'sint32', 'arg_t' ] => 'sint32' ),
  ret  => $ffi->function( sint32_add => [ 'sint32', 'sint32' ] => 'ret_t' ),
);

my %attached;
foreach my $name (sort keys %f)
{
  $attached{$name} = $f{$name}->sub_ref;
}

foreach my $how ('call', 'attach')
{
  subtest $how => sub {

    my %c = map {
      my $name = $_;
      $name => $how eq 'call'
        ? sub { $f{$name}->call(@_) }
        : $attached{$name}
    } keys %f;

    subtest 'die in perl_to_native filling several slots' => sub {
      is $c{pair}->(2), 22, 'works';
      like dies { $c{pair}->('die') }, qr/^die in perl_to_native/, 'dies';
      outside_handler_ok 'after die';
      is $c{pair}->(3), 33, 'later call works';
      outside_handler_ok 'after later call';
    };

    subtest 'die in perl_to_native after an earlier argument was set' => sub {
      like dies { $c{args}->(1, 'die') }, qr/^die in perl_to_native/, 'dies';
      outside_handler_ok 'after die';
      is $c{args}->(1, 2), 3, 'later call works';
    };

    subtest 'die in perl_to_native_post' => sub {
      like dies { $c{args}->(1, 'die_post') }, qr/^die in perl_to_native_post/, 'dies';
      outside_handler_ok 'after die';
      is $c{args}->(1, 2), 3, 'later call works';
    };

    subtest 'die in native_to_perl' => sub {
      like dies { $c{ret}->(600, 66) }, qr/^die in native_to_perl/, 'dies';
      outside_handler_ok 'after die';
      is $c{ret}->(1, 2), 3, 'later call works';
    };

    subtest 'die while converting an argument' => sub {
      my $x = bless {}, 'DiesOnNumify';
      like dies { $c{args}->($x, 1) }, qr/^die in numify/, 'dies';
      outside_handler_ok 'after die';
      is $c{args}->(1, 2), 3, 'later call works';
    };

  };
}

subtest 'nested call inside a handler' => sub {

  my $inner = $f{ret};

  $ffi->custom_type( nested_t => {
    native_type    => 'sint32',
    argument_count => 2,
    perl_to_native => sub {
      my($value, $i) = @_;
      arguments_set_sint32($i, $value);
      # a complete FFI call, and a failed one, while this handler runs
      my $sum = $inner->call(1, 2);
      eval { $inner->call(600, 66) };
      # this handler's own arguments are still accessible afterwards
      arguments_set_sint32($i+1, $sum);
      return;
    },
  });

  my $f = $ffi->function( sint32_add => [ 'nested_t' ] => 'sint32' );
  is $f->call(10), 13, 'outer handler still sees its arguments';
  outside_handler_ok 'after nested call';
};

done_testing;

package DiesOnNumify;

use overload
  '0+'     => sub { die "die in numify\n" },
  bool     => sub { 1 },
  fallback => 1;
