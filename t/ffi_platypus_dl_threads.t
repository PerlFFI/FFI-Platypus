use Test2::V0 -no_srand => 1;
use Cwd qw( abs_path );
BEGIN { skip_all 'Test requires a threading Perl' unless eval q{ use threads; 1 } }
use FFI::CheckLib;
use FFI::Platypus::DL;

# On DragonFly BSD the runtime linker aborts the process if a library is
# opened by one thread while another is unloading it, unless Platypus
# prevents that (gh#464).  Nothing else may keep the library open here, as
# then it would never be unloaded.

my $lib = find_lib(lib => 'test', symbol => 'f0', libpath => abs_path('t/ffi'));

# the test framework must be fully loaded before a thread is created
ok $lib, 'found the test library';

sub open_and_close
{
  my($count) = @_;
  my $good = 0;
  for (1..$count)
  {
    my $handle = dlopen($lib, RTLD_PLATYPUS_DEFAULT);
    next unless defined $handle;
    my $address = dlsym($handle, 'f0');
    my $status = dlclose($handle);
    $good++ if $address && $status == 0;
  }
  $good;
}

is open_and_close(10), 10, 'one thread';

my @threads = map { threads->create(sub { open_and_close(500) }) } 1..4;
is [ map { $_->join } @threads ], [ (500) x 4 ], 'threads that run at the same time';

done_testing;
