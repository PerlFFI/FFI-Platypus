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

subtest 'closure called from a nested call inside a handler' => sub {

  # closure_call_closure_immediate(closure, arg) calls closure(arg)
  $ffi->type( '(sint32)->sint32' => 'closure_t' );
  my %inner = (
    plain => $ffi->function( closure_call_closure_immediate => [ 'closure_t', 'sint32' ] => 'sint32' ),
    ret   => $ffi->function( closure_call_closure_immediate => [ 'closure_t', 'sint32' ] => 'ret_t' ),
  );
  my %inner_attached = map { $_ => $inner{$_}->sub_ref } keys %inner;

  # what the closure saw when it tried to use the API
  my @seen;
  my $probe = $ffi->closure(sub {
    my($x) = @_;
    foreach my $code (
      sub { arguments_count() },
      sub { arguments_get_sint32(0) },
      sub { arguments_set_sint32(0, 42) },
    )
    {
      local $@ = '';
      eval { $code->() };
      push @seen, $@;
    }
    $x;
  });

  my $dies = $ffi->closure(sub { die "die in closure\n" });

  foreach my $how ('call', 'attach')
  {
    subtest $how => sub {

      my %c = map {
        my $name = $_;
        $name => $how eq 'call'
          ? sub { $inner{$name}->call(@_) }
          : $inner_attached{$name}
      } keys %inner;

      # the outer handler runs one of these while its own arguments are
      # current, then sets its second slot to the result
      my $nested;

      $ffi->custom_type( "outer_${how}_t" => {
        native_type    => 'sint32',
        argument_count => 2,
        perl_to_native => sub {
          my($value, $i) = @_;
          arguments_set_sint32($i, $value);
          my $r = $nested->();
          arguments_set_sint32($i+1, $r);
          return;
        },
      });

      my $outer = $ffi->function( sint32_add => [ "outer_${how}_t" ] => 'sint32' );

      subtest 'closure cannot reach the outer arguments' => sub {
        @seen = ();
        $nested = sub { $c{plain}->($probe, 5) };
        is $outer->call(100), 105, 'outer handler still sees its arguments';
        is scalar(@seen), 3, 'closure tried the accessors';
        like $_, qr/^Not in custom type handler/, 'closure was rejected' for @seen;
        outside_handler_ok 'after nested call';
      };

      subtest 'closure dies' => sub {
        my @warnings;
        local $SIG{__WARN__} = sub { push @warnings, @_ };
        $nested = sub { $c{plain}->($dies, 5) };
        is $outer->call(100), 100, 'outer handler still sees its arguments';
        like \@warnings, bag { item qr/^die in closure/; etc; }, 'closure exception became a warning';
        outside_handler_ok 'after nested call';
      };

      subtest 'nested call dies after the native call' => sub {
        @seen = ();
        # the closure returns 666, which ret_t's native_to_perl dies on
        $nested = sub {
          local $@ = '';
          my $r = eval { $c{ret}->($probe, 666) };
          die "expected an exception" unless $@ =~ /^die in native_to_perl/;
          7;
        };
        is $outer->call(100), 107, 'outer handler still sees its arguments';
        like $_, qr/^Not in custom type handler/, 'closure was rejected' for @seen;
        outside_handler_ok 'after nested call';
      };

      subtest 'closure outside any handler' => sub {
        @seen = ();
        is $c{plain}->($probe, 5), 5, 'call works';
        is scalar(@seen), 3, 'closure tried the accessors';
        like $_, qr/^Not in custom type handler/, 'closure was rejected' for @seen;
      };

    };
  }
};

done_testing;

package DiesOnNumify;

use overload
  '0+'     => sub { die "die in numify\n" },
  bool     => sub { 1 },
  fallback => 1;
