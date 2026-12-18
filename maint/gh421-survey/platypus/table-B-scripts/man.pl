# usage: perl man.pl DIST < spec ; spec lines: file|kind|c_name|ret|args|status|wrapper|variadic ; '@file' sets default file
my $d=shift; my $file='';
while(<STDIN>){ chomp; next unless /\S/; next if /^#/; if(/^@(.*)/){$file=$1;next}
 my @f=split /\|/,$_,-1; my ($k,$n,$r,$a,$st,$w,$v)=@f;
 print join("\t",$d,$file,$k||'attach',$n,$r,$a//'',$v||0,$st||'ok',$w||0),"\n"; }
