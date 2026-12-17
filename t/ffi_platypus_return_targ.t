use Test2::V0 -no_srand => 1;
use Cwd qw( abs_path );
use FFI::Platypus;
use FFI::CheckLib;

# Numeric return values are returned through the calling op's target SV
# (as PUSHi / PUSHn do in ordinary XS) when there is one, and through a
# new mortal SV otherwise.  Make sure values returned from the same call
# site never alias each other, keep no stale numeric state, and assign
# to magical targets exactly as before.

my $libtest;
BEGIN { $libtest = find_lib lib => 'test', symbol => 'f0', libpath => abs_path('t/ffi') }

my $ffi;

# named attached functions, attached at compile time so they can be
# called as ordinary named subs
BEGIN {
  $ffi = FFI::Platypus->new( api => 2, lib => [$libtest] );
  foreach my $type (qw( sint8 uint8 sint16 uint16 sint32 uint32 sint64 uint64 float double ))
  {
    $ffi->attach( [ "${type}_add" => "main::targ_${type}_add" ] => [ $type, $type ] => $type );
  }
  $ffi->attach( [ f0 => 'main::targ_f0' ] => [ 'uint8' ] => 'uint8' );
}

# numbers are compared as strings, so that 64 bit values (which are
# Math::Int64 objects on perls with 32 bit IVs) compare exactly
sub strs { [ map { "$_" } @_ ] }

my %f = map {
  $_ => $ffi->function( "${_}_add" => [ $_, $_ ] => $_ )
} qw( sint8 uint8 sint16 uint16 sint32 uint32 sint64 uint64 float double );

my %sub_ref = map { $_ => $f{$_}->sub_ref } keys %f;

my %named = (
  sint8  => \&targ_sint8_add,  uint8  => \&targ_uint8_add,
  sint16 => \&targ_sint16_add, uint16 => \&targ_uint16_add,
  sint32 => \&targ_sint32_add, uint32 => \&targ_uint32_add,
  sint64 => \&targ_sint64_add, uint64 => \&targ_uint64_add,
  float  => \&targ_float_add,  double => \&targ_double_add,
);

subtest 'invocation paths' => sub {

  subtest 'named attached sub' => sub {
    is [ map { targ_sint32_add($_, 1) } 1..3 ], [ 2, 3, 4 ], 'map';
    my @refs = map { \ targ_sint32_add($_, 1) } 1..3;
    is [ map { $$_ } @refs ], [ 2, 3, 4 ], 'refs';
    my @list = ( targ_sint32_add(1, 1), targ_sint32_add(2, 1) );
    is \@list, [ 2, 3 ], 'one expression';
    my $x = targ_double_add(0.5, 0);
    my $y = targ_double_add(1.5, 0);
    is [ $x, $y ], [ 0.5, 1.5 ], 'copies';
    my $sum = 0;
    $sum += targ_sint32_add($_, 0) for 1..4;
    is $sum, 10, 'loop';
  };

  subtest '$f->call' => sub {
    my $f = $f{sint32};
    is [ map { $f->call($_, 1) } 1..3 ], [ 2, 3, 4 ], 'map';
    my @refs = map { \ $f->call($_, 1) } 1..3;
    is [ map { $$_ } @refs ], [ 2, 3, 4 ], 'refs';
    my @list = ( $f->call(1, 1), $f->call(2, 1) );
    is \@list, [ 2, 3 ], 'one expression';
  };

  subtest '$f->(...)' => sub {
    my $f = $f{sint32};
    is [ map { $f->($_, 1) } 1..3 ], [ 2, 3, 4 ], 'map';
    my @refs = map { \ $f->($_, 1) } 1..3;
    is [ map { $$_ } @refs ], [ 2, 3, 4 ], 'refs';
  };

  subtest 'sub_ref' => sub {
    my $f = $sub_ref{sint32};
    is [ map { $f->($_, 1) } 1..3 ], [ 2, 3, 4 ], 'map';
    my @refs = map { \ $f->($_, 1) } 1..3;
    is [ map { $$_ } @refs ], [ 2, 3, 4 ], 'refs';
    my @list = ( $f->(1, 1), $f->(2, 1) );
    is \@list, [ 2, 3 ], 'one expression';
  };

  subtest 'called from C with call_sv (no target SV)' => sub {
    # the closure is the attached function itself, so the native code
    # calls the FFI XSUB directly through call_sv, which has no target
    my $closure = $ffi->closure(\&targ_f0);
    my $call = $ffi->function( closure_call_closure_immediate => [ '(sint32)->sint32', 'sint32' ] => 'sint32' );
    is [ map { $call->call($closure, $_) } 0, 1, 200, 7, 255 ], [ 0, 1, 200, 7, 255 ], 'values';
  };

};

subtest 'magical targets' => sub {

  foreach my $how (qw( named call ))
  {
    subtest $how => sub {
      my %c = $how eq 'named' ? %named : map { my $f = $f{$_}; $_ => sub { $f->call(@_) } } keys %f;

      subtest 'tied scalar' => sub {
        tie my $t, 'CountingScalar';
        $t = $c{sint32}->(1, 2);
        is [ tied($t)->stores ], [ 3 ], 'STORE called once with the result';
        $t = $c{double}->(0.25, 0.5);
        is [ tied($t)->stores ], [ 3, 0.75 ], 'STORE called once more';
        $t = $c{uint64}->('18446744073709551000', '615');
        is strs( (tied($t)->stores)[2] ), [ '18446744073709551615' ], 'uint64 above IV_MAX';
        is scalar(tied($t)->stores), 3, 'three STOREs in all';
        is "$t", '18446744073709551615', 'FETCH';
      };

      subtest 'tied hash element' => sub {
        tie my %h, 'CountingHash';
        $h{a} = $c{sint32}->(1, 2);
        $h{b} = $c{sint32}->(-5, 2);
        is [ tied(%h)->stores ], [ [ a => 3 ], [ b => -3 ] ], 'STORE called once per assignment';
      };

      subtest 'tied array element' => sub {
        tie my @a, 'CountingArray';
        $a[0] = $c{double}->(1.5, 0);
        $a[1] = $c{double}->(-2.25, 0);
        is [ tied(@a)->stores ], [ [ 0 => 1.5 ], [ 1 => -2.25 ] ], 'STORE called once per assignment';
      };
    };
  }

};

subtest 'changing values at one call site' => sub {

  my %cases = (
    sint8  => [ [ 1, 2 => 3 ], [ -100, -28 => -128 ], [ 127, 0 => 127 ], [ -1, 0 => -1 ] ],
    uint8  => [ [ 1, 2 => 3 ], [ 200, 55 => 255 ], [ 0, 0 => 0 ] ],
    sint16 => [ [ 1, 2 => 3 ], [ -32000, -768 => -32768 ], [ 32767, 0 => 32767 ] ],
    uint16 => [ [ 1, 2 => 3 ], [ 65000, 535 => 65535 ], [ 0, 0 => 0 ] ],
    sint32 => [ [ 1, 2 => 3 ], [ -2147483000, -648 => -2147483648 ], [ 2147483647, 0 => 2147483647 ], [ -1, 0 => -1 ] ],
    uint32 => [ [ 1, 2 => 3 ], [ 4294967000, 295 => 4294967295 ], [ 0, 0 => 0 ] ],
    sint64 => [
      [ 1, 2 => 3 ],
      [ '-9223372036854775800', '-8' => '-9223372036854775808' ],
      [ '9223372036854775800', '7' => '9223372036854775807' ],
      [ -1, 0 => -1 ],
    ],
    uint64 => [
      # alternate values that fit in an IV with ones that need a UV
      [ 1, 2 => 3 ],
      [ '9223372036854775800', '100' => '9223372036854775900' ],
      [ 5, 0 => 5 ],
      [ '18446744073709551000', '615' => '18446744073709551615' ],
      [ 0, 0 => 0 ],
      [ '9223372036854775807', '1' => '9223372036854775808' ],
    ],
    float  => [ [ 1, 2 => 3 ], [ 0.5, 0.25 => 0.75 ], [ -1.5, -0.25 => -1.75 ], [ 0, 0 => 0 ] ],
    # large values must be exactly representable as a C double, since
    # perls built with long doubles or quadmath have a more precise NV
    double => [ [ 1, 2 => 3 ], [ 0.5, 0.25 => 0.75 ], [ -1.5, -0.25 => -1.75 ], [ 2**1000, 0 => 2**1000 ], [ 0, 0 => 0 ] ],
  );

  foreach my $type (sort keys %cases)
  {
    my @cases = @{ $cases{$type} };
    my @expected = map { $_->[2] } @cases;

    my %paths = (
      named   => $named{$type},
      call    => do { my $f = $f{$type}; sub { $f->call(@_) } },
      sub_ref => $sub_ref{$type},
    );

    foreach my $path (sort keys %paths)
    {
      my $code = $paths{$path};

      # the same call site (the single call inside this loop body)
      # returns each value in turn
      my(@immediate, @kept, @refs);
      foreach my $case (@cases)
      {
        my $r = $code->($case->[0], $case->[1]);
        push @immediate, "$r";
        push @kept, $r;
        push @refs, \ $code->($case->[0], $case->[1]);
      }

      is \@immediate, strs(@expected), "$type $path immediate";
      is strs(@kept), strs(@expected), "$type $path retained";
      is strs(map { $$_ } @refs), strs(@expected), "$type $path refs";
      is strs(map { $code->($_->[0], $_->[1]) } @cases), strs(@expected), "$type $path map";
    }
  }

};

done_testing;

package CountingScalar;

sub TIESCALAR { bless { stores => [] }, shift }
sub STORE     { push @{ $_[0]{stores} }, $_[1]; $_[0]{value} = $_[1] }
sub FETCH     { $_[0]{value} }
sub stores    { @{ $_[0]{stores} } }

package CountingHash;

sub TIEHASH { bless { stores => [], h => {} }, shift }
sub STORE   { push @{ $_[0]{stores} }, [ $_[1], $_[2] ]; $_[0]{h}{$_[1]} = $_[2] }
sub FETCH   { $_[0]{h}{$_[1]} }
sub stores  { @{ $_[0]{stores} } }

package CountingArray;

sub TIEARRAY  { bless { stores => [], a => [] }, shift }
sub STORE     { push @{ $_[0]{stores} }, [ $_[1], $_[2] ]; $_[0]{a}[$_[1]] = $_[2] }
sub FETCH     { $_[0]{a}[$_[1]] }
sub FETCHSIZE { scalar @{ $_[0]{a} } }
sub STORESIZE { $#{ $_[0]{a} } = $_[1] - 1 }
sub stores    { @{ $_[0]{stores} } }
