package AffixSurvey;
# Binding recorder for the Affix consumer survey (FFI-Platypus #421, Phase 1).
#
# Load with -MAffixSurvey BEFORE the consumer module. It replaces Affix::affix,
# Affix::wrap, Affix::direct_affix, Affix::direct_wrap and Affix::typedef with
# recorders before any consumer imports them (Exporter copies the glob slot at
# import time, so consumers get the recorder).
#
# Env:
#   AFFIX_SURVEY_DIST  dist label for records
#   AFFIX_SURVEY_OUT   file to append binding records (TSV) to
#   AFFIX_SURVEY_MODE  'static' (default): never touch the real library; install
#                      stubs returning 0.  'real': bind the real symbol and wrap
#                      it in a counting sub; counts appended to AFFIX_SURVEY_COUNTS
#                      at END.
#   AFFIX_SURVEY_LIBMAP  comma list name=path used by the Alien stubs (real mode)
use v5.40;
use B ();
use Fcntl qw[:flock];
use Scalar::Util qw[blessed reftype set_prototype];
use Affix ();
no strict "refs";

our $MODE  = $ENV{AFFIX_SURVEY_MODE} // 'static';
our $DIST  = $ENV{AFFIX_SURVEY_DIST} // 'unknown';
our $OUT   = $ENV{AFFIX_SURVEY_OUT};
our $COUNT_OUT = $ENV{AFFIX_SURVEY_COUNTS};
our %LIBMAP = map { split /=/, $_, 2 } grep {length} split /,/, ( $ENV{AFFIX_SURVEY_LIBMAP} // '' );
our ( %TYPEDEF, %COUNT, %KEYINFO, @RECORDS );

my %orig = map { $_ => \&{"Affix::$_"} } qw[affix wrap direct_affix direct_wrap typedef load_library];

# ---- Fast XSUB oracle --------------------------------------------------------
my $libc  = $orig{load_library}->( Affix::libc() );
my $dummy = Affix::find_symbol( $libc, 'abs' );    # never called
sub _xsub_addr ($cv) { B::svref_2object($cv)->XSUB }
my %FAST;                                          # xsub addr => label
{
    my @canon = (
        [ [qw[Double]], 'Double' ], [ [qw[Int]], 'Int' ], [ [qw[UInt32]], 'UInt32' ], [ [qw[Float]], 'Float' ],
        [ [qw[Double Double]], 'Double' ], [ [qw[Int Int]], 'Int' ], [ [qw[UInt32 UInt32]], 'UInt32' ],
        [ [qw[Float Float]], 'Float' ], [ [qw[Double Int]], 'Double' ], [ [qw[Int Double]], 'Double' ],
        [ [qw[Double Double Double]], 'Double' ], [ [qw[Int Int Int]], 'Int' ], [ [qw[UInt32 UInt32 UInt32]], 'UInt32' ],
        [ [qw[Float Float Float]], 'Float' ],
        [ [qw[Double]], 'Void' ], [ [qw[Int]], 'Void' ], [ [qw[UInt32]], 'Void' ],
        [ [qw[Double Double]], 'Void' ], [ [qw[Int Int]], 'Void' ], [ [qw[UInt32 UInt32]], 'Void' ],
        [ [qw[Double Double Double]], 'Void' ], [ [qw[Int Int Int]], 'Void' ], [ [qw[UInt32 UInt32 UInt32]], 'Void' ],
    );
    for my $c (@canon) {
        my @a  = map { &{"Affix::$_"}() } @{ $c->[0] };
        my $r  = &{"Affix::$c->[1]"}();
        my $cv = $orig{wrap}->( $dummy, \@a, $r );
        $FAST{ _xsub_addr($cv) } = "$c->[1](" . join( ',', @{ $c->[0] } ) . ')';
    }
    die "expected 23 distinct fast XSUBs, got " . scalar( keys %FAST ) unless keys %FAST == 23;
}

sub oracle ( $args, $ret ) {
    my $cv = eval { defined $ret ? $orig{wrap}->( $dummy, $args, $ret ) : $orig{wrap}->( $dummy, $args ) };
    return ( 'error', $@ =~ s/\s+/ /gr ) unless $cv;
    my $a = _xsub_addr($cv);
    return exists $FAST{$a} ? ( 'yes', $FAST{$a} ) : ( 'no', '' );
}

# ---- Normalisation -----------------------------------------------------------
my %PRIM = (
    void => 'void', bool => 'bool', char => 'sint8', schar => 'sint8', uchar => 'uint8', short => 'sint16',
    ushort => 'uint16', int => 'sint32', uint => 'uint32', long => 'sint64', ulong => 'uint64', longlong => 'sint64',
    ulonglong => 'uint64', size_t => 'uint64', ssize_t => 'sint64', wchar_t => 'sint32', float => 'float',
    double => 'double', longdouble => 'longdouble', float32 => 'float', float64 => 'double', float16 => 'float16',
    char8_t => 'uint8', char16_t => 'uint16', char32_t => 'uint32',
    map { $_ => $_ } qw[sint8 uint8 sint16 uint16 sint32 uint32 sint64 uint64 sint128 uint128],
);
my %SPECIAL = ( SV => 'SV', '@SV' => 'SV', Buffer => 'buffer', File => 'FILE*', PerlIO => 'PerlIO*', SockAddr => 'sockaddr' );

sub norm ( $t, $depth = 0 ) {
    return 'UNRESOLVED' if $depth > 20;
    $t = "$t";
    $t =~ s/^\s+|\s+$//g;
    $t =~ s/^const\s+//;
    return $PRIM{$t} if exists $PRIM{$t};
    if ( $t =~ /^@(.+)$/ ) {
        my $n = $1;
        return $SPECIAL{$n} if exists $SPECIAL{$n};
        return "UNKNOWN(\@$n)" unless exists $TYPEDEF{$n};
        my $d = $TYPEDEF{$n};
        return 'opaque_t' unless defined $d;    # forward declared, no body
        return norm( $d, $depth + 1 );
    }
    return 'enum(' . ( $PRIM{$1} // $1 ) . ')' if $t =~ /^e:(\w+)/;
    return 'struct'                           if $t =~ /^!?\{/ || $t =~ /^!\d*:?\{/;
    return 'union'                            if $t =~ /^</;
    return 'array'                            if $t =~ /^\[/;
    return 'complex'                          if $t =~ /^c\[/;
    return 'vector'                           if $t =~ /^v\[/;
    if ( $t =~ /^\*(.*)$/s ) {
        my $p = $1;
        return 'callback' if $p =~ /^\(\(/ || $p =~ /^\(.*\)->/;
        my $n = norm( $p, $depth + 1 );
        return 'char*'   if $n eq 'sint8' || $n eq 'uint8';
        return 'opaque'  if $n eq 'void' || $n eq 'opaque_t';
        return 'SV*'     if $n eq 'SV';
        return 'char**'  if $n eq 'char*';
        return 'ptr(opaque)' if $n eq 'opaque';
        return "ptr($n)";
    }
    return "OTHER($t)";
}

# ---- Argument parsing ----------------------------------------------------------
sub _split_args ($args) {    # arrayref of types -> (list of strings, variadic)
    my ( @a, $va );
    for my $x (@$args) {
        if ( blessed $x && $x->isa('Affix::Type::VarArgs') ) { $va = 1; next }
        if ( !ref $x && "$x" eq ';' ) { $va = 1; next }
        push @a, "$x";
    }
    return ( \@a, $va ? 1 : 0 );
}

sub _sig_from_string ($s) {    # "(a,b;c)->r"
    my ( $in, $ret ) = $s =~ /^\s*\((.*)\)\s*->\s*(.+)$/s or return;
    my $va = $in =~ /;/ ? 1 : 0;
    my @a;
    my ( $depth, $cur ) = ( 0, '' );
    for my $ch ( split //, $in ) {
        if ( ( $ch eq ',' || $ch eq ';' ) && !$depth ) { push @a, $cur if length $cur; $cur = ''; next }
        $depth++ if $ch =~ /[\(\{\[<]/;
        $depth-- if $ch =~ /[\)\}\]>]/;
        $cur .= $ch;
    }
    push @a, $cur if length $cur;
    return ( \@a, $ret, $va );
}

sub _emit ($rec) {
    push @RECORDS, $rec;
    return unless $OUT;
    open my $fh, '>>', $OUT or die "$OUT: $!";
    flock $fh, LOCK_EX;
    print {$fh} join( "\t", map { $_ // '' } @$rec{qw[dist perl_name c_symbol ret args variadic fast_eligible fast_xsub fn caller raw_sig]} ) . "\n";
    close $fh;
}

sub _record ( $fn, $lib, $name, $args, $ret, $caller ) {
    my ( $sym, $alias );
    if ( ref $name && reftype $name eq 'ARRAY' ) { ( $sym, $alias ) = @$name }
    else                                          { ( $sym, $alias ) = ( $name, $name ) }
    $sym = '<ptr>' if ref $sym;
    my ( $astr, $rstr, $va );
    if ( !defined $ret && !ref $args ) {
        ( $astr, $rstr, $va ) = _sig_from_string("$args");
    }
    else {
        ( $astr, $va ) = _split_args($args);
        $rstr = "$ret";
    }
    my ( $fast, $label ) = oracle( $args, $ret );
    $fast = 'no(direct)' if $fn =~ /^direct_/;    # direct_* never selects a fast XSUB
    my $pkg  = $caller->[0];
    my $perl = !defined $alias ? '<anon>' : $alias =~ /::/ ? $alias : "${pkg}::$alias";
    $perl = "<anon:$sym>" if $fn =~ /wrap$/;
    my %rec = (
        dist     => $DIST, perl_name => $perl, c_symbol => $sym, ret => norm( $rstr // 'void' ),
        args     => join( ',', map { norm($_) } @$astr ), variadic => $va ? 1 : 0,
        fast_eligible => $fast, fast_xsub => $label, fn => $fn, caller => "$caller->[1]:$caller->[2]",
        raw_sig => '(' . join( ',', @$astr ) . ( $va ? ';...' : '' ) . ')->' . ( $rstr // '' ),
    );
    _emit( \%rec );
    return ( \%rec, $sym, $alias, $perl );
}

sub _looks_like_name_spec ($a) { @$a == 2 && !ref $a->[0] && !ref $a->[1] && $a->[1] =~ /^[A-Za-z_][\w:]*$/ && $a->[0] =~ /^[A-Za-z_]\w*$/ && !blessed $a->[0] }

sub _counting ( $key, $cv ) {
    return sub { $COUNT{$key}++; goto &$cv };
}

sub _bind ( $fn, @in ) {
    my @caller = caller(1);
    my ( $lib, $name, $args, $ret );
    if ( $fn =~ /wrap$/ && ( @in == 2 || ( @in == 3 && ref $in[1] && reftype $in[1] eq 'ARRAY' && !_looks_like_name_spec( $in[1] ) ) ) ) {
        ( $lib, $args, $ret ) = @in;    # wrap($ptr, $args, $ret) / wrap($ptr, $sig)
        $name = $lib;
    }
    else { ( $lib, $name, $args, $ret ) = @in }
    my ( $rec, $sym, $alias, $perl ) = _record( $fn, $lib, $name, $args, $ret, \@caller );
    my $key = "$rec->{dist}\t$perl\t$sym";
    $KEYINFO{$key} = $rec;
    if ( $MODE eq 'real' ) {
        my $cv = eval {
            $fn =~ /wrap$/ ?
                $orig{$fn}->(@in) :
                $orig{ $fn =~ s/affix/wrap/r }->( $lib, $sym, $args, defined $ret ? $ret : () );
        };
        unless ($cv) {
            warn "AffixSurvey: could not bind $sym: " . ( $@ || 'undef' ) . "\n";
            $rec->{bind_failed} = 1;
            $cv = sub { $COUNT{"$key\tFAILED"}++; return };
        }
        my $w = _counting( $key, $cv );
        return $w if $fn =~ /wrap$/;
        no strict 'refs';
        no warnings 'redefine';
        *{$perl} = $w;
        return $w;
    }
    # Version probes return a huge number so version-gated bindings get recorded too.
    my $rv   = $sym =~ /Version$/ ? 99_999_999 : 0;
    my $stub = sub { $COUNT{$key}++; return $rv };
    return $stub if $fn =~ /wrap$/;
    no strict 'refs';
    no warnings 'redefine';
    *{$perl} = $stub;
    return $stub;
}

{
    no warnings 'redefine';
    for my $fn (qw[affix wrap direct_affix direct_wrap]) {
        my $s = sub { _bind( $fn, @_ ) };
        set_prototype( \&$s, '$$$;$' );
        *{"Affix::$fn"} = $s;
    }
    *Affix::typedef = sub {
        my ( $name, $type ) = @_;
        ( my $clean = $name ) =~ s/^@//;
        if ( defined $type ) {
            if ( !ref $type && $type =~ /^@(\w+)\s*=\s*(.+)$/ ) { $TYPEDEF{$1} = $2 }
            else                                                { $TYPEDEF{$clean} = "$type" }
        }
        elsif ( $clean =~ /^(\w+)\s*=\s*(.+)$/ ) { $TYPEDEF{$1} = $2 }
        else { $TYPEDEF{$clean} //= undef }
        goto &{ $orig{typedef} };
    };
    if ( $MODE eq 'static' ) {
        *Affix::load_library = sub : prototype($) { $libc };
    }
}

# LibUI v1.0.0 does `use Affix;` and expects default exports, which Affix v1.4.4 no longer has.
@Affix::EXPORT = @{ $Affix::EXPORT_TAGS{default} } if $ENV{AFFIX_SURVEY_DEFAULT_EXPORT};

our $PID = $$;
if ( $MODE eq 'real' && $ENV{AFFIX_SURVEY_SECONDS} ) {    # bounded workload: stop after N seconds, END still runs
    $SIG{ALRM} = sub { warn "AffixSurvey: time limit reached\n"; exit 0 };
    alarm $ENV{AFFIX_SURVEY_SECONDS};
}
END {
    # Forked children inherit the parent's counters; only the original process reports, so
    # post-fork calls in children are not counted (avoids double counting).
    if ( $COUNT_OUT && %COUNT && $$ == $PID ) {
        open my $fh, '>>', $COUNT_OUT or die "$COUNT_OUT: $!";
        flock $fh, LOCK_EX;
        for my $k ( sort keys %COUNT ) {
            my $r = $KEYINFO{ $k =~ s/\tFAILED$//r };
            print {$fh} join( "\t", $k, $COUNT{$k}, $r ? ( $r->{ret}, $r->{args}, $r->{fast_eligible} ) : ( '', '', '' ), $0 ) . "\n";
        }
        close $fh;
    }
}
1;
