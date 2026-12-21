use Test2::V0 -no_srand => 1;
use Cwd qw( abs_path );
use FFI::Platypus;
use FFI::CheckLib;
use Scalar::Util qw( weaken );
use Config;

# Pointer and array arguments are copied back to Perl after the call.
# Perl code can run between the native buffer being filled and it being
# copied back (overloading, magic or tied elements as the arguments are
# converted, or a closure during the call), and that code may change the
# array or the reference to it.  However much it changes, no more than
# the native buffer holds should be copied back.

my $libtest = find_lib lib => 'test', symbol => 'f0', libpath => abs_path('t/ffi');
my $ffi = FFI::Platypus->new( api => 2, lib => [$libtest] );
$ffi->type('()->void' => 'array_writeback_cb_t');

foreach my $how ('call', 'attach')
{
  subtest $how => sub {

    my $make = sub {
      my $f = $ffi->function(@_);
      $how eq 'call' ? sub { $f->call(@_) } : $f->sub_ref;
    };

    my $sum    = $make->( sint32_sum2          => [ 'sint32[]', 'size_t' ] => 'sint32' );
    my $sum_p  = $make->( sint32_sum2          => [ 'sint32*', 'size_t' ]  => 'sint32' );
    my $fill   = $make->( array_writeback_fill => [ 'sint32[]', 'size_t', 'array_writeback_cb_t' ] => 'void' );
    my $fill_p = $make->( array_writeback_fill => [ 'sint32*', 'size_t', 'array_writeback_cb_t' ]  => 'void' );
    my $null   = $make->( array_writeback_null => [ 'opaque[]', 'size_t', 'array_writeback_cb_t' ] => 'void' );

    subtest 'array grows as it is converted' => sub {
      my @list;
      @list = (Mutate->new(1, sub { push @list, (100) x 1000 }), 2, 3, 4);
      is $sum->(\@list, 4), 10, 'sint32[]';
      is scalar(@list), 1004, 'size';
      is [ @list[0..3] ], [1, 2, 3, 4], 'native elements written back';
      is [ @list[4..$#list] ], [ (100) x 1000 ], 'elements added are unchanged';

      my @list2;
      @list2 = (Mutate->new(1, sub { push @list2, (100) x 1000 }), 2, 3, 4);
      is $sum_p->(\@list2, 4), 10, 'sint32*';
      is [ @list2[4..$#list2] ], [ (100) x 1000 ], 'elements added are unchanged';
    };

    subtest 'array grows during the call' => sub {
      my @list = (0) x 4;
      my $cb = $ffi->closure(sub { push @list, (100) x 1000 });
      $fill->(\@list, 4, $cb);
      is [ @list[0..3] ], [1, 2, 3, 4], 'sint32[]';
      is [ @list[4..$#list] ], [ (100) x 1000 ], 'elements added are unchanged';

      my @list2 = (0) x 4;
      my $cb2 = $ffi->closure(sub { push @list2, (100) x 1000 });
      $fill_p->(\@list2, 4, $cb2);
      is [ @list2[0..3] ], [1, 2, 3, 4], 'sint32*';
      is [ @list2[4..$#list2] ], [ (100) x 1000 ], 'elements added are unchanged';
    };

    subtest 'array shrinks during the call' => sub {
      my @list = (0) x 4;
      my $cb = $ffi->closure(sub { $#list = 1 });
      $fill->(\@list, 4, $cb);
      is \@list, [1, 2], 'only the elements left are written back';
    };

    subtest 'reference changes to a bigger array as it is converted' => sub {
      my $ref;
      my $value = Mutate->new(7, sub { $ref = [ (5) x 100 ] });
      $ref = \$value;
      is $sum_p->($ref, 1), 7, 'sint32*';
      is ref($ref), 'ARRAY', 'now an array';
      is $ref->[0], 7, 'native element written back';
      is [ @{$ref}[1..99] ], [ (5) x 99 ], 'other elements are unchanged';
    };

    subtest 'reference changes during the call' => sub {
      my $ref = [ (0) x 4 ];
      my $cb = $ffi->closure(sub { $ref = [ (5) x 100 ] });
      $fill_p->($ref, 4, $cb);
      is [ @{$ref}[0..3] ], [1, 2, 3, 4], 'native elements written back to the new array';
      is [ @{$ref}[4..99] ], [ (5) x 96 ], 'other elements are unchanged';

      my $empty = [];
      my $scalar = 9;
      my $cb2 = $ffi->closure(sub { $empty = \$scalar });
      $fill_p->($empty, 0, $cb2);
      is $scalar, 9, 'empty array changed to a scalar is not written to';
    };

    # the array is kept alive until the call is done, even if Perl code
    # drops the only reference to it part way through, and freed after
    subtest 'only reference to the array is dropped as it is converted' => sub {
      foreach my $f ([ 'sint32[]', $sum ], [ 'sint32*', $sum_p ])
      {
        my($name, $code) = @$f;
        my $ref;
        my @keep;
        $ref = [ Mutate->new(1, sub { $ref = undef; @keep = map { [ (9) x 300 ] } 1..50 }), (2) x 300 ];
        my $weak = $ref;
        weaken $weak;
        is $code->($ref, 301), 601, "$name: whole array converted";
        is $ref, undef, "$name: reference dropped";
        is [ grep { grep { $_ != 9 } @$_ } @keep ], [], "$name: other arrays unchanged";
        is $weak, undef, "$name: array freed after the call";
      }

      my $ref;
      $ref = [ Mutate->new(1, sub { $ref = undef }), Dies->new ];
      my $weak = $ref;
      weaken $weak;
      like dies { $sum->($ref, 2) }, qr/^die in numify/, 'call dies';
      is $weak, undef, 'array freed after the call dies';
    };

    # opaque values are copied back as integers, so that a pointer that
    # needs more than 53 bits (the precision of a double) is not rounded
    subtest 'opaque values over 53 bits' => sub {
      skip_all 'needs 64 bit pointers and integers'
        unless $ffi->sizeof('opaque') == 8 && $Config{ivsize} == 8;
      my $value = 9223372036854775553;  # 2**63 - 255
      foreach my $name ('opaque[]', 'opaque*')
      {
        my $count = $make->( array_writeback_count => [ $name, 'size_t' ] => 'int' );
        my @array = ($value);
        is $count->(\@array, 1), 1, "$name: passed";
        is "$array[0]", "$value", "$name: copied back unchanged";
      }
    };

    subtest 'only reference to the array is dropped as it is written back' => sub {
      my $ref;
      my @keep;
      $ref = [ Destroy->new(sub { $ref = undef; @keep = map { [ (9) x 300 ] } 1..50 }), (1) x 300 ];
      my $weak = $ref;
      weaken $weak;
      $null->($ref, 301, undef);
      is $ref, undef, 'reference dropped';
      is [ grep { grep { !defined $_ || $_ != 9 } @$_ } @keep ], [], 'other arrays unchanged';
      is $weak, undef, 'array freed after the call';

      # the same, for an array that the reference was changed to during
      # the call, so is not the one that was converted
      my $ref2 = [ (1) x 301 ];
      my @keep2;
      my $weak2;
      my $cb = $ffi->closure(sub {
        $ref2 = [ Destroy->new(sub { $ref2 = undef; @keep2 = map { [ (9) x 300 ] } 1..50 }), (1) x 300 ];
        $weak2 = $ref2;
        weaken $weak2;
      });
      $null->($ref2, 301, $cb);
      is $ref2, undef, 'reference changed during the call, then dropped';
      is [ grep { grep { !defined $_ || $_ != 9 } @$_ } @keep2 ], [], 'other arrays unchanged';
      is $weak2, undef, 'array freed after the call';
    };
  };
}

done_testing;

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

package Destroy;

# runs $code when it is freed
sub new { my($class, $code) = @_; bless { code => $code }, $class }
sub DESTROY { my($self) = @_; $self->{code}->() if $self->{code} }
