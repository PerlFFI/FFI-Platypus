use Test2::V0 -no_srand => 1;
use Cwd qw( abs_path );
BEGIN { skip_all 'Test requires a threading Perl' unless eval q{ use threads; 1 } }
use FFI::CheckLib;
use FFI::Platypus;

my $lib = find_lib(lib => 'test', symbol => 'f0', libpath => abs_path('t/ffi'));

# gh#417: type and function objects that exist when a thread is created
# must not be freed (or used) by the child thread.
my $ffi = FFI::Platypus->new( api => 2, lib => $lib );
my $f   = $ffi->function( f0 => ['uint8'] => 'uint8' );

ok 1, 'loaded';

is(threads->create(sub { 1 })->join, 1, 'create and join a thread');

is(
  threads->create(sub {
    my $ffi2 = FFI::Platypus->new( api => 2, lib => $lib );
    $ffi2->function( f0 => ['uint8'] => 'uint8' )->call(5);
  })->join,
  5,
  'fresh function in the child',
);

is $f->call(7), 7, 'parent function still works';
is $ffi->function( f0 => ['uint8'] => 'uint8' )->call(8), 8, 'parent can still make functions';

done_testing;
