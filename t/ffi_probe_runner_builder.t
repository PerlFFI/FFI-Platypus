use Test2::V0 -no_srand => 1;
use FFI::Temp;
use Capture::Tiny qw( capture_merged );
use FFI::Probe::Runner::Builder;
use IPC::Cmd qw( can_run );
use lib 't/lib';
use Test::Subprocess;

$FFI::Probe::Runner::Builder::VERBOSE = 1;

my $dir = FFI::Temp->newdir( TEMPLATE => 'test-probe-XXXXXX' );

note "dir = $dir";

my $builder = FFI::Probe::Runner::Builder->new(
  dir => $dir,
);

foreach my $lib (@{ $builder->libs })
{
  note "libs=" . join(' ', @$lib)
}

isa_ok $builder, 'FFI::Probe::Runner::Builder';

my($out1, $exe, $error) = capture_merged {
  my $exe = eval { $builder->build };
  ($exe, $@);
};
note $out1;

is $error, '', 'no error' or diag $out1;

ok -f $exe, "executable exists";
note "exe = $exe";

my $child = run_subprocess($exe, 'verify', 'self');
if($child->launch_ok)
{
  $child->status_is(0, 'verify ok');
  $child->diag_if_failing;
}

if($^O eq 'linux' && can_run('ldd'))
{
  note capture_merged {
    print "+ ldd $exe\n";
    system "ldd", $exe;
    ();
  };
}

done_testing;
