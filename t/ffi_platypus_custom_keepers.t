use Test2::V0 -no_srand => 1;
use Cwd qw( abs_path );
use FFI::Platypus;
use FFI::Platypus::API;
use FFI::Platypus::Internal;
use FFI::CheckLib;

# The values returned by custom type perl_to_native handlers are held by
# the call until its perl_to_native_post handlers have run.  Each call
# must release exactly the values it holds, exactly once, also when an
# exception unwinds out of it, and must not touch the values held by an
# enclosing call (gh#424).

{
  package Keeper;

  # number of live keepers by tag, and totals
  our %live;
  our $created   = 0;
  our $destroyed = 0;

  use overload
    '0+'     => sub { $_[0]->{num} },
    'bool'   => sub { 1 },
    fallback => 1;

  sub new
  {
    my($class, $tag) = @_;
    $created++;
    $live{$tag}++;
    my $num = $tag =~ /^(-?[0-9]+)$/ ? $1 : 0;
    bless { tag => $tag, num => $num }, $class;
  }

  sub DESTROY
  {
    my($self) = @_;
    $destroyed++;
    delete $live{$self->{tag}} unless --$live{$self->{tag}};
  }

  sub alive { exists $live{$_[0]} ? 1 : 0 }
}

{
  package DiesOnNumify;

  use overload
    '0+'     => sub { die "die in numify\n" },
    'bool'   => sub { 1 },
    fallback => 1;
}

# (allocations, lists) of temporary heap allocations of calls not yet freed
sub live { [ FFI::Platypus::Internal::_heap_live() ] }

# run $code in its own scope, so that the cleanup of any call made in it
# has happened by the time we look
sub scoped { my($code) = @_; scalar $code->() }

sub all_released
{
  my($name) = @_;
  is [sort keys %Keeper::live], [], "$name: no keepers live";
  is $Keeper::destroyed, $Keeper::created, "$name: each keeper released once";
}

my $libtest = find_lib lib => 'test', symbol => 'f0', libpath => abs_path('t/ffi');
my $ffi = FFI::Platypus->new( api => 2, lib => [$libtest] );

# for each perl_to_native_post call: the tag and whether its keeper was live
my @post;

# returns a keeper (a reference with observable destruction)
$ffi->custom_type( keep_t => {
  native_type    => 'sint32',
  perl_to_native => sub {
    my($value) = @_;
    die "die in perl_to_native\n" if $value eq 'die';
    Keeper->new($value);
  },
  perl_to_native_post => sub {
    my($value) = @_;
    push @post, [ $value, Keeper::alive($value) ];
    die "die in perl_to_native_post\n" if $value eq 'die_post';
  },
});

# fills its native argument directly and returns no value
$ffi->custom_type( fill_t => {
  native_type    => 'sint32',
  perl_to_native => sub {
    my($value, $i) = @_;
    arguments_set_sint32($i, $value);
    return;
  },
});

# fills both native arguments directly and returns no value
$ffi->custom_type( pair_t => {
  native_type    => 'sint32',
  argument_count => 2,
  perl_to_native => sub {
    my($value, $i) = @_;
    arguments_set_sint32($i, $value);
    arguments_set_sint32($i+1, $value * 10);
    return;
  },
});

$ffi->type( '(sint32)->sint32' => 'closure_t' );

my %f = (
  keep_keep   => $ffi->function( sint32_add => [ 'keep_t', 'keep_t' ] => 'sint32' ),
  keep_int    => $ffi->function( sint32_add => [ 'keep_t', 'sint32' ] => 'sint32' ),
  keep_fill   => $ffi->function( sint32_add => [ 'keep_t', 'fill_t' ] => 'sint32' ),
  fill_keep   => $ffi->function( sint32_add => [ 'fill_t', 'keep_t' ] => 'sint32' ),
  fill_int    => $ffi->function( sint32_add => [ 'fill_t', 'sint32' ] => 'sint32' ),
  pair        => $ffi->function( sint32_add => [ 'pair_t' ] => 'sint32' ),
  closure     => $ffi->function( closure_call_closure_immediate => [ 'closure_t', 'keep_t' ] => 'sint32' ),
  around_keep_first => $ffi->function( custom_keepers_sum => [ 'keep_t', 'sint32[]', 'size_t', 'sint32' ] => 'sint32' ),
  around_keep_last  => $ffi->function( custom_keepers_sum => [ 'sint32', 'sint32[]', 'size_t', 'keep_t' ] => 'sint32' ),
  around_keep_both  => $ffi->function( custom_keepers_sum => [ 'keep_t', 'sint32[]', 'size_t', 'keep_t' ] => 'sint32' ),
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

    subtest 'normal call' => sub {
      @post = ();
      is $c{keep_keep}->(1, 2), 3, 'value';
      is \@post, [ [2, 1], [1, 1] ], 'keepers live in post handlers';
      all_released 'after call';
    };

    subtest 'later conversion dies' => sub {
      @post = ();
      like dies { $c{keep_keep}->(1, 'die') }, qr/^die in perl_to_native/, 'dies';
      is \@post, [], 'no post handlers';
      all_released 'after die';
      is $c{keep_keep}->(1, 2), 3, 'later call works';
      all_released 'after later call';
    };

    subtest 'later argument numify dies' => sub {
      like dies { $c{keep_int}->(1, bless {}, 'DiesOnNumify') }, qr/^die in numify/, 'dies';
      all_released 'after die';
      is $c{keep_int}->(1, 2), 3, 'later call works';
      all_released 'after later call';
    };

    subtest 'post handler dies' => sub {
      @post = ();
      # post handlers run last argument first, so the first argument's
      # keeper is still held when the second's handler dies
      like dies { $c{keep_keep}->(1, 'die_post') }, qr/^die in perl_to_native_post/, 'dies';
      is \@post, [ ['die_post', 1] ], 'only the dying post handler ran';
      all_released 'after die';
      is $c{keep_keep}->(1, 2), 3, 'later call works';
      all_released 'after later call';
    };

    subtest 'conversions with and without a value' => sub {
      @post = ();
      is $c{keep_fill}->(1, 2), 3, 'keep then fill';
      is $c{fill_keep}->(1, 2), 3, 'fill then keep';
      is $c{fill_int}->(1, 2), 3, 'fill only';
      is $c{pair}->(2), 22, 'fill several slots';
      is \@post, [ [1, 1], [2, 1] ], 'keepers live in post handlers';
      all_released 'after calls';
    };

    subtest 'keeper lives through the native call' => sub {
      my @seen;
      my $closure = $ffi->closure(sub { push @seen, Keeper::alive($_[0]); $_[0] });
      is $c{closure}->($closure, 5), 5, 'value';
      is \@seen, [1], 'keeper live during native call';
      all_released 'after call';
    };

    subtest 'nested calls from a closure' => sub {
      @post = ();
      my @seen;
      my $closure = $ffi->closure(sub {
        my($x) = @_;
        # an inner call that only fills its argument, one that holds a
        # keeper, and one that fails after creating a keeper
        my $r = $c{fill_int}->(1, 1);
        $r += $c{keep_keep}->(100, 200);
        eval { $c{keep_keep}->(300, 'die') };
        eval { $c{keep_keep}->(400, 'die_post') };
        push @seen, Keeper::alive($x), Keeper::alive(100), Keeper::alive(300), Keeper::alive(400);
        $x + $r;
      });
      is $c{closure}->($closure, 7), 309, 'value';
      is \@seen, [1, 0, 0, 0], 'outer keeper live, inner keepers released';
      is \@post, [ [200, 1], [100, 1], ['die_post', 1], [7, 1] ], 'post handlers';
      all_released 'after call';
    };

    subtest 'custom arguments around a heap backed array' => sub {
      # big enough not to fit in the call's stack budget for temporary
      # buffers, so that the array is put on the call's heap list after
      # (or before) a custom argument was converted
      my @list = (1) x 600;
      my $sum = 600;
      foreach my $name (qw( around_keep_first around_keep_last around_keep_both ))
      {
        @post = ();
        is scoped(sub { $c{$name}->(1, \@list, scalar @list, 2) }), $sum + 3, "$name: value";
        is [ sort { $a <=> $b } map { $_->[0] } @post ], [ grep { $name =~ /both/ || ($name =~ /first/ ? $_ == 1 : $_ == 2) } 1, 2 ], "$name: post handlers";
        is [ map { $_->[1] } @post ], [ map { 1 } @post ], "$name: keepers live in post handlers";
        all_released "$name: after call";
        is live(), [0, 0], "$name: heap allocations freed";
      }
      like dies { scoped(sub { $c{around_keep_both}->(1, \@list, scalar @list, 'die') }) }, qr/^die in perl_to_native/, 'later conversion dies';
      all_released 'after die';
      is live(), [0, 0], 'heap allocations freed after die';
      like dies { scoped(sub { $c{around_keep_both}->(1, \@list, scalar @list, 'die_post') }) }, qr/^die in perl_to_native_post/, 'post handler dies';
      all_released 'after post die';
      is live(), [0, 0], 'heap allocations freed after post die';
      is scoped(sub { $c{around_keep_both}->(1, \@list, scalar @list, 2) }), $sum + 3, 'later call works';
      all_released 'after later call';
      is live(), [0, 0], 'heap allocations freed after later call';
    };

    subtest 'nested calls from a handler' => sub {
      @post = ();
      my @seen;
      $ffi->custom_type( "nest_${how}_t" => {
        native_type    => 'sint32',
        perl_to_native => sub {
          my($value) = @_;
          my $r = $c{fill_int}->(1, 1);
          $r += $c{keep_keep}->(100, 200);
          eval { $c{keep_keep}->(300, 'die') };
          eval { $c{keep_keep}->(400, 'die_post') };
          push @seen, Keeper::alive(1), Keeper::alive(100), Keeper::alive(300), Keeper::alive(400);
          $value + $r;
        },
      });
      my $outer = $ffi->function( sint32_add => [ 'keep_t', "nest_${how}_t" ] => 'sint32' );
      my $outer_c = $how eq 'call' ? sub { $outer->call(@_) } : $outer->sub_ref;
      is $outer_c->(1, 2), 305, 'value';
      is \@seen, [1, 0, 0, 0], 'outer keeper live, inner keepers released';
      is \@post, [ [200, 1], [100, 1], ['die_post', 1], [1, 1] ], 'post handlers';
      all_released 'after call';
    };

  };
}

done_testing;
