use lib '.'; use Norm;
my ($dist,$rel,$f,$from,$to,$aliasspec)=@ARGV;
my %alias = map { split /=/,$_,2 } split /;/, ($aliasspec//'');
open my $fh,'<',$f; my @l=<$fh>; my $s=join '',@l[$from-1..$to-1];
my (%h,@order);
while ($s =~ /(\w+)\s*=>\s*\[\s*\[\s*qw\/([^\/]*)\/\s*\]\s*=>\s*'([^']+)'\s*\]/g) {
  my ($n,$a,$r)=($1,$2,$3); push @order,$n unless exists $h{$n};
  my @a = grep {$_ ne 'void'} split ' ', $a; $h{$n}=[$r,[map{Norm::n($_,\%alias)}@a]];
}
for my $n (@order){ Norm::row($dist,$rel,'attach',$n,Norm::n($h{$n}[0],\%alias),join(',',@{$h{$n}[1]}),0,'ok',0) }
