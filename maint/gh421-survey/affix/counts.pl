# Aggregate real-mode call counts: per dist totals, eligible share, top functions and signatures.
use v5.40;
my %by;
for my $f ( glob(($ENV{GH421_AFFIX} // '.') . '/out/real-counts-*.tsv') ) {
    open my $fh, '<', $f or die;
    while (<$fh>) {
        chomp;
        my ( $dist, $perl, $sym, $n, $ret, $args, $fast, $script ) = split /\t/, $_, -1;
        next if $n eq "FAILED" || $sym =~ /FAILED/;
        $by{$dist}{tot} += $n;
        $by{$dist}{fast} += $n if $fast eq 'yes';
        $by{$dist}{fn}{"$sym  $ret($args) [$fast]"} += $n;
        $by{$dist}{sig}{"$ret($args) [$fast]"} += $n;
        $by{$dist}{scripts}{$script}++;
    }
}
for my $d ( sort keys %by ) {
    my $x = $by{$d};
    printf "== %s: %d calls, %d fast-eligible (%.2f%%), %d distinct functions called, %d test files\n", $d, $x->{tot}, $x->{fast} // 0,
        100 * ( $x->{fast} // 0 ) / $x->{tot}, scalar keys %{ $x->{fn} }, scalar keys %{ $x->{scripts} };
    my $i = 0;
    for my $k ( sort { $x->{fn}{$b} <=> $x->{fn}{$a} } keys %{ $x->{fn} } ) { last if ++$i > 8; printf "   %9d %5.1f%%  %s\n", $x->{fn}{$k}, 100 * $x->{fn}{$k} / $x->{tot}, $k }
    say "   -- by signature:";
    $i = 0;
    for my $k ( sort { $x->{sig}{$b} <=> $x->{sig}{$a} } keys %{ $x->{sig} } ) { last if ++$i > 6; printf "   %9d %5.1f%%  %s\n", $x->{sig}{$k}, 100 * $x->{sig}{$k} / $x->{tot}, $k }
}
