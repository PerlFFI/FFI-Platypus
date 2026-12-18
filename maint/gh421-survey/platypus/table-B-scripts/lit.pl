# generic literal ->attach( / ->function( extractor with balanced parens; pod stripped
# usage: perl lit.pl DIST REL FILE [alias-spec] [mangler-prefix]
use lib '.'; use Norm;
my ($dist,$rel,$f,$aliasspec,$pre)=@ARGV; $pre//='';
my %alias = map { split /=/,$_,2 } grep length, split /;/, ($aliasspec//'');
open my $fh,'<',$f; my @out; my $pod=0;
while(<$fh>){ if(/^=cut/){$pod=0;next} if(/^=\w/){$pod=1;next} last if /^__(END|DATA)__/; push @out,$_ unless $pod; }
my $s=join '',@out; $s =~ s/^\s*#.*$//mg;
while ($s =~ /(?:->|\b)(attach|function)\s*\(/g) {
  my $kind=$1; my $start=pos($s); my $d=1; my $i=$start;
  while($d && $i<length $s){ my $c=substr($s,$i,1); $d++ if $c eq '('; $d-- if $c eq ')'; $i++ }
  my $body=substr($s,$start,$i-$start-1);
  my $line = 1 + (substr($s,0,$start) =~ tr/\n//);
  # name
  my $name;
  if ($body =~ s/^\s*\[\s*['"]?([\w\$]+)['"]?\s*(?:=>|,)\s*['"]?[\w\$:]+['"]?\s*\]\s*(?:=>|,)\s*//) { $name=$1 }
  elsif ($body =~ s/^\s*(?:['"]([^'"]+)['"]|(\w+))\s*(?:=>|,)\s*//) { $name=$1//$2 }
  else { print STDERR "UNPARSED name $rel:$line: ".substr($body,0,80)."\n"; next }
  my @args; my $argsok=1;
  if ($body =~ s/^\s*\[([^\]]*)\]\s*(?:=>|,)?\s*//) { my $a=$1;
     if ($a =~ /qw\s*[\(\/]([^\)\/]*)/) { @args=split ' ',$1 } else { @args = ($a =~ /['"]([^'"]+)['"]/g); $argsok=0 if $a =~ /\$/; } }
  elsif ($body =~ s/^\s*qw\s*\(([^\)]*)\)\s*(?:=>|,)?\s*//) { @args = split ' ',$1 }
  else { $argsok=0 }
  my $ret='void'; my $wrap=0;
  if ($body =~ s/^\s*['"]([^'"]+)['"]\s*(?:=>|,)?\s*//) { $ret=$1 } elsif ($body =~ s/^\s*([a-z]\w*)\s*(?:=>|,)?\s*// && $1 ne 'sub') { $ret=$1 }
  $wrap=1 if $body =~ /^\s*(sub\b|\\&|\$\w+)/;
  @args = grep { $_ ne 'void' } @args;
  my $st = $argsok ? 'ok' : 'partial:args not literal';
  my $cn = ($name =~ /^\$/ ? "($name)" : $pre.$name);
  Norm::row($dist,$rel,$kind,$cn,Norm::n($ret,\%alias),join(',',map{Norm::n($_,\%alias)}@args),0,$st,$wrap) ;
  print STDERR "  [$rel:$line] $cn\n" if $ENV{V};
}
