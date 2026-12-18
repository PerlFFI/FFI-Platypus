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
      join ',',
        $ffi->function( f0 => ['uint8'] => 'uint8' )->call(5),
        $ffi->function( f0 => ['my_alias'] => 'my_alias' )->call(6),
        $ffi->function( closure_call_closure_immediate => ['(int)->int', 'int'] => 'int' )->call($closure, 3),
        defined $ffi->cast('opaque' => 'uint8*', 0) ? 'defined' : 'undef';
    },
    '5,6,6,undef',
    'cached types still usable in the child',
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
  $ffi->custom_type( plus1 => { native_type => 'uint8', perl_to_native => sub { $_[0] + 1 } } );
  $ffi->attach( [ f0 => 'thr_custom' ] => ['plus1'] => 'uint8' );
  my $f = $ffi->function( f0 => ['plus1'] => 'uint8' );

  is thr_custom(1), 2, 'parent attached';

  my $results = in_thread {
    [
      eval { thr_custom(1); 1 } ? 'ok' : $@,
      eval { $f->call(1); 1 }   ? 'ok' : $@,
      eval { $ffi->function( f0 => ['plus1'] => 'uint8' ); 1 } ? 'ok' : $@,
    ]
  };
  my($attached, $method, $new) = @$results;
  like $attached, qr/another thread/, 'attached function with custom type is refused in child';
  like $method,   qr/another thread/, 'function object with custom type is refused in child';
  like $new,      qr/another thread/, 'parent custom type is refused for a new function in child';

  is thr_custom(2), 3, 'parent attached still works';
  is $f->call(3), 4, 'parent function still works';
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

subtest 'binding created in a CLONE hook' => sub {
  our($hook_ffi, $hook_result);
  $hook_ffi = FFI::Platypus->new( api => 2, lib => $lib );
  {
    package My::CloneHook;
    sub CLONE { return unless $main::hook_ffi; $main::hook_result = $main::hook_ffi->function( f0 => ['uint8'] => 'uint8' )->call(4) }
  }
  is( in_thread { $hook_result }, 4, 'binding created while the thread starts' );
  is $hook_ffi->function( f0 => ['uint8'] => 'uint8' )->call(5), 5, 'parent';
};

done_testing;
