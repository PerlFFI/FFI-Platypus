# Counterfactual coverage: fraction of bindings whose (ret,args) use only types in a set, arity <= N, non-variadic.
use v5.40;
open my $fh, '<', shift // ($ENV{GH421_AFFIX} // '.') . '/bindings.tsv' or die; <$fh>;
my @rows = map { chomp; [ split /\t/, $_, -1 ] } <$fh>;
my @sets = (
    [ 'scalars {s32,u32,f,d} any combo, arity 0-3',             [qw[sint32 uint32 float double]] ],
    [ '+ opaque',                                              [qw[sint32 uint32 float double opaque]] ],
    [ '+ opaque, bool',                                        [qw[sint32 uint32 float double opaque bool]] ],
    [ '+ opaque, bool, char*',                                 [qw[sint32 uint32 float double opaque bool char*]] ],
    [ '+ opaque, bool, char*, s64/u64',                        [qw[sint32 uint32 float double opaque bool char* sint64 uint64]] ],
    [ '+ opaque, bool, char*, s64/u64, enum(s32)',             [qw[sint32 uint32 float double opaque bool char* sint64 uint64 enum(sint32)]] ],
);
for my $max ( 3, 4 ) {
    for my $s (@sets) {
        my %ok = map { $_ => 1 } @{ $s->[1] }, 'void';
        my ( $hit, $n, %d ) = ( 0, 0 );
        for my $r (@rows) {
            $n++;
            my @a = length $r->[4] ? split /,/, $r->[4] : ();
            next if $r->[5] || @a > $max || grep { !$ok{$_} || $_ eq 'void' } @a;
            next unless $ok{ $r->[3] };
            $hit++;
            $d{"$r->[3](@{[join ',', @a]})"}++;
        }
        printf "arity<=%d  %-50s %4d/%d = %5.1f%%  distinct sigs %d\n", $max, $s->[0], $hit, $n, 100 * $hit / $n, scalar keys %d;
    }
}
