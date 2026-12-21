use Test2::V0 -no_srand => 1;
use Cwd qw( abs_path );
BEGIN { skip_all 'Test requires a threading Perl' unless eval q{ use threads; 1 } }
use FFI::CheckLib;
use FFI::Platypus;
use FFI::Platypus::ShareConfig;

# A function's libffi call plan belongs to the function, which is created,
# called and freed by one interpreter, but an attached function can also
# be called from other threads.  (The rest of the thread tests also go
# through plans, where the build has them.)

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

subtest 'functions created in a child' => sub {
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
  is $r, join(' ', (map { "$expect:@{[ $_ + 1 ]}:@{[ $_ + 2 ]}" } 1..100), 42), 'created, called and freed in the child';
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

subtest 'parent drops its functions after a child used them' => sub {
  my $r;
  {
    my $ffi = FFI::Platypus->new( api => 2, lib => $lib );
    my $f = $ffi->function( sint32_add => [ 'sint32', 'sint32' ] => 'sint32' );
    my $ref = $f->sub_ref;
    $r = in_thread { $ref->(20, 22) };
    is $ref->(1, 1), 2, 'parent';
  }
  is $r, 42, 'child';
  ok 1, 'freed';
};

done_testing;
