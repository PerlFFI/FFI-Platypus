use strict; use warnings; use FFI::Platypus;
package T { sub TIESCALAR { my $v = $_[1]; bless \$v } sub FETCH { $main::fetches++; ${$_[0]} } }
our $fetches = 0; my @warn; $SIG{__WARN__} = sub { push @warn, $_[0] =~ s/ at .*//sr };
my @out;
for my $api (1, 2) {
  my $ffi = FFI::Platypus->new(api => $api, lib => [undef]);
  my $p = "A$api";
  $ffi->attach([abs => "${p}::abs"] => ['sint32'] => 'sint32');
  $ffi->attach([labs => "${p}::labs"] => ['sint64'] => 'sint64');
  $ffi->attach([strlen => "${p}::strlen"] => ['string'] => 'uint64');
  $ffi->attach([getenv => "${p}::getenv"] => ['string'] => 'string');
  $ffi->attach([sinf => "${p}::sinf"] => ['float'] => 'float');
  $ffi->attach([strchr => "${p}::strchr"] => ['string','sint32'] => 'opaque');
  $ffi->attach([toupper => "${p}::toupper"] => ['uint32'] => 'uint32');
  no strict 'refs';
  tie my $t, 'T', -9;
  my @cases = (
    [abs => -5], [abs => undef], [abs => ], [abs => 2**33 + 7], [abs => "12abc"], [abs => $t], [abs => -2.7],
    [labs => -2**40], [labs => undef], [labs => "9223372036854775807"],
    [strlen => "hello"], [strlen => 42],
    [getenv => "NO_SUCH_VAR_XYZ"], [getenv => "HOME"],
    [sinf => 1], [sinf => undef],
    [strchr => "abc", ord 'z'], [strchr => "abc", ord 'b'],
    [toupper => -1], [toupper => 97], [toupper => 2**32 + 98],
  );
  for my $c (@cases) {
    my($f, @a) = @$c;
    my @r = &{"${p}::$f"}(@a);
    @r = map { defined $_ ? ($f eq 'strchr' ? 'ptr' : $_) : 'undef' } @r;
    push @out, sprintf "api%d %s(%s) => [%s] n=%d", $api, $f, join(',', map { $_ // 'undef' } @a), join(',', @r), scalar @r;
  }
}
print "$_\n" for @out;
print "fetches=$fetches\nwarnings:\n", map { "  $_" } @warn;
