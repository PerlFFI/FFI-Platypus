# Merge out/static-*.tsv into bindings.tsv (one row per dist+perl_name) and print summaries.
use v5.40;
my $S = ($ENV{GH421_AFFIX} // '.') . '';
my %method = (
    'SDL3' => 'dynamic', 'LibUI' => 'dynamic', 'Alien-PhysFS' => 'dynamic', 'Acme-Parataxis' => 'dynamic',
    'Uji' => 'dynamic', 'Cancer' => 'dynamic', 'Acme-Image-Stb' => 'slice-eval', 'Xeno' => 'slice-eval',
    'Xeno-eg-Raylib' => 'slice-eval',
);
my ( %seen, @rows );
for my $f ( sort glob "$S/out/static-*.tsv" ) {
    open my $fh, '<', $f or die;
    while (<$fh>) {
        chomp;
        my @c = split /\t/, $_, -1;
        my ( $dist, $perl ) = @c[ 0, 1 ];
        next if $seen{"$dist\t$perl"}++;
        push @rows, [ @c[ 0 .. 5 ], $c[6], $method{$dist} // '?', @c[ 7, 10, 9 ] ];
    }
}
open my $o, '>', "$S/bindings.tsv" or die;
say {$o} join "\t", qw[dist perl_name c_symbol ret args variadic fast_eligible method fast_xsub raw_sig source];
say {$o} join "\t", @$_ for @rows;
close $o;
say scalar(@rows), " rows";
