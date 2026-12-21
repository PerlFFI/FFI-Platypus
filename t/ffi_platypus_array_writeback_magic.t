use Test2::V0 -no_srand => 1;
use Cwd qw( abs_path );
use FFI::Platypus;
use FFI::CheckLib;
use Scalar::Util qw( weaken );

# Values that the native code writes to a pointer or array argument are
# copied back to Perl after the call, as an assignment would, so that
# STORE is called for a tied array, a tied element of an ordinary array,
# or a tied scalar (gh#448).

my $libtest = find_lib lib => 'test', symbol => 'f0', libpath => abs_path('t/ffi');
my $ffi = FFI::Platypus->new( api => 2, lib => [$libtest] );
$ffi->type('()->void' => 'array_writeback_cb_t');

sub show { [ map { defined $_ ? $_ : 'undef' } @_ ] }

foreach my $how ('call', 'attach')
{
  subtest $how => sub {

    my $make = sub {
      my $f = $ffi->function(@_);
      $how eq 'call' ? sub { $f->call(@_) } : $f->sub_ref;
    };

    my $sum    = $make->( sint32_sum2             => [ 'sint32[]', 'size_t' ] => 'sint32' );
    my $fill   = $make->( array_writeback_fill    => [ 'sint32[]', 'size_t', 'array_writeback_cb_t' ] => 'void' );
    my $fill_p = $make->( array_writeback_fill    => [ 'sint32*', 'size_t', 'array_writeback_cb_t' ]  => 'void' );
    my $null   = $make->( array_writeback_null    => [ 'opaque[]', 'size_t', 'array_writeback_cb_t' ] => 'void' );
    my $null_s = $make->( array_writeback_null    => [ 'string[]', 'size_t', 'array_writeback_cb_t' ] => 'void' );
    my $string = $make->( string_array_arg_update => [ 'string[2]' ] => 'void' );

    subtest 'values are read with FETCH' => sub {
      my $sum_p = $make->( sint32_sum2 => [ 'sint32*', 'size_t' ] => 'sint32' );

      tie my @array, 'LogArray';
      @array = (1, 2, 3);
      is $sum->(\@array, 3), 6, 'tied array (sint32[])';
      is $sum_p->(\@array, 3), 6, 'tied array (sint32*)';

      my @array2 = (1, 0, 3);
      tie $array2[1], 'LogScalar';
      $array2[1] = 2;
      is $sum->(\@array2, 3), 6, 'tied element';
    };

    # opaque and string values are checked for definedness before they
    # are converted, which has to look at the value that FETCH returns
    # now, not at one that was fetched before
    subtest 'opaque and string values are read with FETCH' => sub {
      my $count   = $make->( array_writeback_count  => [ 'opaque[]', 'size_t' ] => 'int' );
      my $strlen  = $make->( array_writeback_strlen => [ 'string[]', 'size_t' ] => 'int' );
      my $count_p = $make->( array_writeback_count  => [ 'opaque*', 'size_t' ]  => 'int' );
      my $count_s = $make->( array_writeback_count  => [ 'string*', 'size_t' ]  => 'int' );
      my $strlen_p = $make->( array_writeback_strlen => [ 'string*', 'size_t' ]  => 'int' );
      my $sum_p   = $make->( sint32_sum2            => [ 'sint32*', 'size_t' ]  => 'sint32' );

      tie my @array, 'BackedArray', [ 5, 6 ];
      is $count->(\@array, 2), 2, 'tied array (opaque[])';
      tie my @array2, 'BackedArray', [ 'abc', 'de' ];
      is $strlen->(\@array2, 2), 5, 'tied array (string[])';

      # a value that was fetched before, and has changed since
      foreach my $f ([ 'opaque[]', $count, 5, 1 ], [ 'string[]', $strlen, 'abc', 3 ])
      {
        my($name, $code, $value, $expected) = @$f;
        my $backing;
        my @array3 = (undef);
        tie $array3[0], 'Backed', \$backing;
        my $stale = $array3[0];
        $backing = $value;
        is $code->(\@array3, 1), $expected, "tied element, was undef ($name)";

        $backing = $value;
        $stale = $array3[0];
        $backing = undef;
        is $code->(\@array3, 1), 0, "tied element, now undef ($name)";
      }

      my $backing;
      tie my $scalar, 'Backed', \$backing;
      my $stale = $scalar;
      $backing = 7;
      $Backed::fetches = 0;
      is $sum_p->(\$scalar, 1), 7, 'tied scalar, was undef (sint32*)';
      is $Backed::fetches, 1, 'FETCH called once';

      $stale = $scalar;
      $backing = 'abc';
      is $strlen_p->(\$scalar, 1), 3, 'tied scalar, was a number (string*)';

      $stale = $scalar;
      $backing = undef;
      is $count_p->(\$scalar, 1), 0, 'tied scalar, now undef (opaque*)';
      $backing = 'abc';
      $stale = $scalar;
      $backing = undef;
      is $count_s->(\$scalar, 1), 0, 'tied scalar, now undef (string*)';
    };

    foreach my $f ([ 'sint32[]', $fill ], [ 'sint32*', $fill_p ])
    {
      my($name, $code) = @$f;

      subtest "tied array ($name)" => sub {
        my $tied = tie my @array, 'LogArray';
        @array = (0, 0, 0);
        @LogArray::log = ();
        $code->(\@array, 3, undef);
        is \@array, [1, 2, 3], 'values';
        is \@LogArray::log, [ 'STORE 0 1', 'STORE 1 2', 'STORE 2 3' ], 'STORE called for each element';
        is $tied->{array}, [1, 2, 3], 'stored in the tied object';
      };

      subtest "tied element ($name)" => sub {
        my @array = (0, 0, 0);
        my $tied = tie $array[1], 'LogScalar';
        $array[1] = 0;
        @LogScalar::log = ();
        $code->(\@array, 3, undef);
        is \@array, [1, 2, 3], 'values';
        is \@LogScalar::log, [ 'STORE 2' ], 'STORE called';
        is $$tied, 2, 'stored in the tied object';
      };
    }

    subtest 'strings' => sub {
      my $tied = tie my @array, 'LogArray';
      @array = ('a', 'b');
      @LogArray::log = ();
      $string->(\@array);
      is \@array, [ 'one', 'two' ], 'tied array';
      is \@LogArray::log, [ 'STORE 0 one', 'STORE 1 two' ], 'STORE called for each element';

      my @array2 = ('a', 'b');
      my $tied2 = tie $array2[0], 'LogScalar';
      $array2[0] = 'a';
      @LogScalar::log = ();
      $string->(\@array2);
      is \@array2, [ 'one', 'two' ], 'tied element';
      is \@LogScalar::log, [ 'STORE one' ], 'STORE called';
      is $$tied2, 'one', 'stored in the tied object';
    };

    # opaque and string values that are not NULL, for arrays and for
    # array references passed as pointers
    foreach my $type ('opaque', 'string')
    {
      my $expected = $type eq 'opaque' ? [ 1, 2, 3 ] : [ 'zero', 'one', 'two' ];
      my $c_function = $type eq 'opaque' ? 'array_writeback_pointers' : 'array_writeback_strings';

      foreach my $name ("${type}[]", "${type}*")
      {
        my $code = $make->( $c_function => [ $name, 'size_t' ] => 'void' );

        subtest "not NULL ($name)" => sub {
          my @array = (undef) x 3;
          $code->(\@array, 3);
          is \@array, $expected, 'ordinary array';

          tie my @array2, 'LogArray';
          @array2 = (undef) x 3;
          @LogArray::log = ();
          $code->(\@array2, 3);
          is \@array2, $expected, 'tied array';
          is \@LogArray::log, [ map { "STORE $_ $expected->[$_]" } 0..2 ], 'STORE called for each element';
        };
      }
    }

    foreach my $f ([ 'opaque[]', $null ], [ 'string[]', $null_s ])
    {
      my($name, $code) = @$f;

      subtest "NULL ($name)" => sub {
        my $tied = tie my @array, 'LogArray';
        @array = (1, 2);
        @LogArray::log = ();
        ok lives { $code->(\@array, 2, undef) }, 'tied array';
        is show(@array), [ 'undef', 'undef' ], 'values';
        is \@LogArray::log, [ 'STORE 0 undef', 'STORE 1 undef' ], 'STORE called for each element';

        my @array2 = (1, 2);
        my $tied2 = tie $array2[0], 'LogScalar';
        $array2[0] = 1;
        @LogScalar::log = ();
        $code->(\@array2, 2, undef);
        is show(@array2), [ 'undef', 'undef' ], 'tied element';
        is \@LogScalar::log, [ 'STORE undef' ], 'STORE called';
        ok tied($array2[0]), 'still tied';

        # the elements of an ordinary array are set to undef, and can be
        # assigned to afterwards
        my @array3 = (1, 2);
        $code->(\@array3, 2, undef);
        is show(@array3), [ 'undef', 'undef' ], 'ordinary array';
        ok lives { @array3 = (3, 4) }, 'elements can be assigned to';
        is \@array3, [ 3, 4 ], 'assigned';
      };
    }

    subtest 'tied scalar (sint32*)' => sub {
      my $tied = tie my $scalar, 'LogScalar';
      $scalar = 0;
      @LogScalar::log = ();
      $fill_p->(\$scalar, 1, undef);
      is $scalar, 1, 'value';
      is \@LogScalar::log, [ 'STORE 1' ], 'STORE called';
    };

    # where IVs are not 64 bits, 64 bit integers are set differently
    subtest '64 bit integers (sint64*)' => sub {
      my $inc = $make->( sint64_inc => [ 'sint64*', 'sint64' ] => 'opaque' );

      my $tied = tie my $scalar, 'LogScalar';
      $scalar = 1;
      @LogScalar::log = ();
      $inc->(\$scalar, 2);
      is $scalar, 3, 'tied scalar';
      is \@LogScalar::log, [ 'STORE 3' ], 'STORE called once';

      my $tied2 = tie my @array, 'LogArray';
      @array = (1);
      @LogArray::log = ();
      $inc->(\@array, 2);
      is \@array, [ 3 ], 'tied array';
      is \@LogArray::log, [ 'STORE 0 3' ], 'STORE called once';
    };

    # STORE can run any Perl code

    subtest 'STORE dies' => sub {
      my @array = (0, 0, 0);
      tie $array[1], 'LogScalar', sub { die "die in STORE\n" };
      like dies { $fill->(\@array, 3, undef) }, qr/^die in STORE/, 'call dies';
      is $array[0], 1, 'elements before were written back';

      my @plain = (0, 0, 0);
      $fill->(\@plain, 3, undef);
      is \@plain, [ 1, 2, 3 ], 'the next call works';
    };

    subtest 'STORE calls another native function' => sub {
      my @inner = (10, 20, 30);
      my $inner_sum;
      my @array = (0, 0, 0);
      tie $array[0], 'LogScalar', sub { $inner_sum = $sum->(\@inner, 3) };
      $fill->(\@array, 3, undef);
      is $inner_sum, 60, 'inner call';
      is \@array, [ 1, 2, 3 ], 'values';
    };

    subtest 'STORE resizes the array' => sub {
      my @array;
      @array = (0, 0, 0, 0);
      tie $array[0], 'LogScalar', sub { push @array, (100) x 1000 };
      $fill->(\@array, 4, undef);
      is [ @array[0..3] ], [ 1, 2, 3, 4 ], 'grown: values';
      is [ @array[4..$#array] ], [ (100) x 1000 ], 'grown: elements added are unchanged';

      my @array2;
      @array2 = (0, 0, 0, 0);
      tie $array2[1], 'LogScalar', sub { @array2 = () };
      $fill->(\@array2, 4, undef);
      is scalar(@array2), 4, 'cleared: no more elements than were passed';
      is show(@array2), [ 'undef', 'undef', 3, 4 ], 'cleared: the elements after are written back';

      # each STORE clears the array, then stores its own element, as it
      # would for an assignment to the elements in Perl
      my $tied = tie my @array3, 'LogArray';
      @array3 = (0, 0, 0);
      $tied->{code} = sub { my($self) = @_; @{ $self->{array} } = () };
      $fill->(\@array3, 3, undef);
      is show(@array3), [ 'undef', 'undef', 3 ], 'tied array cleared by STORE';
    };

    subtest 'STORE drops the only reference to the array' => sub {
      my $ref = [ 0, 0, 0 ];
      my @keep;
      tie $ref->[0], 'LogScalar', sub { $ref = undef; @keep = map { [ (9) x 300 ] } 1..50 };
      my $weak = $ref;
      weaken $weak;
      $fill_p->($ref, 3, undef);
      is $ref, undef, 'reference dropped';
      is [ grep { grep { $_ != 9 } @$_ } @keep ], [], 'other arrays unchanged';
      is $weak, undef, 'array freed after the call';
    };
  };
}

done_testing;

package LogArray;

# a tied array that logs each STORE, and runs $code before it (only
# what the tests use is implemented)
our @log;

sub TIEARRAY { my($class, $code) = @_; bless { array => [], code => $code }, $class }
sub FETCHSIZE { scalar @{ $_[0]->{array} } }
sub STORESIZE { $#{ $_[0]->{array} } = $_[1] - 1 }
sub FETCH { $_[0]->{array}->[$_[1]] }
sub CLEAR { @{ $_[0]->{array} } = () }
sub EXTEND { }

sub STORE
{
  my($self, $index, $value) = @_;
  push @log, "STORE $index " . (defined $value ? $value : 'undef');
  $self->{code}->($self) if $self->{code};
  $self->{array}->[$index] = $value;
}

package LogScalar;

# a tied scalar that logs each STORE, and runs $code before it
our @log;

sub TIESCALAR { my($class, $code) = @_; my $value = 0; bless { value => \$value, code => $code }, $class }
sub FETCH { ${ $_[0]->{value} } }

sub STORE
{
  my($self, $value) = @_;
  push @log, "STORE " . (defined $value ? $value : 'undef');
  $self->{code}->($self) if $self->{code};
  ${ $self->{value} } = $value;
}

use overload
  '${}'    => sub { $_[0]->{value} },
  'bool'   => sub { 1 },
  fallback => 1;

package Backed;

# a tied scalar whose value is kept in another variable, so that it can
# change without STORE, and that counts the calls to FETCH
our $fetches = 0;

sub TIESCALAR { my($class, $ref) = @_; bless { ref => $ref }, $class }
sub FETCH { $fetches++; ${ $_[0]->{ref} } }
sub STORE { ${ $_[0]->{ref} } = $_[1] }

package BackedArray;

# a tied array whose values are kept in another array
sub TIEARRAY { my($class, $ref) = @_; bless { ref => $ref }, $class }
sub FETCHSIZE { scalar @{ $_[0]->{ref} } }
sub FETCH { $_[0]->{ref}->[$_[1]] }
sub STORE { $_[0]->{ref}->[$_[1]] = $_[2] }
