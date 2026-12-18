# PUSH/PULL over inproc: N messages of 64 bytes; prints a checksum.
use strict; use warnings; use Time::HiRes (); my $T0;
use ZMQ::FFI qw( ZMQ_PUSH ZMQ_PULL );
my $n = shift // 200_000;
my $ctx  = ZMQ::FFI->new( soname => 'libzmq.so.5' );
my $pull = $ctx->socket(ZMQ_PULL); $pull->bind("inproc://bench");
my $push = $ctx->socket(ZMQ_PUSH); $push->connect("inproc://bench");
$push->set(ZMQ::FFI::Constants::ZMQ_SNDHWM(), 'int', 0);
$pull->set(ZMQ::FFI::Constants::ZMQ_RCVHWM(), 'int', 0);
my $msg = 'x' x 64; my $sum = 0; $T0 = Time::HiRes::time(); my $batch = 1000;
for (my $i = 0; $i < $n; $i += $batch) {
  $push->send("$i:$msg") for $i .. $i + $batch - 1;
  $sum += length $pull->recv for 1 .. $batch;
}
printf "zmq_pushpull n=%d sum=%s secs=%.4f\n", $n, $sum, Time::HiRes::time() - $T0;
