use lib '.'; use Norm;
my $f = shift; open my $fh,'<',$f; local $/; my $s=<$fh>;
while ($s =~ /'(\w+)'\s*=>\s*\{\s*ffi_data\s*=>\s*\[\s*\[([^\]]*)\]\s*,\s*'([^']+)'\s*\]/g) {
  my ($n,$a,$r)=($1,$2,$3); my @a = map { Norm::n($_) } ($a =~ /'([^']+)'/g);
  Norm::row('Udev-FFI','lib/Udev/FFI/Functions.pm','attach',$n,Norm::n($r),join(',',@a),0,'ok',0);
}
