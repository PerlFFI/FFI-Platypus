use Test2::V0 -no_srand => 1;
use lib 't/lib';
use Test::TempStack;
use Cwd qw( abs_path );
use FFI::Platypus;
use FFI::Platypus::API;
use FFI::Platypus::Internal;
use FFI::CheckLib;

# Temporary heap allocations made while dispatching a call (argument
# arrays that do not fit in the call's stack budget, and the argument
# buffer and friends when alloca is not used) must be freed when the
# call completes, and also when a Perl exception unwinds out of it.
# FFI::Platypus::Internal::_heap_live returns the number of such
# allocations, and of the per call lists that own them, that have not
# yet been freed.

my $libtest = find_lib lib => 'test', symbol => 'f0', libpath => abs_path('t/ffi');

sub live { [ FFI::Platypus::Internal::_heap_live() ] }

# run $code in its own scope, so that the cleanup of any call made in
# it has happened by the time we look
sub scoped (&) { my($code) = @_; scalar $code->() }

my $ffi = FFI::Platypus->new( api => 2, lib => [$libtest] );

# allocations live while the most recent custom type handler ran
my $seen_live;

$ffi->custom_type( size_t_c => {
  native_type    => 'size_t',
  perl_to_native => sub {
    my($value) = @_;
    $seen_live = live()->[0];
    die "die in perl_to_native\n" if $value eq 'die';
    $value eq 'die_post' ? 3 : $value;
  },
  perl_to_native_post => sub {
    my($value) = @_;
    die "die in perl_to_native_post\n" if $value eq 'die_post';
  },
});

$ffi->custom_type( ret_t => {
  native_type    => 'sint32',
  native_to_perl => sub {
    my($value) = @_;
    $seen_live = live()->[0];
    die "die in native_to_perl\n" if $value == 666;
    # the argument array must still be there for the handler
    my $count = $ffi->sizeof('size_t') == 8 ? arguments_get_uint64(1) : arguments_get_uint32(1);
    my $array = $ffi->cast( 'opaque' => "sint32[$count]", arguments_get_pointer(0) );
    "$value:@$array";
  },
});

$ffi->type( 'object(Roger,sint32)' => 'roger_t' );

my %f = (
  sum      => $ffi->function( sint32_sum2 => [ 'sint32[]', 'size_t' ]   => 'sint32' ),
  sum_c    => $ffi->function( sint32_sum2 => [ 'sint32[]', 'size_t_c' ] => 'sint32' ),
  sum_ret  => $ffi->function( sint32_sum2 => [ 'sint32[]', 'size_t' ]   => 'ret_t'  ),
  str      => $ffi->function( get_string_from_array => [ 'string[]', 'sint32' ]  => 'string' ),
  str_obj  => $ffi->function( get_string_from_array => [ 'string[]', 'roger_t' ] => 'string' ),
);

my %attached = map { $_ => $f{$_}->sub_ref } keys %f;

# Arrays that fit in the call's stack budget are put on the stack, and
# so are not on the heap list at all.  Each test is run with "small"
# arrays, which may or may not fit depending on the budget, and with
# "large" ones, padded so that they do not fit and have to be on the
# heap.  The padding does not change the result.
my $budget   = temp_stack_budget();
my $int_size = $ffi->sizeof('sint32');
my $pad_int  = int($budget / $int_size) + 1;
my $pad_ptr  = int($budget / $ffi->sizeof('opaque')) + 1;

foreach my $how ('call', 'attach')
{
  foreach my $size ('small', 'large')
  {
    subtest "$how $size" => sub {

      my %c = map {
        my $name = $_;
        $name => $how eq 'call'
          ? sub { $f{$name}->call(@_) }
          : $attached{$name}
      } keys %f;

      # integer and string arrays with the given leading elements
      my $ints = sub { [ @_, $size eq 'large' ? ((0) x $pad_int) : () ] };
      my $strs = sub { [ @_, $size eq 'large' ? (('') x $pad_ptr) : () ] };
      # same, but with the last element at the end of the padding
      my $ints_last = sub { my $last = pop; [ @{ $ints->(@_) }, $last ] };
      my $strs_last = sub { my $last = pop; [ @{ $strs->(@_) }, $last ] };

      # check the heap allocations in use while a call with the given
      # sint32 array (and no other temporary buffers before the point
      # of the check) is being made.  Without a budget there may be
      # other heap allocations too, if alloca is not used.
      my $check_in_use = sub {
        my($live, $base, $list, $name) = @_;
        my $expected = temp_heap_count([ scalar @$list, $int_size ]);
        if($budget)
        {
          is $live - $base, $expected, "$name: $expected array(s) on the heap";
        }
        else
        {
          cmp_ok $live - $base, '>=', $expected, "$name: allocations were in use";
        }
      };

      my $base = live();

      # the subtests below check that heap allocations are actually in
      # use at the point where an exception is thrown, otherwise they
      # would not test anything.

      subtest 'successful calls' => sub {
        my $list = $ints->(1..5);
        my $n = @$list;
        foreach (1..20)
        {
          is scoped { $c{sum}->($list, $n) }, 15, 'sum';
          is scoped { $c{sum_c}->($list, $n) }, 15, 'sum with custom argument';
          is scoped { $c{sum_ret}->($list, $n) }, "15:@$list", 'custom return sees the argument array';
          is scoped { $c{str}->($strs->('one','two','three'), 1) }, 'two', 'string array';
        }
        is live(), $base, 'nothing leaked';
      };

      subtest 'die converting an array element' => sub {
        foreach (1..20)
        {
          my $list = $ints_last->(1, 2, bless({}, 'DiesOnNumify'));
          like dies { $c{sum}->($list, scalar @$list) }, qr/^die in numify/, 'dies';
          like dies { $c{str}->($strs_last->('one', bless({}, 'DiesOnStringify')), 1) }, qr/^die in stringify/, 'dies (string)';
        }
        is live(), $base, 'nothing leaked';
        is scoped { $c{sum}->([1..5], 5) }, 15, 'later call works';
        is live(), $base, 'nothing leaked';
      };

      subtest 'die in perl_to_native' => sub {
        my $list = $ints->(1..5);
        foreach (1..20)
        {
          undef $seen_live;
          like dies { $c{sum_c}->($list, 'die') }, qr/^die in perl_to_native/, 'dies';
          $check_in_use->($seen_live, $base->[0], $list, 'perl_to_native');
        }
        is live(), $base, 'nothing leaked';
        is scoped { $c{sum_c}->([1..5], 5) }, 15, 'later call works';
        is live(), $base, 'nothing leaked';
      };

      subtest 'die in perl_to_native_post' => sub {
        my $list = $ints->(1..5);
        foreach (1..20)
        {
          like dies { $c{sum_c}->($list, 'die_post') }, qr/^die in perl_to_native_post/, 'dies';
        }
        is live(), $base, 'nothing leaked';
        is scoped { $c{sum_c}->([1..5], 5) }, 15, 'later call works';
        is live(), $base, 'nothing leaked';
      };

      subtest 'die in native_to_perl' => sub {
        my $list = $ints->(600, 66);
        foreach (1..20)
        {
          undef $seen_live;
          like dies { $c{sum_ret}->($list, scalar @$list) }, qr/^die in native_to_perl/, 'dies';
          $check_in_use->($seen_live, $base->[0], $list, 'native_to_perl');
        }
        is live(), $base, 'nothing leaked';
        is scoped { $c{sum_ret}->([1..5], 5) }, '15:1 2 3 4 5', 'later call works';
        is live(), $base, 'nothing leaked';
      };

      subtest 'croak on a bad object argument' => sub {
        my $list = $strs->('one','two');
        foreach (1..20)
        {
          like dies { $c{str_obj}->($list, 1) }, qr/must be an object of class Roger/, 'dies';
        }
        is live(), $base, 'nothing leaked';
        is scoped { $c{str_obj}->($list, bless(\(my $x = 1), 'Roger')) }, 'two', 'later call works';
        is live(), $base, 'nothing leaked';
      };

      subtest 'nested calls' => sub {
        my $inner_ok;
        my @inside;

        $ffi->custom_type( "nested_${how}_${size}_t" => {
          native_type    => 'size_t',
          perl_to_native => sub {
            my($value) = @_;
            my $outer = live()->[0];
            push @inside, $outer;
            # a successful and a failed call that allocate on their own
            $inner_ok = $c{sum}->($ints->(10, 20), 2);
            push @inside, live()->[0];
            eval { $c{sum_c}->($ints->(1..5), 'die') };
            die "expected an exception" unless $@ =~ /^die in perl_to_native/;
            push @inside, live()->[0];
            $value;
          },
        });

        my $outer = $ffi->function( sint32_sum2 => [ 'sint32[]', "nested_${how}_${size}_t" ] => 'sint32' );

        my $list = $ints->(1..4);
        foreach (1..20)
        {
          @inside = ();
          is scoped { $outer->call($list, scalar @$list) }, 10, 'outer call has its arguments';
          is $inner_ok, 30, 'inner call works';
          $check_in_use->($inside[0], $base->[0], $list, 'outer');
          is \@inside, [ ($inside[0]) x 3 ], 'inner calls released only their own allocations';
        }
        is live(), $base, 'nothing leaked';

        foreach (1..20)
        {
          my $bad = $ints_last->(1, bless({}, 'DiesOnNumify'));
          like dies { $outer->call($bad, scalar @$bad) }, qr/^die in numify/, 'outer dies';
        }
        is live(), $base, 'nothing leaked';
      };

    };
  }
}

done_testing;

package DiesOnNumify;

use overload
  '0+'     => sub { die "die in numify\n" },
  bool     => sub { 1 },
  fallback => 1;

package DiesOnStringify;

use overload
  '""'     => sub { die "die in stringify\n" },
  bool     => sub { 1 },
  fallback => 1;
