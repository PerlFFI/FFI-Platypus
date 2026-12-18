# generic: NAME => [ [args] => 'ret' ]  within given line range
use lib '.'; use Norm;
my ($dist,$rel,$f,$from,$to,$prefix,$aliasspec,$kind)=@ARGV; $kind||='attach';
my %alias = map { split /=/,$_,2 } split /;/, ($aliasspec//'');
open my $fh,'<',$f; my @l=<$fh>; my $s=join '',@l[$from-1..$to-1];
$s =~ s/^\s*#.*$//mg;
my %seen;
while ($s =~ /'?(\w+)'?\s*=>\s*\[\s*\[([^\]]*)\]\s*(?:=>|,)\s*'([^']+)'\s*,?\s*\]/g) {
  my ($n,$a,$r)=($1,$2,$3); next if $seen{$n}++;
  my @a = map { Norm::n($_,\%alias) } ($a =~ /'([^']+)'/g);
  Norm::row($dist,$rel,$kind,$prefix->($n),Norm::n($r,\%alias),join(',',@a),0,'ok',0) if ref $prefix;
  Norm::row($dist,$rel,$kind,($prefix eq '-' ? $n : $prefix.ucfirst($n)),Norm::n($r,\%alias),join(',',@a),0,'ok',0) unless ref $prefix;
}
