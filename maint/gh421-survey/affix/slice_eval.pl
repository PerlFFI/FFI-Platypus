# Evaluate selected line ranges of a source file under the recorder (for modules that
# cannot be loaded on this machine).  usage: perl ... slice_eval.pl FILE PKG PRELUDE START-END [START-END...]
use v5.40;
my ( $file, $pkg, $prelude, @ranges ) = @ARGV;
open my $fh, '<', $file or die "$file: $!";
my @l = <$fh>;
my $code = "package $pkg; use v5.40; use Affix qw[:all]; no warnings; $prelude;\n";
for my $r (@ranges) {
    my ( $a, $b ) = split /-/, $r;
    $code .= "#line $a \"$file\"\n" . join( '', @l[ $a - 1 .. $b - 1 ] );
}
eval "$code; 1" or die $@;
print "ok\n";
