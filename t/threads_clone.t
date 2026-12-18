use Test2::V0 -no_srand => 1;
use Cwd qw( abs_path );
BEGIN { skip_all 'Test requires a threading Perl' unless eval q{ use threads; 1 } }
use FFI::CheckLib;
use FFI::Platypus;
use FFI::Platypus::Closure;
use Thread::Queue;

# gh#417: objects that exist when a thread is created are cloned into it,
# and must not be freed (or their parent owned data used) by the child.

my $lib = find_lib(lib => 'test', symbol => 'f0', libpath => abs_path('t/ffi'));

# the test framework must be fully loaded before a thread is created
ok 1, 'loaded';

sub in_thread (&)
{
  my($code) = @_;
  threads->create($code)->join;
}

subtest 'objects that exist when the thread is created' => sub {
  my $ffi = FFI::Platypus->new( api => 2, lib => $lib );
  my $f   = $ffi->function( f0 => ['uint8'] => 'uint8' );

  is( in_thread { 1 }, 1, 'create and join a thread' );
  is $f->call(7), 7, 'parent function still works';
  is $ffi->function( f0 => ['uint8'] => 'uint8' )->call(8), 8, 'parent can still make functions';
};

subtest 'same Platypus instance after the type caches are populated' => sub {
  my $ffi = FFI::Platypus->new( api => 2, lib => $lib );
  $ffi->type('uint8*');
  $ffi->type('uint8[3]');
  $ffi->type('(int)->int');
  $ffi->type('uint8' => 'my_alias');
  my $parent = $ffi->function( closure_call_closure_immediate => ['(int)->int', 'int'] => 'int' );

  is(
    in_thread {
      my $closure = FFI::Platypus::Closure->new(sub { $_[0] * 2 });
      my $alias = eval { $ffi->function( f0 => ['my_alias'] => 'my_alias' ); 'ok' } ? 'ok' : "$@";
      $ffi->type('uint8' => 'my_alias');  # can be redefined in the child
      join ',',
        $ffi->function( f0 => ['uint8'] => 'uint8' )->call(5),
        $ffi->function( f0 => ['my_alias'] => 'my_alias' )->call(6),
        $ffi->function( closure_call_closure_immediate => ['(int)->int', 'int'] => 'int' )->call($closure, 3),
        $ffi->function( f0 => ['uint8'] => 'uint8*' ) ? 'ptr' : 'noptr',
        $alias =~ /another thread/ ? 'lost' : "unexpected: $alias";
    },
    '5,6,6,ptr,lost',
    'cached types usable in the child, a parent alias reports that it is unavailable',
  );

  my $closure = FFI::Platypus::Closure->new(sub { $_[0] * 3 });
  is $parent->call($closure, 2), 6, 'parent still works';
};

subtest 'attached functions called in a child' => sub {
  my $ffi = FFI::Platypus->new( api => 2, lib => $lib );
  $ffi->attach( [ f0 => 'thr_named' ] => ['uint8'] => 'uint8' );
  $ffi->attach( [ f0 => 'thr_wrapped' ] => ['uint8'] => 'uint8' => sub { $_[0]->($_[1]) + 1 } );
  my $ref = $ffi->function( f0 => ['uint8'] => 'uint8' )->sub_ref;

  is(
    in_thread { join ',', thr_named(1), thr_wrapped(2), $ref->(3) },
    '1,3,3',
    'named, wrapped and anonymous',
  );
  is join(',', thr_named(4), thr_wrapped(5), $ref->(6)), '4,6,6', 'parent';
};

subtest 'custom types' => sub {
  my $ffi = FFI::Platypus->new( api => 2, lib => $lib );
  my @cb = (
    perl_to_native      => sub { $_[0] + 1 },
    perl_to_native_post => sub { },
    native_to_perl      => sub { $_[0] },
  );
  $ffi->custom_type( plus1 => { native_type => 'uint8', @cb } );
  $ffi->attach( [ f0 => 'thr_custom' ] => ['plus1'] => 'uint8' );
  my $f = $ffi->function( f0 => ['plus1'] => 'uint8' );

  is thr_custom(1), 2, 'parent attached';

  my $results = in_thread {
    [
      eval { thr_custom(1); 1 } ? 'ok' : "$@",
      eval { $f->call(1); 1 }   ? 'ok' : "$@",
      eval { $ffi->function( f0 => ['plus1'] => 'uint8' ); 1 } ? 'ok' : "$@",
      eval { $ffi->type_meta('plus1'); 1 } ? 'ok' : "$@",
    ]
  };
  my($attached, $method, $new, $meta) = @$results;
  like $attached, qr/another thread/, 'attached function with custom type is refused in child';
  like $method,   qr/unblessed/,      'function object is not available in the child';
  like $new,      qr/another thread/, 'parent custom type is not available for a new function in child';
  like $meta,     qr/another thread/, 'parent custom type metadata is not available in child';

  is thr_custom(2), 3, 'parent attached still works';
  is $f->call(3), 4, 'parent function still works';
  my $meta_parent = $ffi->type_meta('plus1');
  # (the key names are truncated by ffi_pl_get_type_meta, so match on the prefix)
  my @callbacks = map { ${ $meta_parent->{$_} } } grep { /^custom_/ } keys %$meta_parent;
  is [ map { ref } @callbacks ], [ 'CODE', 'CODE', 'CODE' ], 'parent can still inspect all three callbacks';
};

subtest 'parent drops its objects while the child keeps its copies' => sub {
  my $to_child  = Thread::Queue->new;
  my $to_parent = Thread::Queue->new;
  my $ffi = FFI::Platypus->new( api => 2, lib => $lib );
  my $f   = $ffi->function( f0 => ['uint8'] => 'uint8' );
  my $cb  = $ffi->function( closure_call_closure_immediate => ['(int)->int', 'int'] => 'int' );
  $ffi->custom_type( plus2 => { native_type => 'uint8', perl_to_native => sub { $_[0] + 2 } } );
  my $cf  = $ffi->function( f0 => ['plus2'] => 'uint8' );
  my $thr = threads->create(sub {
    $to_parent->enqueue('ready');
    $to_child->dequeue;
    # the child's copies are destroyed, without ever having been called, as it exits
    return 1;
  });
  $to_parent->dequeue;
  undef $f;
  undef $cb;
  undef $cf;
  undef $ffi;
  $to_child->enqueue('go');
  is $thr->join, 1, 'child exits cleanly';
};

subtest 'library handles' => sub {
  # the child opens the library for the first time, the parent never has
  my $ffi = FFI::Platypus->new( api => 2, lib => $lib );
  is( in_thread { $ffi->function( f0 => ['uint8'] => 'uint8' )->call(1) }, 1, 'child opens library' );
  is $ffi->function( f0 => ['uint8'] => 'uint8' )->call(2), 2, 'parent opens it afterwards';

  # the child destroying its copy must not unload the parent's library
  my $ffi2 = FFI::Platypus->new( api => 2, lib => $lib );
  my $f2   = $ffi2->function( f0 => ['uint8'] => 'uint8' );
  in_thread { undef $ffi2; 1 };
  is $f2->call(3), 3, 'parent library survives the child destroying its copy';

  # the parent destroys its instance while the child is still using the library
  my $to_child  = Thread::Queue->new;
  my $to_parent = Thread::Queue->new;
  my $ffi3 = FFI::Platypus->new( api => 2, lib => $lib );
  $ffi3->function( f0 => ['uint8'] => 'uint8' )->call(0);
  my $thr = threads->create(sub {
    my $f = $ffi3->function( f0 => ['uint8'] => 'uint8' );
    $to_parent->enqueue('ready');
    $to_child->dequeue;
    $f->call(9);
  });
  $to_parent->dequeue;
  undef $ffi3;
  $to_child->enqueue('go');
  is $thr->join, 9, 'child survives the parent destroying its instance';
};

subtest 'finalizers run only for the thread that registered them' => sub {
  my $ffi = FFI::Platypus->new( api => 2, lib => $lib );
  my @log;
  $ffi->_push_fini(sub { push @log, 'parent' });
  in_thread {
    $ffi->_push_fini(sub { });  # a child finalizer is run by the child, and not seen by the parent
    undef $ffi;
    1;
  };
  is \@log, [], 'parent finalizer not run by the child';
  undef $ffi;
  is \@log, ['parent'], 'parent finalizer run by the parent';
};

subtest 'resources acquired in CLONE hooks' => sub {
  our($hook_ffi, @hook_log);
  require threads::shared;
  threads::shared::share(@hook_log);
  $hook_ffi = FFI::Platypus->new( api => 2, lib => $lib );
  $hook_ffi->function( f0 => ['uint8'] => 'uint8' )->call(1);  # the parent acquires the library first

  # CLONE hooks run in no particular order relative to this module's, so
  # use packages that sort both before and after it.
  foreach my $pkg (qw( AAA::CloneHook ZZZ::CloneHook ))
  {
    no strict 'refs';
    *{"${pkg}::CLONE"} = sub {
      return unless $main::hook_ffi;
      my $result = $main::hook_ffi->function( f0 => ['uint8'] => 'uint8' )->call(4);
      $main::hook_ffi->_push_fini(sub { push @main::hook_log, "$pkg fini in child" });
      push @main::hook_log, "$pkg result $result";
    };
  }

  in_thread { undef $hook_ffi; 1 };
  is [ sort @hook_log ],
     [ 'AAA::CloneHook fini in child', 'AAA::CloneHook result 4', 'ZZZ::CloneHook fini in child', 'ZZZ::CloneHook result 4' ],
     'child acquisitions made in CLONE hooks are used and released by the child';
  is $hook_ffi->function( f0 => ['uint8'] => 'uint8' )->call(5), 5, 'parent library still loaded';
};

subtest 'interpreter identities are never reused' => sub {
  my %seen = ( FFI::Platypus::_interpreter() => 1 );
  my $reused = 0;
  # threads that are created and joined one after another tend to be
  # given the same interpreter address, which is not an identity
  foreach (1..30)
  {
    my $id = in_thread { FFI::Platypus::_interpreter() };
    $reused++ if $seen{$id}++;
  }
  is $reused, 0, 'every thread has its own id';
  is FFI::Platypus::_interpreter(), FFI::Platypus::_interpreter(), 'stable within a thread';
};

subtest 'attachments inherited by a thread that outlives its creator' => sub {
  {
    package ThrObj;
    sub new { my($class, $v) = @_; bless \$v, $class }
  }

  my $to_b   = Thread::Queue->new;
  my $from_b = Thread::Queue->new;

  my $a = threads->create(sub {
    print STDERR "# DBG A start\n";
    # a library that only this thread has loaded
    my $ffi = FFI::Platypus->new( api => 2, lib => $lib );
    $ffi->type( 'object(ThrObj,uint8)' => 'thr_obj_t' );
    $ffi->custom_type( thr_plus1 => { native_type => 'uint8', perl_to_native => sub { $_[0] + 1 } } );
    $ffi->attach( [ f0 => 'nest_plain'  ] => ['uint8']       => 'uint8' );
    $ffi->attach( [ f0 => 'nest_obj'    ] => ['thr_obj_t']   => 'uint8' );
    $ffi->attach( [ f0 => 'nest_custom' ] => ['thr_plus1']   => 'uint8' );

    print STDERR "# DBG A attached\n";
    my $b = threads->create(sub {
      print STDERR "# DBG B start\n";
      $from_b->enqueue(threads->tid);
      $to_b->dequeue;  # the thread that created the attachments has gone

      print STDERR "# DBG B go\n";
      my $result = join ',',
        nest_plain(1),
        nest_obj(ThrObj->new(2)),
        (eval { nest_custom(3); 'ok' } ? 'ok' : "$@" =~ /another thread/ ? 'refused' : "unexpected: $@");

      print STDERR "# DBG B calls done: $result\n";
      # more threads, made from this one after the creator has gone
      my @refused = map {
        my $thr = threads->create(sub { eval { nest_custom(1); 'ok' } ? 'ok' : "$@" =~ /another thread/ ? 'refused' : "unexpected: $@" });
        $thr->join;
      } 1..20;
      print STDERR "# DBG B grandchildren done\n";
      my %count;
      $count{$_}++ for @refused;

      $from_b->enqueue(join ';', $result, map { "$_=$count{$_}" } sort keys %count);
    });
    1;
  });

  print STDERR "# DBG main waiting\n";
  my $tid = $from_b->dequeue;
  ok $tid, 'nested thread started';
  print STDERR "# DBG main joining A\n";
  $a->join;  # the creator of the attachments exits, and is destroyed
  print STDERR "# DBG main A joined\n";
  my $b = threads->object($tid);
  $to_b->enqueue('go');
  is $from_b->dequeue, '1,2,refused;refused=20', 'attachments still work, custom types are refused, in every thread';
  $b->join;
};

done_testing;
