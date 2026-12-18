# Per-call overhead on ZMQ::FFI's own attached bindings (no messaging)
use strict; use warnings; use Time::HiRes qw(time);
use ZMQ::FFI qw( ZMQ_PUSH );
my $ctx = ZMQ::FFI->new( soname => 'libzmq.so.5' );
my $n = shift // 3_000_000;
my $t = time; my $s = 0; $s += ZMQ::FFI::ZMQ4_1::Context::zmq_errno() for 1..$n; my $dt = time - $t;
printf "zmq_errno_micro n=%d calls/s=%.1fM\n", $n, $n/$dt/1e6;
