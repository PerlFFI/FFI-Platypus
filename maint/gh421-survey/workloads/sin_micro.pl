use strict; use warnings; use FFI::Platypus; use Time::HiRes qw(time);
my $ffi = FFI::Platypus->new(api => 2, lib => [undef]);
$ffi->attach(sin => ['double'] => 'double');
my $n = shift // 5_000_000; my $s = 0;
my $t = time; $s += main::sin($_) for 1..$n; my $dt = time - $t;
printf "sin_micro n=%d calls/s=%.1fM sum=%.6f\n", $n, $n/$dt/1e6, $s;
