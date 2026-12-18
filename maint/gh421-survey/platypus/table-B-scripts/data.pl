use lib '.'; use Norm;
my ($dist,$rel,$f)=@ARGV; open my $fh,'<',$f; my $in=0;
while(<$fh>){ chomp; if(/^__DATA__/){$in=1;next} next unless $in; last if /^=|^__END__/; next unless /\S/;
 my ($r,$n,@a)=split /,/; Norm::row($dist,$rel,'attach',$n,Norm::n($r),join(',',map{Norm::n($_)}@a),0,'ok',0);}
