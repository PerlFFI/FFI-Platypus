use lib '.'; use Norm;
my ($f)=@ARGV; open my $fh,'<',$f; local $/; my $s=<$fh>;
my ($b) = $s =~ /my \@bindings = \((.*?)\n\);/s;
my @r;
while ($b =~ /\[(\w+)\s*=>\s*\[([^\]]*)\]\s*=>\s*'([^']+)'\]/g) { my ($n,$a,$r)=($1,$2,$3); push @r, ["fribidi_$n",$r,[ $a =~ /'([^']+)'/g ]]; }
push @r, map { ["fribidi_$_",'int',[]] } qw(mirroring_status reorder_nsm_status);
push @r, map { ["fribidi_$_",'int',['int']] } qw(set_mirroring set_reorder_nsm);
push @r, map { ["fribidi_$_",'uint32',['uint32']] } qw(get_type get_type_internal);
push @r, map { ["fribidi_$_",'sint8',['opaque','sint32','uint32*','opaque']] } qw(get_par_embedding_levels log2vis_get_embedding_levels);
Norm::row('Text-Bidi','lib/Text/Bidi/private.pm','attach',$_->[0],Norm::n($_->[1]),join(',',map{Norm::n($_)}@{$_->[2]}),0,'ok',0) for @r;
