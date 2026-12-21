use Test2::V0 -no_srand => 1;
use Cwd qw( abs_path );
BEGIN { skip_all 'Test requires a threading Perl' unless eval q{ use threads; 1 } }
use FFI::CheckLib;
use FFI::Platypus;
use FFI::Platypus::ShareConfig;
use Scalar::Util qw( weaken blessed );

# A function's libffi call plan belongs to the function, which is created,
# called and freed by one interpreter, but an attached function can also
# be called from other threads.  (The rest of the thread tests also go
# through plans, where the build has them.)
#
# Attaching a function, or taking a sub_ref, keeps the function (and its
# Platypus instance) for good, so only the tests that use call alone
# check that functions, with their plans, are freed.

my $lib = find_lib(lib => 'test', symbol => 'f0', libpath => abs_path('t/ffi'));
my $built = FFI::Platypus::ShareConfig->get('probe')->{callplan} ? 1 : 0;
my $off = $ENV{FFI_PLATYPUS_DEBUG_NO_CALL_PLAN} ? 1 : 0;
my $expect = !$built ? -1 : $off ? 0 : 1;
note "built with call plans: $built";
note "call plans turned off: $off";

# the test framework must be fully loaded before a thread is created
ok 1, 'loaded';

sub in_thread (&)
{
  my($code) = @_;
  my $thr = threads->create($code);
  die "unable to create a thread\n" unless $thr;
  $thr->join;
}

# creates a Platypus instance and a function, and calls it (with call only,
# so nothing else keeps them); returns the result and whether each was
# freed when it went out of scope
sub call_and_free
{
  my($n) = @_;
  my($weak_ffi, $weak_f, $result, $has);
  {
    my $ffi = FFI::Platypus->new( api => 2, lib => $lib );
    my $f = $ffi->function( sint32_add => [ 'sint32', 'sint32' ] => 'sint32' );
    $has = $f->_has_call_plan;
    $result = $f->call($n, 1);
    weaken($weak_ffi = $ffi);
    weaken($weak_f = $f);
  }
  join ':', $has, $result, defined $weak_f ? 'function kept' : 'function freed', defined $weak_ffi ? 'platypus kept' : 'platypus freed';
}

sub freed { map { "$expect:@{[ $_ + 1 ]}:function freed:platypus freed" } @_ }

subtest 'functions created, called and freed in the parent' => sub {
  is [ map { call_and_free($_) } 1..3 ], [ freed(1..3) ], 'freed';
};

subtest 'functions created, called and freed in a child' => sub {
  is(
    in_thread { [ map { call_and_free($_) } 1..100 ] },
    [ freed(1..100) ],
    'freed in the child',
  );
  is(
    [ map { $_->join } map { my $n = $_; threads->create(sub { [ map { call_and_free($n * 1000 + $_) } 1..100 ] }) } 1..4 ],
    [ map { my $n = $_; [ freed(map { $n * 1000 + $_ } 1..100) ] } 1..4 ],
    'freed in children running at the same time',
  );
};

subtest 'functions that exist while a child runs, freed by the parent' => sub {
  my($weak_ffi, $weak_f, $r);
  {
    my $ffi = FFI::Platypus->new( api => 2, lib => $lib );
    my $f = $ffi->function( sint32_add => [ 'sint32', 'sint32' ] => 'sint32' );
    is $f->call(1, 1), 2, 'parent before the child';
    # function objects are not cloned into a child (see
    # FFI::Platypus::Function), so the child makes and frees its own
    $r = in_thread { join ' ', (blessed($f) ? 'copy' : 'no copy'), call_and_free(41) };
    is $f->call(1, 2), 3, 'parent after the child exits';
    weaken($weak_ffi = $ffi);
    weaken($weak_f = $f);
  }
  is $r, join(' ', 'no copy', freed(41)), 'child';
  is $weak_f, undef, 'function freed';
  is $weak_ffi, undef, 'platypus freed';
};

# these keep their functions, as they are attached or have a sub_ref
subtest 'functions attached or with a sub_ref, created in a child' => sub {
  my $r = in_thread {
    my $ffi = FFI::Platypus->new( api => 2, lib => $lib );
    my @r;
    for my $n (1..100)
    {
      my $f = $ffi->function( sint32_add => [ 'sint32', 'sint32' ] => 'sint32' );
      push @r, $f->_has_call_plan . ':' . $f->call($n, 1) . ':' . $f->sub_ref->($n, 2);
    }
    $ffi->attach( [ sint32_add => 'child_add' ] => [ 'sint32', 'sint32' ] => 'sint32' );
    push @r, child_add(40, 2);
    join ' ', @r;
  };
  is $r, join(' ', (map { "$expect:@{[ $_ + 1 ]}:@{[ $_ + 2 ]}" } 1..100), 42), 'created and called in the child';
};

subtest 'functions attached in the parent, called in a child' => sub {
  my $ffi = FFI::Platypus->new( api => 2, lib => $lib );
  $ffi->attach( [ sint32_add => 'parent_add' ] => [ 'sint32', 'sint32' ] => 'sint32' );
  $ffi->attach( [ call_plan_many => 'parent_many' ] => [ ('sint64') x 10, qw( sint32 uint8 sint16 uint32 ) ] => 'sint64' );
  my $f = $ffi->function( sint32_add => [ 'sint32', 'sint32' ] => 'sint32' );
  is $f->_has_call_plan, $expect, 'plan';
  my $ref = $f->sub_ref;

  my @args = (1..10, -11, 255, -13, 7);
  my $many = 55 - 11 + 255 - 13 + 7;

  for my $round (1..3)
  {
    is(
      in_thread { join ',', parent_add(1, 2), parent_many(@args), $ref->(3, 4) },
      "3,$many,7",
      "child $round",
    );
    is join(',', parent_add(5, 6), parent_many(@args), $ref->(7, 8)), "11,$many,15", "parent after child $round exits";
  }

  # threads that run at the same time
  my @thr = map { my $n = $_; threads->create(sub { my $t = 0; $t += parent_add($n, $_) for 1..1000; $t }) } 1..4;
  is [ map { $_->join } @thr ], [ map { my $n = $_; my $t = 0; $t += $n + $_ for 1..1000; $t } 1..4 ], 'concurrent children';
};

subtest 'parent drops its sub_ref after a child used it' => sub {
  my $r;
  {
    my $ffi = FFI::Platypus->new( api => 2, lib => $lib );
    my $ref = $ffi->function( sint32_add => [ 'sint32', 'sint32' ] => 'sint32' )->sub_ref;
    $r = in_thread { $ref->(20, 22) };
    is $ref->(1, 1), 2, 'parent';
  }
  is $r, 42, 'child';
};

done_testing;
