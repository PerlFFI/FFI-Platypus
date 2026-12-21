use Test2::V0 -no_srand => 1;
use FFI::Build::Platform;
use Capture::Tiny qw( capture_merged );

subtest basic => sub {

  my $platform = FFI::Build::Platform->new;
  isa_ok $platform, 'FFI::Build::Platform';

  note($platform->diag);
};

subtest 'cc mm works' => sub {

  my $platform = FFI::Build::Platform->new;

  my($out, $cc_mm_works) = capture_merged {
    $platform->cc_mm_works(1);
  };

  note $out;

  ok(defined $cc_mm_works);
  note "cc_mm_works = $cc_mm_works";

};

subtest 'cxxld' => sub {

  # cxx depends on what is installed, so is mocked
  my $mock = mock 'FFI::Build::Platform' => (
    override => [ cxx => sub { [ 'c++' ] } ],
  );

  my $cxxld = sub {
    my($osname, $ld) = @_;
    FFI::Build::Platform->new({ osname => $osname, ld => $ld })->cxxld;
  };

  # on darwin the C compiler in ld is replaced by the C++ compiler, so
  # that the C++ runtime is linked
  is $cxxld->(darwin => 'cc'), [ 'c++' ], 'darwin: cc';
  is $cxxld->(darwin => 'clang'), [ 'c++' ], 'darwin: clang';
  is $cxxld->(darwin => 'env MACOSX_DEPLOYMENT_TARGET=10.3 cc'), [ 'env', 'MACOSX_DEPLOYMENT_TARGET=10.3', 'c++' ], 'darwin: env cc';

  # gh#400
  is $cxxld->(darwin => 'env MACOSX_DEPLOYMENT_TARGET=10.3 /usr/bin/cc'), [ 'env', 'MACOSX_DEPLOYMENT_TARGET=10.3', 'c++' ], 'darwin: env /usr/bin/cc';
  is $cxxld->(darwin => '/usr/bin/clang'), [ 'c++' ], 'darwin: /usr/bin/clang';

  # environment assignments and options are not the compiler
  is $cxxld->(darwin => 'env CCACHE_CC=/usr/bin/cc /usr/bin/cc'), [ 'env', 'CCACHE_CC=/usr/bin/cc', 'c++' ], 'darwin: env assignment is kept';
  is $cxxld->(darwin => '/usr/bin/cc -B/opt/local/bin/gcc'), [ 'c++', '-B/opt/local/bin/gcc' ], 'darwin: option is kept';

  is $cxxld->(darwin => '/usr/bin/ld'), [ '/usr/bin/ld' ], 'darwin: something else is kept';
  is $cxxld->(linux => '/usr/bin/cc'), [ 'c++' ], 'linux: the C++ compiler';
};

done_testing;
