use Test2::V0 -no_srand => 1;
use Cwd qw( abs_path );
use FFI::Platypus;
use FFI::CheckLib;
use Tie::Array;

# Array arguments are copied to and from native arrays one element at a
# time.  Ordinary arrays have their elements read straight from the
# array's storage, and everything else (magical arrays, holes, elements
# past the end and so on) goes through av_fetch.  These tests check that
# both behave as av_fetch always has, including when converting an
# element runs Perl code that changes the array.

my $libtest = find_lib lib => 'test', symbol => 'f0', libpath => abs_path('t/ffi');
my $ffi = FFI::Platypus->new( api => 2, lib => [$libtest] );

foreach my $how ('call', 'attach')
{
  subtest $how => sub {

    my $make = sub {
      my $f = $ffi->function(@_);
      # with call, warnings about undefined elements are reported at
      # this line, so the tests that expect them cannot turn them off
      $how eq 'call' ? sub { no warnings 'uninitialized'; $f->call(@_) } : $f->sub_ref;
    };

    my $sum    = $make->( sint32_sum2      => [ 'sint32[]', 'size_t' ] => 'sint32' );
    my $sum_p  = $make->( sint32_sum2      => [ 'sint32*', 'size_t' ]  => 'sint32' );
    my $usum   = $make->( uint32_sum2      => [ 'uint32[]', 'size_t' ] => 'uint32' );
    my $u8sum  = $make->( uint8_sum2       => [ 'uint8[]', 'size_t' ]  => 'uint8' );
    my $sum10  = $make->( sint32_sum       => [ 'sint32[10]' ]         => 'sint32' );
    my $inc10  = $make->( sint32_array_inc => [ 'sint32[10]' ]         => 'void' );
    my $uinc10 = $make->( uint32_array_inc => [ 'uint32[10]' ]         => 'void' );
    my $inc_p  = $make->( sint32_array_inc => [ 'sint32*' ]            => 'void' );
    my $cmp    = $make->( memcmp4          => [ 'sint32[]', 'size_t', 'sint32[]', 'size_t' ] => 'int' );

    subtest 'ordinary arrays' => sub {
      is $sum->([1..10], 10), 55, 'sint32[]';
      is $sum_p->([1..10], 10), 55, 'sint32*';
      is $usum->([1..10], 10), 55, 'uint32[]';
      is $usum->([4294967295, 1], 2), 0, 'uint32[] wraps';
      is $u8sum->([200, 100], 2), 44, 'uint8[] wraps';
      is $sum10->([1..10]), 55, 'sint32[10]';

      my @list = (1..10);
      $inc10->(\@list);
      is \@list, [2..11], 'write back';
      $uinc10->(\@list);
      is \@list, [3..12], 'write back, unsigned';
      $inc_p->(\@list);
      is \@list, [4..13], 'write back, pointer';
    };

    subtest 'values that are not plain integers' => sub {
      is $sum->([ '1', '2.7', 3.2, ' 4 ' ], 4), 10, 'strings and floats';
      is $usum->([ '7', 3.9 ], 2), 10, 'strings and floats, unsigned';
      is $usum->([ -1, 1 ], 2), 0, 'negative to unsigned';
      no warnings 'uninitialized';
      is $sum->([ 1, undef, 3 ], 3), 4, 'undef';
    };

    subtest 'holes and short arrays' => sub {
      no warnings 'uninitialized';

      my @holes;
      $holes[0] = 1;
      $holes[3] = 4;
      is $sum->(\@holes, 4), 5, 'holes read as zero';
      ok exists $holes[1], 'holes are filled in, as av_fetch does';
      is scalar(@holes), 4, 'same size';

      my @short = (1, 2, 3);
      is $sum10->(\@short), 6, 'short fixed size array';
      is scalar(@short), 10, 'extended to the fixed size, as av_fetch does';

      my @short2 = (1, 2, 3);
      $inc10->(\@short2);
      is \@short2, [2, 3, 4, (1) x 7], 'short fixed size array written back';

      my @empty;
      is $sum->(\@empty, 0), 0, 'empty';

      my @empty10;
      is $sum10->(\@empty10), 0, 'empty fixed size array';
      is \@empty10, [ (0) x 10 ], 'extended to the fixed size, and written back';

      my @empty10b;
      $inc10->(\@empty10b);
      is \@empty10b, [ (1) x 10 ], 'empty fixed size array written back';
    };

    subtest 'tied array' => sub {
      tie my @tied, 'Tie::StdArray';
      @tied = (1..10);
      is $sum->(\@tied, 10), 55, 'sint32[]';
      is $usum->(\@tied, 10), 55, 'uint32[]';
      is $sum10->(\@tied), 55, 'sint32[10]';
      is scalar(@tied), 10, 'same size';
    };

    subtest 'magical elements' => sub {
      # FETCH always gives 10, whatever is stored
      my @list = (1, 2, 3);
      tie $list[1], 'Fixed', 10;
      is $sum->(\@list, 3), 14, 'tied element is fetched';
      is $usum->(\@list, 3), 14, 'tied element is fetched, unsigned';
      is $list[1], 10, 'still tied';
      untie $list[1];
      is $sum->(\@list, 3), 14, 'untied';
    };

    subtest 'overloaded values' => sub {
      my @list = (1, Num->new(20), 300);
      is $sum->(\@list, 3), 321, 'sint32[]';
      is $usum->(\@list, 3), 321, 'uint32[]';
    };

    subtest 'read only values' => sub {
      # arrays are always written back after the call, so a read only
      # element dies then, even if the native function did not change it
      my @list = (1..10);
      Internals::SvREADONLY($list[3], 1);
      like dies { $sum->(\@list, 10) }, qr/Modification of a read-only value/, 'sint32[] dies';
      like dies { $usum->(\@list, 10) }, qr/Modification of a read-only value/, 'uint32[] dies';
      like dies { $inc10->(\@list) }, qr/Modification of a read-only value/, 'sint32[10] dies';
      is $list[3], 4, 'read only element unchanged';
      is $list[0], 2, 'elements before it were written back';
    };

    subtest 'aliasing' => sub {
      my @list = (1..8);
      is $cmp->(\@list, 32, \@list, 32), 0, 'same array twice';
      my $elem = 5;
      my @two = ($elem, $elem);
      is $sum->(\@two, 2), 10, 'same value twice';
    };

    subtest '@_' => sub {
      my $f = sub { $sum->(\@_, scalar @_) };
      is $f->(1..10), 55, 'read';
      my $g = sub { $inc10->(\@_); [@_] };
      my @list = (1..10);
      is $g->(@list), [2..11], 'write back';
      is \@list, [2..11], 'aliased to the caller';
    };

    subtest 'converting an element changes the array' => sub {
      # grows the array (reallocating its storage) while element 0 is
      # converted; the later elements are read from the new storage
      my @grow;
      @grow = (Mutate->new(1, sub { push @grow, (100) x 1000; $grow[1] = $grow[2] = $grow[3] = 100 }), 2, 3, 4);
      is $sum->(\@grow, 4), 301, 'grow';

      # shrinks the array while element 0 is converted; the later
      # elements are gone, and are filled in again as undef
      my @shrink;
      @shrink = (Mutate->new(1, sub { $#shrink = 0 }), 2, 3, 4);
      {
        no warnings 'uninitialized';
        is $sum->(\@shrink, 4), 1, 'shrink';
      }
      is scalar(@shrink), 4, 'filled in again';

      # replaces the later elements
      my @replace;
      @replace = (Mutate->new(1, sub { $replace[$_] = 1000 for 1..3 }), 2, 3, 4);
      is $sum->(\@replace, 4), 3001, 'replace';

      # unsigned, and pointer
      my @grow2;
      @grow2 = (Mutate->new(1, sub { push @grow2, (100) x 1000; $grow2[1] = $grow2[2] = $grow2[3] = 100 }), 2, 3, 4);
      is $usum->(\@grow2, 4), 301, 'grow, unsigned';
      my @grow3;
      @grow3 = (Mutate->new(1, sub { push @grow3, (100) x 1000; $grow3[1] = $grow3[2] = $grow3[3] = 100 }), 2, 3, 4);
      is $sum_p->(\@grow3, 4), 301, 'grow, pointer';
    };

    subtest 'nested calls and exceptions while converting' => sub {
      my @inner;
      my @list = (Mutate->new(1, sub { push @inner, $sum->([1..100], 100), $usum->([1..10], 10) }), 2, 3);
      is $sum->(\@list, 3), 6, 'outer';
      is \@inner, [5050, 55], 'inner calls';

      my @dies = (1, 2, Dies->new, 4);
      like dies { $sum->(\@dies, 4) }, qr/^die in numify/, 'dies';
      like dies { $usum->(\@dies, 4) }, qr/^die in numify/, 'dies, unsigned';
      is scalar(@dies), 4, 'array unchanged';
      is $sum->([1..10], 10), 55, 'later call';
    };
  };
}

done_testing;

package Fixed;

sub TIESCALAR { my($class, $value) = @_; bless \$value, $class }
sub FETCH     { my($self) = @_; $$self }
sub STORE     { }

package Num;

use overload
  '0+'     => sub { ${$_[0]} },
  'bool'   => sub { 1 },
  fallback => 1;

sub new { my($class, $value) = @_; bless \$value, $class }

package Mutate;

# numifies to $value, running $code the first time it is numified
use overload
  '0+'     => sub { my($self) = @_; if(my $code = delete $self->{code}) { $code->() } $self->{value} },
  'bool'   => sub { 1 },
  fallback => 1;

sub new { my($class, $value, $code) = @_; bless { value => $value, code => $code }, $class }

package Dies;

use overload
  '0+'     => sub { die "die in numify\n" },
  'bool'   => sub { 1 },
  fallback => 1;

sub new { my($class) = @_; bless {}, $class }
