package AlienStubs;
# Stand-ins for the Alien:: modules consumers use to locate their libraries.
# Paths come from AFFIX_SURVEY_LIBMAP (name=path,...); unknown names map to a
# non-existent path (fine in static mode, where nothing is dlopen()ed).
use v5.40;
my %MAP = map { split /=/, $_, 2 } grep {length} split /,/, ( $ENV{AFFIX_SURVEY_LIBMAP} // '' );
sub path ($n) { $MAP{$n} // "/nonexistent/$n.so" }
$INC{$_} = __FILE__ for qw[Alien/SDL3.pm Alien/PhysFS.pm Alien/libui.pm Alien/Xrepo/Runtime.pm];

package AlienStubs::Info {
    sub new ( $c, %a ) { bless {%a}, $c }
    sub libfiles ($s) { [ $s->{lib} ] }
    sub libpath  ($s) { $s->{lib} }
    sub bindirs  ($s) { [] }
    sub runtime_deps ($s) { [] }
}
package Alien::SDL3 {
    sub new ( $c, @a ) { bless { alt => 'libsdl3' }, ref $c || $c }
    sub alt ( $s, $n ) { bless { alt => $n }, ref $s }
    sub package_info ($s) { AlienStubs::Info->new( lib => AlienStubs::path( $s->{alt} ) ) }
    sub dynamic_libs ($s) { AlienStubs::path( ref $s ? $s->{alt} : 'libsdl3' ) }
}
package Alien::PhysFS {
    sub new ( $c, @a ) { bless {}, $c }
    sub package_info ($s) { AlienStubs::Info->new( lib => AlienStubs::path('physfs') ) }
    sub dynamic_libs ($s) { AlienStubs::path('physfs') }
}
package Alien::libui {
    sub new ( $c, @a ) { bless {}, $c }
    sub dynamic_libs ($s) { AlienStubs::path('libui') }
}
package Alien::Xrepo::Runtime { sub new { bless {}, shift } }
1;
