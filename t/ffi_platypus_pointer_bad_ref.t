use Test2::V0 -no_srand => 1;
use Cwd qw( abs_path );
use FFI::Platypus;
use FFI::CheckLib;

# A pointer argument takes a reference to a scalar, or (with api 2) a
# reference to an array.  Any other reference is passed as NULL, with a
# warning.

my $libtest = find_lib lib => 'test', symbol => 'f0', libpath => abs_path('t/ffi');

foreach my $api (1, 2)
{
  subtest "api = $api" => sub {
    my $ffi = FFI::Platypus->new( api => $api, lib => [$libtest] );
    my $is_null = $ffi->function( pointer_is_null => [ 'sint32*' ] => 'int' );
    my $expected = $api >= 2
      ? qr/argument type not a reference to scalar or array \(0\)/
      : qr/argument type not a reference to scalar \(0\)/;

    foreach my $ref ({ a => 1 }, sub { 1 })
    {
      my $name = ref $ref;
      my $ret;
      my $warnings = warnings { $ret = $is_null->call($ref) };
      is $ret, 1, "$name is passed as NULL";
      is $warnings, [ match $expected ], "$name warns";
    }

    is $is_null->call(\1), 0, 'scalar reference is not NULL';
  };
}

done_testing;
