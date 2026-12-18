use Test2::V0 -no_srand => 1;
use Cwd qw( abs_path );
use FFI::Platypus;
use FFI::CheckLib;

# Opaque and string return values.  These return a new mortal SV, not the
# calling op's target SV as the numeric types do (see gh#430 and
# t/ffi_platypus_return_targ.t), so results from one call site are
# independent.  Make sure that stays true, that NULL is returned as the API
# version says, and that calls without a target (from C) and nested calls
# work.

my $libtest;
BEGIN { $libtest = find_lib lib => 'test', symbol => 'f0', libpath => abs_path('t/ffi') }

my $ffi;

BEGIN {
  $ffi = FFI::Platypus->new( api => 2, lib => [ undef, $libtest ] );
  # strchr(p, c) returns a pointer into p, or NULL
  $ffi->attach( [ strchr => 'main::ptr_from' ] => [ 'opaque', 'int' ] => 'opaque' );
  $ffi->attach( [ strchr => 'main::str_from' ] => [ 'string', 'int' ] => 'string' );
  # strstr(s, "") returns s itself
  $ffi->attach( [ strstr => 'main::str_same' ] => [ 'string', 'string' ] => 'string' );
}

my %str_same = (
  named   => \&str_same,
  call    => do { my $f = $ffi->function( strstr => [ 'string', 'string' ] => 'string' ); sub { $f->call(@_) } },
  sub_ref => $ffi->function( strstr => [ 'string', 'string' ] => 'string' )->sub_ref,
  wrapped => sub { str_same(@_) },
);

my %str_from = (
  named   => \&str_from,
  call    => do { my $f = $ffi->function( strchr => [ 'string', 'int' ] => 'string' ); sub { $f->call(@_) } },
  sub_ref => $ffi->function( strchr => [ 'string', 'int' ] => 'string' )->sub_ref,
);

my $long = join '', map { chr(ord('a') + $_ % 26) } 0..9999;

my %ptr_from = (
  named   => \&ptr_from,
  call    => do { my $f = $ffi->function( strchr => [ 'opaque', 'int' ] => 'opaque' ); sub { $f->call(@_) } },
  sub_ref => $ffi->function( strchr => [ 'opaque', 'int' ] => 'opaque' )->sub_ref,
  wrapped => sub { ptr_from(@_) },
);

my @bufs = map { "buffer $_" . ('x' x $_) } 1..4;
my @ptrs = map { $ffi->cast( 'string' => 'opaque', $_ ) } @bufs;

subtest 'string results at one call site' => sub {
  # lengths change from call to call
  my @inputs = ( 'foo', '', $long, 'x', "\xe9\xe8", 'bar baz', $long . 'z', '' );

  foreach my $path (sort keys %str_same)
  {
    my $code = $str_same{$path};
    my(@immediate, @kept, @refs);
    foreach my $in (@inputs)
    {
      my $r = $code->($in, '');
      push @immediate, "$r";
      push @kept, $r;
      push @refs, \ $code->($in, '');
    }
    is \@immediate, \@inputs, "$path immediate";
    is \@kept, \@inputs, "$path retained";
    is [ map { $$_ } @refs ], \@inputs, "$path refs";
    is [ map { $code->($_, '') } @inputs ], \@inputs, "$path map";
    my $acc = '';
    $acc .= $code->($_, '') for @inputs;
    is $acc, join('', @inputs), "$path accumulated";

    my $bytes = $code->("\xe9\xe8", '');
    is length($bytes), 2, "$path bytes length";
    ok !utf8::is_utf8($bytes), "$path bytes not UTF-8";
  }
};

subtest 'direct named calls' => sub {
  # The other subtests call the attached functions through code
  # references.  Here each call is written out, so each call site is its
  # own op with its own target, as in ordinary code.
  my @inputs = ( 'foo', '', $long, 'x', "\xe9\xe8", $long . 'z' );

  my(@immediate, @kept, @refs);
  foreach my $in (@inputs)
  {
    my $r = str_same($in, '');
    push @immediate, "$r";
    push @kept, $r;
    push @refs, \ str_same($in, '');
  }
  is \@immediate, \@inputs, 'immediate';
  is \@kept, \@inputs, 'retained';
  is [ map { $$_ } @refs ], \@inputs, 'refs';
  is [ map { str_same($_, '') } @inputs ], \@inputs, 'map';
  my @list = ( str_same('a', ''), str_same('bb', ''), str_same('a', '') );
  is \@list, [ 'a', 'bb', 'a' ], 'one expression';

  my(@from, @from_refs);
  foreach my $c ('b' .. 'e')
  {
    push @from, str_from('abcdef', ord $c);
    push @from_refs, \ str_from('abcdef', ord $c);
  }
  is \@from, [ 'bcdef', 'cdef', 'def', 'ef' ], 'pointing into an argument, retained';
  is [ map { $$_ } @from_refs ], [ 'bcdef', 'cdef', 'def', 'ef' ], 'pointing into an argument, refs';

  # each result is passed back in to the same call site
  my $expected = $long;
  my $r = \ ( my $start = $expected );
  for (1..5)
  {
    $r = \ str_from($$r, ord substr($$r, 1, 1));
    $expected = substr($expected, 1);
  }
  is $$r, $expected, 'passed back';

  my @ptrs_kept = map { ptr_from($_, 0) } @ptrs;
  is \@ptrs_kept, [ map { $ptrs[$_] + length $bufs[$_] } 0..$#bufs ], 'opaque map';
};

subtest 'string pointing into an argument' => sub {
  foreach my $path (sort keys %str_from)
  {
    my $code = $str_from{$path};
    is $code->('abcdef', ord 'c'), 'cdef', "$path middle";
    is $code->('abcdef', 0), '', "$path terminator";
    is $code->($long, ord 'z'), substr($long, 25), "$path long";

    # each result is passed back in to the same call site
    my $expected = $long;
    my $r = \ ( my $start = $expected );
    for (1..5)
    {
      $r = \ $code->($$r, ord substr($$r, 1, 1));
      $expected = substr($expected, 1);
    }
    is $$r, $expected, "$path passed back";
  }
};

subtest 'opaque results at one call site' => sub {
  # strchr(p, 0) returns p + strlen(p)
  my @expected = map { $ptrs[$_] + length $bufs[$_] } 0..$#bufs;

  foreach my $path (sort keys %ptr_from)
  {
    my $code = $ptr_from{$path};
    my(@immediate, @kept, @refs);
    foreach my $p (@ptrs)
    {
      my $r = $code->($p, 0);
      push @immediate, "$r";
      push @kept, $r;
      push @refs, \ $code->($p, 0);
    }
    is \@immediate, \@expected, "$path immediate";
    is \@kept, \@expected, "$path retained";
    is [ map { $$_ } @refs ], \@expected, "$path refs";
    is [ map { $code->($_, 0) } @ptrs ], \@expected, "$path map";
    my $sum = 0;
    $sum += $code->($_, 0) for @ptrs;
    my $want = 0;
    $want += $_ for @expected;
    is $sum, $want, "$path accumulated";
    is $ffi->cast( 'opaque' => 'string', $code->($ptrs[0], ord ' ') ), ' 1x', "$path points into the buffer";
  }
};

subtest 'opaque result passed back into the same call site' => sub {
  foreach my $path (sort keys %ptr_from)
  {
    my $code = $ptr_from{$path};
    my $buf = "abcdef";
    my $p = $ffi->cast( 'string' => 'opaque', $buf );
    my $r = \ ( my $start = $p );
    $r = \ $code->($$r + 1, ord substr($buf, $_, 1)) for 1..4;
    is $$r, $p + 4, $path;
  }
};

subtest 'NULL' => sub {
  foreach my $api (0, 1, 2)
  {
    my $ffi = FFI::Platypus->new( api => $api, lib => [undef] );
    my $str = $ffi->function( strchr => [ 'string', 'int' ] => 'string' );
    my $ptr = $ffi->function( strchr => [ 'opaque', 'int' ] => 'opaque' );
    my $buf = "abc";
    my $p = $ffi->cast( 'string' => 'opaque', $buf );
    my @null = $api >= 2 ? (undef) : ();

    is [ $str->call('abc', ord 'z') ], \@null, "api $api string list";
    is scalar($str->call('abc', ord 'z')), undef, "api $api string scalar";
    is [ $ptr->call($p, ord 'z') ], \@null, "api $api opaque list";
    is scalar($ptr->call($p, ord 'z')), undef, "api $api opaque scalar";

    # NULL and non-NULL results from the same call site
    is [ map { $ptr->call($p, $_) } ord 'z', ord 'b', ord 'z', ord 'c' ], [ @null, $p + 1, @null, $p + 2 ], "api $api opaque mixed";
    is [ map { $str->call('abc', $_) } ord 'z', ord 'b', ord 'z' ], [ @null, 'bc', @null ], "api $api string mixed";
  }
};

subtest 'assigned to a tied scalar' => sub {
  tie my $t, 'CountingScalar';
  $t = ptr_from($ptrs[0], 0);
  $t = ptr_from($ptrs[1], ord 'b');
  is [ tied($t)->stores ], [ $ptrs[0] + length $bufs[0], $ptrs[1] ], 'opaque: STORE called once per assignment';

  tie my $s, 'CountingScalar';
  $s = str_same('foo', '');
  $s = str_same('', '');
  $s = str_same($long, '');
  $s = str_from('abc', ord 'z');
  $s = str_from('abc', ord 'b');
  is [ tied($s)->stores ], [ 'foo', '', $long, undef, 'bc' ], 'string: STORE called once per assignment';
  is "$s", 'bc', 'string: FETCH';
};

subtest 'nested calls' => sub {
  # each level keeps its own result while a callback from C makes calls at
  # the same call site
  my $set  = $ffi->function( pointer_set_closure  => [ '(opaque)->opaque' ] => 'void' );
  my $call = $ffi->function( pointer_call_closure => [ 'opaque' ] => 'opaque' );
  my(@seen, @closures);
  my $level;
  $level = sub {
    my($n) = @_;
    my $mine = ptr_from($ptrs[$n], 0);
    if($n < 3)
    {
      # the closure must stay alive while C can call it
      push @closures, $ffi->closure(sub { $level->($n + 1); undef });
      $set->call($closures[-1]);
      $call->call(undef);
    }
    push @seen, $mine;
  };
  $level->(0);
  undef $level;
  is \@seen, [ map { $ptrs[$_] + length $bufs[$_] } reverse 0..3 ], 'results';
};

subtest 'called from C with call_sv (no target SV)' => sub {
  my $set  = $ffi->function( pointer_set_closure  => [ '(opaque)->opaque' ] => 'void' );
  my $call = $ffi->function( pointer_call_closure => [ 'opaque' ] => 'opaque' );

  # the attached function is the callback itself, so the native code calls
  # the FFI XSUB directly through call_sv, which has no target
  my $direct = $ffi->closure(\&ptr_from);
  $set->call($direct);
  is [ map { $call->call($_) } @ptrs ], [ map { $ptrs[$_] + length $bufs[$_] } 0..$#bufs ], 'directly';

  my $wrapped = $ffi->closure(sub { ptr_from($_[0], 0) });
  $set->call($wrapped);
  is [ map { $call->call($_) } @ptrs ], [ map { $ptrs[$_] + length $bufs[$_] } 0..$#bufs ], 'through a Perl callback';

  # A string result through call_sv: strdup is attached as opaque ->
  # string and called by the native code directly.  The closure returns
  # the string to C as an opaque, so a numeric string comes back as that
  # number.  (strdup's copies are not freed.)
  SKIP: {
    skip 'strdup not found', 2 unless $ffi->find_symbol('strdup');
    $ffi->attach( [ strdup => 'main::str_dup' ] => [ 'opaque' ] => 'string' );
    my $dup = $ffi->closure(\&str_dup);
    $set->call($dup);
    my @numbers = ( '101', '20202', '3', '404040' );
    my @strings = map { "$_" } @numbers;
    is [ map { $call->call($ffi->cast( 'string' => 'opaque', $_ )) } @strings ], \@numbers, 'string directly';
    is str_dup($ffi->cast( 'string' => 'opaque', $strings[1] )), '20202', 'string from Perl';
  }
};

done_testing;

package CountingScalar;

sub TIESCALAR { bless { stores => [] }, shift }
sub STORE     { push @{ $_[0]{stores} }, $_[1]; $_[0]{value} = $_[1] }
sub FETCH     { $_[0]{value} }
sub stores    { @{ $_[0]{stores} } }
