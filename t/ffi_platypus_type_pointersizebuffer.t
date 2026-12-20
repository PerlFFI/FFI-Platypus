use Test2::V0 -no_srand => 1;
use Cwd qw( abs_path );
use FFI::CheckLib;
use FFI::Platypus;
use FFI::Platypus::Memory qw( malloc );

my $ffi = FFI::Platypus->new;

$ffi->load_custom_type('::PointerSizeBuffer' => 'buffer_t');
$ffi->load_custom_type('::PointerSizeBuffer' => 'buffer_t2');

$ffi->lib(undef);
$ffi->attach(memcpy => ['opaque', 'buffer_t'] => 'void');

my $string  = "luna park\0";
my $pointer = malloc length $string;
memcpy($pointer, $string);

my $string2 = $ffi->cast('opaque' => 'string', $pointer);

is $string2, 'luna park';

SKIP: {

  eval { $ffi->attach(snprintf => ['buffer_t', 'string' ] => 'int') };
  skip "test require working snprintf", 2 if $@;

  is snprintf($string2, "this is a very long string"), 26;
  is $string2, "this is \000";

}

$ffi->lib(find_lib lib => 'test', symbol => 'f0', libpath => abs_path('t/ffi'));

$ffi->attach(memcmp4 => ['buffer_t', 'buffer_t'] => 'int');

my $str1 = "test";
my $str2 = "test2";
is !!memcmp4($str1, $str2), 1;
is memcmp4($str1, $str1), 0;

# The post call handler copies what the native function wrote back to
# the scalar.  It used to keep the pointers between the two handlers on
# a stack, which read freed memory if the same scalar was passed twice
# (the first handler to run assigns to it, freeing the buffer the second
# one was going to read), and was left with stale entries if a call died
# between the two, which a later call could then pick up (gh#444).

subtest 'buffer handling' => sub {

  my $ffi = FFI::Platypus->new(
    api => 2,
    lib => [find_lib lib => 'test', symbol => 'f0', libpath => abs_path('t/ffi')],
  );
  $ffi->load_custom_type('::PointerSizeBuffer' => 'buffer_t');
  $ffi->custom_type( die_t => {
    native_type    => 'int',
    perl_to_native => sub { die "die in perl_to_native\n" },
  });

  foreach my $how ('call', 'attach')
  {
    subtest $how => sub {
      my $make = sub {
        my $f = $ffi->function(@_);
        $how eq 'call' ? sub { $f->call(@_) } : $f->sub_ref;
      };

      my $fill2  = $make->( pointer_size_buffer_fill2 => [ 'buffer_t', 'buffer_t', 'int' ] => 'size_t' );
      my $fill2d = $make->( pointer_size_buffer_fill2 => [ 'buffer_t', 'buffer_t', 'die_t' ] => 'size_t' );
      my $cmp    = $make->( memcmp4 => [ 'buffer_t', 'buffer_t' ] => 'int' );

      subtest 'different scalars' => sub {
        my $x = 'aaaa';
        my $y = 'bbbbbb';
        is $fill2->($x, $y, ord 'x'), 10, 'size';
        is $x, 'xxxx', 'first written back';
        is $y, 'yyyyyy', 'second written back';
      };

      subtest 'same scalar twice' => sub {
        my $x = 'abcdef';
        is $fill2->($x, $x, ord 'x'), 12, 'size';
        is $x, 'yyyyyy', 'written back';

        my $y = 'abcdef';
        is $cmp->($y, $y), 0, 'compare';
        is $y, 'abcdef', 'unchanged';
      };

      subtest 'call dies after a buffer is converted' => sub {
        foreach (1..5)
        {
          my $x = 'aaaa';
          my $y = 'bbbb';
          like dies { $fill2d->($x, $y, 1) }, qr/^die in perl_to_native/, 'dies';
          is [ $x, $y ], [ 'aaaa', 'bbbb' ], 'unchanged';
        }
        my $x = 'aaaa';
        my $y = 'bbbbbb';
        is $fill2->($x, $y, ord 'x'), 10, 'later call';
        is [ $x, $y ], [ 'xxxx', 'yyyyyy' ], 'later call has its own buffers';
      };

      subtest 'undef and empty buffers' => sub {
        # pointer_size_buffer_fill1 returns -1 for NULL with a size of zero,
        # -2 for NULL with any other size, and otherwise the size
        my $fill1 = $make->( pointer_size_buffer_fill1 => [ 'buffer_t', 'int' ] => 'int' );

        my $r;
        is warnings { $r = $fill1->(undef, ord 'x') }, [], 'no warnings';
        is $r, -1, 'literal undef is NULL with a size of zero';

        my $undef;
        is warnings { $r = $fill1->($undef, ord 'x') }, [], 'no warnings';
        is $r, -1, 'undefined scalar is NULL with a size of zero';
        is $undef, undef, 'still undefined';

        is warnings { $r = $fill1->() }, [], 'no warnings';
        is $r, -1, 'missing argument is NULL with a size of zero';

        my $empty = '';
        is warnings { $r = $fill1->($empty, ord 'x') }, [], 'no warnings';
        is $r, 0, 'empty string is not NULL, and has a size of zero';
        is $empty, '', 'still empty';

        my $str = 'abc';
        is $fill1->($str, ord 'x'), 3, 'string';
        is $str, 'xxx', 'written back';
      };

      subtest 'nested calls' => sub {
        my @inner;
        $ffi->custom_type( "nest_${how}_t" => {
          native_type    => 'int',
          perl_to_native => sub {
            my($c) = @_;
            my $p = 'pppp';
            my $q = 'qq';
            push @inner, $fill2->($p, $q, ord 'm'), $p, $q;
            my $r = 'rrrrrrrr';
            eval { $fill2d->($r, $r, 1) };
            push @inner, $@, $r;
            $c;
          },
        });
        my $outer = $make->( pointer_size_buffer_fill2 => [ 'buffer_t', 'buffer_t', "nest_${how}_t" ] => 'size_t' );

        my $x = 'aaa';
        my $y = 'bbbbb';
        is $outer->($x, $y, ord 'x'), 8, 'outer size';
        is [ $x, $y ], [ 'xxx', 'yyyyy' ], 'outer written back';
        is \@inner, [ 6, 'mmmm', 'nn', "die in perl_to_native\n", 'rrrrrrrr' ], 'inner calls';
      };
    };
  }
};

subtest 'pointer comparison' => sub {
  # FFI::Platypus::API gives pointers as signed integers and
  # scalar_to_buffer as unsigned ones, so the same address with its high
  # bit set may be negative in one and positive in the other where IVs
  # are 32 bits.  Check that they compare as the same pointer, using
  # values with the high bit set (nothing is dereferenced).
  require FFI::Platypus::Type::PointerSizeBuffer;
  require FFI::Platypus::Buffer;
  my $same = \&FFI::Platypus::Type::PointerSizeBuffer::_same_pointer;
  my $bits = 8 * length pack(FFI::Platypus::Buffer::_incantation(), 0);
  note "pointer bits: $bits";

  my($all_ones, $high_signed, $high_unsigned)
    = $bits == 64
    ? ('18446744073709551615', '-9223372036854775808', '9223372036854775808')
    : ('4294967295', '-2147483648', '2147483648');

  ok $same->(-1, $all_ones), '-1 and all ones';
  ok $same->($all_ones, -1), 'all ones and -1';
  ok $same->($high_signed, $high_unsigned), 'high bit, signed and unsigned';
  ok $same->(4096, 4096), 'equal';
  ok !$same->(4096, 4097), 'not equal';
  ok !$same->(-1, 1), '-1 and 1';
  ok !$same->($high_signed, 0), 'high bit and zero';
};

done_testing;
