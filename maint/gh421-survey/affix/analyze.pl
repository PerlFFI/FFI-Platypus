use v5.40;
my $f = shift // ($ENV{GH421_AFFIX} // '.') . '/bindings.tsv';
open my $fh, '<', $f or die; <$fh>;
my ( %sig, %elig, %why, %whyd, $n, %ar );
while (<$fh>) {
    chomp; my @c = split /\t/, $_, -1;
    my ( $dist, $ret, $args, $va, $fast ) = @c[ 0, 3, 4, 5, 6 ];
    my @a = length $args ? split /,/, $args : ();
    my $s = "$ret(" . join( ',', @a ) . ")" . ( $va ? '...' : '' );
    $sig{$s}++; $elig{$s}{$fast}++; $n++;
    $ar{ scalar @a > 3 ? '4+' : scalar @a }{$fast}++;
    next if $fast eq 'yes';
    # first disqualifying reason, in a fixed priority order
    my @all = ( $ret, @a );
    my $w =
        $va                                                 ? 'variadic' :
        @a == 0                                             ? 'zero-arg (no fast XSUB for arity 0)' :
        @a > 3                                              ? 'arity > 3' :
        ( grep { /callback/ } @all )                        ? 'callback' :
        ( grep { /^(struct|union|array)$/ } @all )          ? 'struct/union/array by value' :
        ( grep { /^ptr\(|^char\*\*$/ } @all )                ? 'pointer to data (out-param/struct ptr)' :
        ( grep { $_ eq 'SV*' || $_ eq 'SV' || $_ eq 'buffer' } @all ) ? 'SV*/Buffer' :
        ( grep { $_ eq 'opaque' } @all )                    ? 'opaque handle (void*)' :
        ( grep { $_ eq 'char*' } @all )                     ? 'string (char*)' :
        ( grep { /^enum/ } @all )                           ? 'enum' :
        ( grep { $_ eq 'bool' } @all )                      ? 'bool' :
        ( grep { /^[su]int64$/ } @all )                     ? '64-bit int' :
        ( grep { /^[su]int(8|16)$/ } @all )                 ? '8/16-bit int' :
        'scalar mix/shape not in set';
    $why{$w}++; $whyd{$dist}{$w}++;
}
say "total $n";
say "\nTop signatures:";
my $i = 0;
for my $s ( sort { $sig{$b} <=> $sig{$a} || $a cmp $b } keys %sig ) {
    last if ++$i > 25;
    printf "%4d %5.1f%%  %-45s %s\n", $sig{$s}, 100 * $sig{$s} / $n, $s, join ' ', map {"$_=$elig{$s}{$_}"} sort keys %{ $elig{$s} };
}
say "distinct sigs: ", scalar keys %sig;
say "\nFirst disqualifier (not eligible):";
printf "%4d %5.1f%%  %s\n", $why{$_}, 100 * $why{$_} / $n, $_ for sort { $why{$b} <=> $why{$a} } keys %why;
say "\nArity:";
for my $k ( sort keys %ar ) { printf "%3s %s\n", $k, join ' ', map {"$_=$ar{$k}{$_}"} sort keys %{ $ar{$k} } }
