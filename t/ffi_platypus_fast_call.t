use Test2::V0 -no_srand => 1;
use Cwd qw( abs_path );
use FFI::Platypus;
use FFI::Platypus::API;
use FFI::Platypus::ShareConfig;
use FFI::CheckLib;
use Config;

# Attached functions with some common signatures use an XSUB made for the
# signature, instead of the general one (gh#421).  The experimental
# FFI_PLATYPUS_DEBUG_NO_FAST_CALL turns that off, so that the two can be
# compared: they should give exactly the same results.

my $libtest = find_lib lib => 'test', symbol => 'f0', libpath => abs_path('t/ffi');

my $off = $ENV{FFI_PLATYPUS_DEBUG_NO_FAST_CALL} ? 1 : 0;

my %ffi = map { $_ => FFI::Platypus->new( api => $_, lib => [$libtest] ) } (0,1,2);

my $recorded   = $ffi{2}->function( fast_call_recorded  => []        => 'string' );
my $set_return = $ffi{2}->function( fast_call_return    => ['int']   => 'void'   );
my $signature  = $ffi{2}->function( fast_call_signature => ['int']   => 'string' );

# what _has_fast_call gives if they are used, or not.  Some builds, such as
# those with -fsanitize=function, do not have them: then everything is
# called through libffi, and the results are still compared.
my $built = $recorded->_has_fast_call != -1;
my $yes   = $built ? 1 : -1;
my $no    = $built ? 0 : -1;
note "this build has fast calls: @{[ $built ? 1 : 0 ]}";
note "fast calls turned off: $off";

my @signatures;
while(defined(my $text = $signature->call(scalar @signatures)))
{
  my($ret, @args) = split / /, $text;
  push @signatures, { text => "$ret(@{[ join ',', @args ]})", ret => $ret, args => \@args, symbol => join('_', 'fast_call', $ret, @args) };
}

# the same function created with, and without, fast calls
sub both
{
  my($ffi, @args) = @_;
  FFI::Platypus::_use_fast_call(1);
  my $fast = $ffi->function(@args);
  FFI::Platypus::_use_fast_call(0);
  my $general = $ffi->function(@args);
  FFI::Platypus::_use_fast_call(!$off);
  ($fast, $general);
}

# (before the first use of both, which sets this without the environment variable)
is(
  $ffi{2}->function( my_atoi => ['string'] => 'sint32' )->_has_fast_call,
  $off ? $no : $yes,
  'FFI_PLATYPUS_DEBUG_NO_FAST_CALL is used',
);

{
  package
    Tied;
  our $count = 0;
  sub TIESCALAR { my($class, $value) = @_; bless { value => $value }, $class }
  sub FETCH { $count++; $_[0]->{value} }
  sub STORE { die "unexpected STORE" }
}

{
  package
    Overloaded;
  use overload
    '0+'     => sub { die "overload died\n" if $_[0]->{die}; $_[0]->{value} },
    '""'     => sub { die "overload died\n" if $_[0]->{die}; "str $_[0]->{value}" },
    'bool'   => sub { 1 },
    fallback => 1;
  sub new { my($class, %args) = @_; bless { %args }, $class }
}

tie my $tied_number, 'Tied', 47;
tie my $tied_undef,  'Tied', undef;

my @integer = (
  [ 'undef'       => undef ],
  [ 'zero'        => 0 ],
  [ 'positive'    => 42 ],
  [ 'negative'    => -42 ],
  [ '31 bits'     => 2147483647 ],
  [ '32 bits'     => 4294967295 ],
  [ '33 bits'     => 4294967296 + 7 ],
  [ 'fraction'    => 2.75 ],
  [ 'string'      => '12' ],
  [ 'half number' => '12abc' ],
  [ 'not number'  => 'abc' ],
  [ 'empty'       => '' ],
  [ 'tied'        => \$tied_number ],
  [ 'tied undef'  => \$tied_undef ],
  [ 'overloaded'  => Overloaded->new( value => 9 ) ],
  [ 'dies'        => Overloaded->new( value => 9, die => 1 ) ],
);

# values that need all 64 bits, made without using floating point, and the
# value that C should get in hexadecimal.  A uint64 is a Math::Int64 object
# if that is what this build of Platypus uses, instead of 64 bit integers.
my @uint64;
if($Config{uvsize} >= 8)
{
  push @uint64,
    [ '2^63'   => 1 << 63, '8000000000000000' ],
    [ '2^64-1' => ~0,      'ffffffffffffffff' ];
}
if(ref $ffi{2}->function( fast_call_uint64_opaque => ['opaque'] => 'uint64' )->call(undef))
{
  require Math::Int64;
  push @uint64,
    [ '2^63 object'   => Math::Int64::string_to_uint64('9223372036854775808'),  '8000000000000000' ],
    [ '2^64-1 object' => Math::Int64::string_to_uint64('18446744073709551615'), 'ffffffffffffffff' ];
}

# the bytes of a number, as fast_call_recorded gives them
sub native_bytes
{
  my($hex) = @_;
  my $little_endian = unpack 'C', pack 'L', 1;
  $little_endian ? join('', reverse $hex =~ /../g) : $hex;
}

my @string = (
  [ 'undef'       => undef ],
  [ 'empty'       => '' ],
  [ 'text'        => 'some text' ],
  [ 'embedded'    => "a\0b" ],
  [ 'latin1'      => "caf\xe9" ],
  [ 'wide'        => "\x{263a}" ],
  [ 'number'      => 42 ],
  [ 'fraction'    => 1.5 ],
  [ 'tied'        => \$tied_number ],
  [ 'tied undef'  => \$tied_undef ],
  [ 'overloaded'  => Overloaded->new( value => 9 ) ],
  [ 'dies'        => Overloaded->new( value => 9, die => 1 ) ],
);

# an ordinary argument for each type
my %plain = (
  sint32 => -3,
  uint32 => 3,
  uint64 => 5,
  double => 0.5,
  opaque => 4096,
  string => 'plain',
);

# everything that can be seen of a call from Perl and from C
sub observe
{
  my($code, $return, $context, @args) = @_;
  $set_return->call($return);
  $Tied::count = 0;
  my @warnings;
  my @result;
  my $lived = do {
    local $@;
    local $SIG{__WARN__} = sub { push @warnings, $_[0] };
    my $ok = eval {
      # tied values are passed as references, so that they are not copied
      my @alias = map { ref $_ eq 'SCALAR' ? $_ : \$_ } @args;
      if($context eq 'list')
      {
        @result = call_aliased($code, @alias);
      }
      else
      {
        $result[0] = call_aliased($code, @alias);
      }
      1;
    };
    push @result, "died: $@" unless $ok;
    $ok;
  };
  return {
    result   => [ map { defined $_ ? "$_" : undef } @result ],
    utf8     => [ map { utf8::is_utf8($_) ? 1 : 0 } @result ],
    lived    => $lived,
    recorded => $recorded->call,
    warnings => \@warnings,
    fetched  => $Tied::count,
  };
}

# calls with the scalars themselves, not copies of them
sub call_aliased
{
  my($code, @ref) = @_;
  return @ref == 0 ? $code->()
       : @ref == 1 ? $code->(${$ref[0]})
       : @ref == 2 ? $code->(${$ref[0]}, ${$ref[1]})
       : @ref == 3 ? $code->(${$ref[0]}, ${$ref[1]}, ${$ref[2]})
       : @ref == 4 ? $code->(${$ref[0]}, ${$ref[1]}, ${$ref[2]}, ${$ref[3]})
       :             $code->(${$ref[0]}, ${$ref[1]}, ${$ref[2]}, ${$ref[3]}, ${$ref[4]});
}

subtest 'list' => sub {
  cmp_ok scalar(@signatures), '>', 0, 'there are some';
  my %seen;
  is [ grep { $seen{$_}++ } map { $_->{text} } @signatures ], [], 'no signature is there twice';
};

subtest 'full width uint64' => sub {
  cmp_ok scalar(@uint64), '>', 0, 'there are values to test';
  cmp_ok scalar(grep { $_ eq 'uint64' } map { @{ $_->{args} } } @signatures), '>', 0, 'there are arguments to test';
};

subtest 'used or not' => sub {
  foreach my $sig (@signatures)
  {
    my($fast, $general) = both($ffi{2}, $sig->{symbol} => $sig->{args} => $sig->{ret});
    is $fast->_has_fast_call, $yes, $sig->{text};
    is $general->_has_fast_call, $no, "$sig->{text} with fast calls turned off";
  }

  my $f = $ffi{2}->function( fast_call_sint32_opaque => ['opaque'] => 'sint32' );
  is $f->_has_fast_call, $off ? $no : $yes, 'function made normally';

  my @not = (
    [ 'other return type' => ['opaque'] => 'sint8' ],
    [ 'pointer'           => ['opaque', 'sint32*'] => 'sint32' ],
    [ 'array'             => ['opaque', 'sint32[2]'] => 'sint32' ],
    [ 'closure'           => ['opaque', '()->void'] => 'sint32' ],
    [ 'many arguments'    => [('opaque') x 9] => 'sint32' ],
    [ 'custom argument'   => ['custom_t'] => 'sint32' ],
    [ 'custom return'     => ['opaque'] => 'custom_t' ],
    [ 'object argument'   => ['object(Foo)'] => 'sint32' ],
    [ 'object return'     => ['opaque'] => 'object(Foo)' ],
  );
  my $ffi = FFI::Platypus->new( api => 2, lib => [$libtest] );
  $ffi->custom_type( custom_t => { native_type => 'opaque', perl_to_native => sub { $_[0] }, native_to_perl => sub { $_[0] } } );
  foreach my $case (@not)
  {
    my($name, $args, $ret) = @$case;
    my($fast) = both($ffi, f0 => $args => $ret);
    is $fast->_has_fast_call, $no, "not for $name";
  }
};

subtest 'casts' => sub {
  # their C functions do not have the prototype that the types would suggest
  foreach my $case ([ ['opaque'] => 'string' ], [ ['string'] => 'opaque' ], [ ['opaque'] => 'opaque' ], [ ['sint32'] => 'sint32' ], [ [] => 'opaque' ], [ [] => 'void' ])
  {
    my($args, $ret) = @$case;
    my($fast) = both($ffi{2}, 0 => $args => $ret);
    is $fast->_has_fast_call, $no, "not for $ret(@{[ join ',', @$args ]})";
  }
};

subtest 'variadic' => sub {
  skip_all 'test requires variadic function support'
    unless FFI::Platypus::ShareConfig->get('probe')->{variadic};
  # not called, as it is not really variadic
  my $f = $ffi{2}->function( fast_call_sint32_opaque_string => ['opaque'] => ['string'] => 'sint32' );
  is $f->_has_fast_call, $no, 'not for a variadic function';
};

subtest 'abi' => sub {
  my %abis = %{ FFI::Platypus->abis };
  foreach my $name (sort keys %abis)
  {
    my $ffi = FFI::Platypus->new( api => 2, lib => [$libtest] );
    # not all of them can be used
    my($f) = eval { $ffi->abi($name); both($ffi, fast_call_sint32_opaque => ['opaque'] => 'sint32') };
    next unless $f;
    is $f->_has_fast_call, $abis{$name} == $abis{default_abi} ? $yes : $no, $name;
  }
};

foreach my $api (0,1,2)
{
  foreach my $sig (@signatures)
  {
    subtest "api $api $sig->{text}" => sub {
      my @args = @{ $sig->{args} };
      my @plain = map { $plain{$_} } @args;
      my($fast, $general) = map { $_->sub_ref } both($ffi{$api}, $sig->{symbol} => \@args => $sig->{ret});

      my $same = sub {
        my($name, $return, $context, @values) = @_;
        my $expected = observe($general, $return, $context, @values);
        is observe($fast, $return, $context, @values), $expected, $name;
        $expected;
      };

      foreach my $return (0..3)
      {
        my $got = $same->("return value $return in list context", $return, 'list', @plain);
        ok $got->{lived}, 'lived';
        isnt $got->{recorded}, '', 'called';
        $same->("return value $return in scalar context", $return, 'scalar', @plain);
      }

      foreach my $i (0..$#args)
      {
        foreach my $case ($args[$i] eq 'string' ? @string : @integer)
        {
          my($name, $value) = @$case;
          my @values = @plain;
          $values[$i] = $value;
          $same->("argument $i $name", 1, 'list', @values);
        }
        next unless $args[$i] eq 'uint64';
        foreach my $case (@uint64)
        {
          my($name, $value, $hex) = @$case;
          my @values = @plain;
          $values[$i] = $value;
          my $got = $same->("argument $i $name", 1, 'list', @values);
          is [ split /;/, $got->{recorded} ]->[$i], native_bytes($hex), "argument $i $name is exact";
        }
      }

      $same->("only $_ arguments", 1, 'list', @plain[0..$_-1]) for 0..$#args;
      $same->('too many arguments', 1, 'list', @plain, 1);
    };
  }
}

subtest 'attach' => sub {
  my $ffi = $ffi{2};
  FFI::Platypus::_use_fast_call(1);

  $ffi->attach( [ my_atoi => 'attached' ] => ['string'] => 'sint32' );
  is attached('42'), 42, 'attached';

  $ffi->attach( [ my_atoi => 'attached_proto' ] => ['string'] => 'sint32', '$' );
  is prototype(\&attached_proto), '$', 'prototype';
  is attached_proto('43'), 43, 'attached with a prototype';

  $ffi->attach( [ my_atoi => 'attached_wrapper' ] => ['string'] => 'sint32', sub { my($xsub, $value) = @_; $xsub->($value) + 1 } );
  is attached_wrapper('43'), 44, 'attached with a wrapper';

  $ffi->attach_cast( attached_cast => 'opaque', 'string' );
  my $buffer = 'hello';
  is attached_cast($ffi->cast( string => 'opaque', $buffer )), 'hello', 'attach_cast';
  is attached_cast(undef), undef, 'attach_cast undef';
};

subtest 'target of the return value' => sub {
  # numbers are returned in a scalar that is used again by the next call
  my($fast) = map { $_->sub_ref } both($ffi{2}, my_atoi => ['string'] => 'sint32');
  my @values = map { $fast->($_) } 1..3;
  is \@values, [1..3], 'not overwritten';
};

subtest 'called from a custom type handler' => sub {
  # the arguments of the call that the handler is for are not visible to a
  # closure called by the native function, but are again afterwards
  my %result;
  foreach my $name (qw( fast general ))
  {
    my $ffi = FFI::Platypus->new( api => 2, lib => [$libtest] );
    my %f;
    @f{qw( fast general )} = both($ffi, closure_call_closure2 => ['sint32'] => 'sint32');
    is $f{$name}->_has_fast_call, $name eq 'fast' ? $yes : $no, $name;
    my $call = $f{$name}->sub_ref;
    my @seen;
    my $closure = $ffi->closure(sub {
      push @seen, eval { arguments_count() } || "closure: $@";
      $_[0] + 1;
    });
    $ffi->function( closure_set_closure2 => [ '(sint32)->sint32' ] => 'void' )->call($closure);
    $ffi->custom_type( calls_t => {
      native_type    => 'sint32',
      perl_to_native => sub {
        push @seen, arguments_count();
        my $value = $call->($_[0]);
        push @seen, arguments_count();
        $value;
      },
    });
    push @seen, $ffi->function( sint32_add => [ 'calls_t', 'sint32' ] => 'sint32' )->call(5, 10);
    s/ at .*//s for @seen;
    $result{$name} = \@seen;
    $ffi->function( closure_set_closure2 => [ '(sint32)->sint32' ] => 'void' )->call(undef);
  }
  is $result{fast}, [ 2, 'closure: Not in custom type handler', 2, 16 ], 'fast';
  is $result{general}, $result{fast}, 'general';
};

done_testing;
