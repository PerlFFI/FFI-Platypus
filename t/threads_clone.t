use Test2::V0 -no_srand => 1;
use Cwd qw( abs_path );
BEGIN { skip_all 'Test requires a threading Perl' unless eval q{ use threads; 1 } }
use FFI::CheckLib;
use FFI::Platypus;
use FFI::Platypus::Closure;
use Thread::Queue;
use FFI::Temp;
use File::Path qw( mkpath );
use Capture::Tiny qw( capture_merged );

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

  {
    package ThrOther;
    sub new { my($class, $v) = @_; bless \$v, $class }
  }

  my $to_b   = Thread::Queue->new;
  my $from_b = Thread::Queue->new;

  # what a thread other than the creator gets from the attachments
  my $use = sub {
    # (use the heap, so that memory the creator had is reused if it was freed)
    my $junk = [ map { 'y' x 1000 } 1..2000 ];
    my @r;
    push @r, join ',',
      nest_plain(1),
      nest_obj(ThrObj->new(2)),
      (eval { nest_obj(ThrOther->new(3)); 'ok' } ? 'not checked' : "$@" =~ /ThrObj/ ? 'class' : "unexpected: $@"),
      (eval { nest_custom(3); 'ok' } ? 'ok' : "$@" =~ /another thread/ ? 'refused' : "unexpected: $@")
      for 1..10;
    my %seen = map { $_ => 1 } @r;
    join ' ', sort keys %seen;
  };

  # (a thread that fails reports that instead of its result, rather than
  # leave the main thread waiting for it)
  my $create = sub {
    my $thr = threads->create(@_);
    die "unable to create a thread\n" unless $thr;
    $thr;
  };

  my $a = threads->create(sub {
    my $ok = eval {
      # a library that only this thread has loaded
      my $ffi = FFI::Platypus->new( api => 2, lib => $lib );
      $ffi->type( 'object(ThrObj,uint8)' => 'thr_obj_t' );
      $ffi->custom_type( thr_plus1 => { native_type => 'uint8', perl_to_native => sub { $_[0] + 1 } } );
      $ffi->attach( [ f0 => 'nest_plain'  ] => ['uint8']       => 'uint8' );
      $ffi->attach( [ f0 => 'nest_obj'    ] => ['thr_obj_t']   => 'uint8' );
      $ffi->attach( [ f0 => 'nest_custom' ] => ['thr_plus1']   => 'uint8' );
      my $junk = [ map { 'x' x 1000 } 1..2000 ];

      $create->(sub {
        my $go_c = Thread::Queue->new;
        my @grandchildren;
        my $released = 0;
        my $ok = eval {
          # more threads, made from this one before the creator exits, that
          # call the attachment after it has gone
          push @grandchildren, $create->(sub {
            $go_c->dequeue;
            $use->();
          }) for 1..5;
          $from_b->enqueue(threads->tid);
          $to_b->dequeue;  # the thread that created the attachments has gone
          $go_c->enqueue(1) for 1..5;
          $released = 1;

          my $result = $use->();

          # and more made after it has gone (on Windows, where each interpreter
          # has its own heap, this crashed while the creator's was used, gh#439)
          foreach (1..5)
          {
            push @grandchildren, $create->($use) for 1..4;
          }

          my %count;
          while(my $thr = shift @grandchildren)
          {
            my $r = $thr->join;
            $count{defined($r) ? $r : 'died'}++;
          }

          $from_b->enqueue(join ';', $result, map { "$_=$count{$_}" } sort keys %count);
          1;
        };
        unless($ok)
        {
          my $error = $@;
          $go_c->enqueue(1) for 1..5;  # (more than are waiting is harmless)
          eval { $_->join } for @grandchildren;
          $from_b->enqueue("failed: $error");
        }
      });
      1;
    };
    $from_b->enqueue("setup failed: $@") unless $ok;
    1;
  });

  my $tid = $from_b->dequeue;
  unless(ok $tid =~ /^[0-9]+$/, 'nested thread started')
  {
    diag $tid;
    $_->join for threads->list;
    return;
  }
  $a->join;  # the creator of the attachments exits, and is destroyed
  my $b = threads->object($tid);
  $to_b->enqueue('go');
  is $from_b->dequeue, '1,2,class,refused;1,2,class,refused=25', 'attachments still work, custom types are refused, in every thread';
  $b->join;
};

# Runs $setup in a thread, which then creates a second thread and exits.
# Once it has gone, the second thread runs $use and its result is returned.
sub after_creator_exits
{
  my($setup, $use) = @_;
  my $to_b   = Thread::Queue->new;
  my $from_b = Thread::Queue->new;

  my $a = threads->create(sub {
    # (report a failure to set up, rather than leave the other thread waiting)
    unless(eval { $setup->(); 1 })
    {
      $from_b->enqueue("setup failed: $@");
      return;
    }
    threads->create(sub {
      $from_b->enqueue(threads->tid);
      $to_b->dequeue;
      $from_b->enqueue($use->());
    });
    1;
  });

  my $tid = $from_b->dequeue;
  if($tid !~ /^[0-9]+$/)
  {
    $a->join;
    return $tid;
  }
  $a->join;
  my $b = threads->object($tid);
  $to_b->enqueue('go');
  my $result = $from_b->dequeue;
  $b->join;
  $result;
}

subtest 'record metadata used by an inherited attachment' => sub {
  my $result = after_creator_exits(
    sub {
      eval q{
        package ThrRec;
        use FFI::Platypus::Record;
        record_layout(qw( string(16) name sint32 value ));
        1;
      } or die $@;
      my $ffi = FFI::Platypus->new( api => 2, lib => $lib );
      $ffi->type( 'record(ThrRec)' => 'thr_rec_t' );
      $ffi->attach( [ foo_value_get_value => 'nest_rec_value' ] => ['thr_rec_t'] => 'sint32' );
      $ffi->attach( [ foo_value_get_name  => 'nest_rec_name'  ] => ['thr_rec_t'] => 'string' );
    },
    sub {
      my $rec = ThrRec->new( name => 'hello', value => 42 );
      join ',', nest_rec_value($rec), nest_rec_name($rec);
    },
  );
  is $result, '42,hello', 'record passed by value after the thread that made its metadata has exited';
};

subtest 'record defined in a child after the parent loaded the record module' => sub {
  # gh#441: FFI::Platypus::Record::Meta attaches its functions when it is
  # first loaded, here by the parent, and a child must be able to use them
  # to make, use and free metadata of its own.
  eval q{
    package MainRec;
    use FFI::Platypus::Record;
    record_layout_1(qw( string(16) name sint32 value ));
    1;
  } or die $@;
  my $ffi = FFI::Platypus->new( api => 2, lib => $lib );
  $ffi->type( 'record(MainRec)' => 'main_rec_t' );
  my $get_value = $ffi->function( foo_value_get_value => ['main_rec_t'] => 'sint32' );
  is $get_value->call( MainRec->new( name => 'parent', value => 1 ) ), 1, 'parent record before the children';

  my $parent_meta = MainRec->_ffi_meta;
  my $parent_ptr  = $parent_meta->ptr;
  my $parent_size = $parent_meta->size;

  # metadata that is freed, by address, in this interpreter
  my @freed;
  my $orig_free = \&FFI::Platypus::Record::Meta::_free;
  local *FFI::Platypus::Record::Meta::_free = sub { push @freed, ${$_[0]}; $orig_free->(@_) };

  foreach my $n (1..3)
  {
    my $result = in_thread {
      my @r = eval {
        eval qq{
          package WorkerRec$n;
          use FFI::Platypus::Record;
          record_layout_1(qw( string(16) name sint32 value ));
          1;
        } or die $@;
        my $ffi = FFI::Platypus->new( api => 2, lib => $lib );
        $ffi->type( "record(WorkerRec$n)" => 'worker_rec_t' );
        $ffi->type( 'record(MainRec)'     => 'main_rec_t' );
        my @r;
        push @r, $ffi->function( foo_value_get_value => ['worker_rec_t'] => 'sint32' )->call( "WorkerRec$n"->new( name => 'child', value => 40 + $n ) );
        push @r, $ffi->function( foo_value_get_name  => ['worker_rec_t'] => 'string' )->call( "WorkerRec$n"->new( name => 'child', value => 1 ) );
        push @r, $ffi->function( foo_value_get_value => ['main_rec_t'] => 'sint32' )->call( MainRec->new( name => 'x', value => 7 ) );

        # metadata made, used and freed by the child
        my $meta = FFI::Platypus::Record::Meta->new([ 'sint32', 'double' ]);
        my $ptr = $meta->ptr;
        push @r, $meta->ffi_type ? 'ffi_type' : 'no ffi_type';
        push @r, scalar @{ $meta->element_pointers };
        @freed = ();
        undef $meta;
        push @r, "@freed" eq $ptr ? 'own freed' : "own freed: [@freed]";

        # the inherited copy of the parent's metadata is not freed by the child
        @freed = ();
        FFI::Platypus::Record::Meta::DESTROY(MainRec->_ffi_meta);
        push @r, @freed ? "parent freed: [@freed]" : 'parent kept';
        push @r, MainRec->_ffi_meta->size == $parent_size ? 'parent size' : 'parent size changed';
        @r;
      };
      @r ? join(',', @r) : "error: $@";
    };
    is $result, join(',', 40 + $n, 'child', 7, 'ffi_type', 2, 'own freed', 'parent kept', 'parent size'), "worker $n";
  }

  is \@freed, [], 'parent freed nothing';
  is MainRec->_ffi_meta->ptr, $parent_ptr, 'parent metadata unchanged';
  is MainRec->_ffi_meta->size, $parent_size, 'parent metadata still usable';
  is $get_value->call( MainRec->new( name => 'parent', value => 2 ) ), 2, 'parent record after the children';
};

subtest 'bundle finalizers' => sub {
  # On Windows a thread does not see its own working directory in
  # File::Glob (or File::Spec->rel2abs without a base), only that of the
  # process, so building a bundle from a source tree after changing
  # directory, as FFI::Platypus::Bundle does, does not work in a thread
  # there, and this is not tested there.
  skip_all 'building the bundle in a thread does not work on Windows' if $^O =~ /^(?:MSWin32|cygwin|msys)$/;

  my $root = FFI::Temp->newdir;
  mkpath "$root/lib/Foo", 0, oct(755);
  mkpath "$root/ffi", 0, oct(755);

  my $spew = sub {
    my($fn, $content) = @_;
    open my $fh, '>', $fn or die "unable to write $fn: $!";
    print $fh $content;
    close $fh;
  };

  $spew->("$root/lib/Foo/ThrBundle.pm", <<'EOF');
package Foo::ThrBundle;
use strict;
use warnings;
use FFI::Platypus;
sub load
{
  my($class, $name) = @_;
  my $ffi = FFI::Platypus->new( api => 2 );
  $ffi->bundle;
  $ffi->attach( [ bundle_state => $name ] => [] => 'sint32' );
}
1;
EOF

  $spew->("$root/ffi/foo.c", <<'EOF');
#include <ffi_platypus_bundle.h>

static int state = 0;

void ffi_pl_bundle_init(const char *package, int c, void **args) { state = 42; }
void ffi_pl_bundle_fini(const char *package) { state = -1; }
int bundle_state(void) { return state; }
EOF

  $spew->("$root/ffi/foo.fbx", <<'EOF');
use strict;
use warnings;
our $DIR;
{ export => ['ffi_pl_bundle_init','ffi_pl_bundle_fini','bundle_state'], source => ["$DIR/*.c"] };
EOF

  # build the library here, not in a thread
  local @INC = ("$root/lib", @INC);
  my $out = capture_merged { require Foo::ThrBundle; Foo::ThrBundle->load('main_state') };
  is Foo::ThrBundle::main_state(), 42, 'bundle initialized' or diag $out;

  # the thread that creates the second one loads it again, and its
  # finalizer is run when that thread is destroyed
  my $result = after_creator_exits(
    sub { Foo::ThrBundle->load('thr_state') },
    sub { Foo::ThrBundle::thr_state() },
  );
  is $result, 42, 'finalizer has not run while a descendant of its thread can use the library';
};

done_testing;
