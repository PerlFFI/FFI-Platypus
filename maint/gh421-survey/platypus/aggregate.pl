#!/usr/bin/env perl
# Merge static.tsv with the hand/table-resolved table-A/B, then report
# eligibility and signature histograms for FFI::Platypus consumers.
use strict; use warnings;
my %replaced; my @rows;
for my $t (qw( table-A.tsv table-B.tsv table-dyn.tsv )) {
  next unless -f $t;
  open my $fh, '<', $t or die; my $hdr = <$fh>;
  while(<$fh>) { chomp; my @f = split /\t/, $_, -1; next unless @f >= 8; $replaced{$f[0]} = 1; push @rows, { src => $t, dist => $f[0], kind => $f[2], name => $f[3], ret => $f[4], args => $f[5], va => $f[6], status => $f[7], wrapper => $f[8] // 0 } }
}
open my $fh, '<', 'static.tsv' or die;
while(<$fh>) { chomp; my @f = split /\t/, $_, -1; next if $replaced{$f[0]}; push @rows, { src => 'static', dist => $f[0], kind => $f[2], name => $f[3], ret => $f[4], args => $f[5], va => $f[6], status => $f[7], wrapper => 0 } }

# families / infrastructure kept apart so they don't swamp the aggregate
my %infra = map { $_ => 1 } qw( FFI-Platypus-Declare FFI-Platypus-Legacy-Raw Alt-FFI-Raw-Platypus FFI FFI-Util NativeCall
  FFI-TinyCC FFI-TinyCC-Inline FFI-C FFI-C-Stat FFI-Platypus-Record-StringArray Test2-Tools-FFI FFI-ExtractSymbols PeekPoke-FFI Zuzu Const-Introspect-C );
sub family { my $d = shift; return 'RiceMath' if $d =~ /^Math-RiceMath-/; return 'infra' if $infra{$d} || $d =~ /^FFI-Platypus-Lang-|^Task-|^Alien-/; 'consumer' }

my %num = map { $_ => 1 } qw( sint8 uint8 sint16 uint16 sint32 uint32 sint64 uint64 float double );
my %grid = map { $_ => 1 } qw( sint32 uint32 sint64 uint64 float double );
sub tier {
  my $r = shift;
  return 'unresolved' if $r->{status} =~ /^dyn/ || "$r->{ret},$r->{args}" =~ /\?/;
  return 'variadic' if $r->{va};
  my @a = grep { length } split /,/, $r->{args};
  my @t = (($r->{ret} eq "void" ? () : $r->{ret}), @a);
  my $max = 'numeric';
  for (@t) {
    my $lvl = $num{$_} ? 0 : $_ eq 'opaque' ? 1 : $_ eq 'string' ? 2 : /^object<(opaque|[su]int\d+)>$/ ? 3 : 99;
    return 'ineligible' if $lvl == 99;
    $max = (qw( numeric +opaque +string +object ))[$lvl] if $lvl > { numeric=>0, '+opaque'=>1, '+string'=>2, '+object'=>3 }->{$max};
  }
  return $max;
}
sub arity { scalar grep { length } split /,/, $_[0]{args} }
sub affix_ok {  # exact Affix v1.4.4 fast set
  my $r = shift; return 0 if $r->{va} || $r->{status} =~ /^dyn/;
  my @a = grep { length } split /,/, $r->{args}; my $ret = $r->{ret};
  return 0 if @a < 1 || @a > 3;
  return 1 if $ret eq 'double' && "@a" =~ /^(double sint32|sint32 double)$/;
  my %ok = map { $_ => 1 } qw( double sint32 uint32 float );
  return 0 unless $ok{$a[0]} && !grep { $_ ne $a[0] } @a;
  return 1 if $ret eq $a[0];
  return 1 if $ret eq 'void' && $a[0] ne 'float';
  0;
}
sub why {
  my $r = shift; my @t = ($r->{ret}, grep { length } split /,/, $r->{args});
  for my $p ([qr/^custom</,'custom type'], [qr/\*$/,'pointer to data'], [qr/^record/,'record'], [qr/\[\]?$|\[\d+\]$/,'array'], [qr/^closure$/,'closure'], [qr/^object</,'object'], [qr/^string_rw$/,'string rw'], [qr/^(longdouble|complex)/,'long double/complex']) {
    return $p->[1] if grep { $_ =~ $p->[0] } @t;
  }
  return 'other';
}

my(%by, %sig, %why, %perdist);
for my $r (@rows) {
  my $fam = family($r->{dist}); my $t = tier($r); my $n = arity($r);
  $r->{tier} = $t; $r->{fam} = $fam;
  $by{$fam}{$t}++; $by{$fam}{_all}++;
  $perdist{$r->{dist}}{$t}++; $perdist{$r->{dist}}{_all}++; $perdist{$r->{dist}}{_fam} = $fam;
  $perdist{$r->{dist}}{affix}++ if affix_ok($r);
  $by{$fam}{affix}++ if affix_ok($r);
  for my $lim (3, 4) {
    next if $n > $lim;
    for my $tt (qw( numeric +opaque +string +object )) {
      my @ord = qw( numeric +opaque +string +object ); my %rank; @rank{@ord} = 0..3;
      $by{$fam}{"cum$lim:$tt"}++ if exists $rank{$t} && $rank{$t} <= $rank{$tt};
    }
  }
  $sig{$fam}{"$r->{ret}($r->{args})"}++ unless $t eq 'unresolved';
  $why{$fam}{why($r)}++ if $t eq 'ineligible';
}

for my $fam (qw( consumer infra RiceMath )) {
  my $bf = $by{$fam}; my $all = $bf->{_all}; my $res = $all - ($bf->{unresolved}//0);
  printf "\n== %s: %d bindings, %d resolved, %d unresolved, %d dists\n", $fam, $all, $res, $bf->{unresolved}//0, scalar grep { $perdist{$_}{_fam} eq $fam } keys %perdist;
  printf "  tier (exclusive): %s\n", join ', ', map { "$_=" . ($bf->{$_}//0) } qw( numeric +opaque +string +object variadic ineligible );
  for my $lim (3, 4) {
    printf "  cumulative arity<=%d, %% of resolved: %s\n", $lim, join ', ', map { sprintf "%s %.1f%%", $_, 100*($bf->{"cum$lim:$_"}//0)/$res } qw( numeric +opaque +string +object );
  }
  printf "  Affix v1.4.4 fast set would cover: %d (%.1f%% of resolved)\n", $bf->{affix}//0, 100*($bf->{affix}//0)/$res;
  my $w = $why{$fam}; my $ti = 0; $ti += $_ for values %$w;
  printf "  ineligible reasons: %s\n", join ', ', map { "$_=$w->{$_}" } sort { $w->{$b} <=> $w->{$a} } keys %$w;
  my $s = $sig{$fam}; my $i = 0;
  print "  top signatures:\n";
  for my $k (sort { $s->{$b} <=> $s->{$a} || $a cmp $b } keys %$s) { last if ++$i > 20; my $r = { ret => '', args => '', status => 'ok', va => 0 }; @$r{qw(ret args)} = $k =~ /^(.*?)\((.*)\)$/; printf "    %5d  %-50s %s\n", $s->{$k}, $k, tier($r) }
}
print "\n== per dist (consumer)\n";
for my $d (sort { $perdist{$b}{_all} <=> $perdist{$a}{_all} } grep { $perdist{$_}{_fam} eq 'consumer' } keys %perdist) {
  my $p = $perdist{$d};
  printf "  %-36s n=%4d unres=%3d num=%3d +opq=%3d +str=%3d +obj=%3d va=%3d inel=%4d affix=%d\n", $d, $p->{_all}, map { $p->{$_}//0 } qw( unresolved numeric +opaque +string +object variadic ineligible affix );
}
open my $o, '>', 'bindings-platypus.tsv'; print $o join("\t", qw(dist family kind c_name ret args variadic wrapper status tier source)), "\n";
print $o join("\t", @$_{qw(dist fam kind name ret args va wrapper status tier src)}), "\n" for @rows;
